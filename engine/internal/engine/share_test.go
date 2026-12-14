package engine

import (
	"archive/zip"
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/share"
)

// connectTest makes a connected local drive.
func connectTest(t *testing.T) (*Engine, client, Config) {
	t.Helper()
	e, c, cfg := newTestEngine(t)
	var keys Keys
	c.do("POST", "/vault/create", map[string]string{"password": "a good long password"}, &keys)
	if code := c.do("POST", "/drive/connect", map[string]string{"masterKey": keys.MasterKey}, nil); code != 200 {
		t.Fatalf("connect: %d", code)
	}
	t.Cleanup(func() { c.do("POST", "/drive/eject", nil, nil) })
	return e, c, cfg
}

func waitUploads(t *testing.T, c client) {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for {
		var s Status
		c.do("GET", "/status", nil, &s)
		if s.PendingUploads == 0 && len(s.Uploads) == 0 {
			return
		}
		if time.Now().After(deadline) {
			t.Fatal("upload didn't finish")
		}
		time.Sleep(200 * time.Millisecond)
	}
}

// waitShare polls GET /shares until the share leaves "preparing".
func waitShare(t *testing.T, c client, id string) ShareInfo {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for {
		var list []ShareInfo
		c.do("GET", "/shares", nil, &list)
		for _, s := range list {
			if s.ID == id && s.State != SharePreparing {
				return s
			}
		}
		if time.Now().After(deadline) {
			t.Fatalf("share %s stayed preparing: %+v", id, list)
		}
		time.Sleep(50 * time.Millisecond)
	}
}

// keyFromURL returns the copy's Drive ID and key from a link: an old link
// (driveID.key) holds the key; a link with server-side expiry
// (driveID.shareID.half) holds half, and the test's expiry service the rest.
func keyFromURL(t *testing.T, url string) (driveID string, key [share.KeySize]byte) {
	t.Helper()
	parts := strings.Split(url[strings.Index(url, "#")+1:], ".")
	half := func(s string) *[share.KeySize]byte {
		kb, err := base64.RawURLEncoding.DecodeString(s)
		if err != nil || len(kb) != share.KeySize {
			t.Fatalf("key in link: %v", err)
		}
		var k [share.KeySize]byte
		copy(k[:], kb)
		return &k
	}
	switch len(parts) {
	case 2:
		return parts[0], *half(parts[1])
	case 3:
		b, ok := testHalves.Load(parts[1])
		if !ok {
			t.Fatalf("the expiry service never got the half for %s", parts[1])
		}
		return parts[0], *share.Join(half(parts[2]), half(b.(string)))
	}
	t.Fatalf("link %q", url)
	return
}

