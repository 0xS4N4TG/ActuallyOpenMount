// Package share makes the encrypted copies behind share links.
//
// Files in the drive are encrypted with rclone crypt, which uses one key for
// every file. That key must never leave the Mac, so a share link can't carry
// it. Instead, sharing writes a separate copy of the file encrypted with a
// fresh random key used for nothing else. The link carries that key in its
// #fragment, which browsers never send to any server, and the recipient's
// browser decrypts the copy (see site/s.html on the gh-pages branch).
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
	Magic     = "SDSHARE1"
	ChunkSize = 64 << 10
	KeySize   = 32
)

// Meta is the first (encrypted) chunk: what the recipient sees.
type Meta struct {
	Name   string `json:"name"`
	Size   int64  `json:"size"`
	Chunks int64  `json:"chunks"`
}

// NewKey returns a fresh random key for one share.
func NewKey() (*[KeySize]byte, error) {
	k := new([KeySize]byte)
	if _, err := rand.Read(k[:]); err != nil {
		return nil, err
	}
	return k, nil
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

var ErrBad = errors.New("this share link is damaged or the key is wrong")

// Decrypt reads a share copy. It mirrors the browser page and exists for
// tests and for checking a copy after upload.
func Decrypt(w io.Writer, r io.Reader, key *[KeySize]byte) (*Meta, error) {
	head := make([]byte, len(Magic)+24)
	if _, err := io.ReadFull(r, head); err != nil || !bytes.Equal(head[:len(Magic)], []byte(Magic)) {
		return nil, ErrBad
	}
	var base [24]byte
	copy(base[:], head[len(Magic):])
	get := func(i int64) ([]byte, error) {
		var l [4]byte
		if _, err := io.ReadFull(r, l[:]); err != nil {
			return nil, ErrBad
		}
		n := binary.BigEndian.Uint32(l[:])
		if n > ChunkSize+secretbox.Overhead+4096 {
			return nil, ErrBad
		}
		box := make([]byte, n)
		if _, err := io.ReadFull(r, box); err != nil {
			return nil, ErrBad
		}
		plain, ok := secretbox.Open(nil, box, chunkNonce(base, i), key)
		if !ok {
			return nil, ErrBad
		}
		return plain, nil
	}
	mb, err := get(0)
	if err != nil {
		return nil, err
	}
	var m Meta
	if err := json.Unmarshal(mb, &m); err != nil || m.Chunks != Chunks(m.Size) {
		return nil, ErrBad
	}
	var got int64
	for i := int64(1); i <= m.Chunks; i++ {
		p, err := get(i)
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
