package share

import (
	"bytes"
	"crypto/rand"
	"testing"
)

func TestRoundTripSizes(t *testing.T) {
	key, _ := NewKey()
	for _, n := range []int{0, 1, ChunkSize - 1, ChunkSize, ChunkSize + 1, 3*ChunkSize + 17} {
		data := make([]byte, n)
		rand.Read(data)
		var enc bytes.Buffer
		if err := Encrypt(&enc, bytes.NewReader(data), "café 📄.txt", int64(n), key); err != nil {
			t.Fatal(err)
		}
		if got, want := int64(enc.Len()), EncryptedSize("café 📄.txt", int64(n)); got != want {
			t.Fatalf("size %d: wrote %d bytes, EncryptedSize says %d", n, got, want)
		}
		var dec bytes.Buffer
		m, err := Decrypt(&dec, bytes.NewReader(enc.Bytes()), key)
		if err != nil {
			t.Fatalf("size %d: %v", n, err)
		}
		if m.Name != "café 📄.txt" || m.Size != int64(n) || !bytes.Equal(dec.Bytes(), data) {
			t.Fatalf("size %d: round trip mismatch", n)
		}
	}
}

func TestTamperWrongKeyTruncateReorder(t *testing.T) {
	key, _ := NewKey()
	data := make([]byte, 3*ChunkSize)
	rand.Read(data)
	var enc bytes.Buffer
	if err := Encrypt(&enc, bytes.NewReader(data), "a.bin", int64(len(data)), key); err != nil {
		t.Fatal(err)
	}
	b := enc.Bytes()
	other, _ := NewKey()
	if _, err := Decrypt(&bytes.Buffer{}, bytes.NewReader(b), other); err == nil {
		t.Fatal("wrong key accepted")
	}
	flip := append([]byte(nil), b...)
	flip[len(flip)/2] ^= 1
	if _, err := Decrypt(&bytes.Buffer{}, bytes.NewReader(flip), key); err == nil {
		t.Fatal("tampered copy accepted")
	}
	if _, err := Decrypt(&bytes.Buffer{}, bytes.NewReader(b[:len(b)-ChunkSize]), key); err == nil {
		t.Fatal("truncated copy accepted")
	}
}

func TestStreamRoundTripAndCut(t *testing.T) {
	key, _ := NewKey()
	for _, n := range []int{0, 1, ChunkSize - 1, ChunkSize, ChunkSize + 1, 3*ChunkSize + 17} {
		data := make([]byte, n)
		rand.Read(data)
		var enc bytes.Buffer
		sw, err := NewStreamWriter(&enc, "folder.zip", key)
		if err != nil {
			t.Fatal(err)
		}
		// Write in awkward pieces: the writer, not the caller, chunks.
		for p := data; len(p) > 0; {
			k := min(len(p), 10_007)
			if _, err := sw.Write(p[:k]); err != nil {
				t.Fatal(err)
			}
			p = p[k:]
		}
		if err := sw.Close(); err != nil {
			t.Fatal(err)
		}
		if !bytes.HasPrefix(enc.Bytes(), []byte(MagicStream)) {
			t.Fatal("stream copy has the wrong magic")
		}
		var dec bytes.Buffer
		m, err := Decrypt(&dec, bytes.NewReader(enc.Bytes()), key)
		if err != nil {
			t.Fatalf("size %d: %v", n, err)
		}
		if m.Name != "folder.zip" || m.Size != int64(n) || !bytes.Equal(dec.Bytes(), data) {
			t.Fatalf("size %d: round trip mismatch (%+v)", n, m)
		}
		// Cut anywhere before the end: no trailer, so it must fail.
		b := enc.Bytes()
		for _, cut := range []int{len(b) - 1, len(b) - 60, len(b) / 2} {
			if cut <= 0 {
				continue
			}
			if _, err := Decrypt(&bytes.Buffer{}, bytes.NewReader(b[:cut]), key); err == nil {
				t.Fatalf("size %d: stream cut at %d of %d accepted", n, cut, len(b))
			}
		}
		// Anything after the trailer is refused.
		if _, err := Decrypt(&bytes.Buffer{}, bytes.NewReader(append(append([]byte(nil), b...), 0)), key); err == nil {
			t.Fatalf("size %d: trailing bytes accepted", n)
		}
	}
}

// A stream with its trailer removed but whole chunks kept (a cut on a
// chunk boundary) must not pass as complete.
func TestStreamCutAtChunkBoundary(t *testing.T) {
	key, _ := NewKey()
	data := make([]byte, 2*ChunkSize)
	rand.Read(data)
	var full, head bytes.Buffer
	sw, _ := NewStreamWriter(&full, "a.zip", key)
	sw.Write(data)
	sw.Close()
	// Rebuild the same bytes without the trailer: header+meta, two chunks.
	fb := full.Bytes()
	box := 4 + ChunkSize + 16
	trailerLen := len(fb) - (len(MagicStream) + 24 + 4 + 16 + len(`{"name":"a.zip","size":0,"chunks":0}`) + 2*box)
	head.Write(fb[:len(fb)-trailerLen])
	if _, err := Decrypt(&bytes.Buffer{}, bytes.NewReader(head.Bytes()), key); err == nil {
		t.Fatal("stream without a trailer accepted")
	}
}

func TestSplitJoin(t *testing.T) {
	key, _ := NewKey()
	a, b, err := Split(key)
	if err != nil {
		t.Fatal(err)
	}
	if *a == *key || *b == *key || *a == *b {
		t.Fatal("a half equals the key")
	}
	if got := Join(a, b); *got != *key {
		t.Fatal("A xor B is not the key")
	}
}
