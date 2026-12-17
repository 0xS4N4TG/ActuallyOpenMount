package dropbox

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"golang.org/x/oauth2"
)

// api is a fake Dropbox: a token endpoint and the two account routes.
type api struct {
	*httptest.Server
	mu        sync.Mutex
	refreshes int
	forms     []url.Values
	space     bool
}

func newAPI(t *testing.T) *api {
	a := &api{space: true}
	a.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		a.mu.Lock()
		defer a.mu.Unlock()
		switch r.URL.Path {
		case "/oauth2/token":
			_ = r.ParseForm()
			a.forms = append(a.forms, r.PostForm)
			if r.PostForm.Get("refresh_token") != "refresh-1" || r.PostForm.Get("client_id") != "appkey" || r.PostForm.Get("client_secret") != "" {
				w.WriteHeader(400)
				_, _ = w.Write([]byte(`{"error":"invalid_grant"}`))
				return
			}
			a.refreshes++
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"access_token":"fresh","token_type":"bearer","expires_in":14400}`))
		case "/2/users/get_current_account", "/2/users/get_space_usage":
			if r.Header.Get("Authorization") != "Bearer fresh" && r.Header.Get("Authorization") != "Bearer good" {
				w.WriteHeader(401)
				return
			}
			// Dropbox wants no body and no content type on these routes.
			if r.Header.Get("Content-Type") != "" || r.ContentLength > 0 {
				w.WriteHeader(400)
				return
			}
			if strings.HasSuffix(r.URL.Path, "get_current_account") {
				_, _ = w.Write([]byte(`{"account_id":"dbid:AAA","email":"p@example.invalid","name":{"display_name":"P Person"}}`))
			} else if !a.space {
				w.WriteHeader(500)
			} else {
				_, _ = w.Write([]byte(`{"used":500,"allocation":{".tag":"individual","allocated":2000}}`))
			}
		default:
			w.WriteHeader(404)
		}
	}))
	t.Cleanup(a.Close)
	return a
}

func conf(a *api) *oauth2.Config {
	c := OAuthConfig("appkey", "")
	c.Endpoint.TokenURL = a.URL + "/oauth2/token"
	return c
}

func tokenJSON(access string, expiry time.Time) string {
	b, _ := json.Marshal(oauth2.Token{AccessToken: access, TokenType: "bearer", RefreshToken: "refresh-1", Expiry: expiry})
	return string(b)
}

func TestOAuthConfigIsAPublicAppClient(t *testing.T) {
	c := OAuthConfig("appkey", "http://localhost:8977/dropbox/callback")
	if c.ClientSecret != "" {
		t.Fatal("a public app has no secret")
	}
	if c.Endpoint.AuthURL != "https://www.dropbox.com/oauth2/authorize" || c.Endpoint.TokenURL != "https://api.dropboxapi.com/oauth2/token" {
		t.Fatalf("endpoints: %+v", c.Endpoint)
	}
	if len(MissingScopes(strings.Join(Scopes, " "))) != 0 {
		t.Fatal("all scopes granted but some reported missing")
	}
	if m := MissingScopes("files.content.read account_info.read"); len(m) != 3 {
		t.Fatalf("missing: %v", m)
	}
}

func TestAccountAndTokenRefresh(t *testing.T) {
	a := newAPI(t)
	var saved []string
	c, err := NewClient(conf(a), tokenJSON("stale", time.Now().Add(-time.Hour)), func(tok string) { saved = append(saved, tok) })
	if err != nil {
		t.Fatal(err)
	}
	c.SetBase(a.URL)
	acct, err := c.Account(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if acct.ID != "dbid:AAA" || acct.Email != "p@example.invalid" || acct.Name != "P Person" || acct.UsageBytes != 500 || acct.LimitBytes != 2000 {
		t.Fatalf("account: %+v", acct)
	}
	// The expired token was refreshed once, with the app key and no
	// secret, and the new token (still holding the refresh token) was saved.
	if a.refreshes != 1 {
		t.Fatalf("refreshes: %d", a.refreshes)
	}
	if len(saved) != 1 {
		t.Fatalf("saved %d tokens", len(saved))
	}
	var tok oauth2.Token
	if err := json.Unmarshal([]byte(saved[0]), &tok); err != nil || tok.AccessToken != "fresh" || tok.RefreshToken != "refresh-1" || !tok.Valid() {
		t.Fatalf("saved token: %+v %v", tok, err)
	}
	// A second call reuses the fresh token.
	if _, err := c.Account(context.Background()); err != nil || a.refreshes != 1 || len(saved) != 1 {
		t.Fatalf("second call: %v refreshes %d saved %d", err, a.refreshes, len(saved))
	}
}

func TestValidTokenIsNotRefreshedOrSaved(t *testing.T) {
	a := newAPI(t)
	saved := 0
	c, err := NewClient(conf(a), tokenJSON("good", time.Now().Add(time.Hour)), func(string) { saved++ })
	if err != nil {
		t.Fatal(err)
	}
	c.SetBase(a.URL)
	if _, err := c.Account(context.Background()); err != nil {
		t.Fatal(err)
	}
	if a.refreshes != 0 || saved != 0 {
		t.Fatalf("refreshes %d saved %d", a.refreshes, saved)
	}
}

func TestSpaceUsageIsOptional(t *testing.T) {
	a := newAPI(t)
	a.space = false
	c, _ := NewClient(conf(a), tokenJSON("good", time.Now().Add(time.Hour)), nil)
	c.SetBase(a.URL)
	acct, err := c.Account(context.Background())
	if err != nil || acct.ID == "" || acct.LimitBytes != 0 {
		t.Fatalf("account without usage: %+v %v", acct, err)
	}
}

func TestErrorsAreFriendlyAndKeepSecretsOut(t *testing.T) {
	a := newAPI(t)
	if _, err := NewClient(conf(a), `{"nope"`, nil); err == nil {
		t.Fatal("damaged token accepted")
	}
	if _, err := NewClient(conf(a), `{}`, nil); err == nil {
		t.Fatal("empty token accepted")
	}
	// A revoked refresh token.
	bad, _ := json.Marshal(oauth2.Token{AccessToken: "stale", RefreshToken: "revoked-secret", Expiry: time.Now().Add(-time.Hour)})
	c, _ := NewClient(conf(a), string(bad), nil)
	c.SetBase(a.URL)
	_, err := c.Account(context.Background())
	if err == nil || !strings.Contains(err.Error(), "Connect Dropbox again") {
		t.Fatalf("revoked: %v", err)
	}
	if strings.Contains(err.Error(), "revoked-secret") {
		t.Fatalf("error repeats the token: %v", err)
	}
	// A token Dropbox rejects.
	c, _ = NewClient(conf(a), tokenJSON("rejected", time.Now().Add(time.Hour)), nil)
	c.SetBase(a.URL)
	if _, err := c.Account(context.Background()); err == nil || !strings.Contains(err.Error(), "Connect Dropbox again") {
		t.Fatalf("rejected: %v", err)
	}
	// Redirects are not followed (a redirect could carry the token elsewhere).
	redirect := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "http://127.0.0.1:1/steal", http.StatusFound)
	}))
	defer redirect.Close()
	c, _ = NewClient(conf(a), tokenJSON("good", time.Now().Add(time.Hour)), nil)
	c.SetBase(redirect.URL)
	if _, err := c.Account(context.Background()); err == nil {
		t.Fatal("followed a redirect")
	}
}
