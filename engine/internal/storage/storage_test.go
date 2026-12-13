package storage

import (
	"bytes"
	"context"
	"crypto/rand"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/gate"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/vault"
	"github.com/rclone/rclone/fs"
)

func init() {
	vault.DefaultKDF = vault.KDFParams{Time: 1, Memory: 8 * 1024, Threads: 1}
	vault.KDFTarget = 0
}

func openTest(t *testing.T, dir string, master vault.MasterKey, ctl *gate.Controller) *Stack {
	t.Helper()
	ctx := context.Background()
	b := &Backend{LocalDir: filepath.Join(dir, "cloud")}
	s, err := Open(ctx, b, master, ctl, Options{CacheDir: filepath.Join(dir, "cache"), WriteBack: 100 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func waitUploads(t *testing.T, s *Stack) {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for time.Now().Before(deadline) {
		time.Sleep(150 * time.Millisecond)
		if s.PendingUploads() == 0 && len(s.Gate.Controller().Snapshot().Uploads) == 0 {
			return
		}
	}
	t.Fatal("uploads did not finish")
}

func TestVaultRoundTrip(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	b := &Backend{LocalDir: dir}
	base, err := b.AppData(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if v, err := ReadVault(ctx, base); err != nil || v != nil {
		t.Fatalf("empty: %v %v", v, err)
	}
	m := vault.NewMasterKey()
	v, err := vault.New(m, vault.NewRecoveryKey(), "u1", "a long password here")
	if err != nil {
		t.Fatal(err)
	}
	if err := WriteVault(ctx, base, v, true); err != nil {
		t.Fatal(err)
	}
	if err := WriteVault(ctx, base, v, true); err != ErrVaultExists { // setup never replaces a key
		t.Fatalf("second create: %v", err)
	}
	if err := WriteVault(ctx, base, v, false); err != nil { // an update works
		t.Fatal(err)
	}
	got, err := ReadVault(ctx, base)
	if err != nil || got.VaultID != v.VaultID {
		t.Fatalf("read back: %v", err)
	}
	if k, err := got.Unlock("a long password here"); err != nil || k != m {
		t.Fatalf("unlock: %v", err)
	}
}

func TestEncryptedReadWrite(t *testing.T) {
	dir := t.TempDir()
	m := vault.NewMasterKey()
	ctl := gate.NewController()
	s := openTest(t, dir, m, ctl)

	data := make([]byte, 3*1024*1024+123)
	_, _ = rand.Read(data)
	if err := s.VFS.Mkdir("Holiday Photos", 0o777); err != nil {
		t.Fatal(err)
	}
	if err := s.VFS.WriteFile("Holiday Photos/beach.jpg", data, 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)

	// On the "cloud" side, names and contents are encrypted.
	var found []string
	_ = filepath.Walk(filepath.Join(dir, "cloud"), func(p string, info os.FileInfo, err error) error {
		if err == nil {
			found = append(found, p)
			if !info.IsDir() {
				b, _ := os.ReadFile(p)
				if bytes.Contains(b, data[:64]) {
					t.Errorf("plaintext found in %s", p)
				}
			}
		}
		return nil
	})
	if len(found) < 3 {
		t.Fatalf("nothing uploaded: %v", found)
	}
	for _, p := range found {
		if strings.Contains(p, "Holiday") || strings.Contains(p, "beach") {
			t.Fatalf("name not encrypted: %s", p)
		}
	}

	// Cached bytes are reported for the local copy.
	if n := s.CachedBytes("Holiday Photos/beach.jpg"); n == 0 {
		t.Log("written file not reported as cached (cache may already be cleaned)")
	}
	s.Close(10 * time.Second)

	// A second "Mac": empty cache, same key. Nothing is on disk until read.
	dir2 := t.TempDir()
	if err := os.Rename(filepath.Join(dir, "cloud"), filepath.Join(dir2, "cloud")); err != nil {
		t.Fatal(err)
	}
	s2 := openTest(t, dir2, m, ctl)
	defer s2.Close(time.Second)
	fi, err := s2.VFS.Stat("Holiday Photos/beach.jpg")
	if err != nil {
		t.Fatal(err)
	}
	if fi.Size() != int64(len(data)) {
		t.Fatalf("size %d", fi.Size())
	}
	if n := s2.CachedBytes("Holiday Photos/beach.jpg"); n != 0 {
		t.Fatalf("expected 0 bytes on disk before reading, got %d", n)
	}

	// Streaming: read 4 KiB from the middle; only part of the file is fetched.
	f, err := s2.VFS.OpenFile("Holiday Photos/beach.jpg", os.O_RDONLY, 0)
	if err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 4096)
	off := int64(2 * 1024 * 1024)
	if _, err := f.ReadAt(buf, off); err != nil && err != io.EOF {
		t.Fatal(err)
	}
	if !bytes.Equal(buf, data[off:off+4096]) {
		t.Fatal("partial read returned wrong data")
	}
	_ = f.Close()
	if n := s2.CachedBytes("Holiday Photos/beach.jpg"); n == 0 || n >= uint64(len(data)) {
		t.Fatalf("after a 4 KiB read, cached %d of %d bytes; want only part", n, len(data))
	}
	all, err := s2.VFS.ReadFile("Holiday Photos/beach.jpg")
	if err != nil || !bytes.Equal(all, data) {
		t.Fatalf("full read mismatch: %v", err)
	}

	// The wrong key sees no readable names.
	dir3 := t.TempDir()
	_ = os.Rename(filepath.Join(dir2, "cloud"), filepath.Join(dir3, "cloud"))
	s2.Close(time.Second)
	s3 := openTest(t, dir3, vault.NewMasterKey(), ctl)
	defer s3.Close(time.Second)
	if _, err := s3.VFS.Stat("Holiday Photos/beach.jpg"); err == nil {
		t.Fatal("wrong key could read the file")
	}
}

func TestPauseUploads(t *testing.T) {
	dir := t.TempDir()
	ctl := gate.NewController()
	s := openTest(t, dir, vault.NewMasterKey(), ctl)
	defer s.Close(5 * time.Second)

	ctl.SetPaused(true)
	if err := s.VFS.WriteFile("notes.txt", []byte("hello"), 0o666); err != nil {
		t.Fatal(err)
	}
	time.Sleep(1500 * time.Millisecond)
	if s.PendingUploads() == 0 {
		t.Fatal("upload should be waiting while paused")
	}
	entries, _ := os.ReadDir(filepath.Join(dir, "cloud", "Sealdrive", DataFolder))
	if len(entries) != 0 {
		t.Fatalf("file uploaded while paused: %v", entries)
	}
	ctl.SetPaused(false)
	waitUploads(t, s)
	entries, _ = os.ReadDir(filepath.Join(dir, "cloud", "Sealdrive", DataFolder))
	if len(entries) != 1 {
		t.Fatalf("want 1 uploaded file, got %d", len(entries))
	}
	if snap := ctl.Snapshot(); snap.Completed < 1 {
		t.Fatalf("completed = %d", snap.Completed)
	}
}

var _ = fs.Debugf