// A share link opens a separate copy encrypted with its own key; the link
// comes back at once with the copy still "preparing", then the copy is
// uploaded and the share turns ready. The copy is gone after revoking,
// and the drive's real files are untouched.
func TestShareLinkRoundTripAndRevoke(t *testing.T) {
	e, c, cfg := connectTest(t)

	data := make([]byte, 300*1024+7)
	_, _ = rand.Read(data)
	if code, _, b := c.raw("PUT", "/fp/content?parent=root&name=report%20final.pdf", bytes.NewReader(data), nil); code != 200 {
		t.Fatalf("create: %d %s", code, b)
	}
	waitUploads(t, c)

	// Hold the background job so the "preparing" state can be seen.
	release := make(chan struct{})
	e.shareHold = func(string) { <-release }

	var sh ShareInfo
	if code := c.do("POST", "/share", map[string]any{"path": "report final.pdf", "hours": 24}, &sh); code != 200 {
		t.Fatalf("share: %d", code)
	}
	if sh.State != SharePreparing {
		t.Fatalf("a new share should be preparing, got %q", sh.State)
	}
	if !strings.HasPrefix(sh.URL, ShareBase+"#") || sh.Expires.Sub(sh.Created) != 24*time.Hour {
		t.Fatalf("share info: %+v", sh)
	}
	copyPath := filepath.Join(cfg.LocalDir, "Sealdrive", shareFolder, sh.ID+".sds")
	if _, err := os.Stat(copyPath); err == nil {
		t.Fatal("the copy exists before the job ran")
	}
	var list []ShareInfo
	c.do("GET", "/shares", nil, &list)
	if len(list) != 1 || list[0].State != SharePreparing {
		t.Fatalf("shares while preparing: %+v", list)
	}
	close(release)
	if got := waitShare(t, c, sh.ID); got.State != ShareReady || got.Error != "" {
		t.Fatalf("share after upload: %+v", got)
	}

	// The key is only in the fragment.
	_, key := keyFromURL(t, sh.URL)
	enc, err := os.ReadFile(copyPath)
	if err != nil {
		t.Fatalf("share copy not uploaded: %v", err)
	}
	if bytes.Contains(enc, []byte("report final")) {
		t.Fatal("file name visible in the share copy")
	}
	if !bytes.HasPrefix(enc, []byte("SDSHARE3")) {
		t.Fatal("a file share should be in the SDSHARE3 format")
	}
	if int64(len(enc)) != share.EncryptedSize("report final.pdf", int64(len(data))) {
		t.Fatalf("copy is %d bytes, EncryptedSize says %d", len(enc), share.EncryptedSize("report final.pdf", int64(len(data))))
	}
	var out bytes.Buffer
	m, err := share.Decrypt(&out, bytes.NewReader(enc), &key)
	if err != nil || m.Name != "report final.pdf" || !bytes.Equal(out.Bytes(), data) {
		t.Fatalf("decrypt copy: %v %+v", err, m)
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
	// Silly lifetimes are refused, and so is the whole drive.
	if code := c.do("POST", "/share", map[string]any{"path": "report final.pdf", "hours": 24 * 365}, nil); code == 200 {
		t.Fatal("a one-year link was accepted")
	}
	if code := c.do("POST", "/share", map[string]any{"path": "", "hours": 1}, nil); code == 200 {
		t.Fatal("the whole drive was shared")
	}
}

// A folder is shared as one zip, streamed in SDSHARE3 with no size in its meta.
func TestShareFolderAsZip(t *testing.T) {
	_, c, cfg := connectTest(t)

	files := map[string][]byte{
		"Trip/notes.txt":       []byte("pack the charger"),
		"Trip/photos/a.jpg":    make([]byte, 200*1024+3),
		"Trip/photos/b.jpg":    make([]byte, 5),
		"Trip/empty/.keep.txt": {},
	}
	_, _ = rand.Read(files["Trip/photos/a.jpg"])
	_, _ = rand.Read(files["Trip/photos/b.jpg"])
	if code := c.do("POST", "/fp/item", map[string]any{"parent": "root", "name": "Trip", "dir": true}, nil); code != 200 {
		t.Fatalf("mkdir: %d", code)
	}
	var trip, photos, empty struct{ ID string }
	c.do("POST", "/fp/item", map[string]any{"parent": "root", "name": "Trip", "dir": true}, &trip)
	c.do("POST", "/fp/item", map[string]any{"parent": trip.ID, "name": "photos", "dir": true}, &photos)
	c.do("POST", "/fp/item", map[string]any{"parent": trip.ID, "name": "empty", "dir": true}, &empty)
	parents := map[string]string{"Trip": trip.ID, "Trip/photos": photos.ID, "Trip/empty": empty.ID}
	for p, body := range files {
		dir, name := filepath.Split(p)
		if code, _, b := c.raw("PUT", "/fp/content?parent="+parents[strings.TrimSuffix(dir, "/")]+"&name="+name, bytes.NewReader(body), nil); code != 200 {
			t.Fatalf("create %s: %d %s", p, code, b)
		}
	}
	// Finder litter is left out of the zip.
	// (It is written, but the item store hides it, so the reply is a 404.)
	c.raw("PUT", "/fp/content?parent="+trip.ID+"&name=._notes.txt", strings.NewReader("junk"), nil)
	waitUploads(t, c)

	var sh ShareInfo
	if code := c.do("POST", "/share", map[string]any{"path": "Trip", "hours": 1}, &sh); code != 200 {
		t.Fatalf("share folder: %d", code)
	}
	if sh.Name != "Trip.zip" || !sh.Dir || sh.State != SharePreparing {
		t.Fatalf("share info: %+v", sh)
	}
	got := waitShare(t, c, sh.ID)
	if got.State != ShareReady || got.Size == 0 {
		t.Fatalf("folder share: %+v", got)
	}
	_, key := keyFromURL(t, sh.URL)
	enc, err := os.ReadFile(filepath.Join(cfg.LocalDir, "Sealdrive", shareFolder, sh.ID+".sds"))
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.HasPrefix(enc, []byte(share.Magic)) {
		t.Fatal("a folder share should be an SDSHARE3 copy")
	}
	var zipped bytes.Buffer
	m, err := share.Decrypt(&zipped, bytes.NewReader(enc), &key)
	if err != nil || m.Name != "Trip.zip" || !m.Stream || m.Mime != "application/zip" || m.Size != int64(zipped.Len()) || m.Size != got.Size {
		t.Fatalf("decrypt: %v %+v (got %d bytes, list says %d)", err, m, zipped.Len(), got.Size)
	}
	zr, err := zip.NewReader(bytes.NewReader(zipped.Bytes()), int64(zipped.Len()))
	if err != nil {
		t.Fatal(err)
	}
	seen := map[string][]byte{}
	for _, f := range zr.File {
		if f.Method != zip.Store {
			t.Errorf("%s is compressed (method %d)", f.Name, f.Method)
		}
		rc, _ := f.Open()
		var b bytes.Buffer
		_, _ = b.ReadFrom(rc)
		rc.Close()
		seen[f.Name] = b.Bytes()
	}
	for p, body := range files {
		if g, ok := seen[p]; !ok || !bytes.Equal(g, body) {
			t.Errorf("zip entry %s: present=%v", p, ok)
		}
	}
	if _, ok := seen["Trip/._notes.txt"]; ok {
		t.Error("AppleDouble litter went into the zip")
	}
	if _, ok := seen["Trip/empty/"]; !ok {
		t.Error("empty folder missing from the zip")
	}
}

// When the copy can't be made, the share turns failed and nothing is left
// in Drive.
func TestShareFailureCleansUp(t *testing.T) {
	_, c, cfg := connectTest(t)
	if code, _, b := c.raw("PUT", "/fp/content?parent=root&name=a.txt", strings.NewReader("hello"), nil); code != 200 {
		t.Fatalf("create: %d %s", code, b)
	}
	waitUploads(t, c)
	// A plain file where the shares folder should be: nothing can be put in.
	top := filepath.Join(cfg.LocalDir, "Sealdrive")
	if err := os.WriteFile(filepath.Join(top, shareFolder), []byte("in the way"), 0o600); err != nil {
		t.Fatal(err)
	}
	var sh ShareInfo
	if code := c.do("POST", "/share", map[string]any{"path": "a.txt"}, &sh); code != 200 || sh.State != SharePreparing {
		t.Fatalf("share: %d %+v", code, sh)
	}
	got := waitShare(t, c, sh.ID)
	if got.State != ShareFailed || got.Error == "" {
		t.Fatalf("a failed upload should fail the share: %+v", got)
	}
	if time.Until(got.Expires) > failedKeep+time.Minute {
		t.Fatalf("a failed share should be dropped soon: expires %v", got.Expires)
	}
}

// A share still preparing when the engine stopped is settled as failed on
// the next pass, and old links with no state count as ready.
func TestShareOrphansAndLegacy(t *testing.T) {
	e, c, _ := connectTest(t)
	now := time.Now().UTC()
	old := []ShareInfo{
		{ID: "orphan", Path: "x", Name: "x", DriveID: "orphan", URL: "u", Created: now, Expires: now.Add(time.Hour), State: SharePreparing},
		{ID: "legacy", Path: "y", Name: "y", DriveID: "legacy", URL: "u", Created: now, Expires: now.Add(time.Hour)},
	}
	b, _ := json.Marshal(old)
	p, _ := e.sharesFile()
	_ = os.MkdirAll(filepath.Dir(p), 0o700)
	if err := os.WriteFile(p, b, 0o600); err != nil {
		t.Fatal(err)
	}
	var list []ShareInfo
	c.do("GET", "/shares", nil, &list)
	states := map[string]string{}
	for _, s := range list {
		states[s.ID] = s.State
	}
	if states["legacy"] != ShareReady {
		t.Fatalf("a stored share with no state should be ready: %v", states)
	}
	e.expireShares(t.Context())
	c.do("GET", "/shares", nil, &list)
	states = map[string]string{}
	for _, s := range list {
		states[s.ID] = s.State
	}
	if states["orphan"] != ShareFailed || states["legacy"] != ShareReady {
		t.Fatalf("after the expiry pass: %v", states)
	}
}

// Revoking a link that is still being prepared stops it and leaves no copy.
func TestRevokeWhilePreparing(t *testing.T) {
	e, c, cfg := connectTest(t)
	if code, _, b := c.raw("PUT", "/fp/content?parent=root&name=a.txt", strings.NewReader("hello"), nil); code != 200 {
		t.Fatalf("create: %d %s", code, b)
	}
	waitUploads(t, c)
	release := make(chan struct{})
	e.shareHold = func(string) { <-release }
	var sh ShareInfo
	c.do("POST", "/share", map[string]any{"path": "a.txt"}, &sh)
	if code := c.do("POST", "/share/revoke", map[string]string{"id": sh.ID}, nil); code != 200 {
		t.Fatalf("revoke: %d", code)
	}
	close(release)
	deadline := time.Now().Add(5 * time.Second)
	for {
		sharesMu.Lock()
		running := len(e.shareJobs)
		sharesMu.Unlock()
		if running == 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("the job kept running")
		}
		time.Sleep(20 * time.Millisecond)
	}
	var list []ShareInfo
	c.do("GET", "/shares", nil, &list)
	if len(list) != 0 {
		t.Fatalf("shares: %+v", list)
	}
	if _, err := os.Stat(filepath.Join(cfg.LocalDir, "Sealdrive", shareFolder, sh.ID+".sds")); !os.IsNotExist(err) {
		t.Fatal("a copy was left after revoking")
	}
}
