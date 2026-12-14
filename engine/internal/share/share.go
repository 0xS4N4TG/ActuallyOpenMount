// Package share makes the encrypted copies behind share links.
//
// Files in the drive are encrypted with rclone crypt, which uses one key for
// every file. That key must never leave the Mac, so a share link can't carry
// it. Instead, sharing writes a separate copy of the file encrypted with a
// fresh random key used for nothing else. The link carries half of that key
// in its #fragment, which browsers never send to any server; the expiry
// service holds the other half. The recipient's browser decrypts the copy
// (site/src/lib/share.ts, and the service worker that streams big files to
// disk). Both sides use only the platform's AES-GCM (crypto/aes here,
// crypto.subtle there); no cipher is implemented by hand.
//
// # SDSHARE3 (the only format; all integers are big-endian)
//
//	header   "SDSHARE3" | prefix                     8 + 4 = 12 bytes
//	meta     u32 n | seal(meta JSON)                 4 + n bytes (n <= 64 KiB)
//	body     seal(chunk 1) | ... | seal(chunk N)     each 16 bytes longer than its plaintext
//
// The version is the digit in the magic. The prefix is 4 random bytes that
// make the copy's nonces differ even if a key were ever used twice.
//
// Every record is sealed with AES-256-GCM under the share key K (32 bytes,
// fresh per share, K = A xor B as always), with a 128-bit tag, and
//
//	nonce  = prefix (4) | index (u64)     the 96-bit nonce is a counter,
//	                                      so no nonce repeats within a copy
//	aad    = header (12) | index (u64) | flag (u8)
//
// index is 0 for the meta record and 1, 2, 3, ... for body chunks. flag is
// 0 for meta, 1 for a body chunk that is followed by more, and 2 for the
// last body chunk. So a chunk can't be moved, repeated or taken from another
// copy (index, header), and a copy that ends early or has been cut at a chunk
// boundary fails (the last chunk it has was not sealed as final).
//
// Meta is JSON {"v":1,"name":s,"size":n,"stream":b,"mime":s,"chunk":n}.
// chunk is the plaintext size of every body chunk but the last (1 MiB).
// stream is true for data whose length wasn't known when the copy was made
// (a folder sent as a zip); then size is 0 and means nothing. Otherwise size
// is the exact number of plain bytes and the reader checks it.
//
// The body has no length fields. Every chunk but the last holds exactly
// `chunk` plaintext bytes (chunk+16 sealed), and the last holds 0 to chunk
// bytes (an empty file is one empty final chunk; an exact multiple of chunk
// ends with a full final chunk, never an empty one). A reader takes chunk+16
// bytes at a time and treats the block as final exactly when the copy ends
// with it. That is why a stream needs no trailer: the writer holds back one
// full chunk until it knows whether more data follows.
//
// Older copies ("SDSHARE1", "SDSHARE2": XSalsa20-Poly1305 secretbox) are no
// longer made or read; links to them show a message asking for a new link.
package share

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"path"
	"strings"
)

const (
	Magic     = "SDSHARE3"
	ChunkSize = 1 << 20 // plaintext bytes in every body chunk but the last
	KeySize   = 32
	TagSize   = 16

	prefixSize = 4
	headerSize = len(Magic) + prefixSize
	maxMeta    = 64 << 10

	flagMeta  byte = 0
	flagMore  byte = 1
	flagFinal byte = 2
)

