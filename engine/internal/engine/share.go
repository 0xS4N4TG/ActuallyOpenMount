package engine

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"sort"
	"sync"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/share"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/object"
)

// ShareBase is the page that opens share links. The part after # (Drive
// file ID and key) never reaches any server. SEALDRIVE_SHARE_BASE
// overrides it, e.g. once the site moves to its own domain.
var ShareBase = func() string {
	if v := os.Getenv("SEALDRIVE_SHARE_BASE"); v != "" {
		return v
	}
	return "https://0xs4n4tg.github.io/ActuallyOpenMount/s"
}()

// shareFolder holds the share copies, next to the encrypted data in the
// Sealdrive folder of My Drive.
const shareFolder = "shares"

// ShareInfo is one active share link.
type ShareInfo struct {
	ID      string    `json:"id"`
	Path    string    `json:"path"`
	Name    string    `json:"name"`
	Size    int64     `json:"size"`
	DriveID string    `json:"driveID"`
	URL     string    `json:"url"`
	Created time.Time `json:"created"`
	Expires time.Time `json:"expires"`
}

var sharesMu sync.Mutex

func (e *Engine) sharesFile() (string, error) {
	e.mu.Lock()
	vf := e.vf
	e.mu.Unlock()
	if vf == nil {
		return "", ErrNoVault
	}
	return filepath.Join(e.cfg.SupportDir, "shares-"+vf.VaultID+".json"), nil
}

func (e *Engine) loadShares() ([]ShareInfo, error) {
	p, err := e.sharesFile()
	if err != nil {
		return nil, err
	}
	b, err := os.ReadFile(p)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var out []ShareInfo
	if err := json.Unmarshal(b, &out); err != nil {
		return nil, err
	}
	return out, nil
}

func (e *Engine) saveShares(list []ShareInfo) error {
	p, err := e.sharesFile()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(e.cfg.SupportDir, 0o700); err != nil {
		return err
	}
	b, _ := json.MarshalIndent(list, "", "  ")
	return os.WriteFile(p, b, 0o600)
}

// Share makes an expiring share link for the file at p. The key in the
// link opens only this one copy, never the rest of the drive.
func (e *Engine) Share(ctx context.Context, p string, ttl time.Duration) (*ShareInfo, error) {
	if ttl <= 0 || ttl > 90*24*time.Hour {
		return nil, errors.New("a share link can last from a few minutes up to 90 days")
	}
	st, err := e.stackOrErr()
	if err != nil {
		return nil, err
	}
	b, ops, _, err := e.session()
	if err != nil {
		return nil, err
	}
	p = clean(p)
	n, err := st.VFS.Stat(p)
	if err != nil {
		return nil, err
	}
	if n.IsDir() {
		return nil, errors.New("only files can be shared, not folders")
	}
	name, size := path.Base(p), n.Size()
	key, err := share.NewKey()
	if err != nil {
		return nil, err
	}
	var rid [16]byte
	if _, err := rand.Read(rid[:]); err != nil {
		return nil, err
	}
	id := hex.EncodeToString(rid[:])
	top, err := b.Top(ctx)
	if err != nil {
		return nil, err
	}

	h, err := st.VFS.OpenFile(p, os.O_RDONLY, 0)
	if err != nil {
		return nil, err
	}
	pr, pw := io.Pipe()
	go func() {
		err := share.Encrypt(pw, h, name, size, key)
		_ = h.Close()
		pw.CloseWithError(err)
	}()
	remote := shareFolder + "/" + id + ".sds"
	info := object.NewStaticObjectInfo(remote, time.Now(), share.EncryptedSize(name, size), true, nil, top)
	obj, err := top.Put(ctx, pr, info)
	_ = pr.CloseWithError(err)
	if err != nil {
		return nil, fmt.Errorf("upload the share copy: %w", err)
	}
	driveID := ""
	if ider, ok := obj.(fs.IDer); ok {
		driveID = ider.ID()
	}
	if driveID == "" && !b.IsLocal() {
		_ = obj.Remove(ctx)
		return nil, errors.New("Google Drive didn't return an ID for the share copy")
	}
	if err := ops.Publish(ctx, driveID); err != nil {
		_ = obj.Remove(ctx)
		return nil, fmt.Errorf("make the share copy viewable by link: %w", err)
	}
	now := time.Now().UTC()
	s := ShareInfo{
		ID: id, Path: p, Name: name, Size: size, DriveID: driveID,
		URL:     ShareBase + "#" + driveID + "." + base64.RawURLEncoding.EncodeToString(key[:]),
		Created: now, Expires: now.Add(ttl),
	}
	sharesMu.Lock()
	defer sharesMu.Unlock()
	list, err := e.loadShares()
	if err != nil {
		return nil, err
	}
	list = append(list, s)
	if err := e.saveShares(list); err != nil {
		return nil, err
	}
	return &s, nil
}

// Shares lists active share links, newest first. The stored URL holds the
// key, so it's returned only to the app over the token-protected API.
func (e *Engine) Shares() ([]ShareInfo, error) {
	sharesMu.Lock()
	defer sharesMu.Unlock()
	list, err := e.loadShares()
	if err != nil {
		return nil, err
	}
	sort.Slice(list, func(i, j int) bool { return list[i].Created.After(list[j].Created) })
	if list == nil {
		list = []ShareInfo{}
	}
	return list, nil
}

// RevokeShare deletes a link's copy for good, so the link stops working.
func (e *Engine) RevokeShare(ctx context.Context, id string) error {
	sharesMu.Lock()
	defer sharesMu.Unlock()
	list, err := e.loadShares()
	if err != nil {
		return err
	}
	keep := list[:0]
	var found *ShareInfo
	for i := range list {
		if list[i].ID == id {
			s := list[i]
			found = &s
			continue
		}
		keep = append(keep, list[i])
	}
	if found == nil {
		return errors.New("that share link doesn't exist")
	}
	if err := e.removeShareCopy(ctx, *found); err != nil {
		return err
	}
	return e.saveShares(keep)
}

func (e *Engine) removeShareCopy(ctx context.Context, s ShareInfo) error {
	b, ops, _, err := e.session()
	if err != nil {
		return err
	}
	if s.DriveID != "" && !b.IsLocal() {
		return ops.Remove(ctx, s.DriveID)
	}
	top, err := b.Top(ctx)
	if err != nil {
		return err
	}
	if o, err := top.NewObject(ctx, shareFolder+"/"+s.ID+".sds"); err == nil {
		return o.Remove(ctx)
	}
	return nil
}

// expireShares removes copies whose time is up. Runs while the drive is
// connected; a link that expired while the Mac was off goes on next start.
func (e *Engine) expireShares(ctx context.Context) {
	sharesMu.Lock()
	defer sharesMu.Unlock()
	list, err := e.loadShares()
	if err != nil || len(list) == 0 {
		return
	}
	now := time.Now()
	keep := list[:0]
	changed := false
	for _, s := range list {
		if now.After(s.Expires) {
			if err := e.removeShareCopy(ctx, s); err == nil {
				changed = true
				continue
			}
		}
		keep = append(keep, s)
	}
	if changed {
		_ = e.saveShares(keep)
	}
}

func (e *Engine) shareLoop(stop <-chan struct{}) {
	t := time.NewTicker(5 * time.Minute)
	defer t.Stop()
	for {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
		e.expireShares(ctx)
		cancel()
		select {
		case <-stop:
			return
		case <-t.C:
		}
	}
}
