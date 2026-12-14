package share

import (
	"bytes"
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"io"
	"testing"
)

func randBytes(n int) []byte {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return b
}

// seal makes a copy of data in one go.
func seal(t *testing.T, key *[KeySize]byte, name string, data []byte) []byte {
	t.Helper()
	var enc bytes.Buffer
	if err := Encrypt(&enc, bytes.NewReader(data), name, int64(len(data)), key); err != nil {
		t.Fatal(err)
	}
	return enc.Bytes()
}

// sealStream makes a copy of data whose length the writer didn't know, fed
// in awkward pieces.
func sealStream(t *testing.T, key *[KeySize]byte, name string, data []byte) []byte {
	t.Helper()
	var enc bytes.Buffer
	sw, err := NewWriter(&enc, name, -1, key)
	if err != nil {
		t.Fatal(err)
	}
	for p := data; len(p) > 0; {
		k := min(len(p), 100_003)
		if _, err := sw.Write(p[:k]); err != nil {
			t.Fatal(err)
		}
		p = p[k:]
	}
	if err := sw.Close(); err != nil {
		t.Fatal(err)
	}
	if sw.Size() != int64(len(data)) {
		t.Fatalf("Size() = %d, wrote %d", sw.Size(), len(data))
	}
	return enc.Bytes()
}

func open(enc []byte, key *[KeySize]byte) ([]byte, *Meta, error) {
	var out bytes.Buffer
	m, err := Decrypt(&out, bytes.NewReader(enc), key)
	return out.Bytes(), m, err
}

var sizes = []int{0, 1, 15, 16, ChunkSize - 1, ChunkSize, ChunkSize + 1, 2 * ChunkSize, 2*ChunkSize + 17}

func TestRoundTripSizes(t *testing.T) {
	key, _ := NewKey()
	const name = "café 📄.txt"
	for _, n := range sizes {
		data := randBytes(n)
		enc := seal(t, key, name, data)
		if got, want := int64(len(enc)), EncryptedSize(name, int64(n)); got != want {
			t.Fatalf("size %d: wrote %d bytes, EncryptedSize says %d", n, got, want)
		}
		if !bytes.HasPrefix(enc, []byte(Magic)) {
			t.Fatalf("size %d: wrong magic", n)
		}
		got, m, err := open(enc, key)
		if err != nil {
			t.Fatalf("size %d: %v", n, err)
		}
		if m.Name != name || m.Size != int64(n) || m.Stream || m.Mime != "text/plain" || m.Chunk != ChunkSize || !bytes.Equal(got, data) {
			t.Fatalf("size %d: round trip mismatch (%+v)", n, m)
		}
	}
}

// The chunk count is what the spec says: an empty file is one empty final
// chunk, and an exact multiple ends with a full final chunk, not an empty one.
func TestChunkLayout(t *testing.T) {
	key, _ := NewKey()
	for _, n := range sizes {
		enc := seal(t, key, "a.bin", randBytes(n))
		mlen := int(binary.BigEndian.Uint32(enc[headerSize:]))
		body := len(enc) - headerSize - 4 - mlen
		want := n + int(Chunks(int64(n)))*TagSize
		if body != want {
			t.Fatalf("size %d: body is %d bytes, want %d", n, body, want)
		}
	}
	if Chunks(0) != 1 || Chunks(ChunkSize) != 1 || Chunks(ChunkSize+1) != 2 {
		t.Fatal("Chunks")
	}
}

func TestStreamRoundTrip(t *testing.T) {
	key, _ := NewKey()
	for _, n := range sizes {
		data := randBytes(n)
		enc := sealStream(t, key, "folder.zip", data)
		got, m, err := open(enc, key)
		if err != nil {
			t.Fatalf("size %d: %v", n, err)
		}
		if m.Name != "folder.zip" || !m.Stream || m.Size != int64(n) || m.Mime != "application/zip" || !bytes.Equal(got, data) {
			t.Fatalf("size %d: round trip mismatch (%+v)", n, m)
		}
	}
}

func TestWrongKey(t *testing.T) {
	key, _ := NewKey()
	other, _ := NewKey()
	for _, enc := range [][]byte{seal(t, key, "a", randBytes(100)), sealStream(t, key, "a", randBytes(100))} {
		if _, _, err := open(enc, other); !errors.Is(err, ErrBad) {
			t.Fatalf("wrong key: %v", err)
		}
	}
}

// Flipping any single byte, anywhere, is detected.
func TestTamperEveryRegion(t *testing.T) {
	key, _ := NewKey()
	data := randBytes(2*ChunkSize + 5)
	for _, enc := range [][]byte{seal(t, key, "a.bin", data), sealStream(t, key, "a.bin", data)} {
		mlen := int(binary.BigEndian.Uint32(enc[headerSize:]))
		bodyAt := headerSize + 4 + mlen
		full := ChunkSize + TagSize
		for _, at := range []int{
			0, len(Magic) - 1, len(Magic), headerSize - 1, // header
			headerSize + 3, headerSize + 4, bodyAt - 1, // meta length and record
			bodyAt, bodyAt + 100, bodyAt + full - 1, // first chunk, its tag
			bodyAt + full, bodyAt + 2*full - 1, // second
			len(enc) - 1, len(enc) - TagSize, // last chunk and its tag
		} {
			bad := append([]byte(nil), enc...)
			bad[at] ^= 1
			if _, _, err := open(bad, key); err == nil {
				t.Fatalf("flip at %d of %d accepted", at, len(enc))
			}
		}
	}
}

