// Package engine is the long-running process behind the Mac app. The
// Swift app starts it, talks to it over HTTP on 127.0.0.1 with a random
// bearer token, and keeps the secrets (Google token, master key) in the
// Keychain. The engine holds them only in memory.
package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/auth"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/cloud"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/fp"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/gate"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/integrity"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/mount"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/storage"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/vault"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/walk"
	"github.com/rclone/rclone/vfs"
)

// Config is sent by the app on stdin when it starts the engine.
type Config struct {
	ClientID     string `json:"clientId"`
	ClientSecret string `json:"clientSecret"`
	SupportDir   string `json:"supportDir"` // ~/Library/Application Support/Sealdrive
	CacheDir     string `json:"cacheDir"`   // ~/Library/Caches/Sealdrive
	APIToken     string `json:"apiToken"`   // bearer token for the control API
	TopFolder    string `json:"topFolder"`  // folder in My Drive, default "Sealdrive"

	// Development only: keep "the cloud" in a local folder and skip the
	// OS mount. Never set by the app.
	LocalDir string `json:"localDir,omitempty"`
	NoMount  bool   `json:"noMount,omitempty"`
}

// Engine holds the session state.
type Engine struct {
	cfg Config
	ctl *gate.Controller

	mu       sync.Mutex
	token    string
	tokenGen int
	backend  *storage.Backend
	ops      cloud.Ops
	account  *cloud.Account
	vf       *vault.File
	flow     *auth.Flow
	stack    *storage.Stack
	mnt      *mount.Mount
	lastErr  string
	// trashIDs are the IDs the last Recently Deleted listing showed;
	// restore and delete-forever only accept those.
	trashIDs map[string]bool

	pinsMu sync.Mutex
	pins   map[string]bool

	idxMu   sync.Mutex
	idx     []SearchHit
	idxTime time.Time

	stopPins chan struct{}

	// man is the integrity manifest of the connected drive.
	man        *integrity.Manifest
	checkState string // "", "checking", "done"
	checkErr   string

	// File Provider item store and tree of the connected drive.
	fpStore  *fp.Store
	fpTree   *fp.Tree
	fpCancel context.CancelFunc
}

// New makes an engine.
func New(cfg Config) *Engine {
	return &Engine{cfg: cfg, ctl: gate.NewController(), pins: map[string]bool{}}
}

// Errors the API maps to status codes.
var (
	ErrNotSignedIn  = errors.New("not signed in to Google")
	ErrNoVault      = errors.New("this account has no Sealdrive yet")
	ErrNotConnected = errors.New("the drive isn't connected")
	// ErrOrphanData means Drive already holds encrypted files but this build
	// can't see the key for them, so a new key must not be made.
	ErrOrphanData = errors.New("this Google account already has encrypted Sealdrive files, but this build can't see their key. " +
		"Build Sealdrive with the same Google client as your other Mac (see docs/google-setup.md), then unlock with your password or recovery key")
	// ErrVaultMismatch means vault.json doesn't belong to the files in Drive.
	ErrVaultMismatch = errors.New("the key in Google Drive doesn't belong to the files in your Sealdrive folder. " +
		"Nothing was changed. If you have the key on another Mac or a recovery key, keep it safe")
	// ErrUploadsPending means signing out now would lose files not yet
	// uploaded.
	ErrUploadsPending = errors.New("some files are still uploading; wait for them to finish, then sign out")
)

func (e *Engine) newBackend(token string) *storage.Backend {
	b := &storage.Backend{
		ClientID: e.cfg.ClientID, ClientSecret: e.cfg.ClientSecret,
		TokenJSON: token, TopFolder: e.cfg.TopFolder, LocalDir: e.cfg.LocalDir,
	}
	b.OnToken = func(t string) {
		e.mu.Lock()
		e.token = t
		e.tokenGen++
		e.mu.Unlock()
	}
	return b
}

// ---- sign-in ----------------------------------------------------------

// StartSignIn begins Google sign-in and returns the URL to open.
func (e *Engine) StartSignIn() (string, error) {
	e.mu.Lock()
	if e.flow != nil {
		e.flow.Cancel()
	}
	e.mu.Unlock()
	if e.cfg.LocalDir != "" {
		return "", errors.New("sign-in is not used in local test mode")
	}
	f, err := auth.Start(e.cfg.ClientID, e.cfg.ClientSecret, 10*time.Minute)
	if err != nil {
		return "", err
	}
	e.mu.Lock()
	e.flow = f
	e.mu.Unlock()
	return f.URL, nil
}

// WaitSignIn waits for the browser step and opens the session.
func (e *Engine) WaitSignIn(ctx context.Context) (string, *cloud.Account, error) {
	e.mu.Lock()
	f := e.flow
	e.mu.Unlock()
	if f == nil {
		return "", nil, errors.New("sign-in wasn't started")
	}
	r := f.Wait(ctx)
	if r.Err != nil {
		return "", nil, r.Err
	}
	acct, err := e.OpenSession(ctx, r.TokenJSON)
	return r.TokenJSON, acct, err
}

// CancelSignIn stops a running sign-in.
func (e *Engine) CancelSignIn() {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.flow != nil {
		e.flow.Cancel()
		e.flow = nil
	}
}

