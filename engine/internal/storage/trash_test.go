package storage

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"io"
	"path"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/fakeb2"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/fakes3"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/gate"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/integrity"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/r2"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/vault"
	"github.com/rclone/rclone/fs/object"
)

// trashCloud is one fake provider: a way to open the drive against it and
// to see every file it holds.
type trashCloud struct {
	name string
	ctx  context.Context
	b    func() *Backend
	// files returns every stored file, keyed by path without a leading slash.
	files func() map[string][]byte
}

func (c trashCloud) open(t *testing.T, master vault.MasterKey) *Stack {
	t.Helper()
	s, err := Open(c.ctx, c.b(), master, gate.NewController(),
		Options{CacheDir: filepath.Join(t.TempDir(), "cache"), WriteBack: 100 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	if s.Trash == nil {
		t.Fatal("this provider has no Recently Deleted")
	}
	return s
}

// under returns the stored files below a folder, without folder markers.
func (c trashCloud) under(prefix string) map[string][]byte {
	out := map[string][]byte{}
	for k, v := range c.files() {
		if strings.HasPrefix(k, prefix+"/") && path.Base(k) != dirMarker {
			out[k] = v
		}
	}
	return out
}

func (c trashCloud) data() map[string][]byte  { return c.under("Sealdrive/data") }
func (c trashCloud) trash() map[string][]byte { return c.under("Sealdrive/trash") }

// trashClouds runs fn against each provider with a fresh fake.
func trashClouds(t *testing.T, fn func(t *testing.T, c trashCloud)) {
	t.Run("r2", func(t *testing.T) {
		srv := fakes3.New("lockling-test")
		t.Cleanup(srv.Close)
		bucket := r2.NewStaticBucket("lockling-test", srv.URL, "test-key", "test-secret")
		fn(t, trashCloud{
			name: "r2", ctx: context.Background(),
			b: func() *Backend { return &Backend{R2: bucket, R2Account: "acct", R2Bucket: "lockling-test"} },
			files: func() map[string][]byte {
				keys, data := srv.Everything()
				out := map[string][]byte{}
				for i, k := range keys {
					out[k] = data[i]
				}
				return out
			},
		})
	})
	t.Run("b2", func(t *testing.T) {
		srv := fakeb2.New(testKeyID, testKey, "lockling-test")
		t.Cleanup(srv.Close)
		fn(t, trashCloud{
			name: "b2", ctx: context.Background(),
			b: func() *Backend { return b2Backend(srv) },
			files: func() map[string][]byte {
				names, data := srv.Everything()
				out := map[string][]byte{}
				for i, n := range names {
					out[n] = data[i]
				}
				return out
			},
		})
	})
	t.Run("dropbox", func(t *testing.T) {
		d := newDropboxSession(t)
		fn(t, trashCloud{
			name: "dropbox", ctx: d.ctx,
			b: func() *Backend { return d.b },
			files: func() map[string][]byte {
				folders := map[string]bool{}
				for _, f := range d.srv.Folders() {
					folders[f] = true
				}
				paths, data := d.srv.Everything()
				out := map[string][]byte{}
				for i, p := range paths {
					if !folders[p] {
						out[strings.TrimPrefix(p, "/")] = data[i]
					}
				}
				return out
			},
		})
	})
}

// deleteDir deletes a folder the way the engine does: in one call to the
// drive. (fp.RemovePath asks the VFS about uploads first, and that needs
// more of rclone's setup than these tests have.)
func deleteDir(ctx context.Context, s *Stack, dir string) error {
	purge := s.Crypt.Features().Purge
	if purge == nil {
		return errors.New("no folder purge")
	}
	if err := purge(ctx, dir); err != nil {
		return err
	}
	s.VFS.FlushDirCache()
	return nil
}

func randBytes(n int) []byte {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return b
}

func put(t *testing.T, s *Stack, name string, data []byte) {
	t.Helper()
	if err := s.VFS.WriteFile(name, data, 0o666); err != nil {
		t.Fatal(err)
	}
	waitUploads(t, s)
}

func mustRead(t *testing.T, s *Stack, name string) []byte {
	t.Helper()
	s.VFS.FlushDirCache()
	b, err := s.VFS.ReadFile(name)
	if err != nil {
		t.Fatalf("read %s: %v", name, err)
	}
	return b
}

// cryptRead reads a file straight through the encryption layer (not the
// VFS, whose folder tree can't change a name from a folder to a file).
func cryptRead(t *testing.T, s *Stack, name string) string {
	t.Helper()
	o, err := s.Crypt.NewObject(context.Background(), name)
	if err != nil {
		t.Fatalf("%s: %v", name, err)
	}
	rc, err := o.Open(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	defer rc.Close()
	b, _ := io.ReadAll(rc)
	return string(b)
}

func sha(b []byte) [32]byte { return sha256.Sum256(b) }

func list(t *testing.T, s *Stack) []TrashEntry {
	t.Helper()
	items, err := s.Trash.List(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	return items
}

func TestTrashDeleteAndRestoreFile(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		s := c.open(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		doc := randBytes(300*1024 + 17)
		if err := s.VFS.Mkdir("Docs", 0o777); err != nil {
			t.Fatal(err)
		}
		put(t, s, "Docs/report.pdf", doc)
		if len(c.data()) != 1 {
			t.Fatalf("expected one file in the drive, got %d", len(c.data()))
		}
		before := time.Now()

		if err := s.VFS.Remove("Docs/report.pdf"); err != nil {
			t.Fatal(err)
		}
		waitUploads(t, s)

		// The file left the drive and sits in the trash folder: one record
		// and one encrypted file.
		if n := len(c.data()); n != 0 {
			t.Fatalf("%d files left in the drive", n)
		}
		if n := len(c.trash()); n != 2 {
			t.Fatalf("trash holds %d files, want a record and a file", n)
		}
		items := list(t, s)
		if len(items) != 1 {
			t.Fatalf("trash list: %v", items)
		}
		it := items[0]
		plain, err := s.Trash.PlainPath(it)
		if err != nil || plain != "Docs/report.pdf" {
			t.Fatalf("name: %q %v", plain, err)
		}
		if size, err := s.Cipher.DecryptedSize(it.Size); err != nil || size != int64(len(doc)) {
			t.Fatalf("size: %d %v", size, err)
		}
		if it.Dir || it.DeletedAt.Before(before.Add(-time.Minute)) || it.DeletedAt.After(time.Now().Add(time.Minute)) {
			t.Fatalf("entry: %+v", it)
		}
		// Reading the deleted file's bytes works (Finder's Trash opens it).
		rc, err := s.Trash.Open(ctx, it.ID)
		if err != nil {
			t.Fatal(err)
		}
		plainRC, err := s.Cipher.DecryptData(rc)
		if err != nil {
			t.Fatal(err)
		}
		var got bytes.Buffer
		_, _ = got.ReadFrom(plainRC)
		_ = plainRC.Close()
		if sha(got.Bytes()) != sha(doc) {
			t.Fatal("the trashed file reads back differently")
		}

		// Restore brings back the same bytes under the same name.
		back, err := s.Trash.Restore(ctx, it.ID)
		if err != nil || back != "Docs/report.pdf" {
			t.Fatalf("restore: %q %v", back, err)
		}
		if sha(mustRead(t, s, "Docs/report.pdf")) != sha(doc) {
			t.Fatal("restored file differs")
		}
		if n := len(list(t, s)); n != 0 {
			t.Fatalf("%d items left in the trash after restore", n)
		}
		if n := len(c.trash()); n != 0 {
			t.Fatalf("%d files left in the trash folder after restore: %v", n, c.trash())
		}
	})
}

func TestTrashRestoreNeverOverwrites(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		s := c.open(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		put(t, s, "a.txt", []byte("one"))
		if err := s.VFS.Remove("a.txt"); err != nil {
			t.Fatal(err)
		}
		put(t, s, "a.txt", []byte("two"))

		items := list(t, s)
		if len(items) != 1 {
			t.Fatalf("trash: %v", items)
		}
		back, err := s.Trash.Restore(ctx, items[0].ID)
		if err != nil || back != "a (restored).txt" {
			t.Fatalf("restore: %q %v", back, err)
		}
		if got := mustRead(t, s, "a.txt"); string(got) != "two" {
			t.Fatalf("the file in the drive was overwritten: %q", got)
		}
		if got := mustRead(t, s, "a (restored).txt"); string(got) != "one" {
			t.Fatalf("restored copy: %q", got)
		}

		// Again: the name is taken twice over.
		if err := s.VFS.Remove("a.txt"); err != nil {
			t.Fatal(err)
		}
		put(t, s, "a.txt", []byte("three"))
		items = list(t, s)
		back, err = s.Trash.Restore(ctx, items[0].ID)
		if err != nil || back != "a (restored 2).txt" {
			t.Fatalf("second restore: %q %v", back, err)
		}
		if got := mustRead(t, s, "a (restored 2).txt"); string(got) != "two" {
			t.Fatalf("second restored copy: %q", got)
		}
		if got := mustRead(t, s, "a.txt"); string(got) != "three" {
			t.Fatalf("a.txt: %q", got)
		}
	})
}

// A folder goes as one item, with its files, its subfolders and its empty
// folders, and comes back whole.
func TestTrashFolder(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		s := c.open(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		files := map[string][]byte{
			"Photos/top.jpg":             randBytes(70000),
			"Photos/2024/x.jpg":          randBytes(5000),
			"Photos/2024/trip/y.jpg":     randBytes(123456),
			"Photos/2024/trip/notes.txt": []byte("sunny"),
			"Photos/2025/z.jpg":          randBytes(10),
		}
		for _, d := range []string{"Photos", "Photos/2024", "Photos/2024/trip", "Photos/2025", "Photos/Empty", "Photos/2024/Also empty"} {
			if err := s.VFS.Mkdir(d, 0o777); err != nil {
				t.Fatal(err)
			}
		}
		for n, b := range files {
			put(t, s, n, b)
		}
		if err := deleteDir(ctx, s, "Photos"); err != nil {
			t.Fatal(err)
		}
		waitUploads(t, s)

		if n := len(c.data()); n != 0 {
			t.Fatalf("%d files left in the drive: %v", n, c.data())
		}
		items := list(t, s)
		if len(items) != 1 || !items[0].Dir {
			t.Fatalf("trash: %+v", items)
		}
		if plain, _ := s.Trash.PlainPath(items[0]); plain != "Photos" {
			t.Fatalf("folder name: %q", plain)
		}

		if back, err := s.Trash.Restore(ctx, items[0].ID); err != nil || back != "Photos" {
			t.Fatalf("restore: %q %v", back, err)
		}
		s.VFS.FlushDirCache()
		for n, b := range files {
			if sha(mustRead(t, s, n)) != sha(b) {
				t.Errorf("%s differs after restore", n)
			}
		}
		for _, d := range []string{"Photos/Empty", "Photos/2024/Also empty"} {
			if fi, err := s.VFS.Stat(d); err != nil || !fi.IsDir() {
				t.Errorf("empty folder %s is gone: %v", d, err)
			}
		}
		if n := len(c.trash()); n != 0 {
			t.Errorf("%d files left in the trash folder: %v", n, c.trash())
		}
	})
}

// Restoring a folder into one of the same name keeps what is in the drive.
func TestTrashFolderMergesWithoutOverwriting(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		s := c.open(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		if err := s.VFS.Mkdir("Work", 0o777); err != nil {
			t.Fatal(err)
		}
		put(t, s, "Work/a.txt", []byte("old a"))
		put(t, s, "Work/b.txt", []byte("old b"))
		if err := deleteDir(ctx, s, "Work"); err != nil {
			t.Fatal(err)
		}
		if err := s.VFS.Mkdir("Work", 0o777); err != nil {
			t.Fatal(err)
		}
		put(t, s, "Work/a.txt", []byte("new a"))
		put(t, s, "Work/c.txt", []byte("new c"))

		items := list(t, s)
		if len(items) != 1 {
			t.Fatalf("trash: %v", items)
		}
		if back, err := s.Trash.Restore(ctx, items[0].ID); err != nil || back != "Work" {
			t.Fatalf("restore: %q %v", back, err)
		}
		want := map[string]string{
			"Work/a.txt": "new a", "Work/b.txt": "old b", "Work/c.txt": "new c", "Work/a (restored).txt": "old a",
		}
		for n, w := range want {
			if got := mustRead(t, s, n); string(got) != w {
				t.Errorf("%s: %q, want %q", n, got, w)
			}
		}

		// A file where the folder was keeps its place; the folder is
		// restored next to it. (The file is written below the VFS, whose
		// local cache already has a folder by that name.)
		if err := deleteDir(ctx, s, "Work"); err != nil {
			t.Fatal(err)
		}
		if _, err := s.Crypt.Put(ctx, strings.NewReader("I am a file now"), object.NewStaticObjectInfo("Work", time.Now(), 15, true, nil, s.Crypt)); err != nil {
			t.Fatal(err)
		}
		items = list(t, s)
		if back, err := s.Trash.Restore(ctx, items[0].ID); err != nil || back != "Work (restored)" {
			t.Fatalf("restore beside a file: %q %v", back, err)
		}
		if got := cryptRead(t, s, "Work"); got != "I am a file now" {
			t.Fatalf("file overwritten: %q", got)
		}
		if got := cryptRead(t, s, "Work (restored)/b.txt"); got != "old b" {
			t.Fatalf("restored folder: %q", got)
		}
	})
}

