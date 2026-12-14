package share

import (
	"archive/zip"
	"bufio"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"math/rand/v2"
	"os"
	"path/filepath"
	"strconv"
	"testing"
)

// TestWriteFixtures writes SDSHARE3 copies for the browser decoder's tests
// (site/scripts/sdshare3-check.mjs) and benchmark. It does nothing unless
// SDSHARE3_FIXTURES names a directory:
//
//	SDSHARE3_FIXTURES=/some/dir [SDSHARE3_BIG_MB=1500] go test ./internal/share -run WriteFixtures
//
// manifest.json lists each copy with its key (hex), name, plain size and the
// sha256 of the plain bytes.
func TestWriteFixtures(t *testing.T) {
	dir := os.Getenv("SDSHARE3_FIXTURES")
	if dir == "" {
		t.Skip("SDSHARE3_FIXTURES not set")
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	type entry struct {
		File   string `json:"file"`
		Name   string `json:"name"`
		Key    string `json:"key"`
		Size   int64  `json:"size"`
		Stream bool   `json:"stream"`
		SHA256 string `json:"sha256"`
	}
	var manifest []entry
	rng := rand.New(rand.NewPCG(1, 2))
	// fast deterministic filler, not secure and not meant to be
	fill := func(w io.Writer, n int64) {
		buf := make([]byte, 1<<20)
		for n > 0 {
			k := min(int64(len(buf)), n)
			for i := 0; i+8 <= int(k); i += 8 {
				v := rng.Uint64()
				for j := 0; j < 8; j++ {
					buf[i+j] = byte(v >> (8 * j))
				}
			}
			if _, err := w.Write(buf[:k]); err != nil {
				t.Fatal(err)
			}
			n -= k
		}
	}
	// make writes one copy; produce feeds plain bytes into w.
	make := func(file, name string, size int64, produce func(w io.Writer)) {
		key, _ := NewKey()
		f, err := os.Create(filepath.Join(dir, file))
		if err != nil {
			t.Fatal(err)
		}
		bw := bufio.NewWriterSize(f, 1<<20)
		sw, err := NewWriter(bw, name, size, key)
		if err != nil {
			t.Fatal(err)
		}
		h := sha256.New()
		produce(io.MultiWriter(sw, h))
		if err := sw.Close(); err != nil {
			t.Fatal(err)
		}
		if err := bw.Flush(); err != nil {
			t.Fatal(err)
		}
		f.Close()
		manifest = append(manifest, entry{file, name, hex.EncodeToString(key[:]), sw.Size(), size < 0, hex.EncodeToString(h.Sum(nil))})
		if size >= 0 {
			if st, _ := os.Stat(filepath.Join(dir, file)); st.Size() != EncryptedSize(name, size) {
				t.Fatalf("%s: %d bytes on disk, EncryptedSize says %d", file, st.Size(), EncryptedSize(name, size))
			}
		}
	}
	for _, n := range []int64{0, 1, ChunkSize, ChunkSize + 1} {
		make(fmt.Sprintf("file-%d.sds", n), fmt.Sprintf("file ünï-%d.bin", n), n, func(w io.Writer) { fill(w, n) })
	}
	big := int64(300)
	if v, err := strconv.ParseInt(os.Getenv("SDSHARE3_BIG_MB"), 10, 64); err == nil && v > 0 {
		big = v
	}
	make("big.sds", "big.bin", big<<20, func(w io.Writer) { fill(w, big<<20) })
	// A folder as a stored zip, written into a stream of unknown length.
	make("folder.sds", "Trip.zip", -1, func(w io.Writer) {
		zw := zip.NewWriter(w)
		for i, n := range []int{5, 1 << 20, 3<<20 + 7, 0} {
			fw, err := zw.CreateHeader(&zip.FileHeader{Name: fmt.Sprintf("Trip/f%d.bin", i), Method: zip.Store})
			if err != nil {
				t.Fatal(err)
			}
			fill(fw, int64(n))
		}
		if err := zw.Close(); err != nil {
			t.Fatal(err)
		}
	})
	b, _ := json.MarshalIndent(manifest, "", "  ")
	if err := os.WriteFile(filepath.Join(dir, "manifest.json"), b, 0o644); err != nil {
		t.Fatal(err)
	}
}