// OpenSession starts a session from a saved Google token.
func (e *Engine) OpenSession(ctx context.Context, token string) (*cloud.Account, error) {
	var ops cloud.Ops
	if e.cfg.LocalDir != "" {
		ops = cloud.Local{}
	} else {
		d, err := cloud.NewDrive(context.Background(), e.cfg.ClientID, e.cfg.ClientSecret, token)
		if err != nil {
			return nil, err
		}
		ops = d
	}
	acct, err := ops.Account(ctx)
	if err != nil {
		return nil, fmt.Errorf("couldn't reach Google Drive: %w", err)
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	e.token, e.ops, e.account, e.vf = token, ops, acct, nil
	e.backend = e.newBackend(token)
	return acct, nil
}

// Token returns the current Google token (rclone may have refreshed it)
// and a counter that goes up on each refresh.
func (e *Engine) Token() (string, int) {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.token, e.tokenGen
}

// SignOut disconnects, forgets the session and removes the decrypted
// copies kept on this Mac (the cache and the list of offline files). It
// refuses while files are still waiting to upload, since those only exist
// in the cache.
func (e *Engine) SignOut() error {
	e.mu.Lock()
	st, vf := e.stack, e.vf
	e.mu.Unlock()
	if st != nil && st.PendingUploads() > 0 {
		return ErrUploadsPending
	}
	left, err := e.eject(2 * time.Minute)
	if left > 0 {
		return ErrUploadsPending
	}
	if vf != nil {
		if rmErr := e.removeLocalCopies(vf.VaultID); rmErr != nil && err == nil {
			err = rmErr
		}
	}
	e.mu.Lock()
	e.token, e.ops, e.account, e.backend, e.vf = "", nil, nil, nil, nil
	e.mu.Unlock()
	return err
}

// ErrStillConnected means a step needs the drive ejected first.
var ErrStillConnected = errors.New("eject the drive first")

// ClearCache deletes the decrypted copies kept on this Mac. The drive must
// be ejected, so nothing is open or waiting to upload. Offline folders stay
// marked and download again after the next connect.
func (e *Engine) ClearCache(ctx context.Context) error {
	if _, err := e.stackOrErr(); err == nil {
		return badRequest{ErrStillConnected}
	}
	vf, err := e.mustVault(ctx)
	if err != nil {
		return err
	}
	if e.cfg.CacheDir == "" || vf.VaultID == "" || strings.ContainsAny(vf.VaultID, "/\\") || vf.VaultID == "." || vf.VaultID == ".." {
		return nil
	}
	return os.RemoveAll(filepath.Join(e.cfg.CacheDir, vf.VaultID))
}

// removeLocalCopies deletes the decrypted cache and pin list for a vault.
func (e *Engine) removeLocalCopies(vaultID string) error {
	if vaultID == "" || strings.ContainsAny(vaultID, "/\\") || vaultID == "." || vaultID == ".." {
		return nil
	}
	var errs []error
	if e.cfg.CacheDir != "" {
		errs = append(errs, os.RemoveAll(filepath.Join(e.cfg.CacheDir, vaultID)))
	}
	for _, f := range []string{e.pinsFile(vaultID), e.itemsFile(vaultID)} {
		if err := os.Remove(f); err != nil && !errors.Is(err, os.ErrNotExist) {
			errs = append(errs, err)
		}
	}
	return errors.Join(errs...)
}

func (e *Engine) session() (*storage.Backend, cloud.Ops, *cloud.Account, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.backend == nil {
		return nil, nil, nil, ErrNotSignedIn
	}
	return e.backend, e.ops, e.account, nil
}

// ---- vault --------------------------------------------------------------

// VaultInfo says whether the account already has a Sealdrive.
type VaultInfo struct {
	Exists    bool      `json:"exists"`
	VaultID   string    `json:"vaultId,omitempty"`
	CreatedAt time.Time `json:"createdAt,omitzero"`
}

func (e *Engine) loadVault(ctx context.Context) (*vault.File, error) {
	b, _, _, err := e.session()
	if err != nil {
		return nil, err
	}
	e.mu.Lock()
	vf := e.vf
	e.mu.Unlock()
	if vf != nil {
		return vf, nil
	}
	base, err := b.AppData(ctx)
	if err != nil {
		return nil, err
	}
	vf, err = storage.ReadVault(ctx, base)
	if err != nil {
		return nil, err
	}
	e.mu.Lock()
	e.vf = vf
	e.mu.Unlock()
	return vf, nil
}

// saveVault writes vault.json. create refuses to replace an existing one.
// After a change (new password or recovery key) it deletes the earlier
// versions Drive keeps of the file, so the old password and recovery key
// can't open an old copy.
func (e *Engine) saveVault(ctx context.Context, vf *vault.File, create bool) error {
	b, ops, _, err := e.session()
	if err != nil {
		return err
	}
	base, err := b.AppData(ctx)
	if err != nil {
		return err
	}
	if err := storage.WriteVault(ctx, base, vf, create); err != nil {
		return err
	}
	e.mu.Lock()
	e.vf = vf
	e.mu.Unlock()
	if !create {
		if id := storage.VaultObjectID(ctx, base); id != "" {
			if err := ops.PruneRevisions(ctx, id); err != nil {
				return fmt.Errorf("the new key was saved, but older copies in Google Drive couldn't be removed: %w", err)
			}
		}
	}
	return nil
}

// checkMarker compares the plain marker next to the data with vault.json.
// With no marker it writes one when write is set.
func (e *Engine) checkMarker(ctx context.Context, vf *vault.File, write bool) error {
	b, _, _, err := e.session()
	if err != nil {
		return err
	}
	top, err := b.Top(ctx)
	if err != nil {
		return err
	}
	m, err := storage.ReadMarker(ctx, top)
	if err != nil {
		return err
	}
	if m == nil {
		if write {
			return storage.WriteMarker(ctx, top, vf.VaultID)
		}
		return nil
	}
	if m.VaultID != vf.VaultID {
		return ErrVaultMismatch
	}
	return nil
}

// Vault reports the account's vault.
func (e *Engine) Vault(ctx context.Context) (VaultInfo, error) {
	vf, err := e.loadVault(ctx)
	if err != nil || vf == nil {
		return VaultInfo{}, err
	}
	return VaultInfo{Exists: true, VaultID: vf.VaultID, CreatedAt: vf.CreatedAt}, nil
}

// Keys is what the app stores after setup or unlock.
type Keys struct {
	MasterKey   string `json:"masterKey"`
	RecoveryKey string `json:"recoveryKey,omitempty"` // shown once
	VaultID     string `json:"vaultId"`
}

// CreateVault sets up a new Sealdrive for this account.
func (e *Engine) CreateVault(ctx context.Context, password string) (*Keys, error) {
	_, _, acct, err := e.session()
	if err != nil {
		return nil, err
	}
	if vf, err := e.loadVault(ctx); err != nil {
		return nil, err
	} else if vf != nil {
		return nil, errors.New("this account already has a Sealdrive; unlock it instead")
	}
	// No vault.json. Make sure that really means a new user: if the data
	// folder or the marker is there, the key exists somewhere this build
	// can't see (usually a different Google client), and a new key would
	// leave those files unreadable.
	b, _, _, err := e.session()
	if err != nil {
		return nil, err
	}
	top, err := b.Top(ctx)
	if err != nil {
		return nil, err
	}
	if has, err := storage.HasData(ctx, top); err != nil {
		return nil, fmt.Errorf("couldn't check Google Drive for existing files: %w", err)
	} else if has {
		return nil, ErrOrphanData
	}
	if m, err := storage.ReadMarker(ctx, top); err != nil {
		return nil, err
	} else if m != nil {
		return nil, ErrOrphanData
	}
	if err := e.checkPassword(password); err != nil {
		return nil, err
	}
	master, rec := vault.NewMasterKey(), vault.NewRecoveryKey()
	vf, err := vault.New(master, rec, acct.UserID, password)
	if err != nil {
		return nil, err
	}
	if err := e.saveVault(ctx, vf, true); err != nil {
		if errors.Is(err, storage.ErrVaultExists) {
			return nil, errors.New("this account already has a Sealdrive; unlock it instead")
		}
		return nil, fmt.Errorf("couldn't save the key to Google Drive: %w", err)
	}
	if err := storage.WriteMarker(ctx, top, vf.VaultID); err != nil {
		e.setErr(fmt.Errorf("couldn't save %s: %w", storage.MarkerName, err))
	}
	return &Keys{MasterKey: master.String(), RecoveryKey: rec.String(), VaultID: vf.VaultID}, nil
}

func (e *Engine) mustVault(ctx context.Context) (*vault.File, error) {
	vf, err := e.loadVault(ctx)
	if err != nil {
		return nil, err
	}
	if vf == nil {
		return nil, ErrNoVault
	}
	return vf, nil
}

// Unlock opens the key with the password (a new Mac).
func (e *Engine) Unlock(ctx context.Context, password string) (*Keys, error) {
	vf, err := e.mustVault(ctx)
	if err != nil {
		return nil, err
	}
	m, err := vf.Unlock(password)
	if err != nil {
		return nil, err
	}
	return &Keys{MasterKey: m.String(), VaultID: vf.VaultID}, nil
}

// Recover opens the key with the recovery key and sets a new password.
func (e *Engine) Recover(ctx context.Context, recovery, newPassword string) (*Keys, error) {
	vf, err := e.mustVault(ctx)
	if err != nil {
		return nil, err
	}
	rec, err := vault.ParseRecoveryKey(recovery)
	if err != nil {
		return nil, err
	}
	m, err := vf.Recover(rec)
	if err != nil {
		return nil, err
	}
	if newPassword != "" {
		if err := e.checkPassword(newPassword); err != nil {
			return nil, err
		}
		nv := *vf
		if err := nv.ChangePassword(m, newPassword); err != nil {
			return nil, err
		}
		if err := e.saveVault(ctx, &nv, false); err != nil {
			return nil, err
		}
	}
	return &Keys{MasterKey: m.String(), VaultID: vf.VaultID}, nil
}

// passwordInputs are words about the person a guesser would try first.
func (e *Engine) passwordInputs() []string {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.account == nil {
		return nil
	}
	return []string{e.account.Email, e.account.Name}
}

// PasswordStrength scores a password for the setup screen's meter.
func (e *Engine) PasswordStrength(password string) vault.Strength {
	return vault.PasswordStrength(password, e.passwordInputs()...)
}

func (e *Engine) checkPassword(password string) error {
	return vault.CheckPassword(password, e.passwordInputs()...)
}

// CheckKey reports whether a stored master key still matches the vault.
func (e *Engine) CheckKey(ctx context.Context, masterKey string) error {
	vf, err := e.mustVault(ctx)
	if err != nil {
		return err
	}
	m, err := vault.ParseMasterKey(masterKey)
	if err != nil {
		return err
	}
	return vf.Check(m)
}

// ChangePassword sets a new password.
func (e *Engine) ChangePassword(ctx context.Context, masterKey, newPassword string) error {
	vf, err := e.mustVault(ctx)
	if err != nil {
		return err
	}
	m, err := vault.ParseMasterKey(masterKey)
	if err != nil {
		return err
	}
	if err := e.checkPassword(newPassword); err != nil {
		return err
	}
	nv := *vf
	if err := nv.ChangePassword(m, newPassword); err != nil {
		return err
	}
	return e.saveVault(ctx, &nv, false)
}

// NewRecoveryKey replaces the recovery key. The old one stops working: the
// earlier copies of vault.json that Drive keeps are deleted too. The master
// key itself stays the same.
func (e *Engine) NewRecoveryKey(ctx context.Context, masterKey string) (string, error) {
	vf, err := e.mustVault(ctx)
	if err != nil {
		return "", err
	}
	m, err := vault.ParseMasterKey(masterKey)
	if err != nil {
		return "", err
	}
	rec := vault.NewRecoveryKey()
	nv := *vf
	if err := nv.Reseal(m, rec); err != nil {
		return "", err
	}
	if err := e.saveVault(ctx, &nv, false); err != nil {
		return "", err
	}
	return rec.String(), nil
}

// ---- connect / eject ----------------------------------------------------

// ConnectOptions are the app's drive settings.
type ConnectOptions struct {
	MasterKey    string `json:"masterKey"`
	MountPoint   string `json:"mountPoint"`
	CacheMaxSize string `json:"cacheMaxSize"` // e.g. "20G"; "" = 10G
}

// Connect decrypts the drive and shows it in Finder.
func (e *Engine) Connect(ctx context.Context, o ConnectOptions) error {
	b, _, _, err := e.session()
	if err != nil {
		return err
	}
	vf, err := e.mustVault(ctx)
	if err != nil {
		return err
	}
	m, err := vault.ParseMasterKey(o.MasterKey)
	if err != nil {
		return err
	}
	if err := vf.Check(m); err != nil {
		return err
	}
	if err := e.checkMarker(ctx, vf, true); err != nil {
		return err
	}
	e.mu.Lock()
	already := e.stack != nil
	e.mu.Unlock()
	if already {
		return nil
	}
	size := fs.SizeSuffix(10 * fs.Gibi)
	if o.CacheMaxSize != "" {
		if err := size.Set(o.CacheMaxSize); err != nil {
			return fmt.Errorf("cache size: %w", err)
		}
	}
	man, err := e.openManifest(ctx, b, m, vf, false)
	if err != nil {
		return err
	}
	cacheDir := filepath.Join(e.cfg.CacheDir, vf.VaultID)
	st, err := storage.Open(context.Background(), b, m, e.ctl, storage.Options{CacheDir: cacheDir, CacheMaxSize: size, Tracker: man})
	if err != nil {
		return err
	}
	mount.SetUsedFunc(func(n vfs.Node) uint64 { return st.CachedBytes(n.Path()) })
	mnt, err := mount.Serve(context.Background(), st.VFS)
	if err != nil {
		st.Close(0)
		return err
	}
	// The File Provider extension shows the drive in Finder now; the NFS
	// mount only runs when a mount point is asked for.
	if !e.cfg.NoMount && o.MountPoint != "" {
		point, err := mount.CheckPoint(o.MountPoint)
		if err != nil {
			_ = mnt.Close()
			st.Close(0)
			return badRequest{err}
		}
		o.MountPoint = point
		if err := mnt.MountAt(o.MountPoint); err != nil {
			_ = mnt.Close()
			st.Close(0)
			return err
		}
	}
	e.mu.Lock()
	e.stack, e.mnt, e.lastErr = st, mnt, ""
	e.man, e.checkState, e.checkErr = man, "checking", ""
	e.stopPins = make(chan struct{})
	stop := e.stopPins
	e.mu.Unlock()
	man.Run()
	go e.checkIntegrity(man, st)
	if err := e.startFP(vf, st); err != nil {
		e.setErr(errors.New("couldn't open the Finder item list: " + err.Error()))
	}
	e.loadPins(vf.VaultID)
	go e.pinLoop(stop)
	return nil
}

// ---- integrity ----------------------------------------------------------

// ErrTampered means the signed list of files in Drive failed its check.
var ErrTampered = integrity.ErrTampered

func (e *Engine) writerID() string {
	p := filepath.Join(e.cfg.SupportDir, "mac-id")
	if b, err := os.ReadFile(p); err == nil && len(strings.TrimSpace(string(b))) == 16 {
		return strings.TrimSpace(string(b))
	}
	id := integrity.NewWriterID()
	_ = os.MkdirAll(e.cfg.SupportDir, 0o700)
	_ = os.WriteFile(p, []byte(id+"\n"), 0o600)
	return id
}

func (e *Engine) manifestOptions(ctx context.Context, b *storage.Backend, m vault.MasterKey, vf *vault.File) (integrity.Options, error) {
	base, err := b.AppData(ctx)
	if err != nil {
		return integrity.Options{}, err
	}
	fresh := false
	if top, err := b.Top(ctx); err == nil {
		has, err := storage.HasData(ctx, top)
		if err != nil {
			return integrity.Options{}, err
		}
		fresh = !has
	}
	return integrity.Options{
		Store:    storage.ManifestStore{F: base},
		Key:      m.ManifestKey(),
		VaultID:  vf.VaultID,
		StateDir: e.cfg.SupportDir,
		Writer:   e.writerID(),
		Fresh:    fresh,
	}, nil
}

func (e *Engine) openManifest(ctx context.Context, b *storage.Backend, m vault.MasterKey, vf *vault.File, reset bool) (*integrity.Manifest, error) {
	opt, err := e.manifestOptions(ctx, b, m, vf)
	if err != nil {
		return nil, err
	}
	if reset {
		return integrity.Reset(ctx, opt)
	}
	return integrity.Open(ctx, opt)
}

// checkIntegrity fills in files the manifest doesn't know yet (a drive
// from before it existed), then compares Drive's file list with it.
func (e *Engine) checkIntegrity(man *integrity.Manifest, st *storage.Stack) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Hour)
	defer cancel()
	err := man.Adopt(ctx, st.ListData, st.ReadHeader)
	if err == nil {
		err = man.Verify(ctx, st.ListData)
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.man != man {
		return
	}
	e.checkState = "done"
	if err != nil {
		e.checkErr = err.Error()
	}
}

