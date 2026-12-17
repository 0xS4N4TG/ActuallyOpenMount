package storage

import (
	"bytes"
	"context"
	"crypto/rand"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/fakeb2"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/gate"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/vault"
	"github.com/rclone/rclone/fs"
)

const (
	testKeyID = "000123456789abcdef0000001"
	testKey   = "K000aBcDeFgHiJkLmNoPqRsTuVwXyZ12"
)

func b2Backend(srv *fakeb2.Server) *Backend {
	return &Backend{B2KeyID: testKeyID, B2Key: testKey, B2Bucket: srv.Bucket, B2Endpoint: srv.URL}
}

func openB2(t *testing.T, srv *fakeb2.Server, master vault.MasterKey) *Stack {
	t.Helper()
	s, err := Open(context.Background(), b2Backend(srv), master, gate.NewController(),
		Options{CacheDir: filepath.Join(t.TempDir(), "cache"), WriteBack: 100 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func TestB2EncryptedRoundTrip(t *testing.T) {
	srv := fakeb2.New(testKeyID, testKey, "lockling-test")
	defer srv.Close()
	master := vault.NewMasterKey()

	data := make([]byte, 2*1024*1024+77)
	_, _ = rand.Read(data)
	s := openB2(t, srv, master)
	if err := s.VFS.Mkdir("Holiday Photos", 0o777); err != nil {
		t.Fatal(err)
	}
	if err := s.VFS.WriteFile("Holiday Photos/beach.jpg", data, 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	s.Close(10 * time.Second)

	// Only ciphertext reached B2: no plain names, no plain bytes, and the
	// files sit under Sealdrive/data in the bucket.
	names, blobs := srv.Everything()
	if len(names) < 2 {
		t.Fatalf("expected a file and a folder marker, got %v", names)
	}
	for i, n := range names {
		if strings.Contains(n, "Holiday") || strings.Contains(n, "beach") {
			t.Errorf("name not encrypted: %s", n)
		}
		if !strings.HasPrefix(n, "Sealdrive/data/") {
			t.Errorf("file outside Sealdrive/data: %s", n)
		}
		if bytes.Contains(blobs[i], data[:64]) {
			t.Errorf("plaintext found in %s", n)
		}
	}

	// A second Mac with an empty cache reads it back.
	s2 := openB2(t, srv, master)
	defer s2.Close(time.Second)
	got, err := s2.VFS.ReadFile("Holiday Photos/beach.jpg")
	if err != nil || !bytes.Equal(got, data) {
		t.Fatalf("read back: %v (equal %v)", err, bytes.Equal(got, data))
	}
	// Only part of a file is fetched for a small read.
	f, err := s2.VFS.OpenFile("Holiday Photos/beach.jpg", 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 4096)
	if _, err := f.ReadAt(buf, 1<<20); err != nil || !bytes.Equal(buf, data[1<<20:1<<20+4096]) {
		t.Fatalf("partial read: %v", err)
	}
	_ = f.Close()

	// Listing: the folder shows its file and nothing else (no marker).
	entries, err := s2.VFS.ReadDir("Holiday Photos")
	if err != nil || len(entries) != 1 || entries[0].Name() != "beach.jpg" {
		t.Fatalf("listing: %v %v", entries, err)
	}
	top, err := s2.VFS.ReadDir("")
	if err != nil || len(top) != 1 || top[0].Name() != "Holiday Photos" {
		t.Fatalf("top listing: %v %v", top, err)
	}

	// Wrong key sees nothing readable. Close the other session first: rclone
	// shares one file layer between sessions of the same name.
	s2.Close(time.Second)
	s3 := openB2(t, srv, vault.NewMasterKey())
	defer s3.Close(time.Second)
	if _, err := s3.VFS.Stat("Holiday Photos/beach.jpg"); err == nil {
		t.Fatal("wrong key could read the file")
	}
}

func TestB2RenameAndDelete(t *testing.T) {
	srv := fakeb2.New(testKeyID, testKey, "lockling-test")
	defer srv.Close()
	s := openB2(t, srv, vault.NewMasterKey())
	defer s.Close(5 * time.Second)

	if err := s.VFS.WriteFile("a.txt", []byte("hello b2"), 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	before := len(srv.Names())

	// Rename keeps the content and leaves one file, not two.
	if err := s.VFS.Rename("a.txt", "b.txt"); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	if got, err := s.VFS.ReadFile("b.txt"); err != nil || string(got) != "hello b2" {
		t.Fatalf("after rename: %q %v", got, err)
	}
	if _, err := s.VFS.Stat("a.txt"); err == nil {
		t.Fatal("old name still there")
	}
	if n := len(srv.Names()); n != before {
		t.Fatalf("rename left %d files in B2, want %d", n, before)
	}

	// Delete moves the file out of the drive into Recently Deleted: no
	// hidden version stays behind.
	if err := s.VFS.Remove("b.txt"); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	for name, n := range srv.Versions() {
		if strings.HasPrefix(name, "Sealdrive/data/") {
			t.Errorf("%s still has %d versions after delete", name, n)
		}
		if strings.HasPrefix(name, "Sealdrive/trash/") && n != 1 {
			t.Errorf("%s has %d versions", name, n)
		}
	}
	if srv.Calls["hide"] != 0 {
		t.Errorf("delete hid the file %d times instead of deleting it", srv.Calls["hide"])
	}
}

func TestB2EmptyFolderSurvivesAndPurges(t *testing.T) {
	srv := fakeb2.New(testKeyID, testKey, "lockling-test")
	defer srv.Close()
	master := vault.NewMasterKey()
	s := openB2(t, srv, master)
	if err := s.VFS.Mkdir("Empty", 0o777); err != nil {
		t.Fatal(err)
	}
	if err := s.VFS.Mkdir("Full", 0o777); err != nil {
		t.Fatal(err)
	}
	if err := s.VFS.WriteFile("Full/x.txt", []byte("x"), 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	s.Close(5 * time.Second)

	// A fresh session still lists the empty folder.
	s2 := openB2(t, srv, master)
	defer s2.Close(time.Second)
	entries, err := s2.VFS.ReadDir("")
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, e := range entries {
		got = append(got, e.Name())
	}
	if len(got) != 2 || !(got[0] == "Empty" && got[1] == "Full" || got[0] == "Full" && got[1] == "Empty") {
		t.Fatalf("folders after reopen: %v", got)
	}
	if sub, err := s2.VFS.ReadDir("Empty"); err != nil || len(sub) != 0 {
		t.Fatalf("empty folder: %v %v", sub, err)
	}

	// Remove an empty folder, and purge a full one in a single call.
	if err := s2.VFS.Remove("Empty"); err != nil {
		t.Fatal(err)
	}
	purge := s2.Crypt.Features().Purge
	if purge == nil {
		t.Fatal("no folder purge through the encryption layer")
	}
	if err := purge(context.Background(), "Full"); err != nil {
		t.Fatal(err)
	}
	for name := range srv.Versions() {
		if strings.HasPrefix(name, "Sealdrive/data/") {
			t.Errorf("%s left after removing every folder", name)
		}
	}
}

func TestB2ReplacedFilesKeepOldVersionsUntilTidied(t *testing.T) {
	srv := fakeb2.New(testKeyID, testKey, "lockling-test")
	defer srv.Close()
	ctx := context.Background()
	b := b2Backend(srv)

	// The sealed key is replaced when the password changes. B2 keeps the
	// old copy until it is deleted by version.
	base, err := b.AppData(ctx)
	if err != nil {
		t.Fatal(err)
	}
	v, err := vault.New(vault.NewMasterKey(), vault.NewRecoveryKey(), "b2:acct:bucket", "a long password here")
	if err != nil {
		t.Fatal(err)
	}
	if err := WriteVault(ctx, base, v, true); err != nil {
		t.Fatal(err)
	}
	if err := WriteVault(ctx, base, v, false); err != nil {
		t.Fatal(err)
	}
	if err := WriteVault(ctx, base, v, false); err != nil {
		t.Fatal(err)
	}
	name := "Sealdrive/.appdata/vault.json"
	if n := srv.Versions()[name]; n != 3 {
		t.Fatalf("expected 3 versions before tidy, got %d", n)
	}
	got, err := ReadVault(ctx, base)
	if err != nil || got.VaultID != v.VaultID {
		t.Fatalf("read vault: %v", err)
	}
	if err := b.TidyB2(ctx, base); err != nil {
		t.Fatal(err)
	}
	if n := srv.Versions()[name]; n != 1 {
		t.Fatalf("expected 1 version after tidy, got %d", n)
	}
	if again, err := ReadVault(ctx, base); err != nil || again.VaultID != v.VaultID {
		t.Fatalf("vault unreadable after tidy: %v", err)
	}
	// Other providers ignore it.
	if err := (&Backend{}).TidyB2(ctx, base); err != nil {
		t.Fatal(err)
	}
}

func TestB2BucketNamesAndBadKey(t *testing.T) {
	srv := fakeb2.New(testKeyID, testKey, "lockling-test")
	defer srv.Close()
	ctx := context.Background()
	names, err := (&Backend{B2KeyID: testKeyID, B2Key: testKey, B2Endpoint: srv.URL}).B2BucketNames(ctx)
	if err != nil || len(names) != 1 || names[0] != "lockling-test" {
		t.Fatalf("buckets: %v %v", names, err)
	}
	bad := b2Backend(srv)
	bad.B2Key = "K000wrongwrongwrongwrongwrong12"
	if _, err := bad.Top(ctx); err == nil {
		t.Fatal("a wrong key opened the bucket")
	} else if strings.Contains(err.Error(), bad.B2Key) {
		t.Fatalf("error repeats the key: %v", err)
	}
	if (&Backend{B2Bucket: "x"}).Provider() != Backblaze {
		t.Fatal("provider")
	}
	if _, err := (&Backend{B2Bucket: "x"}).Top(ctx); err == nil {
		t.Fatal("missing key accepted")
	}
}

var _ fs.Fs = (*markerFs)(nil)
