package fp

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"strings"
	"time"

	"github.com/rclone/rclone/vfs"
	bolt "go.etcd.io/bbolt"
)

// ErrVersionChanged means the item changed since the version the caller
// based its change on.
var ErrVersionChanged = errors.New("the item changed since this version")

// ErrExists means something with that name is already in the folder.
var ErrExists = errors.New("an item with that name already exists")

// ErrNoRoom means Google Drive has no space for the file.
var ErrNoRoom = errors.New("Google Drive is full")

// Bin is the Drive bin, for items in Finder's Trash.
type Bin interface {
	// Entries lists the bin with decrypted names.
	Entries(ctx context.Context) ([]BinEntry, error)
	Restore(ctx context.Context, driveID string) error
	DeleteForever(ctx context.Context, driveID string) error
}

// BinReader is an optional Bin that can read a file in the bin, decrypted.
// Items in the bin have no path, so they can't be read through the VFS.
type BinReader interface {
	OpenBin(ctx context.Context, driveID string) (io.ReadCloser, error)
}

// BinEntry is one item in the Drive bin.
type BinEntry struct {
	DriveID string
	Name    string
	Dir     bool
	Size    int64
	Trashed time.Time
}

// Options are the parts of a Tree that come from the engine.
type Options struct {
	Bin      Bin                 // nil: no bin (local test backend)
	Room     func(n int64) error // nil: no quota check
	HostName string              // for conflicted copies
	Now      func() time.Time
}

// SetOptions sets what the engine provides.
func (t *Tree) SetOptions(o Options) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if o.Now == nil {
		o.Now = time.Now
	}
	if o.HostName == "" {
		o.HostName = "this Mac"
	}
	t.opt = o
}

func (t *Tree) now() time.Time {
	if t.opt.Now == nil {
		return time.Now()
	}
	return t.opt.Now()
}

// conflictName returns a free name for a conflicted copy of name in dir.
func (t *Tree) conflictName(dir, name string) string {
	ext := path.Ext(name)
	stem := strings.TrimSuffix(name, ext)
	host := t.opt.HostName
	if host == "" {
		host = "this Mac"
	}
	base := fmt.Sprintf("%s (conflicted copy, %s, %s)", stem, host, t.now().Format("2006-01-02 1504"))
	return t.freeName(dir, base, ext)
}

func (t *Tree) freeName(dir, stem, ext string) string {
	for i := 1; ; i++ {
		n := stem + ext
		if i > 1 {
			n = fmt.Sprintf("%s %d%s", stem, i, ext)
		}
		if _, err := t.V.Stat(join(dir, n)); err != nil {
			return n
		}
	}
}

func (t *Tree) parentDir(id string) (*Record, error) {
	if id == "" {
		id = RootID
	}
	p, err := t.S.Get(id)
	if err != nil {
		return nil, err
	}
	if !p.Dir || p.Parent == TrashID || p.ID == TrashID {
		return nil, fmt.Errorf("%w: not a folder in the drive", ErrNoSuchItem)
	}
	return p, nil
}

func validName(name string) error {
	if name == "" || name == "." || name == ".." || strings.ContainsAny(name, "/\x00") {
		return fmt.Errorf("%q isn't a valid name", name)
	}
	return nil
}

// writeFile writes body to p through the VFS, so it goes through the
// cache and the upload gate like any other write.
func (t *Tree) writeFile(p string, body io.Reader, size int64, mod time.Time) error {
	if t.opt.Room != nil && size > 0 {
		if err := t.opt.Room(size); err != nil {
			return err
		}
	}
	h, err := t.V.OpenFile(p, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o600)
	if err != nil {
		return err
	}
	if _, err := io.Copy(h, body); err != nil {
		_ = h.Close()
		return err
	}
	if err := h.Close(); err != nil {
		return err
	}
	if !mod.IsZero() {
		if n, err := t.V.Stat(p); err == nil {
			_ = n.SetModTime(mod)
		}
	}
	return nil
}

// bump makes sure a record's content version moved after a write, even
// when size and time came out the same.
func (t *Tree) bump(id string, before uint64) (*Record, error) {
	var out *Record
	err := t.S.db.Update(func(tx *bolt.Tx) error {
		r, err := getRecord(tx, id)
		if err != nil {
			return err
		}
		if r.Gen == before {
			r.Gen++
			if err := putRecord(tx, r, r.Path); err != nil {
				return err
			}
			if err := journal(tx, r.ID, false); err != nil {
				return err
			}
		}
		out = r
		return nil
	})
	return out, err
}

