package fp

import (
	"context"
	"errors"
	"path"
	"strings"
	"sync"
	"time"

	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/hash"
	"github.com/rclone/rclone/vfs"
	bolt "go.etcd.io/bbolt"
)

// Tree keeps the item store in step with the drive as the VFS sees it,
// files still waiting to upload included.
type Tree struct {
	S *Store
	V *vfs.VFS

	mu     sync.Mutex // one sync or write at a time
	listed map[string]bool
	opt    Options
	listFn func(ctx context.Context, p string) ([]entry, error) // tests
}

// NewTree ties a store to a VFS.
func NewTree(s *Store, v *vfs.VFS) *Tree {
	return &Tree{S: s, V: v, listed: map[string]bool{}}
}

// entry is one child as listed from the VFS.
type entry struct {
	Name    string
	Dir     bool
	Size    int64
	ModTime time.Time
	DriveID string
	MD5     string
}

func (t *Tree) dir(p string) (*vfs.Dir, error) {
	if p == "" {
		return t.V.Root()
	}
	n, err := t.V.Stat(p)
	if err != nil {
		return nil, err
	}
	d, ok := n.(*vfs.Dir)
	if !ok {
		return nil, errors.New(p + " is not a folder")
	}
	return d, nil
}

func (t *Tree) list(ctx context.Context, p string) ([]entry, error) {
	d, err := t.dir(p)
	if err != nil {
		return nil, err
	}
	nodes, err := d.ReadDirAll()
	if err != nil {
		return nil, err
	}
	out := make([]entry, 0, len(nodes))
	for _, n := range nodes {
		out = append(out, nodeEntry(ctx, n))
	}
	return out, nil
}

func nodeEntry(ctx context.Context, n vfs.Node) entry {
	e := entry{Name: n.Name(), Dir: n.IsDir(), Size: n.Size(), ModTime: n.ModTime()}
	if e.Dir {
		e.Size = 0
	}
	de := n.DirEntry()
	if de == nil {
		return e
	}
	if ider, ok := de.(fs.IDer); ok {
		e.DriveID = ider.ID()
	}
	if o, ok := de.(fs.Object); ok {
		base := fs.UnWrapObject(o)
		if base != nil && base.Fs() != nil && !base.Fs().Features().SlowHash && base.Fs().Hashes().Contains(hash.MD5) {
			if sum, err := base.Hash(ctx, hash.MD5); err == nil {
				e.MD5 = sum
			}
		}
	}
	return e
}

// contentChanged says whether a listing shows new content. Modification
// times are compared to the second because Drive keeps milliseconds while
// a file still on this Mac has nanoseconds. A checksum only counts when
// both sides have one, so a finished upload doesn't look like an edit.
func contentChanged(r *Record, e entry) bool {
	if r.Size != e.Size || r.ModTime.Unix() != e.ModTime.Unix() {
		return true
	}
	return r.MD5 != "" && e.MD5 != "" && r.MD5 != e.MD5
}

// Listed says whether a folder was listed since the engine started.
func (t *Tree) Listed(id string) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.listed[id]
}

// SyncIDs lists the given folders and brings the store up to date with
// them. Moves between the folders are kept as moves (same ID) when the
// backend gives object IDs.
func (t *Tree) SyncIDs(ctx context.Context, ids ...string) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.syncIDs(ctx, ids, false)
}

// SyncAll lists the whole drive.
func (t *Tree) SyncAll(ctx context.Context) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.syncIDs(ctx, []string{RootID}, true)
}

