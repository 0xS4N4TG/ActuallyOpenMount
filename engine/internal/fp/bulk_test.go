package fp

import (
	"context"
	"fmt"
	"net/url"
	"os"
	"strings"
	"sync"
	"testing"
	"time"
)

// A move's Drive call runs without the tree lock. While it runs, other
// requests go through, a sync that sees the item under its old or new
// name leaves the record alone, and the item keeps its ID.
func TestSlowMoveDoesNotBlockOrLoseID(t *testing.T) {
	e := newEnv(t)
	e.writeCloud("a/one.txt", []byte("1"))
	e.writeCloud("b/keep.txt", []byte("2"))
	if err := e.tree.SyncAll(context.Background()); err != nil {
		t.Fatal(err)
	}
	id, dst := e.idOf("a/one.txt"), e.idOf("b")

	started, release := make(chan struct{}), make(chan struct{})
	e.tree.renameFn = func(op, np string) error {
		close(started)
		<-release
		return e.tree.V.Rename(op, np)
	}
	moved := make(chan error, 1)
	go func() {
		_, err := e.tree.Update(context.Background(), id, ItemChange{Parent: &dst})
		moved <- err
	}()
	<-started

	// Another save goes through while the move is on the wire.
	start := time.Now()
	if code, _, b := e.do("PUT", "/fp/content", url.Values{"parent": {RootID}, "name": {"meanwhile.txt"}}, strings.NewReader("x"), nil, nil); code != 200 {
		t.Fatalf("save during a move: %d %s", code, b)
	}
	if d := time.Since(start); d > 2*time.Second {
		t.Fatalf("save waited %v behind a move", d)
	}
	// A full listing in the middle changes nothing about the moving item.
	if err := e.tree.SyncAll(context.Background()); err != nil {
		t.Fatal(err)
	}
	if r, err := e.tree.S.Get(id); err != nil || r.Path != "a/one.txt" {
		t.Fatalf("record during move: %+v %v", r, err)
	}
	// A delete of the same item waits for the move, then deletes it where
	// it landed.
	deleted := make(chan error, 1)
	go func() { deleted <- e.tree.Delete(context.Background(), id, "") }()
	select {
	case err := <-deleted:
		t.Fatalf("delete didn't wait for the move: %v", err)
	case <-time.After(150 * time.Millisecond):
	}
	close(release)
	if err := <-moved; err != nil {
		t.Fatal(err)
	}
	if err := <-deleted; err != nil {
		t.Fatal(err)
	}
	if _, err := e.tree.V.Stat("b/one.txt"); err == nil {
		t.Fatal("the moved file wasn't deleted where it landed")
	}
	if _, err := e.tree.V.Stat("a/one.txt"); err == nil {
		t.Fatal("the file is still at its old place")
	}
}

// Many moves at once (Finder sends several) keep every ID and end with
// the store matching the drive.
func TestManyMovesAtOnce(t *testing.T) {
	e := newEnv(t)
	const n = 40
	for i := 0; i < n; i++ {
		e.writeCloud(fmt.Sprintf("in/f%02d.txt", i), []byte("x"))
	}
	e.writeCloud("out/.keep", []byte(""))
	ctx := context.Background()
	if err := e.tree.SyncAll(ctx); err != nil {
		t.Fatal(err)
	}
	dst := e.idOf("out")
	ids := map[string]string{}
	for i := 0; i < n; i++ {
		name := fmt.Sprintf("f%02d.txt", i)
		ids[name] = e.idOf("in/" + name)
	}
	var wg sync.WaitGroup
	errs := make(chan error, n+1)
	for name, id := range ids {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := e.tree.Update(ctx, id, ItemChange{Parent: &dst}); err != nil {
				errs <- fmt.Errorf("%s: %w", name, err)
			}
		}()
	}
	wg.Add(1)
	go func() { // listings race the moves
		defer wg.Done()
		for i := 0; i < 5; i++ {
			if err := e.tree.SyncAll(ctx); err != nil {
				errs <- err
			}
		}
	}()
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatal(err)
	}
	if err := e.tree.SyncAll(ctx); err != nil {
		t.Fatal(err)
	}
	for name, id := range ids {
		r, err := e.tree.S.Get(id)
		if err != nil || r.Path != "out/"+name {
			t.Fatalf("%s: %+v %v", name, r, err)
		}
	}
}

