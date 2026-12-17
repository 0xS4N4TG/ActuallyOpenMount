package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"sort"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/backblaze"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/cloud"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/storage"
	"github.com/rclone/rclone/fs"
)

// B2Check is the answer to a key check.
type B2Check struct {
	// Buckets the key can use. Empty when the key may not list buckets;
	// the person then types the bucket name.
	Buckets []string `json:"buckets"`
	// Restricted is true when the key is limited to certain buckets.
	Restricted bool `json:"restricted"`
}

// authorizeB2 checks the pasted key with Backblaze and against what
// Lockling needs. The credentials are cleaned in place.
func (e *Engine) authorizeB2(ctx context.Context, c *backblaze.Credentials) (*backblaze.Info, error) {
	if err := c.Clean(); err != nil {
		return nil, badRequest{err}
	}
	info, err := backblaze.Authorize(ctx, e.cfg.b2Endpoint, c.KeyID, c.Key)
	if errors.Is(err, backblaze.ErrBadKey) {
		return nil, badRequest{err}
	}
	if err != nil {
		return nil, err
	}
	if err := info.Check(c.Bucket, e.topFolder()); err != nil {
		return nil, badRequest{err}
	}
	return info, nil
}

func (e *Engine) topFolder() string {
	if e.cfg.TopFolder == "" {
		return "Sealdrive"
	}
	return e.cfg.TopFolder
}

// checkB2Key says which buckets a pasted key can use.
func (e *Engine) checkB2Key(ctx context.Context, c backblaze.Credentials) (*B2Check, error) {
	c.Bucket = ""
	info, err := e.authorizeB2(ctx, &c)
	if err != nil {
		return nil, err
	}
	out := &B2Check{Buckets: []string{}, Restricted: info.Restricted()}
	if info.Restricted() {
		for _, b := range info.Buckets {
			out.Buckets = append(out.Buckets, b.Name)
		}
	} else if info.Has("listBuckets") {
		b := &storage.Backend{B2KeyID: c.KeyID, B2Key: c.Key, B2Endpoint: e.cfg.b2Endpoint}
		names, err := b.B2BucketNames(ctx)
		if err != nil {
			return nil, fmt.Errorf("couldn't list your buckets: %w", err)
		}
		out.Buckets = append(out.Buckets, names...)
	}
	sort.Strings(out.Buckets)
	return out, nil
}

// connectB2 verifies the key and bucket and starts the session. It returns
// the token to keep in the Keychain.
func (e *Engine) connectB2(ctx context.Context, c backblaze.Credentials) (string, *cloud.Account, error) {
	if c.Bucket == "" {
		return "", nil, badRequest{errors.New("choose a bucket")}
	}
	info, err := e.authorizeB2(ctx, &c)
	if err != nil {
		return "", nil, err
	}
	e.mu.Lock()
	if cur := e.backend; cur != nil {
		defer e.mu.Unlock()
		if cur.Provider() == storage.Backblaze && cur.B2KeyID == c.KeyID && cur.B2Bucket == c.Bucket {
			return e.token, e.account, nil
		}
		return "", nil, badRequest{errors.New("sign out before connecting a different storage provider")}
	}
	e.mu.Unlock()
	b := &storage.Backend{
		TopFolder: e.cfg.TopFolder,
		B2KeyID:   c.KeyID, B2Key: c.Key, B2Bucket: c.Bucket, B2Endpoint: e.cfg.b2Endpoint,
	}
	// Open the folder once, so a wrong bucket name fails here and not later.
	if _, err := b.Top(ctx); err != nil {
		if errors.Is(err, fs.ErrorDirNotFound) {
			return "", nil, badRequest{fmt.Errorf("Backblaze has no bucket named %q for this key", c.Bucket)}
		}
		return "", nil, fmt.Errorf("couldn't open the B2 bucket: %w", err)
	}
	raw, _ := json.Marshal(c)
	acct := &cloud.Account{UserID: "b2:" + info.AccountID + ":" + c.Bucket, Name: c.Bucket, Bucket: c.Bucket}

	e.mu.Lock()
	defer e.mu.Unlock()
	if e.backend != nil && e.backend.Provider() != storage.Backblaze {
		return "", nil, badRequest{errors.New("sign out before connecting a different storage provider")}
	}
	e.backend, e.ops, e.account, e.vf = b, accountOps{account: acct, backend: b}, acct, nil
	e.token = string(raw)
	e.tokenGen++
	e.flow, e.r2SignIn, e.flowProvider = nil, nil, ""
	e.tidyB2Once(b)
	return e.token, acct, nil
}

// openB2Session restores a saved B2 session.
func (e *Engine) openB2Session(ctx context.Context, raw string) (*cloud.Account, error) {
	var c backblaze.Credentials
	if err := json.Unmarshal([]byte(raw), &c); err != nil || c.KeyID == "" || c.Key == "" || c.Bucket == "" {
		return nil, badRequest{errors.New("saved Backblaze key is damaged")}
	}
	_, acct, err := e.connectB2(ctx, c)
	return acct, err
}

// tidyB2Once clears the old versions B2 keeps of replaced files, in the
// background and once per run of the engine. It is called with e.mu held.
func (e *Engine) tidyB2Once(b *storage.Backend) {
	if e.b2Tidied {
		return
	}
	e.b2Tidied = true
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Minute)
		defer cancel()
		// The top folder holds the data and the key file.
		f, err := b.Top(ctx)
		if err == nil {
			err = b.TidyB2(ctx, f)
		}
		if err != nil {
			log.Printf("b2: couldn't clear old file versions: %v", err)
		}
	}()
}