func (t *Tree) syncIDs(ctx context.Context, ids []string, recursive bool) error {
	type listing struct {
		rec     *Record
		entries []entry
	}
	var batch []listing
	seen := map[string]bool{}
	queue := append([]string(nil), ids...)
	for len(queue) > 0 {
		id := queue[0]
		queue = queue[1:]
		if seen[id] || id == TrashID {
			continue
		}
		seen[id] = true
		r, err := t.S.Get(id)
		if err != nil {
			continue // removed meanwhile
		}
		if !r.Dir || r.Parent == TrashID {
			continue
		}
		list := t.list
		if t.listFn != nil {
			list = t.listFn
		}
		entries, err := list(ctx, r.Path)
		if err != nil {
			if errors.Is(err, vfs.ENOENT) {
				// The folder itself is gone; its parent's listing drops it.
				if r.ID != RootID && !seen[r.Parent] {
					queue = append(queue, r.Parent)
				}
				continue
			}
			return err
		}
		batch = append(batch, listing{r, entries})
		if recursive {
			for _, e := range entries {
				if e.Dir {
					// Folders not in the store yet are listed after the
					// first reconcile below, by path.
					if kid, err := t.S.ByPath(join(r.Path, e.Name)); err == nil {
						queue = append(queue, kid.ID)
					}
				}
			}
		}
	}
	if len(batch) == 0 {
		return nil
	}
	var newDirs []string
	err := t.S.db.Update(func(tx *bolt.Tx) error {
		keep := map[string]map[string]bool{}
		// Phase A: add, update and move.
		for _, l := range batch {
			dir := l.rec
			keep[dir.ID] = map[string]bool{}
			kids := tx.Bucket(bKids).Bucket([]byte(dir.ID))
			for _, e := range l.entries {
				var cur *Record
				if kids != nil {
					if id := kids.Get([]byte(e.Name)); id != nil {
						cur, _ = getRecord(tx, string(id))
					}
				}
				if cur != nil && cur.Dir != e.Dir {
					if err := remove(tx, cur); err != nil {
						return err
					}
					cur = nil
				}
				if cur == nil && e.DriveID != "" {
					if id := tx.Bucket(bDrive).Get([]byte(e.DriveID)); id != nil {
						if moved, err := getRecord(tx, string(id)); err == nil && moved.Dir == e.Dir && moved.ID != dir.ID {
							if err := unlink(tx, moved); err != nil {
								return err
							}
							old := moved.Path
							moved.Parent, moved.Name, moved.Path = dir.ID, e.Name, join(dir.Path, e.Name)
							moved.Trashed = time.Time{}
							cur = moved
							if err := putRecord(tx, cur, old); err != nil {
								return err
							}
							if cur.Dir {
								if err := repath(tx, cur); err != nil {
									return err
								}
							}
							if err := journal(tx, cur.ID, false); err != nil {
								return err
							}
						}
					}
				}
				if cur == nil {
					cur = &Record{ID: newID(), Parent: dir.ID, Name: e.Name, Path: join(dir.Path, e.Name), Dir: e.Dir,
						Size: e.Size, ModTime: e.ModTime, DriveID: e.DriveID, MD5: e.MD5, Gen: 1}
					if err := putRecord(tx, cur, ""); err != nil {
						return err
					}
					if err := journal(tx, cur.ID, false); err != nil {
						return err
					}
					if e.Dir {
						newDirs = append(newDirs, cur.ID)
					}
					keep[dir.ID][cur.ID] = true
					continue
				}
				keep[dir.ID][cur.ID] = true
				changed := false
				if !cur.Dir && contentChanged(cur, e) {
					cur.Gen++
					changed = true
				}
				if !cur.Dir && (cur.Size != e.Size || !cur.ModTime.Equal(e.ModTime)) {
					cur.Size, cur.ModTime = e.Size, e.ModTime
					changed = true
				}
				if e.MD5 != "" && cur.MD5 != e.MD5 {
					cur.MD5 = e.MD5
				}
				if e.DriveID != "" && cur.DriveID != e.DriveID {
					cur.DriveID = e.DriveID
				}
				oldMeta := cur.MetaVersion
				if err := putRecord(tx, cur, cur.Path); err != nil {
					return err
				}
				if changed || cur.MetaVersion != oldMeta {
					if err := journal(tx, cur.ID, false); err != nil {
						return err
					}
				}
			}
		}
		// Phase B: whatever a listed folder no longer has is gone.
		for _, l := range batch {
			for _, id := range childIDs(tx, l.rec.ID) {
				if keep[l.rec.ID][id] {
					continue
				}
				if r, err := getRecord(tx, id); err == nil {
					if err := remove(tx, r); err != nil {
						return err
					}
				}
			}
		}
		return nil
	})
	if err != nil {
		return err
	}
	for _, l := range batch {
		t.listed[l.rec.ID] = true
	}
	if recursive && len(newDirs) > 0 {
		return t.syncIDs(ctx, newDirs, true)
	}
	return nil
}