// IntegrityProblem is a file that failed a check, by its real name.
type IntegrityProblem struct {
	Name string `json:"name"`
	Kind string `json:"kind"` // changed, unknown or missing
}

// IntegrityView is the integrity part of Status.
type IntegrityView struct {
	Checking bool               `json:"checking"`
	Problems []IntegrityProblem `json:"problems"`
	Error    string             `json:"error,omitempty"`
}

// TrustCurrentFiles starts a new manifest from what is in Drive now, after
// the person chose to keep the files Sealdrive warned about. The drive
// must be ejected.
func (e *Engine) TrustCurrentFiles(ctx context.Context, masterKey string) error {
	if _, err := e.stackOrErr(); err == nil {
		return badRequest{ErrStillConnected}
	}
	b, _, _, err := e.session()
	if err != nil {
		return err
	}
	vf, err := e.mustVault(ctx)
	if err != nil {
		return err
	}
	m, err := vault.ParseMasterKey(masterKey)
	if err != nil {
		return err
	}
	if err := vf.Check(m); err != nil {
		return err
	}
	_, err = e.openManifest(ctx, b, m, vf, true)
	return err
}

// Eject unmounts and closes the drive, letting uploads finish first.
func (e *Engine) Eject() error {
	_, err := e.eject(2 * time.Minute)
	return err
}