func TestTrashDeleteForever(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		s := c.open(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		if err := s.VFS.Mkdir("Dir", 0o777); err != nil {
			t.Fatal(err)
		}
		put(t, s, "one.txt", []byte("1"))
		put(t, s, "two.txt", []byte("2"))
		put(t, s, "Dir/three.txt", []byte("3"))
		for _, n := range []string{"one.txt", "two.txt"} {
			if err := s.VFS.Remove(n); err != nil {
				t.Fatal(err)
			}
		}
		if err := deleteDir(ctx, s, "Dir"); err != nil {
			t.Fatal(err)
		}
		items := list(t, s)
		if len(items) != 3 {
			t.Fatalf("trash: %v", items)
		}
		for _, it := range items {
			plain, _ := s.Trash.PlainPath(it)
			if plain == "two.txt" {
				continue
			}
			if err := s.Trash.DeleteForever(ctx, it.ID); err != nil {
				t.Fatal(err)
			}
		}
		items = list(t, s)
		if len(items) != 1 {
			t.Fatalf("one item should be left: %v", items)
		}
		if plain, _ := s.Trash.PlainPath(items[0]); plain != "two.txt" {
			t.Fatalf("wrong item left: %q", plain)
		}
		// Gone from storage, too: only the record and file of two.txt.
		if n := len(c.trash()); n != 2 {
			t.Fatalf("trash folder holds %d files: %v", n, c.trash())
		}
		if err := s.Trash.DeleteForever(ctx, items[0].ID); err != nil {
			t.Fatal(err)
		}
		if n := len(c.trash()); n != 0 {
			t.Fatalf("trash folder holds %d files after the last delete", n)
		}
		// Asking again for something already gone is an error, not a crash.
		if err := s.Trash.DeleteForever(ctx, items[0].ID); err == nil {
			t.Fatal("deleting a missing item succeeded")
		}
		if _, err := s.Trash.Restore(ctx, "../../data"); err == nil {
			t.Fatal("a made-up ID was accepted")
		}
	})
}

