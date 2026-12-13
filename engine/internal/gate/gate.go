// Package gate wraps an rclone backend so that uploads can be paused and
// watched. Sealdrive puts it between the encryption layer and Google
// Drive, so it sees encrypted names; callers decrypt names for display.
//
// While paused, new uploads wait before they start and running uploads
// stop reading their data. Downloads are never held.
package gate

import (
	"context"
	"io"
	"sort"
	"sync"
	"time"

	"github.com/rclone/rclone/fs"
)

// Upload is one upload the gate is carrying.
type Upload struct {
	Remote  string    `json:"remote"` // path as the backend sees it (encrypted)
	Size    int64     `json:"size"`   // -1 if unknown
	Done    int64     `json:"done"`
	Started time.Time `json:"started"`
}

// Controller holds the pause switch and the upload table. One controller
// can serve several gate Fs values.
type Controller struct {
	mu      sync.Mutex
	paused  bool
	resume  chan struct{} // closed when unpaused
	uploads map[*upload]struct{}
	// Totals since start.
	completed int64
	failed    int64
}

type upload struct {
	c *Controller
	Upload
}

// NewController makes an unpaused controller.
func NewController() *Controller {
	c := &Controller{uploads: map[*upload]struct{}{}, resume: make(chan struct{})}
	close(c.resume)
	return c
}

// SetPaused pauses or resumes uploads.
func (c *Controller) SetPaused(p bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if p == c.paused {
		return
	}
	c.paused = p
	if p {
		c.resume = make(chan struct{})
	} else {
		close(c.resume)
	}
}

// Paused reports whether uploads are paused.
func (c *Controller) Paused() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.paused
}

