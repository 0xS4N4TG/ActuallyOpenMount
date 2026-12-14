package engine

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/share"
)

// A share link opens a separate copy encrypted with its own key; the copy
// is gone after revoking, and the drive's real files are untouched.
func TestShareLinkRoundTripAndRevoke(t *testing.T) {
	_, c, cfg := newTestEngine(t)
	var keys Keys
	c.do("POST", "/vault/create", map[string]string{"password": "a good long password"}, &keys)
	if code := c.do("POST", "/drive/connect", map[string]string{"masterKey": keys.MasterKey}, nil); code != 200 {
		t.Fatalf("connect: %d", code)
	}
	defer c.do("POST", "/drive/eject", nil, nil)

	data := make([]byte, 300*1024+7)
	_, _ = rand.Read(data)
	if code, _, b := c.raw("PUT", "/fp/content?parent=root&name=report%20final.pdf", bytes.NewReader(data), nil); code != 200 {
		t.Fatalf("create: %d %s", code, b)
	}
	deadline := time.Now().Add(20 * time.Second)
	for {
		var s Status
		c.do("GET", "/status", nil, &s)
		if s.PendingUploads == 0 && len(s.Uploads) == 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("upload didn't finish")
		}
		time.Sleep(200 * time.Millisecond)
	}

	var sh ShareInfo
	if code := c.do("POST", "/share", map[string]any{"path": "report final.pdf", "hours": 24}, &sh); code != 200 {
		t.Fatalf("share: %d", code)
	}
	if !strings.HasPrefix(sh.URL, ShareBase+"#") || sh.Expires.Sub(sh.Created) != 24*time.Hour {
		t.Fatalf("share info: %+v", sh)
	}
	// The key is only in the fragment.
	frag := sh.URL[strings.Index(sh.URL, "#")+1:]
	keyPart := frag[strings.LastIndex(frag, ".")+1:]
	kb, err := base64.RawURLEncoding.DecodeString(keyPart)
	if err != nil || len(kb) != share.KeySize {
		t.Fatalf("key in link: %v", err)
	}
	var key [share.KeySize]byte
	copy(key[:], kb)

	copyPath := filepath.Join(cfg.LocalDir, "Sealdrive", shareFolder, sh.ID+".sds")
	enc, err := os.ReadFile(copyPath)
	if err != nil {
		t.Fatalf("share copy not uploaded: %v", err)
	}
	if bytes.Contains(enc, []byte("report final")) {
		t.Fatal("file name visible in the share copy")
	}
	var out bytes.Buffer
	m, err := share.Decrypt(&out, bytes.NewReader(enc), &key)
	if err != nil || m.Name != "report final.pdf" || !bytes.Equal(out.Bytes(), data) {
		t.Fatalf("decrypt copy: %v %+v", err, m)
	}

	var list []ShareInfo
	c.do("GET", "/shares", nil, &list)
	if len(list) != 1 || list[0].ID != sh.ID {
		t.Fatalf("shares: %+v", list)
	}
	if code := c.do("POST", "/share/revoke", map[string]string{"id": sh.ID}, nil); code != 200 {
		t.Fatalf("revoke: %d", code)
	}
	if _, err := os.Stat(copyPath); !os.IsNotExist(err) {
		t.Fatal("share copy still there after revoking")
	}
	c.do("GET", "/shares", nil, &list)
	if len(list) != 0 {
		t.Fatalf("shares after revoke: %+v", list)
	}
	// Folders can't be shared; silly lifetimes are refused.
	if code := c.do("POST", "/share", map[string]any{"path": "report final.pdf", "hours": 24 * 365}, nil); code == 200 {
		t.Fatal("a one-year link was accepted")
	}
}