// eject returns how many uploads were still waiting when it stopped.
func (e *Engine) eject(wait time.Duration) (int, error) {
	e.stopFP()
	e.mu.Lock()
	st, mnt := e.stack, e.mnt
	e.stack, e.mnt = nil, nil
	if e.stopPins != nil {
		close(e.stopPins)
		e.stopPins = nil
	}
	e.mu.Unlock()
	var err error
	if mnt != nil {
		err = mnt.Close()
	}
	left := 0
	if st != nil {
		e.ctl.SetPaused(false)
		left = st.Close(wait)
	}
	e.mu.Lock()
	man := e.man
	e.man, e.checkState, e.checkErr = nil, "", ""
	e.mu.Unlock()
	if man != nil {
		if merr := man.Close(time.Minute); merr != nil && err == nil {
			err = fmt.Errorf("couldn't save the file list to Google Drive: %w", merr)
		}
	}
	return left, err
}

func (e *Engine) stackOrErr() (*storage.Stack, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.stack == nil {
		return nil, ErrNotConnected
	}
	return e.stack, nil
}

// ---- status -------------------------------------------------------------

// UploadView is one upload shown in the menu bar.
type UploadView struct {
	Name  string `json:"name"`
	Size  int64  `json:"size"`
	Done  int64  `json:"done"`
	Since string `json:"since"`
}

