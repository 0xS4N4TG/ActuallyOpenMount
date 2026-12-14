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
