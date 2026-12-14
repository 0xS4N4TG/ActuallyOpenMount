package engine

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/share"
)

// KeyAPI is the expiry service: a small Cloudflare Worker next to the share
// page. A share's key K is split into two halves, K = A xor B. The link
// carries A; the service holds B and the expiry time, and hands B out only
// until then, so a link stops working on time even when this Mac is off.
// SEALDRIVE_KEY_API overrides it (for testing against another host).
var KeyAPI = func() string {
	if v := os.Getenv("SEALDRIVE_KEY_API"); v != "" {
		return strings.TrimRight(v, "/")
	}
	return "https://actuallyopenmount.space/api"
}()

// keyAPITimeout bounds each call to the expiry service. Every link needs
// the service (there is no link without server-side expiry), so when it
// can't be reached sharing fails, and it must fail quickly: the service
// is one small request and answers in a few hundred milliseconds when it
// is up. A host that doesn't answer at all is given up on after
// keyAPIDial.
const (
	keyAPITimeout = 4 * time.Second
	keyAPIDial    = 2500 * time.Millisecond
)

var keyAPIClient = &http.Client{
	Timeout: keyAPITimeout,
	Transport: &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		DialContext:           (&net.Dialer{Timeout: keyAPIDial}).DialContext,
		TLSHandshakeTimeout:   keyAPIDial,
		ResponseHeaderTimeout: keyAPITimeout,
		MaxIdleConns:          2,
		IdleConnTimeout:       90 * time.Second,
	},
}

// ErrLinkService means the expiry service couldn't take a new link, so no
// link was made.
var ErrLinkService = errors.New("Couldn't reach the Lockling link service. Check your connection and try again.")

// registerHalf stores half (B) of share id's key with the expiry service.
// It returns the revoke token the Mac keeps, which only it can use to turn
// the entry off. Any failure means no link is made (see Share).
func registerHalf(ctx context.Context, id string, half *[share.KeySize]byte, expires time.Time) (string, error) {
	var tok [32]byte
	if _, err := rand.Read(tok[:]); err != nil {
		return "", err
	}
	sum := sha256.Sum256(tok[:])
	body, _ := json.Marshal(map[string]any{
		"id":         id,
		"half":       base64.RawURLEncoding.EncodeToString(half[:]),
		"expires":    expires.Unix(),
		"revokeHash": hex.EncodeToString(sum[:]),
	})
	code, err := keyAPICall(ctx, KeyAPI+"/k", body)
	if err != nil {
		return "", err
	}
	if code != http.StatusOK && code != http.StatusCreated {
		return "", fmt.Errorf("the expiry service answered %d", code)
	}
	return hex.EncodeToString(tok[:]), nil
}

// revokeHalf asks the expiry service to forget a share's half now. It is
// best effort: the entry lapses at its expiry time anyway. A 404 means it
// is already gone, which is what was wanted.
func revokeHalf(ctx context.Context, s ShareInfo) error {
	if !s.Escrow || s.RevokeToken == "" {
		return nil
	}
	body, _ := json.Marshal(map[string]string{"token": s.RevokeToken})
	code, err := keyAPICall(ctx, KeyAPI+"/k/"+s.ID+"/revoke", body)
	if err != nil {
		return err
	}
	if code != http.StatusNoContent && code != http.StatusOK && code != http.StatusNotFound {
		return fmt.Errorf("the expiry service answered %d", code)
	}
	return nil
}

func keyAPICall(ctx context.Context, url string, body []byte) (int, error) {
	ctx, cancel := context.WithTimeout(ctx, keyAPITimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(body))
	if err != nil {
		return 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := keyAPIClient.Do(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	return resp.StatusCode, nil
}