func TestTrashAutoPurgeAfter30Days(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		s := c.open(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		day0 := time.Date(2026, 3, 1, 9, 0, 0, 0, time.UTC)
		var mu sync.Mutex
		now := day0
		s.Trash.SetClock(func() time.Time { mu.Lock(); defer mu.Unlock(); return now })
		at := func(d time.Time) { mu.Lock(); now = d; mu.Unlock() }

		put(t, s, "old.txt", []byte("old"))
		put(t, s, "newer.txt", []byte("newer"))
		if err := s.VFS.Remove("old.txt"); err != nil {
			t.Fatal(err)
		}
		at(day0.Add(10 * 24 * time.Hour))
		if err := s.VFS.Remove("newer.txt"); err != nil {
			t.Fatal(err)
		}

		// Nothing is old enough yet, and just under 30 days still isn't.
		at(day0.Add(30*24*time.Hour - time.Minute))
		if n, err := s.Trash.PurgeExpired(ctx); err != nil || n != 0 {
			t.Fatalf("early purge: %d %v", n, err)
		}
		at(day0.Add(31 * 24 * time.Hour))
		if n, err := s.Trash.PurgeExpired(ctx); err != nil || n != 1 {
			t.Fatalf("purge on day 31: %d %v", n, err)
		}
		items := list(t, s)
		if len(items) != 1 {
			t.Fatalf("trash: %v", items)
		}
		if plain, _ := s.Trash.PlainPath(items[0]); plain != "newer.txt" {
			t.Fatalf("the wrong one was removed: %q left", plain)
		}
		if n := len(c.trash()); n != 2 {
			t.Fatalf("storage holds %d trash files, want 2", n)
		}
		at(day0.Add(41 * 24 * time.Hour))
		if n, err := s.Trash.PurgeExpired(ctx); err != nil || n != 1 {
			t.Fatalf("purge on day 41: %d %v", n, err)
		}
		if n := len(c.trash()); n != 0 {
			t.Fatalf("trash folder not empty: %v", c.trash())
		}
	})
}

