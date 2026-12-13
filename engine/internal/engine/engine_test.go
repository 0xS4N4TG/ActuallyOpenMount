package engine

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/vault"
)

func init() {
	vault.DefaultKDF = vault.KDFParams{Time: 1, Memory: 8 * 1024, Threads: 1}
}

type client struct {
	t   *testing.T
	url string
	tok string
}

func (c client) do(method, path string, body any, out any) int {
	c.t.Helper()
	var buf bytes.Buffer
	if body != nil {
		_ = json.NewEncoder(&buf).Encode(body)
	}
	req, _ := http.NewRequest(method, c.url+path, &buf)
	req.Header.Set("Authorization", "Bearer "+c.tok)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		c.t.Fatal(err)
	}
	defer resp.Body.Close()
	if out != nil {
		_ = json.NewDecoder(resp.Body).Decode(out)
	}
	return resp.StatusCode
}

func TestEngineFlow(t *testing.T) {
	dir := t.TempDir()
	cfg := Config{
		APIToken:   "0123456789abcdef0123",
		SupportDir: filepath.Join(dir, "support"),
		CacheDir:   filepath.Join(dir, "cache"),
		LocalDir:   filepath.Join(dir, "cloud"),
		NoMount:    true,
	}
	e := New(cfg)
	srv := httptest.NewServer(e.Handler(func() {}))
	defer srv.Close()
	c := client{t, srv.URL, cfg.APIToken}

	// Auth is required.
	if code := (client{t, srv.URL, "wrong-token-wrong-token"}).do("GET", "/status", nil, nil); code != 401 {
		t.Fatalf("no auth: %d", code)
	}
	if code := c.do("GET", "/vault", nil, nil); code != 401 {
		t.Fatalf("vault before sign-in: %d", code)
	}
	if code := c.do("POST", "/session", map[string]string{"token": "{}"}, nil); code != 200 {
		t.Fatalf("session: %d", code)
	}
	var vi VaultInfo
	c.do("GET", "/vault", nil, &vi)
	if vi.Exists {
		t.Fatal("vault exists before setup")
	}
	var keys Keys
	if code := c.do("POST", "/vault/create", map[string]string{"password": "short"}, nil); code != 403 {
		t.Fatalf("weak password: %d", code)
	}
	if code := c.do("POST", "/vault/create", map[string]string{"password": "a good long password"}, &keys); code != 200 || keys.MasterKey == "" || keys.RecoveryKey == "" {
		t.Fatalf("create: %d %+v", code, keys)
	}

	// A "second Mac": fresh engine, same cloud, unlocks with the password.
	e2 := New(cfg)
	srv2 := httptest.NewServer(e2.Handler(func() {}))
	defer srv2.Close()
	c2 := client{t, srv2.URL, cfg.APIToken}
	c2.do("POST", "/session", map[string]string{"token": "{}"}, nil)
	if code := c2.do("POST", "/vault/unlock", map[string]string{"password": "wrong password here"}, nil); code != 403 {
		t.Fatalf("wrong password: %d", code)
	}
	var k2 Keys
	if code := c2.do("POST", "/vault/unlock", map[string]string{"password": "a good long password"}, &k2); code != 200 || k2.MasterKey != keys.MasterKey {
		t.Fatalf("unlock: %d", code)
	}
	// Forgotten password: recovery key, then a new password.
	var k3 Keys
	if code := c2.do("POST", "/vault/recover", map[string]string{"recoveryKey": strings.ToLower(keys.RecoveryKey), "newPassword": "another long password"}, &k3); code != 200 || k3.MasterKey != keys.MasterKey {
		t.Fatalf("recover: %d", code)
	}

	// Connect on the first Mac (it reloads the vault after the change).
	e.mu.Lock()
	e.vf = nil
	e.mu.Unlock()
	if code := c.do("POST", "/drive/connect", map[string]string{"masterKey": keys.MasterKey}, nil); code != 200 {
		t.Fatalf("connect: %d", code)
	}
	st, _ := e.stackOrErr()
	_ = st.VFS.MkdirAll("Projects/Film", 0o777)
	_ = st.VFS.WriteFile("Projects/Film/harbor-reel.mov", bytes.Repeat([]byte("x"), 200000), 0o666)
	_ = st.VFS.WriteFile("Projects/notes.txt", []byte("hi"), 0o666)
	deadline := time.Now().Add(20 * time.Second)
	for time.Now().Before(deadline) {
		var s Status
		c.do("GET", "/status", nil, &s)
		if s.Connected && s.PendingUploads == 0 && len(s.Uploads) == 0 {
			break
		}
		time.Sleep(200 * time.Millisecond)
	}

	var files []FileInfo
	if code := c.do("GET", "/files?path=Projects", nil, &files); code != 200 || len(files) != 2 || !files[0].IsDir {
		t.Fatalf("list: %d %+v", code, files)
	}
	var hits []SearchHit
	c.do("GET", "/search?q=reel", nil, &hits)
	if len(hits) != 1 || hits[0].Path != "Projects/Film/harbor-reel.mov" {
		t.Fatalf("search: %+v", hits)
	}
	if code := c.do("POST", "/offline", map[string]any{"path": "Projects/Film", "keep": true}, nil); code != 200 {
		t.Fatalf("offline: %d", code)
	}
	var off []string
	c.do("GET", "/offline", nil, &off)
	if len(off) != 1 {
		t.Fatalf("offline list: %v", off)
	}
	c.do("GET", "/files?path=Projects/Film", nil, &files)
	if !files[0].Offline {
		t.Fatal("pinned file not marked offline")
	}
	if code := c.do("POST", "/files/delete", map[string]string{"path": "Projects/notes.txt"}, nil); code != 200 {
		t.Fatalf("delete: %d", code)
	}
	c.do("GET", "/search?q=notes", nil, &hits)
	if len(hits) != 0 {
		t.Fatalf("deleted file still found: %+v", hits)
	}
	if code := c.do("POST", "/drive/connect", map[string]string{"masterKey": vault.NewMasterKey().String()}, nil); code != 403 {
		t.Fatalf("wrong key while connected: %d", code)
	}
	if code := c2.do("POST", "/drive/connect", map[string]string{"masterKey": vault.NewMasterKey().String()}, nil); code != 403 {
		t.Fatalf("wrong master key connect: %d", code)
	}
	if code := c.do("POST", "/drive/eject", nil, nil); code != 200 {
		t.Fatalf("eject: %d", code)
	}
}