// wait blocks while paused.
func (c *Controller) wait(ctx context.Context) error {
	c.mu.Lock()
	ch := c.resume
	c.mu.Unlock()
	select {
	case <-ch:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

// Snapshot is the state shown in the menu bar.
type Snapshot struct {
	Paused    bool     `json:"paused"`
	Uploads   []Upload `json:"uploads"`
	BytesDone int64    `json:"bytesDone"`
	BytesAll  int64    `json:"bytesTotal"` // sum of known sizes
	Completed int64    `json:"completed"`
	Failed    int64    `json:"failed"`
}

// Snapshot returns the current uploads, oldest first.
func (c *Controller) Snapshot() Snapshot {
	c.mu.Lock()
	defer c.mu.Unlock()
	s := Snapshot{Paused: c.paused, Completed: c.completed, Failed: c.failed, Uploads: []Upload{}}
	for u := range c.uploads {
		s.Uploads = append(s.Uploads, u.Upload)
		s.BytesDone += u.Done
		if u.Size > 0 {
			s.BytesAll += u.Size
		}
	}
	sort.Slice(s.Uploads, func(i, j int) bool { return s.Uploads[i].Started.Before(s.Uploads[j].Started) })
	return s
}

func (c *Controller) start(remote string, size int64) *upload {
	u := &upload{c: c, Upload: Upload{Remote: remote, Size: size, Started: time.Now()}}
	c.mu.Lock()
	c.uploads[u] = struct{}{}
	c.mu.Unlock()
	return u
}

func (u *upload) finish(err error) {
	c := u.c
	c.mu.Lock()
	delete(c.uploads, u)
	if err != nil {
		c.failed++
	} else {
		c.completed++
	}
	c.mu.Unlock()
}

func (u *upload) add(n int) {
	u.c.mu.Lock()
	u.Done += int64(n)
	u.c.mu.Unlock()
}

// reader counts bytes and stops reading while paused.
type reader struct {
	ctx context.Context
	in  io.Reader
	u   *upload
}

func (r *reader) Read(p []byte) (int, error) {
	if err := r.u.c.wait(r.ctx); err != nil {
		return 0, err
	}
	n, err := r.in.Read(p)
	r.u.add(n)
	return n, err
}

// Fs is a pausable wrapper around another Fs.
type Fs struct {
	fs.Fs
	c        *Controller
	features *fs.Features
	wrapper  fs.Fs
}

// Wrap puts f behind controller c.
func Wrap(ctx context.Context, f fs.Fs, c *Controller) *Fs {
	g := &Fs{Fs: f, c: c}
	g.features = (&fs.Features{
		CanHaveEmptyDirectories: true,
		DuplicateFiles:          true,
		ReadMimeType:            true,
		WriteMimeType:           true,
		ReadMetadata:            true,
		WriteMetadata:           true,
		UserMetadata:            true,
		ReadDirMetadata:         true,
		WriteDirMetadata:        true,
		WriteDirSetModTime:      true,
		UserDirMetadata:         true,
		DirModTimeUpdatesOnWrite: true,
		PartialUploads:          true,
		BucketBased:             true,
		CaseInsensitive:         true,
		NoMultiThreading:        true,
		IsLocal:                 true,
		SlowModTime:             true,
		SlowHash:                true,
		ServerSideAcrossConfigs: true,
		FilterAware:             true,
		Overlay:                 true,
		ChunkWriterDoesntSeek:   true,
	}).Fill(ctx, g).Mask(ctx, f).WrapsFs(g, f)
	return g
}

// Controller returns the gate's controller.
func (g *Fs) Controller() *Controller { return g.c }

// Features returns the optional features of this Fs.
func (g *Fs) Features() *fs.Features { return g.features }

// UnWrap returns the wrapped Fs.
func (g *Fs) UnWrap() fs.Fs { return g.Fs }

// WrapFs returns the Fs that is wrapping this one.
func (g *Fs) WrapFs() fs.Fs { return g.wrapper }

// SetWrapper sets the Fs that is wrapping this one.
func (g *Fs) SetWrapper(w fs.Fs) { g.wrapper = w }

func (g *Fs) wrapObject(o fs.Object) fs.Object {
	if o == nil {
		return nil
	}
	if _, ok := o.(*Object); ok {
		return o
	}
	return &Object{Object: o, g: g}
}

func (g *Fs) wrapEntries(entries fs.DirEntries) fs.DirEntries {
	for i, e := range entries {
		if o, ok := e.(fs.Object); ok {
			entries[i] = g.wrapObject(o)
		}
	}
	return entries
}

// List lists a directory.
func (g *Fs) List(ctx context.Context, dir string) (fs.DirEntries, error) {
	entries, err := g.Fs.List(ctx, dir)
	return g.wrapEntries(entries), err
}

// ListR lists recursively.
func (g *Fs) ListR(ctx context.Context, dir string, callback fs.ListRCallback) error {
	do := g.Fs.Features().ListR
	return do(ctx, dir, func(entries fs.DirEntries) error {
		return callback(g.wrapEntries(entries))
	})
}

// NewObject finds an object.
func (g *Fs) NewObject(ctx context.Context, remote string) (fs.Object, error) {
	o, err := g.Fs.NewObject(ctx, remote)
	if err != nil {
		return nil, err
	}
	return g.wrapObject(o), nil
}

func (g *Fs) gated(ctx context.Context, in io.Reader, src fs.ObjectInfo, do func(io.Reader) (fs.Object, error)) (fs.Object, error) {
	if err := g.c.wait(ctx); err != nil {
		return nil, err
	}
	u := g.c.start(src.Remote(), src.Size())
	o, err := do(&reader{ctx: ctx, in: in, u: u})
	u.finish(err)
	if err != nil {
		return nil, err
	}
	return g.wrapObject(o), nil
}

// Put uploads a new object.
func (g *Fs) Put(ctx context.Context, in io.Reader, src fs.ObjectInfo, options ...fs.OpenOption) (fs.Object, error) {
	return g.gated(ctx, in, src, func(r io.Reader) (fs.Object, error) { return g.Fs.Put(ctx, r, src, options...) })
}

// PutStream uploads an object of unknown size.
func (g *Fs) PutStream(ctx context.Context, in io.Reader, src fs.ObjectInfo, options ...fs.OpenOption) (fs.Object, error) {
	do := g.Fs.Features().PutStream
	return g.gated(ctx, in, src, func(r io.Reader) (fs.Object, error) { return do(ctx, r, src, options...) })
}

// Copy copies on the server side.
func (g *Fs) Copy(ctx context.Context, src fs.Object, remote string) (fs.Object, error) {
	o, err := g.Fs.Features().Copy(ctx, unwrap(src), remote)
	return g.wrapObject(o), err
}

// Move moves on the server side.
func (g *Fs) Move(ctx context.Context, src fs.Object, remote string) (fs.Object, error) {
	o, err := g.Fs.Features().Move(ctx, unwrap(src), remote)
	return g.wrapObject(o), err
}

// DirMove moves a directory on the server side.
func (g *Fs) DirMove(ctx context.Context, src fs.Fs, srcRemote, dstRemote string) error {
	if s, ok := src.(*Fs); ok {
		src = s.Fs
	}
	return g.Fs.Features().DirMove(ctx, src, srcRemote, dstRemote)
}

// Purge deletes a directory and its contents.
func (g *Fs) Purge(ctx context.Context, dir string) error {
	return g.Fs.Features().Purge(ctx, dir)
}

// CleanUp empties the trash.
func (g *Fs) CleanUp(ctx context.Context) error { return g.Fs.Features().CleanUp(ctx) }

// About returns storage usage.
func (g *Fs) About(ctx context.Context) (*fs.Usage, error) { return g.Fs.Features().About(ctx) }

// ChangeNotify passes on change notifications.
func (g *Fs) ChangeNotify(ctx context.Context, fn func(string, fs.EntryType), poll <-chan time.Duration) {
	g.Fs.Features().ChangeNotify(ctx, fn, poll)
}

// DirCacheFlush flushes the directory cache.
func (g *Fs) DirCacheFlush() { g.Fs.Features().DirCacheFlush() }

// MergeDirs merges duplicate directories.
func (g *Fs) MergeDirs(ctx context.Context, dirs []fs.Directory) error {
	return g.Fs.Features().MergeDirs(ctx, dirs)
}

// PublicLink makes a public link.
func (g *Fs) PublicLink(ctx context.Context, remote string, expire fs.Duration, unlink bool) (string, error) {
	return g.Fs.Features().PublicLink(ctx, remote, expire, unlink)
}

// MkdirMetadata makes a directory with metadata.
func (g *Fs) MkdirMetadata(ctx context.Context, dir string, metadata fs.Metadata) (fs.Directory, error) {
	return g.Fs.Features().MkdirMetadata(ctx, dir, metadata)
}

// DirSetModTime sets a directory's modification time.
func (g *Fs) DirSetModTime(ctx context.Context, dir string, modTime time.Time) error {
	return g.Fs.Features().DirSetModTime(ctx, dir, modTime)
}

// Shutdown flushes the backend.
func (g *Fs) Shutdown(ctx context.Context) error { return g.Fs.Features().Shutdown(ctx) }

func unwrap(o fs.Object) fs.Object {
	if w, ok := o.(*Object); ok {
		return w.Object
	}
	return o
}

// Object wraps an object so that overwrites are gated too.
type Object struct {
	fs.Object
	g *Fs
}

// Fs returns the gate Fs.
func (o *Object) Fs() fs.Info { return o.g }

// UnWrap returns the wrapped object.
func (o *Object) UnWrap() fs.Object { return o.Object }

// Update overwrites the object.
func (o *Object) Update(ctx context.Context, in io.Reader, src fs.ObjectInfo, options ...fs.OpenOption) error {
	_, err := o.g.gated(ctx, in, src, func(r io.Reader) (fs.Object, error) {
		return o.Object, o.Object.Update(ctx, r, src, options...)
	})
	return err
}

// ID returns the backend's id for the object (the Drive file id).
func (o *Object) ID() string {
	if do, ok := o.Object.(fs.IDer); ok {
		return do.ID()
	}
	return ""
}

// MimeType returns the content type.
func (o *Object) MimeType(ctx context.Context) string {
	if do, ok := o.Object.(fs.MimeTyper); ok {
		return do.MimeType(ctx)
	}
	return ""
}

// Metadata returns the object's metadata.
func (o *Object) Metadata(ctx context.Context) (fs.Metadata, error) {
	if do, ok := o.Object.(fs.Metadataer); ok {
		return do.Metadata(ctx)
	}
	return nil, nil
}

// SetMetadata sets the object's metadata.
func (o *Object) SetMetadata(ctx context.Context, metadata fs.Metadata) error {
	if do, ok := o.Object.(fs.SetMetadataer); ok {
		return do.SetMetadata(ctx, metadata)
	}
	return fs.ErrorNotImplemented
}

// ParentID returns the id of the parent folder.
func (o *Object) ParentID() string {
	if do, ok := o.Object.(fs.ParentIDer); ok {
		return do.ParentID()
	}
	return ""
}

var (
	_ fs.Fs              = (*Fs)(nil)
	_ fs.PutStreamer     = (*Fs)(nil)
	_ fs.ListRer         = (*Fs)(nil)
	_ fs.UnWrapper       = (*Fs)(nil)
	_ fs.Wrapper         = (*Fs)(nil)
	_ fs.Object          = (*Object)(nil)
	_ fs.IDer            = (*Object)(nil)
	_ fs.ObjectUnWrapper = (*Object)(nil)
)