// Nothing the trash writes to storage names a file in the clear.
func TestTrashRecordsHoldNoPlainNames(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		s := c.open(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		if err := s.VFS.MkdirAll("Secret Folder/Inner Place", 0o777); err != nil {
			t.Fatal(err)
		}
		put(t, s, "Secret Folder/Private Plans.txt", []byte("the plan"))
		put(t, s, "Secret Folder/Inner Place/Diary.txt", []byte("dear diary"))
		put(t, s, "Passwords.csv", []byte("hunter2"))
		if err := s.VFS.Remove("Passwords.csv"); err != nil {
			t.Fatal(err)
		}
		if err := deleteDir(ctx, s, "Secret Folder"); err != nil {
			t.Fatal(err)
		}
		waitUploads(t, s)

		trash := c.trash()
		if len(trash) < 4 {
			t.Fatalf("expected records and files in the trash folder: %v", trash)
		}
		records := 0
		for k, v := range trash {
			for _, word := range []string{"Secret", "Private", "Plans", "Inner", "Diary", "Passwords", "csv", "txt"} {
				if strings.Contains(k, word) {
					t.Errorf("name %q in the trash key %s", word, k)
				}
				if bytes.Contains(v, []byte(word)) {
					t.Errorf("name %q in the contents of %s", word, k)
				}
			}
			if strings.HasSuffix(k, ".json") {
				records++
				var r map[string]any
				if err := json.Unmarshal(v, &r); err != nil {
					t.Fatalf("%s: %v", k, err)
				}
				for field := range r {
					switch field {
					case "v", "path", "dir", "size", "deletedAt":
					default:
						t.Errorf("record %s has an unexpected field %q", k, field)
					}
				}
			}
		}
		if records != 2 {
			t.Errorf("%d records, want 2", records)
		}
	})
}