// Status is everything the menu bar and Drive tab show.
type Status struct {
	SignedIn       bool           `json:"signedIn"`
	Account        *cloud.Account `json:"account,omitempty"`
	HasVault       bool           `json:"hasVault"`
	VaultID        string         `json:"vaultId,omitempty"`
	Connected      bool           `json:"connected"`
	Mounted        bool           `json:"mounted"`
	MountPoint     string         `json:"mountPoint,omitempty"`
	Paused         bool           `json:"paused"`
	Uploads        []UploadView   `json:"uploads"`
	PendingUploads int            `json:"pendingUploads"`
	UploadBytes    int64          `json:"uploadBytes"`
	UploadDone     int64          `json:"uploadDone"`
	OnMacBytes     int64          `json:"onMacBytes"`
	TokenGen       int            `json:"tokenGen"`
	LastError      string         `json:"lastError,omitempty"`
	Integrity      *IntegrityView `json:"integrity,omitempty"`
	// FPAnchor changes whenever Finder has something new to show; the app
	// then signals the File Provider enumerator.
	FPAnchor string `json:"fpAnchor,omitempty"`
}

// Status returns the current state.
func (e *Engine) Status() Status {
	e.mu.Lock()
	s := Status{SignedIn: e.backend != nil, Account: e.account, TokenGen: e.tokenGen, LastError: e.lastErr, Uploads: []UploadView{}}
	if e.vf != nil {
		s.HasVault, s.VaultID = true, e.vf.VaultID
	}
	st, mnt, man := e.stack, e.mnt, e.man
	checking, checkErr := e.checkState == "checking", e.checkErr
	if e.fpStore != nil {
		s.FPAnchor = e.fpStore.Anchor()
	}
	e.mu.Unlock()
	if st != nil && man != nil {
		iv := &IntegrityView{Checking: checking, Problems: []IntegrityProblem{}, Error: checkErr}
		for _, p := range man.Problems() {
			iv.Problems = append(iv.Problems, IntegrityProblem{Name: st.DecryptPath(p.Remote), Kind: p.Kind})
		}
		if werr := man.LastError(); werr != nil && iv.Error == "" {
			iv.Error = werr.Error()
		}
		s.Integrity = iv
	}
	snap := e.ctl.Snapshot()
	s.Paused = snap.Paused
	if st != nil {
		s.Connected = true
		s.PendingUploads = st.PendingUploads()
		s.OnMacBytes = dirAllocated(st.CacheRoot())
		for _, u := range snap.Uploads {
			size := u.Size
			if d, err := st.Cipher.DecryptedSize(size); err == nil {
				size = d
			}
			s.Uploads = append(s.Uploads, UploadView{Name: st.DecryptPath(u.Remote), Size: size, Done: min(u.Done, size), Since: u.Started.Format(time.RFC3339)})
			s.UploadBytes += size
			s.UploadDone += min(u.Done, size)
		}
	}
	if mnt != nil {
		s.Mounted, s.MountPoint = mnt.Mounted(), mnt.Point
	}
	return s
}

