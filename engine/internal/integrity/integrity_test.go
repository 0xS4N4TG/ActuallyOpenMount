package integrity

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"os"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"
)

type memStore struct {
	mu    sync.Mutex
	files map[string][]byte
	times map[string]time.Time
}

func newMem() *memStore {
	return &memStore{files: map[string][]byte{}, times: map[string]time.Time{}}
}

func (s *memStore) Get(_ context.Context, name string) ([]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	b, ok := s.files[name]
	if !ok {
		return nil, ErrNotFound
	}
	return bytes.Clone(b), nil
}

func (s *memStore) Put(_ context.Context, name string, b []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.files[name] = bytes.Clone(b)
	s.times[name] = time.Now()
	return nil
}

func (s *memStore) Delete(_ context.Context, name string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.files, name)
	return nil
}

func (s *memStore) List(_ context.Context) ([]Item, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []Item
	for n := range s.files {
		out = append(out, Item{Name: n, ModTime: s.times[n]})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out, nil
}

func (s *memStore) snapshot() map[string][]byte {
	s.mu.Lock()
	defer s.mu.Unlock()
	c := map[string][]byte{}
	for k, v := range s.files {
		c[k] = bytes.Clone(v)
	}
	return c
}

func (s *memStore) restore(c map[string][]byte) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for k, v := range c {
		s.files[k] = bytes.Clone(v)
	}
}

func header() []byte {
	h := append([]byte{}, magic...)
	n := make([]byte, nonceSize)
	_, _ = rand.Read(n)
	return append(h, n...)
}

var key = bytes.Repeat([]byte{7}, 32)

func opts(t *testing.T, st Store, state, writer string) Options {
	return Options{Store: st, Key: key, VaultID: "v1", StateDir: state, Writer: writer, Fresh: true}
}