// The trash is in the person's storage, so a new session on this Mac (after a
// restart) and another Mac see the same Recently Deleted and can restore.
func TestTrashIsSharedAndSurvivesRestart(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		master := vault.NewMasterKey()
		s := c.open(t, master)
		if err := s.VFS.Mkdir("Docs", 0o777); err != nil {
			t.Fatal(err)
		}
		put(t, s, "Docs/a.txt", []byte("alpha"))
		put(t, s, "b.txt", []byte("beta"))
		if err := s.VFS.Remove("b.txt"); err != nil {
			t.Fatal(err)
		}
		if err := deleteDir(ctx, s, "Docs"); err != nil {
			t.Fatal(err)
		}
		waitUploads(t, s)
		s.Close(5 * time.Second)

		// The other Mac: fresh cache, same storage and key.
		s2 := c.open(t, master)
		items := list(t, s2)
		if len(items) != 2 {
			t.Fatalf("the other Mac sees %d items: %v", len(items), items)
		}
		names := map[string]bool{}
		for _, it := range items {
			p, _ := s2.Trash.PlainPath(it)
			names[p] = true
		}
		if !names["b.txt"] || !names["Docs"] {
			t.Fatalf("names: %v", names)
		}
		for _, it := range items {
			if p, _ := s2.Trash.PlainPath(it); p == "Docs" {
				if _, err := s2.Trash.Restore(ctx, it.ID); err != nil {
					t.Fatal(err)
				}
			}
		}
		if got := mustRead(t, s2, "Docs/a.txt"); string(got) != "alpha" {
			t.Fatalf("restored on the other Mac: %q", got)
		}
		s2.Close(5 * time.Second)

		// The first Mac again: Docs is back, b.txt is still deleted.
		s3 := c.open(t, master)
		defer s3.Close(5 * time.Second)
		items = list(t, s3)
		if len(items) != 1 {
			t.Fatalf("trash after the other Mac restored: %v", items)
		}
		if p, _ := s3.Trash.PlainPath(items[0]); p != "b.txt" {
			t.Fatalf("left in the trash: %q", p)
		}
		// A key that isn't this vault's reads the records but not the names.
		if got := mustRead(t, s3, "Docs/a.txt"); string(got) != "alpha" {
			t.Fatalf("a.txt: %q", got)
		}
	})
}