func TestTruncation(t *testing.T) {
	key, _ := NewKey()
	for _, n := range []int{0, 1, ChunkSize, 2 * ChunkSize, 3*ChunkSize + 9} {
		data := randBytes(n)
		for _, enc := range [][]byte{seal(t, key, "a.bin", data), sealStream(t, key, "a.bin", data)} {
			mlen := int(binary.BigEndian.Uint32(enc[headerSize:]))
			bodyAt := headerSize + 4 + mlen
			cuts := []int{0, 1, headerSize, headerSize + 2, bodyAt - 1, bodyAt, len(enc) - 1, len(enc) - TagSize}
			// On every chunk boundary, and a little either side of it.
			for b := bodyAt + ChunkSize + TagSize; b < len(enc); b += ChunkSize + TagSize {
				cuts = append(cuts, b-1, b, b+1)
			}
			for _, cut := range cuts {
				if cut < 0 || cut >= len(enc) {
					continue
				}
				if _, _, err := open(enc[:cut], key); err == nil {
					t.Fatalf("size %d: copy cut at %d of %d accepted", n, cut, len(enc))
				}
			}
		}
	}
}

func TestTrailingBytes(t *testing.T) {
	key, _ := NewKey()
	for _, n := range []int{0, 100, ChunkSize, ChunkSize + 1} {
		data := randBytes(n)
		for _, enc := range [][]byte{seal(t, key, "a.bin", data), sealStream(t, key, "a.bin", data)} {
			for _, extra := range []int{1, TagSize, ChunkSize + TagSize} {
				bad := append(append([]byte(nil), enc...), make([]byte, extra)...)
				if _, _, err := open(bad, key); err == nil {
					t.Fatalf("size %d: %d trailing bytes accepted", n, extra)
				}
			}
			// A whole extra sealed chunk copied from the copy itself.
			more := append(append([]byte(nil), enc...), enc[len(enc)-TagSize-min(n, 10):]...)
			if _, _, err := open(more, key); err == nil {
				t.Fatalf("size %d: appended chunk accepted", n)
			}
		}
	}
}

// Swapping, repeating, dropping a middle chunk or dropping the head or the
// tail is detected, and so is splicing in a chunk from another copy.
func TestReorderDropRepeat(t *testing.T) {
	key, _ := NewKey()
	data := randBytes(4*ChunkSize + 100)
	for _, enc := range [][]byte{seal(t, key, "a.bin", data), sealStream(t, key, "a.bin", data)} {
		mlen := int(binary.BigEndian.Uint32(enc[headerSize:]))
		bodyAt := headerSize + 4 + mlen
		full := ChunkSize + TagSize
		chunk := func(i int) []byte { return enc[bodyAt+(i-1)*full : bodyAt+i*full] }
		last := enc[bodyAt+4*full:]
		join := func(parts ...[]byte) []byte {
			return bytes.Join(append([][]byte{enc[:bodyAt]}, parts...), nil)
		}
		cases := map[string][]byte{
			"swap 1 and 2":      join(chunk(2), chunk(1), chunk(3), chunk(4), last),
			"swap 3 and 4":      join(chunk(1), chunk(2), chunk(4), chunk(3), last),
			"repeat 2":          join(chunk(1), chunk(2), chunk(2), chunk(3), chunk(4), last),
			"drop 2":            join(chunk(1), chunk(3), chunk(4), last),
			"drop the first":    join(chunk(2), chunk(3), chunk(4), last),
			"drop the tail":     join(chunk(1), chunk(2), chunk(3), chunk(4)),
			"drop tail, last 3": join(chunk(1), chunk(2), chunk(3)),
			"last chunk twice":  join(chunk(1), chunk(2), chunk(3), chunk(4), last, last),
			"last moved first":  join(last, chunk(1), chunk(2), chunk(3), chunk(4)),
		}
		for name, bad := range cases {
			if _, _, err := open(bad, key); err == nil {
				t.Fatalf("%s: accepted", name)
			}
		}
		// A chunk from a different copy made with the same key.
		other := seal(t, key, "a.bin", data)
		omlen := int(binary.BigEndian.Uint32(other[headerSize:]))
		oc := other[headerSize+4+omlen+full : headerSize+4+omlen+2*full]
		if _, _, err := open(join(chunk(1), oc, chunk(3), chunk(4), last), key); err == nil {
			t.Fatal("a chunk from another copy was accepted")
		}
	}
}

