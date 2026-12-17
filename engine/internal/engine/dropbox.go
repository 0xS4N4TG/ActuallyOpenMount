package engine

import (
	"context"
	"errors"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/auth"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/cloud"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/dropbox"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/storage"
)

// startDropboxSignIn begins Dropbox sign-in and returns the URL to open.
func (e *Engine) startDropboxSignIn() (string, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.backend != nil || e.cfg.LocalDir != "" {
		return "", badRequest{errors.New("sign out before connecting a different storage provider")}
	}
	if e.flow != nil {
		e.flow.Cancel()
	}
	e.r2SignIn = nil
	f, err := auth.StartDropbox(e.cfg.DropboxAppKey, 10*time.Minute)
	if err != nil {
		return "", err
	}
	e.flow, e.flowProvider = f, storage.Dropbox
	return f.URL, nil
}

// waitDropboxSignIn waits for the browser step, then opens the session.
func (e *Engine) waitDropboxSignIn(ctx context.Context) (string, *cloud.Account, error) {
	e.mu.Lock()
	f := e.flow
	if e.flowProvider != storage.Dropbox {
		f = nil
	}
	e.mu.Unlock()
	if f == nil {
		return "", nil, errors.New("Dropbox sign-in wasn't started")
	}
	r := f.Wait(ctx)
	if r.Err != nil {
		return "", nil, r.Err
	}
	return e.openDropbox(ctx, r.TokenJSON)
}

// openDropboxSession restores a saved Dropbox sign-in.
func (e *Engine) openDropboxSession(ctx context.Context, token string) (*cloud.Account, error) {
	_, acct, err := e.openDropbox(ctx, token)
	return acct, err
}

// openDropbox checks the token with Dropbox, reads the account and starts
// the session. It returns the token to keep in the Keychain (Dropbox may
// have issued a new access token while checking).
func (e *Engine) openDropbox(ctx context.Context, token string) (string, *cloud.Account, error) {
	if e.cfg.DropboxAppKey == "" {
		return "", nil, errors.New("this build has no Dropbox app key; see docs/dropbox-setup.md")
	}
	e.mu.Lock()
	if e.backend != nil {
		defer e.mu.Unlock()
		if e.backend.Provider() == storage.Dropbox {
			return e.token, e.account, nil
		}
		return "", nil, badRequest{errors.New("sign out before connecting a different storage provider")}
	}
	e.mu.Unlock()

	latest := token
	conf := dropbox.OAuthConfig(e.cfg.DropboxAppKey, "")
	if base := e.cfg.dropboxAPIBase; base != "" {
		conf.Endpoint.TokenURL = base + "/oauth2/token"
	}
	client, err := dropbox.NewClient(conf, token, func(t string) { latest = t })
	if err != nil {
		return "", nil, badRequest{err}
	}
	client.SetBase(e.cfg.dropboxAPIBase)
	a, err := client.Account(ctx)
	if err != nil {
		return "", nil, err
	}
	acct := &cloud.Account{UserID: "dropbox:" + a.ID, Email: a.Email, Name: a.Name, UsageBytes: a.UsageBytes, LimitBytes: a.LimitBytes}

	b := &storage.Backend{TopFolder: e.cfg.TopFolder, DropboxAppKey: e.cfg.DropboxAppKey, TokenJSON: latest}
	b.OnToken = func(t string) {
		e.mu.Lock()
		defer e.mu.Unlock()
		if e.backend != b {
			return
		}
		e.token = t
		e.tokenGen++
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.backend != nil {
		return "", nil, badRequest{errors.New("sign out before connecting a different storage provider")}
	}
	e.backend, e.ops, e.account, e.vf = b, accountOps{account: acct, backend: b}, acct, nil
	e.token = latest
	e.tokenGen++
	e.flow, e.r2SignIn, e.flowProvider = nil, nil, ""
	return latest, acct, nil
}
