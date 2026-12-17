package storage

import (
	"bytes"
	"context"
	"errors"
	"path"
	"time"

	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/object"
)

// dirMarker is a small empty file that keeps an empty folder alive in a
// store that has no real folders (Backblaze B2 only has file names).
const dirMarker = ".lockling-dir"

// markerFs gives a bucket store the empty folders Finder needs. A new
// folder gets a marker file; listings hide it. Folders that hold files
// need no marker.
type markerFs struct {
	fs.Fs
	features *fs.Features
}

func newMarkerFs(ctx context.Context, f fs.Fs) *markerFs {
	m := &markerFs{Fs: f}
	m.features = (&fs.Features{CanHaveEmptyDirectories: true}).Fill(ctx, m).Mask(ctx, f).WrapsFs(m, f)
	// The bucket's own recursive listing would show the markers.
	m.features.ListR = nil
	m.features.ListP = nil
	return m
}

// Features returns the wrapped store's features plus empty folders.
func (m *markerFs) Features() *fs.Features { return m.features }

// UnWrap returns the wrapped store.
func (m *markerFs) UnWrap() fs.Fs { return m.Fs }

// List lists a folder without its marker. A folder with only a marker
// exists and is empty.
func (m *markerFs) List(ctx context.Context, dir string) (fs.DirEntries, error) {
	entries, err := m.Fs.List(ctx, dir)
	if err != nil {
		return nil, err
	}
	exists := dir == ""
	out := entries[:0]
	for _, e := range entries {
		if o, ok := e.(fs.Object); ok && path.Base(o.Remote()) == dirMarker {
			exists = true
			continue
		}
		exists = true
		out = append(out, e)
	}
	if !exists {
		return nil, fs.ErrorDirNotFound
	}
	return out, nil
}

// Mkdir makes a folder by writing its marker.
func (m *markerFs) Mkdir(ctx context.Context, dir string) error {
	if dir == "" {
		return nil
	}
	name := path.Join(dir, dirMarker)
	if _, err := m.Fs.NewObject(ctx, name); err == nil {
		return nil
	} else if !errors.Is(err, fs.ErrorObjectNotFound) && !errors.Is(err, fs.ErrorDirNotFound) {
		return err
	}
	src := object.NewStaticObjectInfo(name, time.Now(), 0, true, nil, m.Fs)
	_, err := m.Fs.Put(ctx, bytes.NewReader(nil), src)
	return err
}

// Rmdir removes an empty folder.
func (m *markerFs) Rmdir(ctx context.Context, dir string) error {
	if dir == "" {
		return nil
	}
	entries, err := m.List(ctx, dir)
	if err != nil {
		return err
	}
	if len(entries) != 0 {
		return fs.ErrorDirectoryNotEmpty
	}
	o, err := m.Fs.NewObject(ctx, path.Join(dir, dirMarker))
	if errors.Is(err, fs.ErrorObjectNotFound) {
		return nil
	}
	if err != nil {
		return err
	}
	return o.Remove(ctx)
}

// Copy copies on the server side.
func (m *markerFs) Copy(ctx context.Context, src fs.Object, remote string) (fs.Object, error) {
	return m.Fs.Features().Copy(ctx, src, remote)
}

// Move moves on the server side.
func (m *markerFs) Move(ctx context.Context, src fs.Object, remote string) (fs.Object, error) {
	return m.Fs.Features().Move(ctx, src, remote)
}

// Purge deletes a folder with everything in it (markers too).
func (m *markerFs) Purge(ctx context.Context, dir string) error {
	return m.Fs.Features().Purge(ctx, dir)
}

// CleanUp removes old versions and unfinished uploads the store keeps.
func (m *markerFs) CleanUp(ctx context.Context) error {
	return m.Fs.Features().CleanUp(ctx)
}

var (
	_ fs.Copier     = (*markerFs)(nil)
	_ fs.Mover      = (*markerFs)(nil)
	_ fs.Purger     = (*markerFs)(nil)
	_ fs.CleanUpper = (*markerFs)(nil)
)
