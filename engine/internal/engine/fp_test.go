package engine

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/fp"
)

func (c client) raw(method, path string, body io.Reader, hdr map[string]string) (int, http.Header, []byte) {
	c.t.Helper()
	req, _ := http.NewRequest(method, c.url+path, body)
	req.Header.Set("Authorization", "Bearer "+c.tok)
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		c.t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, resp.Header, b
}

func TestFileProviderAPI(t *testing.T) {
	_, c, cfg := newTestEngine(t)
	// Before connecting, the extension is told the drive isn't there.
	if code, _, b := c.raw("GET", "/fp/children?id=root", nil, nil); code != http.StatusServiceUnavailable || !strings.Contains(string(b), "notConnected") {
		t.Fatalf("not connected: %d %s", code, b)
	}
	var keys Keys
	c.do("POST", "/vault/create", map[string]string{"password": "a good long password"}, &keys)
	if code := c.do("POST", "/drive/connect", map[string]string{"masterKey": keys.MasterKey}, nil); code != 200 {
		t.Fatalf("connect: %d", code)
	}
	defer c.do("POST", "/drive/eject", nil, nil)

	data := make([]byte, 2*1024*1024+333)
	_, _ = rand.Read(data)
	// Create through the extension's API, as a Finder drop would.
	code, _, b := c.raw("PUT", "/fp/content?parent=root&name=clip.mov", bytes.NewReader(data), nil)
	if code != 200 {
		t.Fatalf("create: %d %s", code, b)
	}
	var made struct{ Item fp.Item }
	_ = json.Unmarshal(b, &made)
	// Wait for the upload so reads come back from "Drive" through the
	// encryption and integrity layers.
	deadline := time.Now().Add(20 * time.Second)
	for {
		var s Status
		c.do("GET", "/status", nil, &s)
		if s.Connected && s.PendingUploads == 0 && len(s.Uploads) == 0 && s.FPAnchor != "" {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("upload didn't finish")
		}
		time.Sleep(200 * time.Millisecond)
	}
	// Google only ever sees encrypted names.
	_ = filepath.WalkDir(cfg.LocalDir, func(p string, d os.DirEntry, err error) error {
		if strings.Contains(p, "clip") {
			t.Errorf("plain name in the cloud: %s", p)
		}
		return nil
	})
	code, _, b = c.raw("GET", "/fp/children?id=root", nil, nil)
	var pg struct{ Items []fp.Item }
	_ = json.Unmarshal(b, &pg)
	if code != 200 || len(pg.Items) != 1 || pg.Items[0].Name != "clip.mov" || pg.Items[0].ID != made.Item.ID || pg.Items[0].Size != int64(len(data)) {
		t.Fatalf("children: %d %s", code, b)
	}
	code, h, b := c.raw("GET", "/fp/content?id="+made.Item.ID, nil, map[string]string{"Range": "bytes=1048570-1048700"})
	if code != http.StatusPartialContent || !bytes.Equal(b, data[1048570:1048701]) {
		t.Fatalf("range: %d %d bytes %v", code, len(b), h)
	}
	// The extension finds the engine through fp-endpoint.json, owner-only.
	if err := WriteEndpoint(cfg.SupportDir, Endpoint{Port: 1, Token: cfg.APIToken, EngineGen: "g"}); err != nil {
		t.Fatal(err)
	}
	fi, err := os.Stat(filepath.Join(cfg.SupportDir, "fp-endpoint.json"))
	if err != nil || fi.Mode().Perm() != 0o600 {
		t.Fatalf("endpoint file: %v %v", fi, err)
	}
	RemoveEndpoint(cfg.SupportDir, Endpoint{Port: 1, Token: cfg.APIToken, EngineGen: "g"})
	if _, err := os.Stat(filepath.Join(cfg.SupportDir, "fp-endpoint.json")); !os.IsNotExist(err) {
		t.Fatal("endpoint file left behind")
	}
	// The Files tab and Finder agree: deleting in the app reaches the item list.
	if code := c.do("POST", "/files/delete", map[string]string{"path": "clip.mov"}, nil); code != 200 {
		t.Fatalf("delete: %d", code)
	}
	deadline = time.Now().Add(10 * time.Second)
	for {
		code, _, _ := c.raw("GET", "/fp/item?id="+made.Item.ID, nil, nil)
		if code == 404 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("deleted file still in the item list")
		}
		time.Sleep(100 * time.Millisecond)
	}
}
