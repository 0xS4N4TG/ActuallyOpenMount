package auth

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/dropbox"
	"golang.org/x/oauth2"
)

// tokenServer is a fake Dropbox token endpoint.
type tokenServer struct {
	*httptest.Server
	mu    sync.Mutex
	forms []url.Values
	reply string
}

func newTokenServer(t *testing.T, reply string) *tokenServer {
	ts := &tokenServer{reply: reply}
	ts.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = r.ParseForm()
		ts.mu.Lock()
		ts.forms = append(ts.forms, r.PostForm)
		ts.mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(ts.reply))
	}))
	t.Cleanup(ts.Close)
	return ts
}

func dropboxFlow(t *testing.T, ts *tokenServer) *Flow {
	t.Helper()
	f, err := start("Dropbox", "127.0.0.1:0", dropbox.CallbackHost, dropbox.CallbackPath, time.Minute, func(redirect string) *oauth2.Config {
		c := dropbox.OAuthConfig("appkey", redirect)
		c.Endpoint.TokenURL = ts.URL + "/oauth2/token"
		return c
	}, []oauth2.AuthCodeOption{oauth2.SetAuthURLParam("token_access_type", "offline")})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(f.Cancel)
	return f
}

// callback plays the browser: it follows the redirect Dropbox would send.
func callback(t *testing.T, f *Flow, query url.Values) (int, string) {
	t.Helper()
	u, _ := url.Parse(f.URL)
	redirect, _ := url.Parse(u.Query().Get("redirect_uri"))
	_, port, _ := net.SplitHostPort(redirect.Host)
	res, err := http.Get("http://127.0.0.1:" + port + redirect.Path + "?" + query.Encode())
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	var sb strings.Builder
	buf := make([]byte, 4096)
	for {
		n, err := res.Body.Read(buf)
		sb.Write(buf[:n])
		if err != nil {
			break
		}
	}
	return res.StatusCode, sb.String()
}

func stateOf(f *Flow) string {
	u, _ := url.Parse(f.URL)
	return u.Query().Get("state")
}

const allScopes = "files.metadata.read files.metadata.write files.content.read files.content.write account_info.read"