// Renames are moves, not deletes: they never reach Recently Deleted.
func TestTrashIgnoresRenames(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		s := c.open(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		if err := s.VFS.Mkdir("Docs", 0o777); err != nil {
			t.Fatal(err)
		}
		put(t, s, "Docs/a.txt", []byte("hello"))
		put(t, s, "Docs/b.txt", []byte("there"))
		for _, step := range [][2]string{{"Docs/a.txt", "Docs/c.txt"}, {"Docs", "Papers"}, {"Papers/c.txt", "d.txt"}} {
			if err := s.VFS.Rename(step[0], step[1]); err != nil {
				t.Fatalf("rename %v: %v", step, err)
			}
			waitUploads(t, s)
		}
		if items := list(t, s); len(items) != 0 {
			t.Fatalf("renames put %d items in Recently Deleted", len(items))
		}
		if n := len(c.trash()); n != 0 {
			t.Fatalf("renames left %d files in the trash folder", n)
		}
		if got := mustRead(t, s, "d.txt"); string(got) != "hello" {
			t.Fatalf("d.txt: %q", got)
		}
		// Replacing a file by renaming over it sends the replaced one to
		// Recently Deleted, as Google Drive does.
		if err := s.VFS.Rename("d.txt", "Papers/b.txt"); err != nil {
			t.Fatal(err)
		}
		waitUploads(t, s)
		items := list(t, s)
		if len(items) != 1 {
			t.Fatalf("replaced file: %v", items)
		}
		if got := mustRead(t, s, "Papers/b.txt"); string(got) != "hello" {
			t.Fatalf("Papers/b.txt: %q", got)
		}
		back, err := s.Trash.Restore(c.ctx, items[0].ID)
		if err != nil || back != "Papers/b (restored).txt" {
			t.Fatalf("restore the replaced file: %q %v", back, err)
		}
		if got := mustRead(t, s, "Papers/b (restored).txt"); string(got) != "there" {
			t.Fatalf("replaced file's content: %q", got)
		}
	})
}

