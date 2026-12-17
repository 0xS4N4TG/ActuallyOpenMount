package storage

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/fakeb2"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/fakedropbox"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/gate"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/vault"
	"golang.org/x/oauth2"
)

const testAppKey = "testappkey12345"

// dropboxSession is a fake Dropbox, a backend signed in to it, and the
// tokens rclone saved.
type dropboxSession struct {
	srv *fakedropbox.Server
	b   *Backend
	ctx context.Context

	mu     sync.Mutex
	tokens []string
}

func newDropboxSession(t *testing.T) *dropboxSession {
	t.Helper()
	srv := fakedropbox.New(t, testAppKey, "refresh-secret-1")
	d := &dropboxSession{srv: srv, ctx: srv.Context(context.Background())}
	d.b = &Backend{DropboxAppKey: testAppKey, TokenJSON: srv.Token()}
	d.b.OnToken = func(tok string) {
		d.mu.Lock()
		d.tokens = append(d.tokens, tok)
		d.mu.Unlock()
	}
	return d
}

func (d *dropboxSession) open(t *testing.T, master vault.MasterKey) *Stack {
	t.Helper()
	s, err := Open(d.ctx, d.b, master, gate.NewController(),
		Options{CacheDir: filepath.Join(t.TempDir(), "cache"), WriteBack: 100 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func TestDropboxEncryptedRoundTrip(t *testing.T) {
	d := newDropboxSession(t)
	master := vault.NewMasterKey()
	data := make([]byte, 2*1024*1024+31)
	_, _ = rand.Read(data)

	s := d.open(t, master)
	if err := s.VFS.Mkdir("Holiday Photos", 0o777); err != nil {
		t.Fatal(err)
	}
	if err := s.VFS.Mkdir("Empty", 0o777); err != nil {
		t.Fatal(err)
	}
	if err := s.VFS.WriteFile("Holiday Photos/beach.jpg", data, 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	s.Close(10 * time.Second)

	// Dropbox holds only ciphertext under Sealdrive/data in the app folder.
	paths, blobs := d.srv.Everything()
	if len(paths) < 3 {
		t.Fatalf("nothing uploaded: %v", paths)
	}
	for i, p := range paths {
		if strings.Contains(p, "Holiday") || strings.Contains(p, "beach") || strings.Contains(p, "Empty") {
			t.Errorf("name not encrypted: %s", p)
		}
		if !strings.HasPrefix(p, "/Sealdrive") {
			t.Errorf("file outside the Sealdrive folder: %s", p)
		}
		if len(blobs[i]) > 64 && bytes.Contains(blobs[i], data[:64]) {
			t.Errorf("plaintext found in %s", p)
		}
	}

	// Another Mac reads it back, and the empty folder is still there.
	s2 := d.open(t, master)
	defer s2.Close(time.Second)
	got, err := s2.VFS.ReadFile("Holiday Photos/beach.jpg")
	if err != nil || !bytes.Equal(got, data) {
		t.Fatalf("read back: %v (equal %v)", err, bytes.Equal(got, data))
	}
	top, err := s2.VFS.ReadDir("")
	if err != nil || len(top) != 2 {
		t.Fatalf("top listing: %v %v", top, err)
	}
	if sub, err := s2.VFS.ReadDir("Empty"); err != nil || len(sub) != 0 {
		t.Fatalf("empty folder: %v %v", sub, err)
	}
	entries, err := s2.VFS.ReadDir("Holiday Photos")
	if err != nil || len(entries) != 1 || entries[0].Name() != "beach.jpg" {
		t.Fatalf("listing: %v %v", entries, err)
	}
}

func TestDropboxRenameDeleteAndPurge(t *testing.T) {
	d := newDropboxSession(t)
	s := d.open(t, vault.NewMasterKey())
	defer s.Close(5 * time.Second)

	if err := s.VFS.Mkdir("Docs", 0o777); err != nil {
		t.Fatal(err)
	}
	if err := s.VFS.WriteFile("Docs/a.txt", []byte("hello dropbox"), 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	before := len(d.srv.Files())

	// Rename a file and then the folder.
	if err := s.VFS.Rename("Docs/a.txt", "Docs/b.txt"); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	if err := s.VFS.Rename("Docs", "Papers"); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	if got, err := s.VFS.ReadFile("Papers/b.txt"); err != nil || string(got) != "hello dropbox" {
		t.Fatalf("after rename: %q %v", got, err)
	}
	if _, err := s.VFS.Stat("Docs"); err == nil {
		t.Fatal("old folder still there")
	}
	if n := len(d.srv.Files()); n != before {
		t.Fatalf("rename left %d files, want %d", n, before)
	}

	// A folder goes in one call.
	purge := s.Crypt.Features().Purge
	if purge == nil {
		t.Fatal("no folder purge")
	}
	if err := purge(context.Background(), "Papers"); err != nil {
		t.Fatal(err)
	}
	// The folder's files left the drive; they wait in Recently Deleted.
	if got := inData(d.srv.Files()); len(got) != 0 {
		t.Fatalf("files left in the drive after purge: %v", got)
	}

	// And a single file.
	if err := s.VFS.WriteFile("c.txt", []byte("bye"), 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	if err := s.VFS.Remove("c.txt"); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	if got := inData(d.srv.Files()); len(got) != 0 {
		t.Fatalf("files left in the drive after delete: %v", got)
	}
}

// inData keeps the paths in the drive's data folder.
func inData(paths []string) []string {
	var out []string
	for _, p := range paths {
		if strings.HasPrefix(p, "/Sealdrive/data/") {
			out = append(out, p)
		}
	}
	return out
}

func TestDropboxTokenRefreshIsSaved(t *testing.T) {
	d := newDropboxSession(t)
	ctx := d.ctx

	// The first call finds an expired access token and refreshes it with
	// the app key and no secret.
	base, err := d.b.AppData(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if v, err := ReadVault(ctx, base); err != nil || v != nil {
		t.Fatalf("empty app folder: %v %v", v, err)
	}
	if d.srv.Refreshes != 1 {
		t.Fatalf("refreshed %d times, want 1", d.srv.Refreshes)
	}
	// The fake refuses a refresh that names another app or sends a secret,
	// so a refresh that worked used our app key and no secret.
	form := d.srv.Forms[len(d.srv.Forms)-1]
	if form.Get("grant_type") != "refresh_token" || form.Get("client_secret") != "" {
		t.Fatalf("unexpected refresh request: %v", form)
	}
	d.mu.Lock()
	saved := append([]string(nil), d.tokens...)
	d.mu.Unlock()
	if len(saved) == 0 {
		t.Fatal("the refreshed token was not passed to OnToken")
	}
	var tok oauth2.Token
	if err := json.Unmarshal([]byte(saved[len(saved)-1]), &tok); err != nil {
		t.Fatal(err)
	}
	if tok.AccessToken != "access-1" || tok.RefreshToken != "refresh-secret-1" || !tok.Valid() {
		t.Fatalf("saved token: access %q refresh kept %v valid %v", tok.AccessToken, tok.RefreshToken == "refresh-secret-1", tok.Valid())
	}

	// A revoked refresh token fails with an error that doesn't contain it.
	d.srv.Refresh = "something-else"
	bad := &Backend{DropboxAppKey: testAppKey, TokenJSON: d.srv.Token()}
	f, err := bad.Top(ctx)
	if err == nil {
		_, err = f.List(ctx, "")
	}
	if err == nil {
		t.Fatal("a revoked token worked")
	}
	if strings.Contains(err.Error(), "refresh-secret-1") {
		t.Fatalf("error repeats the token: %v", err)
	}
}

func TestDropboxVaultAndProvider(t *testing.T) {
	d := newDropboxSession(t)
	ctx := d.ctx
	if d.b.Provider() != Dropbox {
		t.Fatal("provider")
	}
	if _, err := (&Backend{DropboxAppKey: testAppKey}).Top(ctx); err == nil {
		t.Fatal("no token accepted")
	}
	base, err := d.b.AppData(ctx)
	if err != nil {
		t.Fatal(err)
	}
	m := vault.NewMasterKey()
	v, err := vault.New(m, vault.NewRecoveryKey(), "dropbox:dbid:AAFake", "a long password here")
	if err != nil {
		t.Fatal(err)
	}
	if err := WriteVault(ctx, base, v, true); err != nil {
		t.Fatal(err)
	}
	if err := WriteVault(ctx, base, v, true); err != ErrVaultExists {
		t.Fatalf("second create: %v", err)
	}
	got, err := ReadVault(ctx, base)
	if err != nil || got.VaultID != v.VaultID {
		t.Fatalf("read back: %v", err)
	}
	if k, err := got.Unlock("a long password here"); err != nil || k != m {
		t.Fatalf("unlock: %v", err)
	}
	if files := d.srv.Files(); len(files) != 1 || files[0] != "/Sealdrive/.appdata/vault.json" {
		t.Fatalf("vault stored at %v", files)
	}
}

// Signing out of B2 and into Dropbox in the same run of the engine must
// not leave crypt talking to B2: rclone registers the files layer by name,
// and B2's name starts with the bucket.
func TestSwitchingFromB2ToDropbox(t *testing.T) {
	b2srv := fakeb2.New(testKeyID, testKey, "lockling-test")
	defer b2srv.Close()
	master := vault.NewMasterKey()
	s := openB2(t, b2srv, master)
	if err := s.VFS.WriteFile("one.txt", []byte("to b2"), 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
	s.Close(5 * time.Second)
	b2Files := len(b2srv.Names())

	d := newDropboxSession(t)
	s2 := d.open(t, master)
	defer s2.Close(time.Second)
	if _, err := s2.VFS.Stat("one.txt"); err == nil {
		t.Fatal("the Dropbox session can see B2's file")
	}
	if err := s2.VFS.WriteFile("two.txt", []byte("to dropbox"), 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s2)
	if len(d.srv.Files()) != 1 {
		t.Fatalf("Dropbox files: %v", d.srv.Files())
	}
	if n := len(b2srv.Names()); n != b2Files {
		t.Fatalf("B2 changed from %d to %d files while signed in to Dropbox", b2Files, n)
	}
}