func open(t *testing.T, o Options) *Manifest {
	t.Helper()
	m, err := Open(context.Background(), o)
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func flush(t *testing.T, m *Manifest) {
	t.Helper()
	if err := m.Flush(context.Background()); err != nil {
		t.Fatal(err)
	}
}

func upload(m *Manifest, p string, h []byte, size int64) {
	m.Intent(p, h, size)
	m.Commit(p, h, size)
}

var ctx = context.Background()

func TestSwapAndRollbackOfFiles(t *testing.T) {
	st := newMem()
	m := open(t, opts(t, st, t.TempDir(), "a"))
	a1, b1 := header(), header()
	upload(m, "A", a1, 100)
	upload(m, "B", b1, 200)
	flush(t, m)

	if err := m.CheckOpen(ctx, "A", a1, 100); err != nil {
		t.Fatalf("own file: %v", err)
	}
	// B's bytes under A's name.
	if err := m.CheckOpen(ctx, "A", b1, 200); !errors.Is(err, ErrChanged) {
		t.Fatalf("swap: %v", err)
	}
	// A new version, then the old one put back.
	a2 := header()
	upload(m, "A", a2, 110)
	flush(t, m)
	if err := m.CheckOpen(ctx, "A", a1, 100); !errors.Is(err, ErrChanged) {
		t.Fatalf("rollback: %v", err)
	}
	// Right nonce, cut short.
	if err := m.CheckOpen(ctx, "A", a2, 50); !errors.Is(err, ErrChanged) {
		t.Fatalf("truncated: %v", err)
	}
	// A file nobody wrote (a copy of B made in Drive).
	if err := m.CheckOpen(ctx, "C", b1, 200); !errors.Is(err, ErrChanged) {
		t.Fatalf("unknown: %v", err)
	}
	// Not an encrypted file at all.
	if err := m.CheckOpen(ctx, "A", []byte("hello"), 5); !errors.Is(err, ErrChanged) {
		t.Fatalf("junk: %v", err)
	}
	if len(m.Problems()) != 2 { // A and C
		t.Fatalf("problems: %+v", m.Problems())
	}

	// A second Mac sees the same.
	m2 := open(t, opts(t, st, t.TempDir(), "b"))
	if err := m2.CheckOpen(ctx, "A", a2, 110); err != nil {
		t.Fatal(err)
	}
	if err := m2.CheckOpen(ctx, "A", a1, 100); !errors.Is(err, ErrChanged) {
		t.Fatalf("rollback on 2nd mac: %v", err)
	}
}

func TestManifestRollbackAndForgery(t *testing.T) {
	st := newMem()
	state := t.TempDir()
	m := open(t, opts(t, st, state, "a"))
	a1 := header()
	upload(m, "A", a1, 1)
	flush(t, m)
	old := st.snapshot()
	upload(m, "A", header(), 2)
	flush(t, m)

	// Someone puts back the old, correctly signed manifest.
	st.restore(old)
	if _, err := Open(ctx, opts(t, st, state, "a")); !errors.Is(err, ErrTampered) {
		t.Fatalf("old manifest: %v", err)
	}
	if err := m.Reload(ctx); !errors.Is(err, ErrTampered) {
		t.Fatalf("reload old manifest: %v", err)
	}

	// A manifest signed with another key.
	o := opts(t, st, t.TempDir(), "x")
	o.Key = bytes.Repeat([]byte{8}, 32)
	if _, err := Open(ctx, o); !errors.Is(err, ErrTampered) {
		t.Fatalf("wrong key: %v", err)
	}

	// An edited index.
	st2 := newMem()
	m3 := open(t, opts(t, st2, t.TempDir(), "a"))
	upload(m3, "A", header(), 1)
	flush(t, m3)
	b, _ := st2.Get(ctx, indexName)
	_ = st2.Put(ctx, indexName, bytes.Replace(b, []byte(`"complete": true`), []byte(`"complete": false`), 1))
	if _, err := Open(ctx, opts(t, st2, t.TempDir(), "b")); !errors.Is(err, ErrTampered) {
		t.Fatalf("edited index: %v", err)
	}

	// A deleted manifest, on a Mac that has seen one.
	st3 := newMem()
	s3 := t.TempDir()
	m4 := open(t, opts(t, st3, s3, "a"))
	flush(t, m4)
	_ = st3.Delete(ctx, indexName)
	if _, err := Open(ctx, opts(t, st3, s3, "a")); !errors.Is(err, ErrTampered) {
		t.Fatalf("deleted manifest: %v", err)
	}
	// Choosing to trust what is there now starts over.
	m5, err := Reset(ctx, opts(t, st3, s3, "a"))
	if err != nil {
		t.Fatal(err)
	}
	if m5.Complete() {
		t.Fatal("a reset manifest must be filled in again")
	}
}

func TestShardChanged(t *testing.T) {
	st := newMem()
	m := open(t, opts(t, st, t.TempDir(), "a"))
	upload(m, "A", header(), 1)
	flush(t, m)
	for name, b := range st.snapshot() {
		if strings.HasPrefix(name, shardPre) {
			b[len(b)-5] ^= 1
			_ = st.Put(ctx, name, b)
		}
	}
	if _, err := Open(ctx, opts(t, st, t.TempDir(), "b")); !errors.Is(err, ErrTampered) {
		t.Fatalf("changed shard: %v", err)
	}
}

func TestTwoMacs(t *testing.T) {
	st := newMem()
	a := open(t, opts(t, st, t.TempDir(), "a"))
	flush(t, a)
	b := open(t, opts(t, st, t.TempDir(), "b"))

	ha, hb := header(), header()
	upload(a, "from-a", ha, 1)
	upload(b, "from-b", hb, 2)
	flush(t, a)
	flush(t, b) // merges a's change first

	c := open(t, opts(t, st, t.TempDir(), "c"))
	if err := c.CheckOpen(ctx, "from-a", ha, 1); err != nil {
		t.Fatal(err)
	}
	if err := c.CheckOpen(ctx, "from-b", hb, 2); err != nil {
		t.Fatal(err)
	}
	// a hasn't reloaded; reading b's new file makes it look again.
	a.mu.Lock()
	a.reloaded = time.Time{}
	a.mu.Unlock()
	if err := a.CheckOpen(ctx, "from-b", hb, 2); err != nil {
		t.Fatalf("other mac's new file: %v", err)
	}
}

func TestLostWriteIsRedone(t *testing.T) {
	st := newMem()
	a := open(t, opts(t, st, t.TempDir(), "a"))
	flush(t, a)
	b := open(t, opts(t, st, t.TempDir(), "b"))
	before := st.snapshot()

	ha := header()
	upload(a, "X", ha, 1)
	flush(t, a)
	// b wrote from the old state at the same moment and won: a's entry is gone.
	st.restore(before)
	upload(b, "Y", header(), 1)
	b.mu.Lock()
	b.reloaded = time.Time{}
	b.mu.Unlock()
	// Simulate b's write landing over a's by writing its index directly.
	if _, err := b.flushOnce(ctx); err != nil {
		t.Fatal(err)
	}
	// a reads the index again, sees its change lost and writes it again.
	if err := a.Reload(ctx); err != nil {
		t.Fatal(err)
	}
	flush(t, a)
	c := open(t, opts(t, st, t.TempDir(), "c"))
	if err := c.CheckOpen(ctx, "X", ha, 1); err != nil {
		t.Fatalf("lost write not redone: %v", err)
	}
}

func TestJournalSurvivesCrash(t *testing.T) {
	st := newMem()
	state := t.TempDir()
	m := open(t, opts(t, st, state, "a"))
	flush(t, m)
	h := header()
	m.Intent("A", h, 10) // the upload went through, then the app died
	m2 := open(t, opts(t, st, state, "a"))
	if m2.Pending() == 0 {
		t.Fatal("journal not replayed")
	}
	flush(t, m2)
	m3 := open(t, opts(t, st, t.TempDir(), "b"))
	if err := m3.CheckOpen(ctx, "A", h, 42); err != nil {
		t.Fatalf("after crash: %v", err)
	}
	if b, _ := os.ReadFile(m2.journalFile()); len(bytes.TrimSpace(b)) != 0 {
		t.Fatalf("journal not emptied: %q", b)
	}
}

func TestMovesDeletesAndRestore(t *testing.T) {
	st := newMem()
	m := open(t, opts(t, st, t.TempDir(), "a"))
	h1, h2 := header(), header()
	upload(m, "d/one", h1, 1)
	upload(m, "d/two", h2, 2)
	m.DirMoved("d", "e")
	if err := m.CheckOpen(ctx, "e/one", h1, 1); err != nil {
		t.Fatal(err)
	}
	m.Moved("e/two", "f")
	m.Copied("f", "g")
	if err := m.CheckOpen(ctx, "g", h2, 2); err != nil {
		t.Fatal(err)
	}
	m.Removed("g")
	// Put back from the bin: the same bytes are fine.
	if err := m.CheckOpen(ctx, "g", h2, 2); err != nil {
		t.Fatalf("restored: %v", err)
	}
	m.Purged("e")
	flush(t, m)
	if err := m.Verify(ctx, func(ctx context.Context, fn func(string, int64) error) error {
		return fn("f", 2)
	}); err != nil {
		t.Fatal(err)
	}
	if p := m.Problems(); len(p) != 0 {
		t.Fatalf("problems: %+v", p)
	}
	// A file deleted in Drive without Sealdrive.
	_ = m.Verify(ctx, func(ctx context.Context, fn func(string, int64) error) error { return nil })
	if p := m.Problems(); len(p) != 1 || p[0].Kind != "missing" || p[0].Remote != "f" {
		t.Fatalf("missing: %+v", p)
	}
}

func TestAdoptOldDrive(t *testing.T) {
	st := newMem()
	o := opts(t, st, t.TempDir(), "a")
	o.Fresh = false // files from before the manifest
	m := open(t, o)
	files := map[string][]byte{"A": header(), "B": header()}
	list := func(ctx context.Context, fn func(string, int64) error) error {
		for p := range files {
			if err := fn(p, 9); err != nil {
				return err
			}
		}
		return nil
	}
	read := func(ctx context.Context, p string) ([]byte, error) { return files[p], nil }
	if err := m.Adopt(ctx, list, read); err != nil {
		t.Fatal(err)
	}
	if !m.Complete() {
		t.Fatal("not complete")
	}
	flush(t, m)
	m2 := open(t, opts(t, st, t.TempDir(), "b"))
	if err := m2.CheckOpen(ctx, "A", files["A"], 9); err != nil {
		t.Fatal(err)
	}
	if err := m2.CheckOpen(ctx, "A", files["B"], 9); !errors.Is(err, ErrChanged) {
		t.Fatalf("swap after adopt: %v", err)
	}
}

func TestAbortKeepsOldVersion(t *testing.T) {
	m := open(t, opts(t, newMem(), t.TempDir(), "a"))
	h1, h2 := header(), header()
	upload(m, "A", h1, 1)
	m.Intent("A", h2, 2)
	// Mid-upload either version is fine.
	if err := m.CheckOpen(ctx, "A", h1, 1); err != nil {
		t.Fatal(err)
	}
	m.Abort("A")
	if err := m.CheckOpen(ctx, "A", h1, 1); err != nil {
		t.Fatal(err)
	}
	if err := m.CheckOpen(ctx, "A", h2, 2); !errors.Is(err, ErrChanged) {
		t.Fatalf("aborted version: %v", err)
	}
}

func TestGarbage(t *testing.T) {
	st := newMem()
	m := open(t, opts(t, st, t.TempDir(), "a"))
	for i := range 5 {
		upload(m, "A", header(), int64(i))
		flush(t, m)
	}
	if err := m.CollectGarbage(ctx, 0); err != nil {
		t.Fatal(err)
	}
	items, _ := st.List(ctx)
	shards := 0
	for _, it := range items {
		if strings.HasPrefix(it.Name, shardPre) {
			shards++
		}
	}
	if shards != 1 {
		t.Fatalf("old parts kept: %d", shards)
	}
	if err := m.Reload(ctx); err != nil {
		t.Fatal(err)
	}
}

// A deleted file comes back only as it was deleted, and only once.
func TestRestoredFromRecentlyDeleted(t *testing.T) {
	m := open(t, opts(t, newMem(), t.TempDir(), "a"))
	h1, h2 := header(), header()
	upload(m, "A", h1, 100)
	// Delete: the entry moves to a private key (as the storage layer does).
	m.Moved("A", "~trash/id1/A")
	m.Removed("~trash/id1/A")

	// Another file under that name, or the same file cut short, is refused.
	if err := m.CheckTrashed("~trash/id1/A", h2, 100); !errors.Is(err, ErrChanged) {
		t.Fatalf("other file: %v", err)
	}
	if err := m.Restored("~trash/id1/A", "A", h1, 50); !errors.Is(err, ErrChanged) {
		t.Fatalf("truncated: %v", err)
	}
	if err := m.CheckTrashed("~trash/id1/A", h1, 100); err != nil {
		t.Fatalf("the deleted file: %v", err)
	}
	if err := m.Restored("~trash/id1/A", "B", h1, 100); err != nil {
		t.Fatalf("restore: %v", err)
	}
	if err := m.CheckOpen(ctx, "B", h1, 100); err != nil {
		t.Fatalf("restored file: %v", err)
	}
	// The same deleted file can't be restored again or opened from the trash.
	if err := m.Restored("~trash/id1/A", "C", h1, 100); !errors.Is(err, ErrChanged) {
		t.Fatalf("second restore: %v", err)
	}
	if err := m.CheckTrashed("~trash/id1/A", h1, 100); !errors.Is(err, ErrChanged) {
		t.Fatalf("open after restore: %v", err)
	}

	// Removed for good: nothing planted back under that key restores.
	upload(m, "D", h2, 10)
	m.Moved("D", "~trash/id2/D")
	m.Removed("~trash/id2/D")
	m.Discarded("~trash/id2")
	if err := m.Restored("~trash/id2/D", "D", h2, 10); !errors.Is(err, ErrChanged) {
		t.Fatalf("restore after delete forever: %v", err)
	}
	// An ID the list never saw is refused too.
	if err := m.Restored("~trash/id3/X", "X", h2, 10); !errors.Is(err, ErrChanged) {
		t.Fatalf("unknown key: %v", err)
	}
}

// The older nonce an upload remembers while it is on its way is not a way
// to bring back an earlier version of a deleted file.
func TestRestoredRefusesAnOlderNonce(t *testing.T) {
	m := open(t, opts(t, newMem(), t.TempDir(), "a"))
	old, cur := header(), header()
	n1, _ := nonceOf(old)
	n2, _ := nonceOf(cur)
	// A finished file that still carries an old nonce.
	m.mu.Lock()
	m.entries["~trash/id1/A"] = Entry{Nonce: n2, Prev: n1, Size: 100, Del: true}
	m.entries["~trash/id2/A"] = Entry{Nonce: n2, Prev: n1, Size: -1, Del: true}
	m.mu.Unlock()
	if err := m.Restored("~trash/id1/A", "A", old, 100); !errors.Is(err, ErrChanged) {
		t.Fatalf("rollback of a finished delete: %v", err)
	}
	if err := m.CheckTrashed("~trash/id1/A", old, 100); !errors.Is(err, ErrChanged) {
		t.Fatalf("rollback on open: %v", err)
	}
	if err := m.Restored("~trash/id1/A", "A", cur, 100); err != nil {
		t.Fatalf("the current file: %v", err)
	}
	// Deleted while still uploading: the version that was there before is
	// what the drive has.
	if err := m.Restored("~trash/id2/A", "A2", old, 100); err != nil {
		t.Fatalf("deleted mid-upload: %v", err)
	}
}
