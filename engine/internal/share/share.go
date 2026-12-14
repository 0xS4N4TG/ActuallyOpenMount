// Package share makes the encrypted copies behind share links.
//
// Files in the drive are encrypted with rclone crypt, which uses one key for
// every file. That key must never leave the Mac, so a share link can't carry
// it. Instead, sharing writes a separate copy of the file encrypted with a
// fresh random key used for nothing else. The link carries that key in its
// #fragment, which browsers never send to any server, and the recipient's
// browser decrypts the copy (see s.html on the gh-pages branch).
//
// Format (all integers big-endian):
//
//	magic   "SDSHARE1"                    8 bytes
//	nonce   random                        24 bytes
//	chunk 0 secretbox(meta JSON)           4-byte length + box
//	chunk i secretbox(up to 64 KiB data)   4-byte length + box, i = 1..n
//
// Chunk i is sealed with the nonce whose last 8 bytes are XORed with i, so
// chunks can't be reordered. The metadata says how many data chunks follow,
// so a cut-short file is detected. Each box is NaCl secretbox
// (XSalsa20-Poly1305), which the page decrypts with tweetnacl.
//
// Streams of unknown length (a folder sent as a zip) use magic
// "SDSHARE2". The layout is the same, but the metadata carries only the
// name (size and chunks are 0 and mean nothing), data chunks run to the
// end, and the last box is a trailer sealed with the nonce for index
// TrailerIndex. Its JSON holds the true size and chunk count, which the
// reader checks, so a stream cut anywhere before the trailer is detected.
// "SDSHARE1" links, made before this, are unchanged and still open.
package share

import (
	"bytes"
	"crypto/rand"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"

	"golang.org/x/crypto/nacl/secretbox"
)

const (
	Magic       = "SDSHARE1" // length known up front
	MagicStream = "SDSHARE2" // length known only at the end
	ChunkSize   = 64 << 10
	KeySize     = 32

	// TrailerIndex is the nonce index of the closing box of a stream.
	TrailerIndex int64 = 1 << 62
)

// Meta is the first (encrypted) chunk: what the recipient sees.
type Meta struct {
	Name   string `json:"name"`
	Size   int64  `json:"size"`
	Chunks int64  `json:"chunks"`
}

// Trailer is the last box of a stream: the totals.
type Trailer struct {
	Size   int64 `json:"size"`
	Chunks int64 `json:"chunks"`
}

// NewKey returns a fresh random key for one share.
func NewKey() (*[KeySize]byte, error) {
	k := new([KeySize]byte)
	if _, err := rand.Read(k[:]); err != nil {
		return nil, err
	}
	return k, nil
}

// Split divides a share key into two halves, key = a XOR b. The link
// carries a; an expiry service holds b and only hands it out until the
// link's time is up. Neither half alone says anything about the key.
func Split(key *[KeySize]byte) (a, b *[KeySize]byte, err error) {
	a, err = NewKey()
	if err != nil {
		return nil, nil, err
	}
	return a, Join(key, a), nil
}

// Join combines two halves into the key (or the key and one half into the
// other half): XOR is its own inverse.
func Join(a, b *[KeySize]byte) *[KeySize]byte {
	out := new([KeySize]byte)
	for i := range out {
		out[i] = a[i] ^ b[i]
	}
	return out
}

func chunkNonce(base [24]byte, i int64) *[24]byte {
	n := base
	var c [8]byte
	binary.BigEndian.PutUint64(c[:], uint64(i))
	for j := 0; j < 8; j++ {
		n[16+j] ^= c[j]
	}
	return &n
}

// Chunks says how many data chunks a file of size bytes has.
func Chunks(size int64) int64 {
	return (size + ChunkSize - 1) / ChunkSize
}

// EncryptedSize is the exact size of the copy Encrypt writes for a file of
// size bytes named name (uploads need it up front).
func EncryptedSize(name string, size int64) int64 {
	meta, _ := json.Marshal(Meta{Name: name, Size: size, Chunks: Chunks(size)})
	n := Chunks(size)
	return int64(len(Magic)) + 24 + 4 + int64(len(meta)) + secretbox.Overhead + n*(4+secretbox.Overhead) + size
}

// Encrypt writes the share copy of r (size bytes, shown as name) to w.
func Encrypt(w io.Writer, r io.Reader, name string, size int64, key *[KeySize]byte) error {
	var base [24]byte
	if _, err := rand.Read(base[:]); err != nil {
		return err
	}
	meta, err := json.Marshal(Meta{Name: name, Size: size, Chunks: Chunks(size)})
	if err != nil {
		return err
	}
	if _, err := w.Write([]byte(Magic)); err != nil {
		return err
	}
	if _, err := w.Write(base[:]); err != nil {
		return err
	}
	put := func(i int64, plain []byte) error {
		box := secretbox.Seal(nil, plain, chunkNonce(base, i), key)
		var l [4]byte
		binary.BigEndian.PutUint32(l[:], uint32(len(box)))
		if _, err := w.Write(l[:]); err != nil {
			return err
		}
		_, err := w.Write(box)
		return err
	}
	if err := put(0, meta); err != nil {
		return err
	}
	buf := make([]byte, ChunkSize)
	var done int64
	for i := int64(1); done < size; i++ {
		want := size - done
		if want > ChunkSize {
			want = ChunkSize
		}
		if _, err := io.ReadFull(r, buf[:want]); err != nil {
			return fmt.Errorf("reading the file to share: %w", err)
		}
		if err := put(i, buf[:want]); err != nil {
			return err
		}
		done += want
	}
	return nil
}

