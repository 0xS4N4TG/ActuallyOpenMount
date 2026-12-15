package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/auth"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/cloud"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/r2"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/storage"
	"golang.org/x/oauth2"
)

type r2SignIn struct {
	flow    *auth.Flow
	session r2.Session
	backend *storage.Backend
	client  *r2.Client
}

func (e *Engine) startR2SignIn() (string, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.backend != nil || e.cfg.LocalDir != "" {
		return "", badRequest{errors.New("sign out before connecting a different storage provider")}
	}
	if e.flow != nil {
		e.flow.Cancel()
	}
	e.r2SignIn = nil
	f, err := auth.StartCloudflare(e.cfg.CloudflareClientID, e.cfg.CloudflareScopes, 10*time.Minute)
	if err != nil {
		return "", err
	}
	e.flow = f
	e.r2SignIn = &r2SignIn{flow: f}
	return f.URL, nil
}

func (e *Engine) newR2Backend(session *r2.Session) (*storage.Backend, *r2.Client) {
	b := &storage.Backend{TopFolder: e.cfg.TopFolder}
	conf := r2.OAuthConfig(e.cfg.CloudflareClientID, e.cfg.CloudflareScopes, "")
	client := r2.NewClient(conf, &session.Token, func(token oauth2.Token) {
		e.mu.Lock()
		defer e.mu.Unlock()
		session.Token = token
		if e.backend == b {
			raw, _ := json.Marshal(session)
			e.token = string(raw)
			e.tokenGen++
		}
	})
	return b, client
}

func (e *Engine) r2Accounts(ctx context.Context) ([]r2.Account, error) {
	e.mu.Lock()
	signIn := e.r2SignIn
	e.mu.Unlock()
	if signIn == nil {
		return nil, badRequest{errors.New("Cloudflare sign-in wasn't started")}
	}
	result := signIn.flow.Wait(ctx)
	if result.Err != nil {
		return nil, result.Err
	}
	var token oauth2.Token
	if err := json.Unmarshal([]byte(result.TokenJSON), &token); err != nil {
		return nil, err
	}

	e.mu.Lock()
	if e.r2SignIn != signIn {
		e.mu.Unlock()
		return nil, errors.New("Cloudflare sign-in was cancelled")
	}
	if signIn.backend == nil {
		signIn.session.Token = token
		signIn.backend, signIn.client = e.newR2Backend(&signIn.session)
	}
	client := signIn.client
	e.mu.Unlock()
	return client.Accounts(ctx)
}

func (e *Engine) pendingR2SignIn() (*r2SignIn, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.r2SignIn == nil || e.r2SignIn.backend == nil {
		return nil, badRequest{errors.New("finish signing in to Cloudflare first")}
	}
	return e.r2SignIn, nil
}

func (e *Engine) r2Buckets(ctx context.Context, account string) ([]string, error) {
	signIn, err := e.pendingR2SignIn()
	if err != nil {
		return nil, err
	}
	return signIn.client.Buckets(ctx, account)
}

func (e *Engine) selectR2Bucket(ctx context.Context, account r2.Account, bucket string) (string, *cloud.Account, error) {
	signIn, err := e.pendingR2SignIn()
	if err != nil {
		return "", nil, err
	}
	b := signIn.backend
	store, err := signIn.client.OpenBucket(ctx, account.ID, bucket)
	if err != nil {
		return "", nil, fmt.Errorf("couldn't open the R2 bucket: %w", err)
	}
	e.mu.Lock()
	if e.r2SignIn != signIn || e.backend != nil {
		e.mu.Unlock()
		store.Close()
		return "", nil, errors.New("Cloudflare sign-in is no longer active")
	}
	defer e.mu.Unlock()
	signIn.session.Account = account
	signIn.session.Bucket = bucket
	b.R2 = store
	acct := e.installR2Session(b, &signIn.session)
	e.r2SignIn, e.flow = nil, nil
	return e.token, acct, nil
}

func (e *Engine) openR2Session(ctx context.Context, raw string) (*cloud.Account, error) {
	if e.cfg.CloudflareClientID == "" || e.cfg.CloudflareScopes == "" {
		return nil, errors.New("this build has no Cloudflare OAuth client; see docs/cloudflare-setup.md")
	}
	var session r2.Session
	if err := json.Unmarshal([]byte(raw), &session); err != nil || session.Token.RefreshToken == "" {
		return nil, badRequest{errors.New("saved Cloudflare sign-in is damaged")}
	}
	e.mu.Lock()
	current := e.backend
	if current != nil {
		acct := e.account
		e.mu.Unlock()
		if current.R2 != nil && current.R2Account == session.Account.ID && current.R2Bucket == session.Bucket {
			return acct, nil
		}
		return nil, errors.New("sign out before connecting a different storage provider")
	}
	e.mu.Unlock()

	b, client := e.newR2Backend(&session)
	store, err := client.OpenBucket(ctx, session.Account.ID, session.Bucket)
	if err != nil {
		return nil, fmt.Errorf("couldn't open the R2 bucket: %w", err)
	}
	e.mu.Lock()
	if e.backend != nil {
		e.mu.Unlock()
		store.Close()
		return nil, badRequest{errors.New("sign out before connecting a different storage provider")}
	}
	defer e.mu.Unlock()
	b.R2 = store
	return e.installR2Session(b, &session), nil
}

// installR2Session is called with e.mu held after access to the bucket is verified.
func (e *Engine) installR2Session(b *storage.Backend, session *r2.Session) *cloud.Account {
	b.R2Account, b.R2Bucket = session.Account.ID, session.Bucket
	identity := "r2:" + b.R2Account + ":" + b.R2Bucket
	acct := &cloud.Account{UserID: identity, Name: session.Account.Name, Bucket: b.R2Bucket}
	raw, _ := json.Marshal(session)
	e.backend, e.ops, e.account, e.vf = b, r2AccountOps{account: acct}, acct, nil
	e.token = string(raw)
	e.tokenGen++
	return acct
}

// R2 has no bin or revision history. Keep the common account API available.
type r2AccountOps struct {
	cloud.Local
	account *cloud.Account
}

func (o r2AccountOps) Account(context.Context) (*cloud.Account, error) {
	return o.account, nil
}

// CloseCloudCredentials releases credentials after the drive has been ejected.
func (e *Engine) CloseCloudCredentials() {
	e.mu.Lock()
	b := e.backend
	e.mu.Unlock()
	if b != nil && b.R2 != nil {
		b.R2.Close()
	}
}