// CreateFile adds a new file to a folder. If the name is taken it is
// saved as a conflicted copy instead, never over the other file.
func (t *Tree) CreateFile(ctx context.Context, parent, name string, body io.Reader, size int64, mod time.Time) (*Record, error) {
	if err := validName(name); err != nil {
		return nil, err
	}
	t.mu.Lock()
	t.writeGen++ // a sync listing taken before this is stale
	defer t.mu.Unlock()
	dir, err := t.parentDir(parent)
	if err != nil {
		return nil, err
	}
	if _, err := t.V.Stat(join(dir.Path, name)); err == nil {
		name = t.conflictName(dir.Path, name)
	}
	p := join(dir.Path, name)
	delete(t.tomb, p) // a new item at a just-deleted path is real
	if err := t.writeFile(p, body, size, mod); err != nil {
		return nil, err
	}
	if err := t.syncIDs(ctx, []string{dir.ID}, false); err != nil {
		return nil, err
	}
	return t.S.ByPath(p)
}

// WriteContent replaces a file's content. When base isn't the current
// content version the new content is kept as a conflicted copy next to
// it and the file itself is left alone; conflict then names the copy.
func (t *Tree) WriteContent(ctx context.Context, id, base string, body io.Reader, size int64, mod time.Time) (r *Record, conflict *Record, err error) {
	t.mu.Lock()
	t.writeGen++ // a sync listing taken before this is stale
	defer t.mu.Unlock()
	cur, err := t.S.Get(id)
	if err != nil {
		return nil, nil, err
	}
	if cur.Dir || cur.Parent == TrashID {
		return nil, nil, fmt.Errorf("%w: not a file in the drive", ErrNoSuchItem)
	}
	dir, err := t.parentDir(cur.Parent)
	if err != nil {
		return nil, nil, err
	}
	if base != "" && base != cur.ContentVersion {
		name := t.conflictName(dir.Path, cur.Name)
		p := join(dir.Path, name)
		delete(t.tomb, p) // a new item at a just-deleted path is real
		if err := t.writeFile(p, body, size, mod); err != nil {
			return nil, nil, err
		}
		if err := t.syncIDs(ctx, []string{dir.ID}, false); err != nil {
			return nil, nil, err
		}
		c, err := t.S.ByPath(p)
		if err != nil {
			return nil, nil, err
		}
		now, err := t.S.Get(id)
		return now, c, err
	}
	if err := t.writeFile(cur.Path, body, size, mod); err != nil {
		return nil, nil, err
	}
	if err := t.syncIDs(ctx, []string{dir.ID}, false); err != nil {
		return nil, nil, err
	}
	r, err = t.bump(id, cur.Gen)
	return r, nil, err
}

// MakeDir creates a folder, or returns the one already there.
func (t *Tree) MakeDir(ctx context.Context, parent, name string) (*Record, error) {
	if err := validName(name); err != nil {
		return nil, err
	}
	t.mu.Lock()
	t.writeGen++ // a sync listing taken before this is stale
	defer t.mu.Unlock()
	dir, err := t.parentDir(parent)
	if err != nil {
		return nil, err
	}
	p := join(dir.Path, name)
	delete(t.tomb, p) // a new item at a just-deleted path is real
	if n, err := t.V.Stat(p); err == nil {
		if !n.IsDir() {
			return nil, ErrExists
		}
	} else if err := t.V.Mkdir(p, 0o700); err != nil {
		return nil, err
	}
	if err := t.syncIDs(ctx, []string{dir.ID}, false); err != nil {
		return nil, err
	}
	return t.S.ByPath(p)
}

// Change is what POST /fp/item may change on an existing item.
type ItemChange struct {
	Parent  *string    `json:"parent,omitempty"`
	Name    *string    `json:"name,omitempty"`
	ModTime *time.Time `json:"modTime,omitempty"`
}