// B2 keeps old versions until they are cleaned; the clean-up must leave
// Recently Deleted alone.
func TestB2TidyKeepsTheTrash(t *testing.T) {
	srv := fakeb2.New(testKeyID, testKey, "lockling-test")
	defer srv.Close()
	b := b2Backend(srv)
	s, err := Open(context.Background(), b, vault.NewMasterKey(), gate.NewController(),
		Options{CacheDir: filepath.Join(t.TempDir(), "cache"), WriteBack: 100 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close(5 * time.Second)
	put(t, s, "a.txt", []byte("version one"))
	put(t, s, "a.txt", []byte("version two, replaced"))
	put(t, s, "b.txt", []byte("bee"))
	if err := s.VFS.Remove("b.txt"); err != nil {
		t.Fatal(err)
	}
	if err := s.VFS.Remove("a.txt"); err != nil {
		t.Fatal(err)
	}
	top, err := b.Top(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if err := b.TidyB2(context.Background(), top); err != nil {
		t.Fatal(err)
	}
	items, err := s.Trash.List(context.Background())
	if err != nil || len(items) != 2 {
		t.Fatalf("after the clean-up: %v %v", items, err)
	}
	for _, it := range items {
		if _, err := s.Trash.Restore(context.Background(), it.ID); err != nil {
			t.Fatal(err)
		}
	}
	if got := mustRead(t, s, "b.txt"); string(got) != "bee" {
		t.Fatalf("b.txt: %q", got)
	}
	if got := mustRead(t, s, "a.txt"); string(got) != "version two, replaced" {
		t.Fatalf("a.txt: %q", got)
	}
}

// openTracked opens the drive with a signed file list, as the engine does.
func (c trashCloud) openTracked(t *testing.T, master vault.MasterKey) *Stack {
	t.Helper()
	base, err := c.b().AppData(c.ctx)
	if err != nil {
		t.Fatal(err)
	}
	man, err := integrity.Open(c.ctx, integrity.Options{
		Store: ManifestStore{F: base}, Key: bytes.Repeat([]byte{9}, 32), VaultID: "v1",
		StateDir: t.TempDir(), Writer: "test", Fresh: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	s, err := Open(c.ctx, c.b(), master, gate.NewController(),
		Options{CacheDir: filepath.Join(t.TempDir(), "cache"), WriteBack: 100 * time.Millisecond, Tracker: man})
	if err != nil {
		t.Fatal(err)
	}
	return s
}

// plant writes a file straight into the storage, the way the provider (or
// someone with its keys) could.
func plant(t *testing.T, s *Stack, remote string, data []byte) {
	t.Helper()
	top := s.Trash.s.top
	src := object.NewStaticObjectInfo(remote, time.Now(), int64(len(data)), true, nil, top)
	if o, err := top.NewObject(context.Background(), remote); err == nil {
		if err := o.Update(context.Background(), bytes.NewReader(data), src); err != nil {
			t.Fatal(err)
		}
		return
	}
	if !s.Trash.s.flat {
		_ = top.Mkdir(context.Background(), path.Dir(remote))
	}
	if _, err := top.Put(context.Background(), bytes.NewReader(data), src); err != nil {
		t.Fatal(err)
	}
}

func dropCached(s *Stack) {
	s.Trash.s.mu.Lock()
	s.Trash.s.records = map[string]*trashRecord{}
	s.Trash.s.mu.Unlock()
}

// Records come from storage the provider controls: a path that leads out of
// the item's folder, or an ID that isn't one of ours, is refused.
func TestTrashRefusesForgedRecords(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		s := c.open(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		put(t, s, "a.txt", []byte("alpha"))
		if err := s.VFS.Remove("a.txt"); err != nil {
			t.Fatal(err)
		}
		items := list(t, s)
		if len(items) != 1 {
			t.Fatalf("trash: %v", items)
		}
		id := items[0].ID
		for _, bad := range []string{"../data/x", "/etc/passwd", "a/../../b", "a/./b", "a//b", "./a", "..", ".", "", "a/", "a\\b"} {
			forged, _ := json.Marshal(map[string]any{"v": 1, "path": bad, "deletedAt": time.Now()})
			plant(t, s, recordPath(id), forged)
			dropCached(s)
			if _, err := s.Trash.Open(ctx, id); err == nil {
				t.Errorf("Open accepted the path %q", bad)
			}
			if _, err := s.Trash.Restore(ctx, id); err == nil {
				t.Errorf("Restore accepted the path %q", bad)
			}
			if err := s.Trash.DeleteForever(ctx, id); err == nil {
				t.Errorf("DeleteForever accepted the path %q", bad)
			}
			if got := list(t, s); len(got) != 0 {
				t.Errorf("the list shows a record with the path %q", bad)
			}
		}
		if n := len(c.trash()); n != 2 {
			t.Fatalf("a refused record changed the trash folder: %d files", n)
		}
		// IDs must be exactly 32 lowercase hex characters.
		for _, badID := range []string{"../data", "../../Sealdrive/data/x", strings.ToUpper(id), id + "0", id[:31], id[:31] + "g", ""} {
			if _, err := s.Trash.Open(ctx, badID); err == nil {
				t.Errorf("Open accepted the ID %q", badID)
			}
			if _, err := s.Trash.Restore(ctx, badID); err == nil {
				t.Errorf("Restore accepted the ID %q", badID)
			}
			if err := s.Trash.DeleteForever(ctx, badID); err == nil {
				t.Errorf("DeleteForever accepted the ID %q", badID)
			}
		}
		if n := len(c.data()); n != 0 {
			t.Fatalf("something reached the drive: %v", c.data())
		}
	})
}

// A file in Recently Deleted is checked against the signed list when it is
// opened and when it is restored, and each deleted file is good once.
func TestTrashChecksDeletedFilesAgainstTheSignedList(t *testing.T) {
	trashClouds(t, func(t *testing.T, c trashCloud) {
		ctx := c.ctx
		s := c.openTracked(t, vault.NewMasterKey())
		defer s.Close(5 * time.Second)
		put(t, s, "a.txt", []byte("alpha"))
		put(t, s, "b.txt", []byte("bravo"))
		for _, n := range []string{"a.txt", "b.txt"} {
			if err := s.VFS.Remove(n); err != nil {
				t.Fatal(err)
			}
		}
		items := list(t, s)
		if len(items) != 2 {
			t.Fatalf("trash: %v", items)
		}
		byName := map[string]TrashEntry{}
		for _, it := range items {
			p, _ := s.Trash.PlainPath(it)
			byName[p] = it
		}
		a, b := byName["a.txt"], byName["b.txt"]
		readTrashed := func(e TrashEntry) []byte {
			var out []byte
			for k, v := range c.trash() {
				if strings.HasSuffix(k, "/"+e.ID+"/"+e.Path) {
					out = v
				}
			}
			return out
		}
		bObj := path.Join(itemRoot(b.ID), b.Path)
		aObj := path.Join(itemRoot(a.ID), a.Path)
		aBytes, bBytes := readTrashed(a), readTrashed(b)
		if len(aBytes) == 0 || len(bBytes) == 0 {
			t.Fatal("couldn't read the trashed files")
		}

		// The untouched file opens.
		rc, err := s.Trash.Open(ctx, a.ID)
		if err != nil {
			t.Fatal(err)
		}
		_ = rc.Close()

		// b's bytes under a's name (a swap in storage): refused to open
		// and to restore, and nothing reaches the drive.
		plant(t, s, aObj, bBytes)
		if _, err := s.Trash.Open(ctx, a.ID); err == nil {
			t.Fatal("Open returned a swapped file")
		}
		if _, err := s.Trash.Restore(ctx, a.ID); err == nil {
			t.Fatal("Restore accepted a swapped file")
		}
		if n := len(c.data()); n != 0 {
			t.Fatalf("the swapped file reached the drive: %v", c.data())
		}
		// Put the right bytes back and it restores.
		plant(t, s, aObj, aBytes)
		if back, err := s.Trash.Restore(ctx, a.ID); err != nil || back != "a.txt" {
			t.Fatalf("restore: %q %v", back, err)
		}

		// Restoring the same deleted file twice: plant it and its record
		// again, and the signed list refuses it.
		plant(t, s, aObj, aBytes)
		rec, _ := json.Marshal(trashRecord{Version: 1, Path: a.Path, Size: a.Size, DeletedAt: a.DeletedAt})
		plant(t, s, recordPath(a.ID), rec)
		dropCached(s)
		if _, err := s.Trash.Open(ctx, a.ID); err == nil {
			t.Fatal("Open accepted a file that was restored already")
		}
		if _, err := s.Trash.Restore(ctx, a.ID); err == nil {
			t.Fatal("restored the same deleted file twice")
		}
		_ = s.Trash.DeleteForever(ctx, a.ID) // clear the planted copy

		// After Delete Forever the same bytes planted back are refused.
		if err := s.Trash.DeleteForever(ctx, b.ID); err != nil {
			t.Fatal(err)
		}
		plant(t, s, bObj, bBytes)
		rec, _ = json.Marshal(trashRecord{Version: 1, Path: b.Path, Size: b.Size, DeletedAt: b.DeletedAt})
		plant(t, s, recordPath(b.ID), rec)
		dropCached(s)
		if _, err := s.Trash.Open(ctx, b.ID); err == nil {
			t.Fatal("Open accepted a file removed for good")
		}
		if _, err := s.Trash.Restore(ctx, b.ID); err == nil {
			t.Fatal("restored a file removed for good")
		}
		if n := len(c.data()); n != 1 {
			t.Fatalf("drive holds %d files, want only the one restored: %v", n, c.data())
		}
	})
}