// TrashMany takes everything out of the store at once and reports each
// failure by ID.
func TestTrashManyReportsFailures(t *testing.T) {
	e := newEnv(t)
	e.writeCloud("x/1.txt", []byte("1"))
	e.writeCloud("y.txt", []byte("2"))
	ctx := context.Background()
	if err := e.tree.SyncAll(ctx); err != nil {
		t.Fatal(err)
	}
	x, y := e.idOf("x"), e.idOf("y.txt")
	errs := e.tree.TrashMany(ctx, []string{x, y, "nope", RootID, x})
	if len(errs) != 2 || errs["nope"] == nil || errs[RootID] == nil {
		t.Fatalf("errors: %v", errs)
	}
	if kids := e.children(RootID); len(kids) != 0 {
		t.Fatalf("left: %+v", kids)
	}
	// Cancelled before the Drive calls: nothing is deleted and the items
	// show again.
	e.writeCloud("z.txt", []byte("3"))
	if root, err := e.tree.V.Root(); err == nil {
		root.ForgetAll()
	}
	if err := e.tree.SyncAll(ctx); err != nil {
		t.Fatal(err)
	}
	z := e.idOf("z.txt")
	dead, cancel := context.WithCancel(ctx)
	cancel()
	if errs := e.tree.TrashMany(dead, []string{z}); errs[z] == nil {
		t.Fatal("a cancelled delete reported success")
	}
	if err := e.tree.SyncAll(ctx); err != nil {
		t.Fatal(err)
	}
	if byName(e.children(RootID), "z.txt") == nil {
		t.Fatal("an item whose delete was cancelled is gone from the list")
	}
	if _, err := e.tree.V.Stat("z.txt"); err != nil {
		t.Fatal("an item whose delete was cancelled is gone from the drive")
	}
}

// TestSyncSpeed lists a drive of 120 folders with a 15 ms "Drive call"
// per folder, one folder at a time (as before) and 8 at a time.
func TestSyncSpeed(t *testing.T) {
	if testing.Short() {
		t.Skip("timing test")
	}
	run := func(workers int) time.Duration {
		e := newEnv(t)
		for i := 0; i < 120; i++ {
			e.writeCloud(fmt.Sprintf("d%02d/s%d/f.txt", i/10, i%10), []byte("x"))
		}
		real := e.tree.list
		e.tree.listFn = func(ctx context.Context, p string) ([]entry, error) {
			time.Sleep(15 * time.Millisecond)
			return real(ctx, p)
		}
		defer func(n int) { syncWorkers = n }(syncWorkers)
		syncWorkers = workers
		start := time.Now()
		if err := e.tree.SyncAll(context.Background()); err != nil {
			t.Fatal(err)
		}
		d := time.Since(start)
		if _, err := e.tree.S.ByPath("d11/s9/f.txt"); err != nil {
			t.Fatal(err)
		}
		// A second pass (the hourly safety net) over a known drive.
		start = time.Now()
		if err := e.tree.SyncAll(context.Background()); err != nil {
			t.Fatal(err)
		}
		return d + time.Since(start)
	}
	before, after := run(1), run(8)
	t.Logf("list 133 folders twice, 15ms per Drive call: before %v, after %v (%.1fx)",
		before.Round(time.Millisecond), after.Round(time.Millisecond), float64(before)/float64(after))
	if after*2 > before {
		t.Fatalf("not 2x faster: %v -> %v", before, after)
	}
}

// TestUploadManySpeed adds files to one folder the way Finder does. Before,
// every new file listed the whole folder again under the lock.
func TestUploadManySpeed(t *testing.T) {
	if os.Getenv("SEALDRIVE_TIMING") == "" {
		t.Skip("slow timing test; set SEALDRIVE_TIMING=1 to run it")
	}
	const n = 1200
	run := func(relist bool) time.Duration {
		e := newEnv(t)
		ctx := context.Background()
		dir, err := e.tree.MakeDir(ctx, RootID, "photos")
		if err != nil {
			t.Fatal(err)
		}
		start := time.Now()
		for i := 0; i < n; i++ {
			if _, err := e.tree.CreateFile(ctx, dir.ID, fmt.Sprintf("img%04d.jpg", i), strings.NewReader("jpeg"), 4, time.Time{}); err != nil {
				t.Fatal(err)
			}
			if relist { // what CreateFile did before
				e.tree.mu.Lock()
				err := e.tree.syncIDs(ctx, []string{dir.ID}, false)
				e.tree.mu.Unlock()
				if err != nil {
					t.Fatal(err)
				}
			}
		}
		d := time.Since(start)
		if kids, _, err := e.tree.S.Children(dir.ID, "", n+1); err != nil || len(kids) != n {
			t.Fatalf("children: %d %v", len(kids), err)
		}
		return d
	}
	before, after := run(true), run(false)
	t.Logf("add %d files to one folder: before %v, after %v (%.1fx)", n,
		before.Round(time.Millisecond), after.Round(time.Millisecond), float64(before)/float64(after))
	if after*2 > before {
		t.Fatalf("not 2x faster: %v -> %v", before, after)
	}
}