// SetPaused pauses or resumes uploads.
func (e *Engine) SetPaused(p bool) { e.ctl.SetPaused(p) }

func dirAllocated(root string) int64 {
	var n int64
	_ = filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			n += int64(allocatedOf(p))
		}
		return nil
	})
	return n
}

// ---- files --------------------------------------------------------------

// FileInfo is a row in the Files tab.
type FileInfo struct {
	Name     string    `json:"name"`
	Path     string    `json:"path"`
	IsDir    bool      `json:"isDir"`
	Size     int64     `json:"size"`
	Modified time.Time `json:"modified"`
	OnMac    int64     `json:"onMac"`
	Offline  bool      `json:"offline"` // kept on this Mac
}

func clean(p string) string {
	p = path.Clean("/" + strings.TrimSpace(p))
	return strings.TrimPrefix(p, "/")
}

// List lists one folder.
func (e *Engine) List(p string) ([]FileInfo, error) {
	st, err := e.stackOrErr()
	if err != nil {
		return nil, err
	}
	p = clean(p)
	infos, err := st.VFS.ReadDir(p)
	if err != nil {
		return nil, err
	}
	out := make([]FileInfo, 0, len(infos))
	for _, fi := range infos {
		full := path.Join(p, fi.Name())
		f := FileInfo{Name: fi.Name(), Path: full, IsDir: fi.IsDir(), Size: fi.Size(), Modified: fi.ModTime(), Offline: e.isPinned(full)}
		if !fi.IsDir() {
			f.OnMac = int64(st.CachedBytes(full))
		}
		out = append(out, f)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].IsDir != out[j].IsDir {
			return out[i].IsDir
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out, nil
}

// Delete moves a file or folder to Recently Deleted.
func (e *Engine) Delete(p string) error {
	st, err := e.stackOrErr()
	if err != nil {
		return err
	}
	p = clean(p)
	if p == "" {
		return errors.New("can't delete the whole drive")
	}
	n, err := st.VFS.Stat(p)
	if err != nil {
		return err
	}
	if n.IsDir() {
		if err := removeAll(st.VFS, p); err != nil {
			return err
		}
	} else if err := st.VFS.Remove(p); err != nil {
		return err
	}
	e.invalidateIndex()
	e.fpResync(p)
	e.fpSyncBin()
	return nil
}

func removeAll(v *vfs.VFS, p string) error {
	infos, err := v.ReadDir(p)
	if err != nil {
		return err
	}
	for _, fi := range infos {
		c := path.Join(p, fi.Name())
		if fi.IsDir() {
			err = removeAll(v, c)
		} else {
			err = v.Remove(c)
		}
		if err != nil {
			return err
		}
	}
	return v.Remove(p)
}

// ---- search (Quick search) ---------------------------------------------

// SearchHit is a search result.
type SearchHit struct {
	Name  string `json:"name"`
	Path  string `json:"path"`
	IsDir bool   `json:"isDir"`
	Size  int64  `json:"size"`
}

func (e *Engine) invalidateIndex() {
	e.idxMu.Lock()
	e.idxTime = time.Time{}
	e.idxMu.Unlock()
}

func (e *Engine) index(ctx context.Context) ([]SearchHit, error) {
	e.idxMu.Lock()
	defer e.idxMu.Unlock()
	if time.Since(e.idxTime) < 2*time.Minute && e.idx != nil {
		return e.idx, nil
	}
	st, err := e.stackOrErr()
	if err != nil {
		return nil, err
	}
	var hits []SearchHit
	err = walk.ListR(ctx, st.Crypt, "", false, -1, walk.ListAll, func(entries fs.DirEntries) error {
		for _, en := range entries {
			h := SearchHit{Name: path.Base(en.Remote()), Path: en.Remote()}
			switch x := en.(type) {
			case fs.Directory:
				h.IsDir = true
			case fs.Object:
				h.Size = x.Size()
			}
			hits = append(hits, h)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	e.idx, e.idxTime = hits, time.Now()
	return hits, nil
}

// Search finds files and folders whose name contains q.
func (e *Engine) Search(ctx context.Context, q string, limit int) ([]SearchHit, error) {
	q = strings.ToLower(strings.TrimSpace(q))
	if q == "" {
		return []SearchHit{}, nil
	}
	all, err := e.index(ctx)
	if err != nil {
		return nil, err
	}
	type scored struct {
		h SearchHit
		s int
	}
	var res []scored
	for _, h := range all {
		n := strings.ToLower(h.Name)
		i := strings.Index(n, q)
		if i < 0 {
			continue
		}
		s := 2
		if i == 0 {
			s = 0
		} else if c := n[i-1]; c == ' ' || c == '-' || c == '_' || c == '.' {
			s = 1
		}
		res = append(res, scored{h, s})
	}
	sort.SliceStable(res, func(i, j int) bool {
		if res[i].s != res[j].s {
			return res[i].s < res[j].s
		}
		return len(res[i].h.Path) < len(res[j].h.Path)
	})
	out := make([]SearchHit, 0, min(limit, len(res)))
	for i := 0; i < len(res) && i < limit; i++ {
		out = append(out, res[i].h)
	}
	return out, nil
}

// ---- Recently Deleted ---------------------------------------------------

// DeletedItem is a row in Recently Deleted.
type DeletedItem struct {
	ID        string    `json:"id"`
	Name      string    `json:"name"`
	IsDir     bool      `json:"isDir"`
	Size      int64     `json:"size"`
	DeletedAt time.Time `json:"deletedAt"`
	ExpiresAt time.Time `json:"expiresAt"` // Google empties its trash after 30 days
}

// Trash lists Recently Deleted, newest first.
func (e *Engine) Trash(ctx context.Context) ([]DeletedItem, error) {
	_, ops, _, err := e.session()
	if err != nil {
		return nil, err
	}
	st, err := e.stackOrErr()
	if err != nil {
		return nil, err
	}
	items, err := ops.ListTrash(ctx)
	if err != nil {
		return nil, err
	}
	out := []DeletedItem{}
	for _, it := range items {
		var name string
		var derr error
		if it.IsFolder {
			name, derr = st.Cipher.DecryptDirName(it.Name)
		} else {
			name, derr = st.Cipher.DecryptFileName(it.Name)
		}
		if derr != nil {
			continue // not one of ours, or a different key
		}
		size := it.Size
		if !it.IsFolder {
			if d, err := st.Cipher.DecryptedSize(it.Size); err == nil {
				size = d
			}
		}
		out = append(out, DeletedItem{ID: it.ID, Name: name, IsDir: it.IsFolder, Size: size, DeletedAt: it.TrashedAt, ExpiresAt: it.TrashedAt.Add(30 * 24 * time.Hour)})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].DeletedAt.After(out[j].DeletedAt) })
	ids := make(map[string]bool, len(out))
	for _, it := range out {
		ids[it.ID] = true
	}
	e.mu.Lock()
	e.trashIDs = ids
	e.mu.Unlock()
	return out, nil
}

func (e *Engine) listedInTrash(id string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if !e.trashIDs[id] {
		return badRequest{errors.New("that item isn't in Recently Deleted; refresh the list and try again")}
	}
	return nil
}

func (e *Engine) setErr(err error) {
	e.mu.Lock()
	e.lastErr = err.Error()
	e.mu.Unlock()
}

// RestoreDeleted puts an item back where it was.
func (e *Engine) RestoreDeleted(ctx context.Context, id string) error {
	_, ops, _, err := e.session()
	if err != nil {
		return err
	}
	if err := e.listedInTrash(id); err != nil {
		return err
	}
	if err := ops.Restore(ctx, id); err != nil {
		return err
	}
	if st, err := e.stackOrErr(); err == nil {
		st.VFS.FlushDirCache()
	}
	e.invalidateIndex()
	e.fpSyncBin()
	e.fpResyncAll()
	return nil
}

// DeleteForever removes an item from Recently Deleted for good.
func (e *Engine) DeleteForever(ctx context.Context, id string) error {
	_, ops, _, err := e.session()
	if err != nil {
		return err
	}
	if err := e.listedInTrash(id); err != nil {
		return err
	}
	if err := ops.DeleteForever(ctx, id); err != nil {
		return err
	}
	e.mu.Lock()
	delete(e.trashIDs, id)
	e.mu.Unlock()
	e.fpSyncBin()
	return nil
}

// ---- versions -----------------------------------------------------------

// Version is one saved version of a file.
type Version struct {
	ID       string    `json:"id"`
	Modified time.Time `json:"modified"`
	Size     int64     `json:"size"`
	Current  bool      `json:"current"`
}

func (e *Engine) fileID(p string) (string, error) {
	st, err := e.stackOrErr()
	if err != nil {
		return "", err
	}
	n, err := st.VFS.Stat(clean(p))
	if err != nil {
		return "", err
	}
	if n.IsDir() {
		return "", errors.New("folders don't have versions")
	}
	o, ok := n.DirEntry().(fs.Object)
	if !ok || o == nil {
		return "", errors.New("this file hasn't finished uploading yet")
	}
	id, ok := o.(fs.IDer)
	if !ok || id.ID() == "" {
		return "", errors.New("versions are only kept in Google Drive")
	}
	return id.ID(), nil
}

// Versions lists a file's versions, newest first.
func (e *Engine) Versions(ctx context.Context, p string) ([]Version, error) {
	_, ops, _, err := e.session()
	if err != nil {
		return nil, err
	}
	st, err := e.stackOrErr()
	if err != nil {
		return nil, err
	}
	id, err := e.fileID(p)
	if err != nil {
		return nil, err
	}
	revs, err := ops.Revisions(ctx, id)
	if err != nil {
		return nil, err
	}
	out := []Version{}
	for i, r := range revs {
		size := r.Size
		if d, err := st.Cipher.DecryptedSize(r.Size); err == nil {
			size = d
		}
		out = append(out, Version{ID: r.ID, Modified: r.Modified, Size: size, Current: i == len(revs)-1})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Modified.After(out[j].Modified) })
	return out, nil
}

// RestoreVersion brings back an old version, either in place (the current
// one stays in the history) or as a copy next to the file.
func (e *Engine) RestoreVersion(ctx context.Context, p, revisionID string, asCopy bool) (string, error) {
	_, ops, _, err := e.session()
	if err != nil {
		return "", err
	}
	st, err := e.stackOrErr()
	if err != nil {
		return "", err
	}
	p = clean(p)
	id, err := e.fileID(p)
	if err != nil {
		return "", err
	}
	revs, err := ops.Revisions(ctx, id)
	if err != nil {
		return "", err
	}
	var when time.Time
	for _, r := range revs {
		if r.ID == revisionID {
			when = r.Modified
		}
	}
	if when.IsZero() {
		return "", errors.New("that version is gone")
	}
	rc, err := ops.OpenRevision(ctx, id, revisionID)
	if err != nil {
		return "", err
	}
	plain, err := st.Cipher.DecryptData(rc)
	if err != nil {
		rc.Close()
		return "", err
	}
	defer plain.Close()
	dst := p
	if asCopy {
		ext := path.Ext(p)
		dst = strings.TrimSuffix(p, ext) + " (" + when.Local().Format("2006-01-02 15.04") + ")" + ext
	}
	tmp := path.Join(path.Dir(p), ".sealdrive-restore-"+path.Base(p))
	h, err := st.VFS.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return "", err
	}
	if _, err := io.Copy(h, plain); err != nil {
		h.Close()
		_ = st.VFS.Remove(tmp)
		return "", err
	}
	if err := h.Close(); err != nil {
		return "", err
	}
	if err := st.VFS.Rename(tmp, dst); err != nil {
		return "", err
	}
	e.invalidateIndex()
	e.fpResync(dst)
	return dst, nil
}