// Meta is the encrypted record the recipient reads first.
type Meta struct {
	V      int    `json:"v"`
	Name   string `json:"name"`
	Size   int64  `json:"size"`   // plain bytes; 0 and meaningless when Stream
	Stream bool   `json:"stream"` // length wasn't known up front
	Mime   string `json:"mime"`
	Chunk  int    `json:"chunk"`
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

// Chunks says how many body chunks a file of size bytes has (an empty file
// has one, empty).
func Chunks(size int64) int64 {
	if size <= 0 {
		return 1
	}
	return (size + ChunkSize - 1) / ChunkSize
}

// mimeFor guesses a content type from the file name, without parameters.
func mimeFor(name string) string {
	if t := mime.TypeByExtension(strings.ToLower(path.Ext(name))); t != "" {
		if mt, _, err := mime.ParseMediaType(t); err == nil {
			return mt
		}
	}
	return "application/octet-stream"
}

func metaFor(name string, size int64) Meta {
	m := Meta{V: 1, Name: name, Mime: mimeFor(name), Chunk: ChunkSize}
	if size < 0 {
		m.Stream = true
	} else {
		m.Size = size
	}
	return m
}

// EncryptedSize is the exact size of the copy Encrypt writes for a file of
// size bytes named name (uploads need it up front).
func EncryptedSize(name string, size int64) int64 {
	meta, _ := json.Marshal(metaFor(name, size))
	return int64(headerSize) + 4 + int64(len(meta)) + TagSize + size + Chunks(size)*TagSize
}

func newAEAD(key *[KeySize]byte) (cipher.AEAD, error) {
	blk, err := aes.NewCipher(key[:])
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(blk)
}

// sealer holds what sealing and opening both need.
type sealer struct {
	aead   cipher.AEAD
	header [headerSize]byte
}

func (s *sealer) nonce(i uint64) []byte {
	n := make([]byte, 12)
	copy(n, s.header[len(Magic):])
	binary.BigEndian.PutUint64(n[prefixSize:], i)
	return n
}

func (s *sealer) aad(i uint64, flag byte) []byte {
	a := make([]byte, headerSize+9)
	copy(a, s.header[:])
	binary.BigEndian.PutUint64(a[headerSize:], i)
	a[headerSize+8] = flag
	return a
}

// Writer writes a share copy. Write the plain bytes, then Close to seal the
// last chunk. Close doesn't close the underlying writer. A Writer for a
// copy of unknown length (size < 0) is how a folder is sent as a zip.
type Writer struct {
	sealer
	w      io.Writer
	buf    []byte // pending plaintext; cap leaves room for the tag
	next   uint64 // index of the next body chunk
	size   int64  // plain bytes accepted so far
	want   int64  // the size promised, or -1
	err    error
	closed bool
}

// NewWriter writes the header and the meta record of a copy shown to the
// recipient as name. size is the exact number of plain bytes that will
// follow, or -1 when that isn't known yet.
func NewWriter(w io.Writer, name string, size int64, key *[KeySize]byte) (*Writer, error) {
	return newWriter(w, metaFor(name, size), key, nil)
}

// newWriter is NewWriter with the meta given whole (tests forge lies with
// it) and, for tests, a fixed prefix.
func newWriter(w io.Writer, m Meta, key *[KeySize]byte, prefix *[prefixSize]byte) (*Writer, error) {
	aead, err := newAEAD(key)
	if err != nil {
		return nil, err
	}
	s := &Writer{
		sealer: sealer{aead: aead},
		w:      w,
		buf:    make([]byte, 0, ChunkSize+TagSize),
		next:   1,
		want:   -1,
	}
	if !m.Stream {
		s.want = m.Size
	}
	copy(s.header[:], Magic)
	if prefix != nil {
		copy(s.header[len(Magic):], prefix[:])
	} else if _, err := rand.Read(s.header[len(Magic):]); err != nil {
		return nil, err
	}
	meta, err := json.Marshal(m)
	if err != nil {
		return nil, err
	}
	if len(meta) > maxMeta-TagSize {
		return nil, errors.New("the file name is too long to share")
	}
	rec := s.aead.Seal(nil, s.nonce(0), meta, s.aad(0, flagMeta))
	var l [4]byte
	binary.BigEndian.PutUint32(l[:], uint32(len(rec)))
	for _, p := range [][]byte{s.header[:], l[:], rec} {
		if _, err := w.Write(p); err != nil {
			return nil, err
		}
	}
	return s, nil
}

// seal writes the pending plaintext as the next chunk.
func (s *Writer) seal(final bool) error {
	flag := flagMore
	if final {
		flag = flagFinal
	}
	// In place: the buffer has room for the tag after the plaintext.
	rec := s.aead.Seal(s.buf[:0], s.nonce(s.next), s.buf, s.aad(s.next, flag))
	s.next++
	s.buf = s.buf[:0]
	_, err := s.w.Write(rec)
	return err
}

// Write buffers p and seals every chunk that is known not to be the last.
func (s *Writer) Write(p []byte) (int, error) {
	if s.err != nil {
		return 0, s.err
	}
	if s.closed {
		return 0, errors.New("share copy already closed")
	}
	if s.want >= 0 && s.size+int64(len(p)) > s.want {
		s.err = fmt.Errorf("more data than the %d bytes promised", s.want)
		return 0, s.err
	}
	n := 0
	for len(p) > 0 {
		if len(s.buf) == ChunkSize {
			// More data has arrived, so the full chunk before it isn't last.
			if s.err = s.seal(false); s.err != nil {
				return n, s.err
			}
		}
		take := min(ChunkSize-len(s.buf), len(p))
		s.buf = append(s.buf, p[:take]...)
		p = p[take:]
		n += take
		s.size += int64(take)
	}
	return n, nil
}

// Size is how many plain bytes were written so far.
func (s *Writer) Size() int64 { return s.size }

// Close seals the last chunk. It fails, and writes no last chunk, if fewer
// bytes were written than promised.
func (s *Writer) Close() error {
	if s.err != nil {
		return s.err
	}
	if s.closed {
		return nil
	}
	if s.want >= 0 && s.size != s.want {
		s.err = fmt.Errorf("%d bytes written, %d promised", s.size, s.want)
		return s.err
	}
	s.closed = true
	if err := s.seal(true); err != nil {
		s.err = err
		return err
	}
	return nil
}

// Encrypt writes the share copy of r (size bytes, shown as name) to w.
func Encrypt(w io.Writer, r io.Reader, name string, size int64, key *[KeySize]byte) error {
	if size < 0 {
		return errors.New("Encrypt needs the size; use NewWriter for a stream")
	}
	sw, err := NewWriter(w, name, size, key)
	if err != nil {
		return err
	}
	n, err := io.CopyBuffer(sw, io.LimitReader(r, size), make([]byte, ChunkSize))
	if err == nil && n != size {
		err = io.ErrUnexpectedEOF
	}
	if err != nil {
		return fmt.Errorf("reading the file to share: %w", err)
	}
	return sw.Close()
}

var (
	ErrBad = errors.New("this share link is damaged or the key is wrong")
	// ErrLegacy: a copy in the old XSalsa20 formats, which are no longer read.
	ErrLegacy = errors.New("this copy was made with an older version of Lockling")
)

// Decrypt reads a share copy. It mirrors the browser page and exists for
// tests and for checking a copy after upload. Plain bytes reach w as they are
// checked; on an error the caller must throw away what was written.
func Decrypt(w io.Writer, r io.Reader, key *[KeySize]byte) (*Meta, error) {
	aead, err := newAEAD(key)
	if err != nil {
		return nil, err
	}
	s := sealer{aead: aead}
	if _, err := io.ReadFull(r, s.header[:]); err != nil {
		return nil, ErrBad
	}
	switch string(s.header[:len(Magic)]) {
	case Magic:
	case "SDSHARE1", "SDSHARE2":
		return nil, ErrLegacy
	default:
		return nil, ErrBad
	}
	var l [4]byte
	if _, err := io.ReadFull(r, l[:]); err != nil {
		return nil, ErrBad
	}
	n := binary.BigEndian.Uint32(l[:])
	if n < TagSize || n > maxMeta {
		return nil, ErrBad
	}
	rec := make([]byte, n)
	if _, err := io.ReadFull(r, rec); err != nil {
		return nil, ErrBad
	}
	mb, err := aead.Open(nil, s.nonce(0), rec, s.aad(0, flagMeta))
	if err != nil {
		return nil, ErrBad
	}
	var m Meta
	if json.Unmarshal(mb, &m) != nil || m.V != 1 || m.Chunk < 4096 || m.Chunk > 16<<20 || (!m.Stream && m.Size < 0) {
		return nil, ErrBad
	}

	full := m.Chunk + TagSize
	cur := make([]byte, 0, full+1) // a block, plus one byte to see if it is the last
	var total int64
	for i := uint64(1); ; i++ {
		got, rerr := io.ReadFull(r, cur[len(cur):full+1])
		cur = cur[:len(cur)+got]
		if rerr != nil && rerr != io.EOF && rerr != io.ErrUnexpectedEOF {
			return nil, rerr
		}
		final := len(cur) <= full
		flag, blk := flagMore, cur[:min(len(cur), full)]
		if final {
			flag = flagFinal
		}
		if len(blk) < TagSize {
			return nil, ErrBad
		}
		var carry byte
		if !final {
			carry = cur[full]
		}
		plain, err := aead.Open(blk[:0], s.nonce(i), blk, s.aad(i, flag))
		if err != nil {
			return nil, ErrBad
		}
		if final && len(plain) == 0 && i > 1 {
			return nil, ErrBad // a copy never ends with an empty chunk unless it is empty
		}
		total += int64(len(plain))
		if !m.Stream && total > m.Size {
			return nil, ErrBad
		}
		if _, err := w.Write(plain); err != nil {
			return nil, err
		}
		if final {
			if !m.Stream && total != m.Size {
				return nil, ErrBad
			}
			if m.Stream {
				m.Size = total
			}
			return &m, nil
		}
		cur = append(cur[:0], carry)
	}
}