// The meta record can't be swapped between copies, and a body can't be
// moved under another copy's meta.
func TestMetaBoundToCopy(t *testing.T) {
	key, _ := NewKey()
	a, b := seal(t, key, "a.txt", []byte("aaaa")), seal(t, key, "b.txt", []byte("bbbb"))
	mlen := int(binary.BigEndian.Uint32(a[headerSize:]))
	if int(binary.BigEndian.Uint32(b[headerSize:])) != mlen {
		t.Fatal("test assumes equal meta lengths")
	}
	bodyAt := headerSize + 4 + mlen
	frank := append(append([]byte(nil), a[:bodyAt]...), b[bodyAt:]...)
	if _, _, err := open(frank, key); err == nil {
		t.Fatal("a body under another copy's header was accepted")
	}
}

// A copy that lies in its (authenticated) meta about the size is refused.
func TestSizeLies(t *testing.T) {
	key, _ := NewKey()
	for _, claim := range []int64{0, 9, 10, 11, ChunkSize} {
		var enc bytes.Buffer
		m := metaFor("a.bin", claim)
		w, err := newWriter(&enc, m, key, nil)
		if err != nil {
			t.Fatal(err)
		}
		w.want = -1 // the writer is the liar here
		_, _ = w.Write(randBytes(10))
		_ = w.Close()
		_, _, err = open(enc.Bytes(), key)
		if claim == 10 {
			if err != nil {
				t.Fatalf("honest copy refused: %v", err)
			}
		} else if err == nil {
			t.Fatalf("meta claims %d bytes, copy has 10: accepted", claim)
		}
	}
}

func TestWriterEnforcesPromisedSize(t *testing.T) {
	key, _ := NewKey()
	w, _ := NewWriter(io.Discard, "a", 10, key)
	if _, err := w.Write(make([]byte, 11)); err == nil {
		t.Fatal("wrote more than promised")
	}
	w, _ = NewWriter(io.Discard, "a", 10, key)
	_, _ = w.Write(make([]byte, 9))
	if err := w.Close(); err == nil {
		t.Fatal("closed short of the promised size")
	}
	if err := Encrypt(io.Discard, bytes.NewReader(make([]byte, 9)), "a", 10, key); err == nil {
		t.Fatal("Encrypt didn't notice a short reader")
	}
}

func TestOldFormatsAreRefused(t *testing.T) {
	key, _ := NewKey()
	for _, magic := range []string{"SDSHARE1", "SDSHARE2"} {
		old := append([]byte(magic), make([]byte, 100)...)
		if _, _, err := open(old, key); !errors.Is(err, ErrLegacy) {
			t.Fatalf("%s: %v", magic, err)
		}
	}
	if _, _, err := open([]byte("SDSHARE9 and more bytes here"), key); !errors.Is(err, ErrBad) {
		t.Fatal("unknown magic accepted")
	}
}

// Every nonce in a copy is different, and a copy's first bytes differ from
// the next one's even under the same key.
func TestNoncesAreACounter(t *testing.T) {
	key, _ := NewKey()
	a, b := seal(t, key, "a", nil), seal(t, key, "a", nil)
	if bytes.Equal(a[:headerSize], b[:headerSize]) {
		t.Fatal("two copies share a prefix")
	}
	s := sealer{}
	copy(s.header[:], a[:headerSize])
	seen := map[string]bool{}
	for i := uint64(0); i < 1000; i++ {
		n := string(s.nonce(i))
		if seen[n] || len(n) != 12 {
			t.Fatal("nonce repeats")
		}
		seen[n] = true
	}
}

// A fixed copy, so the format can't change by accident. The same bytes are
// checked in the site's tests (site/scripts/sdshare3-check.mjs).
func TestGoldenVector(t *testing.T) {
	var key [KeySize]byte
	for i := range key {
		key[i] = byte(i)
	}
	prefix := [prefixSize]byte{0xde, 0xad, 0xbe, 0xef}
	var enc bytes.Buffer
	w, err := newWriter(&enc, metaFor("hi.txt", 5), &key, &prefix)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = w.Write([]byte("hello"))
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}
	const want = goldenHex
	if got := hex.EncodeToString(enc.Bytes()); got != want {
		t.Fatalf("golden copy changed:\n got %s\nwant %s", got, want)
	}
	out, m, err := open(enc.Bytes(), &key)
	if err != nil || string(out) != "hello" || m.Name != "hi.txt" {
		t.Fatalf("golden copy doesn't open: %v %+v", err, m)
	}
}

const goldenHex = "5344534841524533deadbeef0000006329344db6a9ef6a5afa062783b2c851da3dbb89d92c95c4271d8d36f64c2241959adc444689fdd0e0984b403e9b2bd7954b853b8984a59d963b42f0b8a4caf99bbc342c982d5668ea969acb14cd99917b423ae73548bd7b597eaf07306590261e01bab1dcae723613e4b02376d048c063588ad273cf3e9b51"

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