func TestDropboxSignInUsesPKCEAndNoSecret(t *testing.T) {
	ts := newTokenServer(t, `{"access_token":"ACCESS-SECRET","token_type":"bearer","refresh_token":"REFRESH-SECRET","expires_in":14400,"scope":"`+allScopes+`","account_id":"dbid:x"}`)
	f := dropboxFlow(t, ts)

	u, err := url.Parse(f.URL)
	if err != nil {
		t.Fatal(err)
	}
	q := u.Query()
	if u.Host != "www.dropbox.com" || u.Path != "/oauth2/authorize" {
		t.Fatalf("authorize URL: %s", f.URL)
	}
	if q.Get("client_id") != "appkey" || q.Get("response_type") != "code" || q.Get("token_access_type") != "offline" {
		t.Fatalf("authorize query: %v", q)
	}
	if q.Get("code_challenge_method") != "S256" || q.Get("code_challenge") == "" || q.Get("state") == "" {
		t.Fatalf("PKCE or state missing: %v", q)
	}
	for _, s := range dropbox.Scopes {
		if !strings.Contains(q.Get("scope"), s) {
			t.Errorf("scope %s not requested: %q", s, q.Get("scope"))
		}
	}
	if q.Has("client_secret") {
		t.Fatal("a secret is in the URL")
	}
	redirect, _ := url.Parse(q.Get("redirect_uri"))
	if redirect.Scheme != "http" || redirect.Hostname() != "localhost" || redirect.Path != "/dropbox/callback" || redirect.Port() == "" {
		t.Fatalf("redirect URI: %s", redirect)
	}

	// A callback with the wrong state is refused and does not end the flow.
	if code, _ := callback(t, f, url.Values{"code": {"c"}, "state": {"forged"}}); code != http.StatusBadRequest {
		t.Fatalf("forged state: %d", code)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	if r := f.Wait(ctx); r.Err == nil || r.TokenJSON != "" || r.Err != context.DeadlineExceeded {
		t.Fatalf("flow ended on a forged callback: %+v", r)
	}
	cancel()

	if code, page := callback(t, f, url.Values{"code": {"the-code"}, "state": {stateOf(f)}}); code != 200 || !strings.Contains(page, "signed in") {
		t.Fatalf("real callback: %d %s", code, page)
	}
	r := f.Wait(context.Background())
	if r.Err != nil {
		t.Fatal(r.Err)
	}
	var tok oauth2.Token
	if err := json.Unmarshal([]byte(r.TokenJSON), &tok); err != nil || tok.AccessToken != "ACCESS-SECRET" || tok.RefreshToken != "REFRESH-SECRET" {
		t.Fatalf("token: %+v %v", tok, err)
	}

	// The code was exchanged with the verifier whose hash was in the URL.
	ts.mu.Lock()
	defer ts.mu.Unlock()
	if len(ts.forms) != 1 {
		t.Fatalf("%d token requests", len(ts.forms))
	}
	form := ts.forms[0]
	sum := sha256.Sum256([]byte(form.Get("code_verifier")))
	if form.Get("grant_type") != "authorization_code" || form.Get("code") != "the-code" || form.Get("client_id") != "appkey" ||
		base64.RawURLEncoding.EncodeToString(sum[:]) != q.Get("code_challenge") {
		t.Fatalf("token request: %v", form)
	}
	if form.Get("client_secret") != "" {
		t.Fatalf("a secret was sent: %v", form)
	}
	if form.Get("redirect_uri") != q.Get("redirect_uri") {
		t.Fatalf("redirect URI changed between the two steps: %v", form)
	}
}

func TestDropboxSignInSecondCallbackIsRefused(t *testing.T) {
	ts := newTokenServer(t, `{"access_token":"ACCESS-SECRET","token_type":"bearer","refresh_token":"REFRESH-SECRET","scope":"`+allScopes+`"}`)
	f := dropboxFlow(t, ts)
	if code, _ := callback(t, f, url.Values{"code": {"c"}, "state": {stateOf(f)}}); code != 200 {
		t.Fatalf("first: %d", code)
	}
	// The listener closes after the first answer; a second try gets nothing.
	u, _ := url.Parse(f.URL)
	redirect, _ := url.Parse(u.Query().Get("redirect_uri"))
	_, port, _ := net.SplitHostPort(redirect.Host)
	time.Sleep(50 * time.Millisecond)
	if res, err := http.Get("http://127.0.0.1:" + port + redirect.Path + "?code=c&state=" + stateOf(f)); err == nil {
		defer res.Body.Close()
		if res.StatusCode == 200 {
			t.Fatal("a second callback was accepted")
		}
	}
	ts.mu.Lock()
	n := len(ts.forms)
	ts.mu.Unlock()
	if n != 1 {
		t.Fatalf("the code was exchanged %d times", n)
	}
}

func TestDropboxSignInFailures(t *testing.T) {
	cases := []struct {
		name, reply string
		query       url.Values
		want        string
	}{
		{"cancelled", `{}`, url.Values{"error": {"access_denied"}}, "cancelled"},
		{"no refresh token", `{"access_token":"ACCESS-SECRET","token_type":"bearer","scope":"` + allScopes + `"}`, url.Values{"code": {"c"}}, "no refresh token"},
		{"missing scope", `{"access_token":"ACCESS-SECRET","token_type":"bearer","refresh_token":"REFRESH-SECRET","scope":"files.content.read"}`, url.Values{"code": {"c"}}, "left out a permission"},
		{"bad code", `{"error":"invalid_grant"}`, url.Values{"code": {"c"}}, "couldn't finish"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			f := dropboxFlow(t, newTokenServer(t, c.reply))
			c.query.Set("state", stateOf(f))
			callback(t, f, c.query)
			r := f.Wait(context.Background())
			if r.Err == nil || !strings.Contains(r.Err.Error(), c.want) || r.TokenJSON != "" {
				t.Fatalf("result: %+v", r)
			}
			if strings.Contains(r.Err.Error(), "SECRET") {
				t.Fatalf("error leaks a token: %v", r.Err)
			}
		})
	}
}

func TestStartDropbox(t *testing.T) {
	if _, err := StartDropbox("", time.Minute); err == nil || !strings.Contains(err.Error(), "docs/dropbox-setup.md") {
		t.Fatalf("no app key: %v", err)
	}
	// The real port is fixed, so use any free one to check the URL.
	f, err := startDropbox("appkey", "127.0.0.1:0", time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Cancel()
	u, _ := url.Parse(f.URL)
	if u.Query().Get("token_access_type") != "offline" || u.Query().Get("client_id") != "appkey" {
		t.Fatalf("URL: %s", f.URL)
	}
	if dropbox.CallbackAddress != "127.0.0.1:8977" || dropbox.CallbackPath != "/dropbox/callback" {
		t.Fatalf("the redirect URI in docs/dropbox-setup.md is http://localhost:8977/dropbox/callback; callback is %s%s", dropbox.CallbackAddress, dropbox.CallbackPath)
	}
}