// ---- Offline ("Kept on this Mac") --------------------------------------

func (e *Engine) pinsFile(vaultID string) string {
	return filepath.Join(e.cfg.SupportDir, "offline-"+vaultID+".json")
}

func (e *Engine) loadPins(vaultID string) {
	b, err := os.ReadFile(e.pinsFile(vaultID))
	pins := map[string]bool{}
	if err == nil {
		var list []string
		if json.Unmarshal(b, &list) == nil {
			for _, p := range list {
				pins[p] = true
			}
		}
	}
	e.pinsMu.Lock()
	e.pins = pins
	e.pinsMu.Unlock()
}

func (e *Engine) savePins() error {
	e.mu.Lock()
	vf := e.vf
	e.mu.Unlock()
	if vf == nil {
		return ErrNoVault
	}
	list := e.Offline()
	b, _ := json.MarshalIndent(list, "", "  ")
	if err := os.MkdirAll(e.cfg.SupportDir, 0o700); err != nil {
		return err
	}
	return os.WriteFile(e.pinsFile(vf.VaultID), b, 0o600)
}

func (e *Engine) isPinned(p string) bool {
	e.pinsMu.Lock()
	defer e.pinsMu.Unlock()
	for q := p; ; q = path.Dir(q) {
		if e.pins[q] {
			return true
		}
		if q == "." || q == "" || q == "/" {
			return false
		}
	}
}

