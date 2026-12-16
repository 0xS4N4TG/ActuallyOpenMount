// Package dropbox signs in to Dropbox and reads the account. Dropbox's
// OAuth "code with PKCE" flow needs no client secret, so a build can ship
// with only the public app key. The file calls themselves go through
// rclone's dropbox backend.
package dropbox

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"golang.org/x/oauth2"
)

const (
	// CallbackAddress is where the sign-in page sends the browser back.
	// 8976 is Cloudflare's.
	CallbackAddress = "127.0.0.1:8977"
	CallbackPath    = "/dropbox/callback"
	// CallbackHost is the host name in the redirect URI. Dropbox's docs
	// allow http only for localhost, so the URI says localhost although
	// the listener is on 127.0.0.1.
	CallbackHost = "localhost"

	apiURL = "https://api.dropboxapi.com"
)

// Scopes Lockling asks for. The app is an "App folder" app, so these only
// reach Apps/<app name> in the person's Dropbox.
var Scopes = []string{
	"files.metadata.read",
	"files.metadata.write",
	"files.content.read",
	"files.content.write",
	"account_info.read",
}

// MissingScopes lists the needed scopes missing from a granted scope string.
func MissingScopes(granted string) []string {
	have := map[string]bool{}
	for _, s := range strings.Fields(granted) {
		have[s] = true
	}
	var miss []string
	for _, s := range Scopes {
		if !have[s] {
			miss = append(miss, s)
		}
	}
	return miss
}

// OAuthConfig returns the OAuth settings for a public app (no secret).
func OAuthConfig(appKey, redirect string) *oauth2.Config {
	return &oauth2.Config{
		ClientID:    appKey,
		RedirectURL: redirect,
		Scopes:      Scopes,
		Endpoint: oauth2.Endpoint{
			AuthURL:   "https://www.dropbox.com/oauth2/authorize",
			TokenURL:  apiURL + "/oauth2/token",
			AuthStyle: oauth2.AuthStyleInParams,
		},
	}
}

// Account is the signed-in Dropbox account.
type Account struct {
	ID         string
	Email      string
	Name       string
	UsageBytes int64
	LimitBytes int64
}

// Client reads account details with the person's token.
type Client struct {
	base string
	http *http.Client
}

// NewClient makes a client that refreshes the token itself. onToken is
// called with the new token JSON each time it changes.
func NewClient(conf *oauth2.Config, tokenJSON string, onToken func(tokenJSON string)) (*Client, error) {
	var tok oauth2.Token
	if err := json.Unmarshal([]byte(tokenJSON), &tok); err != nil || (tok.RefreshToken == "" && tok.AccessToken == "") {
		return nil, errors.New("saved Dropbox sign-in is damaged")
	}
	hc := &http.Client{Timeout: 30 * time.Second, CheckRedirect: refuseRedirect}
	ctx := context.WithValue(context.Background(), oauth2.HTTPClient, hc)
	initial := tok
	src := &savedSource{src: conf.TokenSource(ctx, &initial), last: &initial, save: onToken}
	return &Client{base: apiURL, http: &http.Client{
		Transport:     &oauth2.Transport{Source: oauth2.ReuseTokenSource(&initial, src)},
		CheckRedirect: refuseRedirect,
		Timeout:       30 * time.Second,
	}}, nil
}

// SetBase points the client at another server. Tests use it; the empty
// string keeps Dropbox.
func (c *Client) SetBase(url string) {
	if url != "" {
		c.base = url
	}
}

func refuseRedirect(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }

type savedSource struct {
	src  oauth2.TokenSource
	last *oauth2.Token
	save func(string)
}

// Token refreshes when needed and reports a changed token. ReuseTokenSource
// calls it one caller at a time.
func (s *savedSource) Token() (*oauth2.Token, error) {
	tok, err := s.src.Token()
	if err != nil {
		return nil, errors.New("Dropbox sign-in could not be refreshed. Connect Dropbox again")
	}
	if tok != s.last {
		s.last = tok
		if s.save != nil {
			raw, _ := json.Marshal(tok)
			s.save(string(raw))
		}
	}
	return tok, nil
}

func (c *Client) call(ctx context.Context, route string, out any) error {
	// These routes take no argument: Dropbox wants no body and no
	// Content-Type at all.
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.base+"/2/"+route, nil)
	if err != nil {
		return err
	}
	res, err := c.http.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		var re *oauth2.RetrieveError
		if errors.As(err, &re) || strings.Contains(err.Error(), "could not be refreshed") {
			return errors.New("Dropbox sign-in has expired. Connect Dropbox again")
		}
		return errors.New("couldn't reach Dropbox. Check your internet connection and try again")
	}
	defer res.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	switch {
	case res.StatusCode == http.StatusUnauthorized:
		return errors.New("Dropbox didn't accept the sign-in. Connect Dropbox again")
	case res.StatusCode == http.StatusForbidden || (res.StatusCode == http.StatusBadRequest && strings.Contains(string(body), "missing_scope")):
		return errors.New("Dropbox didn't give Lockling a permission it needs. Connect Dropbox again and accept all of them")
	case res.StatusCode != http.StatusOK:
		return fmt.Errorf("Dropbox answered with HTTP %d. Try again in a moment", res.StatusCode)
	}
	return json.Unmarshal(body, out)
}

// Account returns who is signed in and how much space they use.
func (c *Client) Account(ctx context.Context) (*Account, error) {
	var who struct {
		AccountID string `json:"account_id"`
		Email     string `json:"email"`
		Name      struct {
			Display string `json:"display_name"`
		} `json:"name"`
	}
	if err := c.call(ctx, "users/get_current_account", &who); err != nil {
		return nil, err
	}
	if who.AccountID == "" {
		return nil, errors.New("Dropbox did not return an account id")
	}
	a := &Account{ID: who.AccountID, Email: who.Email, Name: who.Name.Display}
	var space struct {
		Used       int64 `json:"used"`
		Allocation struct {
			Allocated int64 `json:"allocated"`
		} `json:"allocation"`
	}
	// The usage line is nice to have; sign-in works without it.
	if err := c.call(ctx, "users/get_space_usage", &space); err == nil {
		a.UsageBytes, a.LimitBytes = space.Used, space.Allocation.Allocated
	}
	return a, nil
}