// Update renames, moves, trashes or restores an item. The ID stays.
func (t *Tree) Update(ctx context.Context, id string, c ItemChange) (*Record, error) {
	if id == RootID || id == TrashID {
		return nil, errors.New("the drive's top folder and the bin can't be changed")
	}
	cur, err := t.S.Get(id)
	if err != nil {
		return nil, err
	}
	parent := cur.Parent
	if c.Parent != nil && *c.Parent != "" {
		parent = *c.Parent
	}
	name := cur.Name
	if c.Name != nil {
		name = *c.Name
		if err := validName(name); err != nil {
			return nil, err
		}
	}
	switch {
	case parent == TrashID && cur.Parent != TrashID:
		if err := t.Trash(ctx, id); err != nil {
			return nil, err
		}
		return t.S.Get(id)
	case cur.Parent == TrashID && parent != TrashID:
		return t.restore(ctx, cur, parent, name)
	case cur.Parent == TrashID:
		return cur, nil // renaming inside the bin isn't supported; keep as is
	}

	t.mu.Lock()
	t.writeGen++ // a sync listing taken before this is stale
	defer t.mu.Unlock()
	if parent != cur.Parent || name != cur.Name {
		dir, err := t.parentDir(parent)
		if err != nil {
			return nil, err
		}
		if dir.ID == cur.ID || strings.HasPrefix(dir.Path+"/", cur.Path+"/") {
			return nil, errors.New("a folder can't go inside itself")
		}
		np := join(dir.Path, name)
		if _, err := t.V.Stat(np); err == nil && !strings.EqualFold(np, cur.Path) {
			return nil, ErrExists
		}
		if err := t.V.Rename(cur.Path, np); err != nil {
			return nil, err
		}
		err = t.S.db.Update(func(tx *bolt.Tx) error {
			r, err := getRecord(tx, id)
			if err != nil {
				return err
			}
			if err := unlink(tx, r); err != nil {
				return err
			}
			old := r.Path
			r.Parent, r.Name, r.Path = dir.ID, name, np
			if err := putRecord(tx, r, old); err != nil {
				return err
			}
			if r.Dir {
				if err := repath(tx, r); err != nil {
					return err
				}
			}
			return journal(tx, r.ID, false)
		})
		if err != nil {
			return nil, err
		}
		cur, err = t.S.Get(id)
		if err != nil {
			return nil, err
		}
	}
	if c.ModTime != nil && !cur.Dir && !c.ModTime.Equal(cur.ModTime) {
		if n, err := t.V.Stat(cur.Path); err == nil {
			_ = n.SetModTime(*c.ModTime)
		}
		if err := t.syncIDs(ctx, []string{cur.Parent}, false); err != nil {
			return nil, err
		}
	}
	return t.S.Get(id)
}

func removeTree(v *vfs.VFS, p string) error {
	n, err := v.Stat(p)
	if err != nil {
		return err
	}
	if !n.IsDir() {
		return n.Remove()
	}
	return n.RemoveAll()
}

// Trash moves an item to the Drive bin. It keeps its ID and shows in
// Finder's Trash; what was inside a folder comes back on restore.
func (t *Tree) Trash(ctx context.Context, id string) error {
	t.mu.Lock()
	t.writeGen++ // a sync listing taken before this is stale
	cur, err := t.S.Get(id)
	if err != nil {
		t.mu.Unlock()
		return err
	}
	if cur.Parent == TrashID {
		t.mu.Unlock()
		return nil
	}
	p := cur.Path
	err = t.S.db.Update(func(tx *bolt.Tx) error {
		r, err := getRecord(tx, id)
		if err != nil {
			return err
		}
		return toBin(tx, r, t.now())
	})
	if err == nil {
		t.tomb[p] = time.Now().Add(tombFor)
	}
	t.mu.Unlock()
	if err != nil {
		return err
	}
	// Drive work happens without mu: deleting a big folder is one network
	// call per item, and every Finder request needs mu.
	return t.removeRemote(p)
}

// tombFor is how long a deleted path stays hidden from listings while
// Drive catches up.
const tombFor = 2 * time.Minute

// removeRemote deletes p from the drive. If that fails, the tombstone is
// lifted so the next listing shows the item again (safer than losing it).
func (t *Tree) removeRemote(p string) error {
	err := removeTree(t.V, p)
	if err != nil && !errors.Is(err, vfs.ENOENT) {
		t.mu.Lock()
		delete(t.tomb, p)
		t.mu.Unlock()
		return err
	}
	return nil
}

// toBin moves a record under the bin, dropping what was inside it.
func toBin(tx *bolt.Tx, r *Record, when time.Time) error {
	if r.Dir {
		for _, kid := range childIDs(tx, r.ID) {
			if c, err := getRecord(tx, kid); err == nil {
				if err := remove(tx, c); err != nil {
					return err
				}
			}
		}
		_ = tx.Bucket(bKids).DeleteBucket([]byte(r.ID))
	}
	if err := unlink(tx, r); err != nil {
		return err
	}
	r.Parent, r.Path, r.Trashed = TrashID, "", when
	if err := putRecord(tx, r, ""); err != nil {
		return err
	}
	return journal(tx, r.ID, false)
}

