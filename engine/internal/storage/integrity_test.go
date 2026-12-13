package storage

import (
	"context"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/gate"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/integrity"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/vault"
)

// cloudFiles maps each encrypted file under the data folder to its path.
func cloudFiles(t *testing.T, dir string) []string {
	t.Helper()
	var out []string
	_ = filepath.Walk(filepath.Join(dir, "cloud", "Sealdrive", DataFolder), func(p string, info os.FileInfo, err error) error {
		if err == nil && !info.IsDir() {
			out = append(out, p)
		}
		return nil
	})
	return out
}

func openTracked(t *testing.T, dir, cache string, master vault.MasterKey, state string) (*Stack, *integrity.Manifest) {
	t.Helper()
	ctx := context.Background()
	b := &Backend{LocalDir: filepath.Join(dir, "cloud")}
	base, err := b.AppData(ctx)
	if err != nil {
		t.Fatal(err)
	}
	man, err := integrity.Open(ctx, integrity.Options{Store: ManifestStore{F: base}, Key: master.ManifestKey(), VaultID: "v", StateDir: state, Writer: "t", Fresh: true})
	if err != nil {
		t.Fatal(err)
	}
	s, err := Open(ctx, b, master, gate.NewController(), Options{CacheDir: filepath.Join(dir, cache), WriteBack: 100 * time.Millisecond, Tracker: man})
	if err != nil {
		t.Fatal(err)
	}
	return s, man
}

func TestSwappedAndRolledBackFilesAreBlocked(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	m := vault.NewMasterKey()
	state := filepath.Join(dir, "state")

	s, man := openTracked(t, dir, "cache1", m, state)
	if err := s.VFS.WriteFile("a.txt", []byte("version one of a"), 0o666); err != nil {
		t.Fatal(err)
	}
	if err := s.VFS.WriteFile("b.txt", []byte("this is file b"), 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	if err := man.Flush(ctx); err != nil {
		t.Fatal(err)
	}
	files := cloudFiles(t, dir)
	if len(files) != 2 {
		t.Fatalf("files: %v", files)
	}
	byName := map[string]string{}
	for _, f := range files {
		byName[s.DecryptPath(filepath.Base(f))] = f
	}
	oldA, _ := os.ReadFile(byName["a.txt"])

	if err := s.VFS.WriteFile("a.txt", []byte("version two of a, longer"), 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	if err := man.Flush(ctx); err != nil {
		t.Fatal(err)
	}
	s.Close(time.Second)
	_ = man.Close(time.Second)

	// A fresh look (new cache) reads both files fine.
	s2, man2 := openTracked(t, dir, "cache2", m, state)
	if got, err := s2.VFS.ReadFile("a.txt"); err != nil || string(got) != "version two of a, longer" {
		t.Fatalf("read a: %q %v", got, err)
	}
	s2.Close(time.Second)
	_ = man2.Close(time.Second)

	// Someone with access to the Drive puts the old a.txt back...
	if err := os.WriteFile(byName["a.txt"], oldA, 0o600); err != nil {
		t.Fatal(err)
	}
	s3, man3 := openTracked(t, dir, "cache3", m, state)
	if got, err := s3.VFS.ReadFile("a.txt"); err == nil {
		t.Fatalf("rolled-back file was read: %q", got)
	}
	probs := man3.Problems()
	if len(probs) != 1 || s3.DecryptPath(probs[0].Remote) != "a.txt" {
		t.Fatalf("problems: %+v", probs)
	}
	s3.Close(time.Second)
	_ = man3.Close(time.Second)

	// ...or gives b.txt's bytes the name a.txt.
	bBytes, _ := os.ReadFile(byName["b.txt"])
	_ = os.WriteFile(byName["a.txt"], bBytes, 0o600)
	s5, man5 := openTracked(t, dir, "cache5", m, state)
	if got, err := s5.VFS.ReadFile("a.txt"); err == nil {
		t.Fatalf("swapped file was read: %q", got)
	}
	if got, err := s5.VFS.ReadFile("b.txt"); err != nil || string(got) != "this is file b" {
		t.Fatalf("untouched file: %q %v", got, err)
	}
	s5.Close(time.Second)
	_ = man5.Close(time.Second)

	// Without the manifest the old bytes would decrypt fine: the check is
	// what stops them.
	b := &Backend{LocalDir: filepath.Join(dir, "cloud")}
	plain, err := Open(ctx, b, m, gate.NewController(), Options{CacheDir: filepath.Join(dir, "cache4")})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := plain.VFS.ReadFile("a.txt"); err != nil {
		t.Fatalf("control read: %v", err)
	}
	plain.Close(time.Second)
}