// Offline lists folders and files kept on this Mac.
func (e *Engine) Offline() []string {
	e.pinsMu.Lock()
	defer e.pinsMu.Unlock()
	out := []string{}
	for p := range e.pins {
		out = append(out, p)
	}
	sort.Strings(out)
	return out
}

// SetOffline keeps (or stops keeping) a file or folder on this Mac.
func (e *Engine) SetOffline(p string, keep bool) error {
	st, err := e.stackOrErr()
	if err != nil {
		return err
	}
	p = clean(p)
	if _, err := st.VFS.Stat(p); err != nil {
		return err
	}
	e.pinsMu.Lock()
	if keep {
		e.pins[p] = true
	} else {
		delete(e.pins, p)
	}
	e.pinsMu.Unlock()
	if err := e.savePins(); err != nil {
		return err
	}
	if keep {
		go e.fetch(st, p)
	}
	return nil
}

// fetch reads every byte of p so it is in the cache.
func (e *Engine) fetch(st *storage.Stack, p string) {
	n, err := st.VFS.Stat(p)
	if err != nil {
		return
	}
	if n.IsDir() {
		infos, err := st.VFS.ReadDir(p)
		if err != nil {
			return
		}
		for _, fi := range infos {
			e.fetch(st, path.Join(p, fi.Name()))
		}
		return
	}
	if int64(st.CachedBytes(p)) >= n.Size() && n.Size() > 0 {
		// Already here; a short read keeps it fresh in the cache.
		if h, err := st.VFS.OpenFile(p, os.O_RDONLY, 0); err == nil {
			buf := make([]byte, 1)
			_, _ = h.Read(buf)
			_ = h.Close()
		}
		return
	}
	h, err := st.VFS.OpenFile(p, os.O_RDONLY, 0)
	if err != nil {
		return
	}
	_, _ = io.Copy(io.Discard, h)
	_ = h.Close()
}

func (e *Engine) pinLoop(stop chan struct{}) {
	t := time.NewTicker(20 * time.Minute)
	defer t.Stop()
	run := func() {
		st, err := e.stackOrErr()
		if err != nil {
			return
		}
		for _, p := range e.Offline() {
			e.fetch(st, p)
		}
	}
	run()
	for {
		select {
		case <-stop:
			return
		case <-t.C:
			run()
		}
	}
}