// Delete removes an item. In the drive that means the Drive bin (as
// Recently Deleted always did); in the bin it means gone for good.
func (t *Tree) Delete(ctx context.Context, id, base string) error {
	cur, err := t.S.Get(id)
	if err != nil {
		return err
	}
	if base != "" && base != cur.ContentVersion && base != cur.MetaVersion {
		return ErrVersionChanged
	}
	if cur.Parent == TrashID {
		if t.opt.Bin == nil || cur.DriveID == "" {
			return errors.New("this item can't be deleted for good from here")
		}
		if err := t.opt.Bin.DeleteForever(ctx, cur.DriveID); err != nil {
			return err
		}
		t.mu.Lock()
		t.writeGen++ // a sync listing taken before this is stale
		defer t.mu.Unlock()
		return t.S.db.Update(func(tx *bolt.Tx) error {
			r, err := getRecord(tx, id)
			if err != nil {
				return nil
			}
			return remove(tx, r)
		})
	}
	t.mu.Lock()
	t.writeGen++ // a sync listing taken before this is stale
	p := cur.Path
	err = t.S.db.Update(func(tx *bolt.Tx) error {
		r, err := getRecord(tx, id)
		if err != nil {
			return nil
		}
		return remove(tx, r)
	})
	if err == nil {
		t.tomb[p] = time.Now().Add(tombFor)
	}
	t.mu.Unlock()
	if err != nil {
		return err
	}
	return t.removeRemote(p)
}

func (t *Tree) restore(ctx context.Context, cur *Record, parent, name string) (*Record, error) {
	if t.opt.Bin == nil || cur.DriveID == "" {
		return nil, errors.New("this item can't be restored from here")
	}
	if err := t.opt.Bin.Restore(ctx, cur.DriveID); err != nil {
		return nil, err
	}
	// Drive puts it back where it was. List the whole drive so the
	// record moves there with its ID (matched by Drive ID).
	if root, err := t.V.Root(); err == nil {
		root.ForgetAll()
	}
	if err := t.SyncAll(ctx); err != nil {
		return nil, err
	}
	r, err := t.S.Get(cur.ID)
	if err != nil {
		return nil, err
	}
	if r.Parent == TrashID {
		return r, nil
	}
	// Then move it to where Finder dropped it, if that's elsewhere.
	if r.Parent != parent || r.Name != name {
		return t.Update(ctx, r.ID, ItemChange{Parent: &parent, Name: &name})
	}
	return r, nil
}

// SyncBin brings the bin's items in step with the Drive bin.
func (t *Tree) SyncBin(ctx context.Context) error {
	if t.opt.Bin == nil {
		return nil
	}
	entries, err := t.opt.Bin.Entries(ctx)
	if err != nil {
		return err
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	now := t.now()
	return t.S.db.Update(func(tx *bolt.Tx) error {
		keep := map[string]bool{}
		for _, e := range entries {
			if e.DriveID == "" {
				continue
			}
			// Google reports no trash time for My Drive: keep the time
			// this Mac recorded, or first saw the item in the bin.
			known := !e.Trashed.IsZero()
			if id := tx.Bucket(bDrive).Get([]byte(e.DriveID)); id != nil {
				r, err := getRecord(tx, string(id))
				if err == nil {
					keep[r.ID] = true
					if !known {
						e.Trashed = r.Trashed
						if e.Trashed.IsZero() {
							e.Trashed = now
						}
					}
					if r.Parent != TrashID {
						if err := toBin(tx, r, e.Trashed); err != nil {
							return err
						}
						continue
					}
					if r.Name != e.Name || !r.Trashed.Equal(e.Trashed) {
						if err := unlink(tx, r); err != nil {
							return err
						}
						r.Name, r.Trashed = e.Name, e.Trashed
						if err := putRecord(tx, r, ""); err != nil {
							return err
						}
						if err := journal(tx, r.ID, false); err != nil {
							return err
						}
					}
					continue
				}
			}
			if !known {
				e.Trashed = now
			}
			r := &Record{ID: newID(), Parent: TrashID, Name: e.Name, Dir: e.Dir, Size: e.Size, ModTime: e.Trashed,
				DriveID: e.DriveID, Gen: 1, Trashed: e.Trashed}
			if err := putRecord(tx, r, ""); err != nil {
				return err
			}
			if err := journal(tx, r.ID, false); err != nil {
				return err
			}
			keep[r.ID] = true
		}
		for _, id := range childIDs(tx, TrashID) {
			if keep[id] {
				continue
			}
			if r, err := getRecord(tx, id); err == nil {
				if err := remove(tx, r); err != nil {
					return err
				}
			}
		}
		return nil
	})
}

// SetPinned sets Keep Downloaded on an item.
func (t *Tree) SetPinned(id string, keep bool) (*Record, error) {
	var out *Record
	err := t.S.db.Update(func(tx *bolt.Tx) error {
		r, err := getRecord(tx, id)
		if err != nil {
			return err
		}
		out = r
		if r.Pinned == keep {
			return nil
		}
		r.Pinned = keep
		if err := putRecord(tx, r, r.Path); err != nil {
			return err
		}
		return journal(tx, r.ID, false)
	})
	return out, err
}