// Changed is told about a path the backend says changed. It forgets the
// VFS's cached listing and returns the folders to list again.
func (t *Tree) changedDirs(paths map[string]fs.EntryType) []string {
	root, err := t.V.Root()
	if err != nil {
		return nil
	}
	ids := map[string]bool{}
	for p, typ := range paths {
		root.ForgetPath(p, typ)
		parent := path.Dir(p)
		if parent == "." || parent == "/" {
			parent = ""
		}
		if r, err := t.S.ByPath(parent); err == nil {
			ids[r.ID] = true
		}
		if typ == fs.EntryDirectory {
			if r, err := t.S.ByPath(p); err == nil {
				ids[r.ID] = true
			}
		}
	}
	out := make([]string, 0, len(ids))
	for id := range ids {
		out = append(out, id)
	}
	return out
}

// Watch follows changes made elsewhere (another Mac, the Drive website)
// until ctx ends. With a backend that reports changes it polls every
// poll and lists the whole drive again every full; without, it lists the
// whole drive every poll. onErr, when set, hears about failed syncs.
func (t *Tree) Watch(ctx context.Context, poll, full time.Duration, onErr func(error)) {
	report := func(err error) {
		if err != nil && onErr != nil && ctx.Err() == nil {
			onErr(err)
		}
	}
	var (
		pmu     sync.Mutex
		pending = map[string]fs.EntryType{}
		kick    = make(chan struct{}, 1)
	)
	notify := t.V.Fs().Features().ChangeNotify
	if notify != nil {
		intervals := make(chan time.Duration, 1)
		notify(ctx, func(p string, typ fs.EntryType) {
			pmu.Lock()
			pending[p] = typ
			pmu.Unlock()
			select {
			case kick <- struct{}{}:
			default:
			}
		}, intervals)
		intervals <- poll
		defer close(intervals)
	} else {
		full = poll
	}
	tick := time.NewTicker(full)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-kick:
			// Let a burst of changes settle.
			select {
			case <-ctx.Done():
				return
			case <-time.After(time.Second):
			}
			pmu.Lock()
			batch := pending
			pending = map[string]fs.EntryType{}
			pmu.Unlock()
			report(t.SyncIDs(ctx, t.changedDirs(batch)...))
		case <-tick.C:
			if root, err := t.V.Root(); err == nil && notify == nil {
				root.ForgetAll()
			}
			report(t.SyncAll(ctx))
		}
	}
}

// Path returns the drive path for an ID.
func (t *Tree) Path(id string) (string, error) {
	r, err := t.S.Get(id)
	if err != nil {
		return "", err
	}
	if r.Parent == TrashID {
		return "", ErrNoSuchItem
	}
	return r.Path, nil
}

// Lookup returns the record at a decrypted path, listing the folders on
// the way that the store hasn't seen yet.
func (t *Tree) Lookup(ctx context.Context, p string) (*Record, error) {
	p = strings.Trim(path.Clean("/"+p), "/")
	if r, err := t.S.ByPath(p); err == nil {
		return r, nil
	}
	cur := RootID
	walked := ""
	for _, part := range strings.Split(p, "/") {
		walked = path.Join(walked, part)
		r, err := t.S.ByPath(walked)
		if err != nil {
			// Not known yet, or the folder changed since it was listed:
			// list it now and look again.
			if err := t.SyncIDs(ctx, cur); err != nil {
				return nil, err
			}
			if r, err = t.S.ByPath(walked); err != nil {
				return nil, err
			}
		}
		cur = r.ID
	}
	return t.S.ByPath(p)
}