// StreamWriter writes a share copy whose length isn't known yet
// ("SDSHARE2"). Write the plain bytes, then Close to seal the last chunk
// and the trailer. Close doesn't close the underlying writer.
type StreamWriter struct {
	w      io.Writer
	key    *[KeySize]byte
	base   [24]byte
	buf    []byte
	chunks int64
	size   int64
	err    error
}

// NewStreamWriter writes the header of a stream shown to the recipient as
// name.
func NewStreamWriter(w io.Writer, name string, key *[KeySize]byte) (*StreamWriter, error) {
	s := &StreamWriter{w: w, key: key, buf: make([]byte, 0, ChunkSize)}
	if _, err := rand.Read(s.base[:]); err != nil {
		return nil, err
	}
	meta, err := json.Marshal(Meta{Name: name})
	if err != nil {
		return nil, err
	}
	if _, err := w.Write([]byte(MagicStream)); err != nil {
		return nil, err
	}
	if _, err := w.Write(s.base[:]); err != nil {
		return nil, err
	}
	if err := s.put(0, meta); err != nil {
		return nil, err
	}
	return s, nil
}

func (s *StreamWriter) put(i int64, plain []byte) error {
	box := secretbox.Seal(nil, plain, chunkNonce(s.base, i), s.key)
	var l [4]byte
	binary.BigEndian.PutUint32(l[:], uint32(len(box)))
	if _, err := s.w.Write(l[:]); err != nil {
		return err
	}
	_, err := s.w.Write(box)
	return err
}

func (s *StreamWriter) flush() error {
	if len(s.buf) == 0 {
		return nil
	}
	s.chunks++
	s.size += int64(len(s.buf))
	err := s.put(s.chunks, s.buf)
	s.buf = s.buf[:0]
	return err
}

// Write buffers p and seals every full chunk.
func (s *StreamWriter) Write(p []byte) (int, error) {
	if s.err != nil {
		return 0, s.err
	}
	n := 0
	for len(p) > 0 {
		take := min(ChunkSize-len(s.buf), len(p))
		s.buf = append(s.buf, p[:take]...)
		p = p[take:]
		n += take
		if len(s.buf) == ChunkSize {
			if s.err = s.flush(); s.err != nil {
				return n, s.err
			}
		}
	}
	return n, nil
}

// Size is how many plain bytes were written so far.
func (s *StreamWriter) Size() int64 { return s.size + int64(len(s.buf)) }

// Close seals what is buffered and writes the trailer.
func (s *StreamWriter) Close() error {
	if s.err != nil {
		return s.err
	}
	if err := s.flush(); err != nil {
		s.err = err
		return err
	}
	t, _ := json.Marshal(Trailer{Size: s.size, Chunks: s.chunks})
	if err := s.put(TrailerIndex, t); err != nil {
		s.err = err
		return err
	}
	s.err = errors.New("share stream already closed")
	return nil
}

var ErrBad = errors.New("this share link is damaged or the key is wrong")

// Decrypt reads a share copy of either format. It mirrors the browser page
// and exists for tests and for checking a copy after upload.
func Decrypt(w io.Writer, r io.Reader, key *[KeySize]byte) (*Meta, error) {
	head := make([]byte, len(Magic)+24)
	if _, err := io.ReadFull(r, head); err != nil {
		return nil, ErrBad
	}
	magic := head[:len(Magic)]
	isStream := bytes.Equal(magic, []byte(MagicStream))
	if !isStream && !bytes.Equal(magic, []byte(Magic)) {
		return nil, ErrBad
	}
	var base [24]byte
	copy(base[:], head[len(Magic):])
	// get reads one box. With trailerOK it also accepts the closing box
	// of a stream and says so.
	get := func(i int64, trailerOK bool) (plain []byte, trailer bool, err error) {
		var l [4]byte
		if _, err := io.ReadFull(r, l[:]); err != nil {
			return nil, false, ErrBad
		}
		n := binary.BigEndian.Uint32(l[:])
		if n > ChunkSize+secretbox.Overhead+4096 {
			return nil, false, ErrBad
		}
		box := make([]byte, n)
		if _, err := io.ReadFull(r, box); err != nil {
			return nil, false, ErrBad
		}
		if p, ok := secretbox.Open(nil, box, chunkNonce(base, i), key); ok {
			return p, false, nil
		}
		if trailerOK {
			if p, ok := secretbox.Open(nil, box, chunkNonce(base, TrailerIndex), key); ok {
				return p, true, nil
			}
		}
		return nil, false, ErrBad
	}
	mb, _, err := get(0, false)
	if err != nil {
		return nil, err
	}
	var m Meta
	if err := json.Unmarshal(mb, &m); err != nil {
		return nil, ErrBad
	}
	if !isStream {
		if m.Chunks != Chunks(m.Size) {
			return nil, ErrBad
		}
		var got int64
		for i := int64(1); i <= m.Chunks; i++ {
			p, _, err := get(i, false)
			if err != nil {
				return nil, err
			}
			got += int64(len(p))
			if _, err := w.Write(p); err != nil {
				return nil, err
			}
		}
		if got != m.Size {
			return nil, ErrBad
		}
		return &m, nil
	}
	var got, n int64
	for {
		p, trailer, err := get(n+1, true)
		if err != nil {
			return nil, err
		}
		if trailer {
			var t Trailer
			if json.Unmarshal(p, &t) != nil || t.Size != got || t.Chunks != n {
				return nil, ErrBad
			}
			if _, err := r.Read(make([]byte, 1)); err != io.EOF {
				return nil, ErrBad // something after the trailer
			}
			m.Size, m.Chunks = got, n
			return &m, nil
		}
		n++
		got += int64(len(p))
		if _, err := w.Write(p); err != nil {
			return nil, err
		}
	}
}
