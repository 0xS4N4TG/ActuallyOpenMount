package engine

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/share"
)

// fakeWorker stands in for the expiry service.
type fakeWorker struct {
	*httptest.Server
	mu      sync.Mutex
	rows    map[string]fakeRow
	status  int // when set, every call answers this
	revokes []string
}

type fakeRow struct {
	Half       string
	Expires    int64
	RevokeHash string
}

func newFakeWorker(t *testing.T) *fakeWorker {
	t.Helper()
	f := &fakeWorker{rows: map[string]fakeRow{}}
	f.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		if f.status != 0 {
			w.WriteHeader(f.status)
			return
		}
		switch {
		case r.Method == "POST" && r.URL.Path == "/api/k":
			var in struct {
				ID, Half   string
				Expires    int64
				RevokeHash string
			}
			if json.NewDecoder(r.Body).Decode(&in) != nil || len(in.ID) != 32 {
				w.WriteHeader(400)
				return
			}
			if _, dup := f.rows[in.ID]; dup {
				w.WriteHeader(409)
				return
			}
			f.rows[in.ID] = fakeRow{in.Half, in.Expires, in.RevokeHash}
			testHalves.Store(in.ID, in.Half)
			w.WriteHeader(201)
		case r.Method == "POST" && strings.HasPrefix(r.URL.Path, "/api/k/") && strings.HasSuffix(r.URL.Path, "/revoke"):
			id := strings.TrimSuffix(strings.TrimPrefix(r.URL.Path, "/api/k/"), "/revoke")
			var in struct{ Token string }
			_ = json.NewDecoder(r.Body).Decode(&in)
			row, ok := f.rows[id]
			raw, _ := hex.DecodeString(in.Token)
			sum := sha256.Sum256(raw)
			switch {
			case !ok:
				w.WriteHeader(404)
			case hex.EncodeToString(sum[:]) != row.RevokeHash:
				w.WriteHeader(403)
			default:
				delete(f.rows, id)
				f.revokes = append(f.revokes, id)
				w.WriteHeader(204)
			}
		default:
			w.WriteHeader(404)
		}
	}))
	t.Cleanup(f.Close)
	old := KeyAPI
	KeyAPI = f.URL + "/api"
	t.Cleanup(func() { KeyAPI = old })
	return f
}

func (f *fakeWorker) revoked() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.revokes...)
}

func (f *fakeWorker) row(id string) (fakeRow, bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	r, ok := f.rows[id]
	return r, ok
}

// sharePlain makes a file in the drive, shares it and waits for the copy.
func shareOne(t *testing.T, c client, ttlHours float64) ShareInfo {
	t.Helper()
	if code, _, b := c.raw("PUT", "/fp/content?parent=root&name=esc.txt", strings.NewReader("hello escrow"), nil); code != 200 {
		t.Fatalf("create: %d %s", code, b)
	}
	waitUploads(t, c)
	var sh ShareInfo
	if code := c.do("POST", "/share", map[string]any{"path": "esc.txt", "hours": ttlHours}, &sh); code != 200 {
		t.Fatalf("share: %d", code)
	}
	return sh
}

// opensWith checks the share copy decrypts with key.
func opensWith(t *testing.T, cfg Config, sh ShareInfo, key *[share.KeySize]byte) {
	t.Helper()
	enc, err := os.ReadFile(filepath.Join(cfg.LocalDir, "Sealdrive", shareFolder, sh.ID+".sds"))
	if err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	if m, err := share.Decrypt(&out, bytes.NewReader(enc), key); err != nil || m.Name != "esc.txt" || out.String() != "hello escrow" {
		t.Fatalf("copy doesn't open with the key: %v", err)
	}
}

func b64key(t *testing.T, s string) *[share.KeySize]byte {
	t.Helper()
	b, err := base64.RawURLEncoding.DecodeString(s)
	if err != nil || len(b) != share.KeySize {
		t.Fatalf("bad key %q: %v", s, err)
	}
	var k [share.KeySize]byte
	copy(k[:], b)
	return &k
}

// With the service up, the link is v2: it holds only half of the key, the
// service holds the other half, and the two together open the copy. Turning
// the link off revokes the entry.
func TestShareEscrowRegisterAndRevoke(t *testing.T) {
	fw := newFakeWorker(t)
	_, c, cfg := connectTest(t)
	sh := shareOne(t, c, 24)
	waitShare(t, c, sh.ID)

	if !sh.Escrow || sh.RevokeToken != "" {
		t.Fatalf("share info: escrow=%v token=%q (the token must stay on the Mac)", sh.Escrow, sh.RevokeToken)
	}
	frag := sh.URL[strings.Index(sh.URL, "#")+1:]
	parts := strings.Split(frag, ".")
	if len(parts) != 3 || parts[0] != sh.DriveID || parts[1] != sh.ID {
		t.Fatalf("link fragment %q is not driveID.shareID.A", frag)
	}
	row, ok := fw.row(sh.ID)
	if !ok {
		t.Fatal("the half wasn't registered")
	}
	if row.Expires != sh.Expires.Unix() {
		t.Fatalf("registered expiry %d, share says %d", row.Expires, sh.Expires.Unix())
	}
	a, b := b64key(t, parts[2]), b64key(t, row.Half)
	opensWith(t, cfg, sh, share.Join(a, b))
	// Half a key opens nothing.
	var out bytes.Buffer
	enc, _ := os.ReadFile(filepath.Join(cfg.LocalDir, "Sealdrive", shareFolder, sh.ID+".sds"))
	if _, err := share.Decrypt(&out, bytes.NewReader(enc), a); err == nil {
		t.Fatal("the link's half alone opened the copy")
	}

	// GET /shares exposes escrow but not the token.
	var list []ShareInfo
	if code, _, body := c.raw("GET", "/shares", nil, nil); code != 200 || bytes.Contains(body, []byte("revokeToken")) || !bytes.Contains(body, []byte(`"escrow":true`)) {
		t.Fatalf("GET /shares: %d %s", code, body)
	}
	c.do("GET", "/shares", nil, &list)
	if len(list) != 1 || !list[0].Escrow {
		t.Fatalf("shares: %+v", list)
	}
	// ...but the file on disk has it, so the engine can revoke after a restart.
	if raw, _ := os.ReadFile(mustSharesFile(t, c, cfg)); !bytes.Contains(raw, []byte("revokeToken")) {
		t.Fatal("the revoke token isn't stored")
	}

	if code := c.do("POST", "/share/revoke", map[string]string{"id": sh.ID}, nil); code != 200 {
		t.Fatalf("revoke: %d", code)
	}
	if got := fw.revoked(); len(got) != 1 || got[0] != sh.ID {
		t.Fatalf("the service wasn't told to revoke: %v", got)
	}
	if _, ok := fw.row(sh.ID); ok {
		t.Fatal("row still there after revoking")
	}
}

func mustSharesFile(t *testing.T, c client, cfg Config) string {
	t.Helper()
	m, err := filepath.Glob(filepath.Join(cfg.SupportDir, "shares-*.json"))
	if err != nil || len(m) != 1 {
		t.Fatalf("shares file: %v %v", m, err)
	}
	return m[0]
}

// leftovers lists what a failed share left behind: share records, and
// copies in the shares folder of the "cloud".
func leftovers(t *testing.T, c client, cfg Config) (records int, copies []string) {
	t.Helper()
	var list []ShareInfo
	c.do("GET", "/shares", nil, &list)
	_ = filepath.WalkDir(filepath.Join(cfg.LocalDir, "Sealdrive", "shares"), func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			copies = append(copies, p)
		}
		return nil
	})
	return len(list), copies
}

// Every link expires on the server, so when the service is down, hangs or
// refuses there is no link at all: a clear error, quickly, and nothing
// left behind (no record, no copy uploading). Old whole-key links are no
// longer made.
func TestShareNeedsTheLinkService(t *testing.T) {
	hang := func(f *fakeWorker) {
		ln, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { ln.Close() })
		go func() {
			for {
				c, err := ln.Accept()
				if err != nil {
					return
				}
				defer c.Close() // held open, never answered
			}
		}()
		KeyAPI = "http://" + ln.Addr().String() + "/api"
	}
	cases := map[string]func(*fakeWorker){
		"down":      func(f *fakeWorker) { f.Close() },
		"hanging":   hang,
		"error":     func(f *fakeWorker) { f.status = 500 },
		"duplicate": func(f *fakeWorker) { f.status = 409 },
	}
	for name, setup := range cases {
		t.Run(name, func(t *testing.T) {
			fw := newFakeWorker(t)
			setup(fw)
			_, c, cfg := connectTest(t)
			if code, _, b := c.raw("PUT", "/fp/content?parent=root&name=esc.txt", strings.NewReader("hello escrow"), nil); code != 200 {
				t.Fatalf("create: %d %s", code, b)
			}
			waitUploads(t, c)
			var out struct{ Error, Kind, URL string }
			start := time.Now()
			code := c.do("POST", "/share", map[string]any{"path": "esc.txt", "hours": 1}, &out)
			took := time.Since(start)
			if code != 503 || out.Kind != "linkService" || out.URL != "" || !strings.Contains(out.Error, "link service") {
				t.Fatalf("share with the service %s: %d %+v", name, code, out)
			}
			if took > keyAPITimeout+time.Second {
				t.Fatalf("the error took %v", took)
			}
			time.Sleep(200 * time.Millisecond) // anything started in the background would show by now
			if n, copies := leftovers(t, c, cfg); n != 0 || len(copies) != 0 {
				t.Fatalf("left behind: %d records, copies %v", n, copies)
			}
			t.Logf("service %s: error after %v", name, took.Round(time.Millisecond))
		})
	}
}

// A real duplicate id (the first registration stands) is refused with 409
// and the share falls back, leaving the first entry untouched.
func TestShareEscrowDuplicateKeepsFirstRow(t *testing.T) {
	fw := newFakeWorker(t)
	half, _ := share.NewKey()
	if _, err := registerHalf(t.Context(), strings.Repeat("ab", 16), half, time.Now().Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	if _, err := registerHalf(t.Context(), strings.Repeat("ab", 16), half, time.Now().Add(time.Hour)); err == nil {
		t.Fatal("a second registration of the same id was accepted")
	}
	if len(fw.rows) != 1 {
		t.Fatalf("rows: %d", len(fw.rows))
	}
}

// The expiry pass tells the service to drop entries of expired shares.
func TestExpireSharesRevokesEscrow(t *testing.T) {
	fw := newFakeWorker(t)
	e, c, cfg := connectTest(t)
	sh := shareOne(t, c, 1)
	waitShare(t, c, sh.ID)
	if _, ok := e.updateShare(sh.ID, func(x *ShareInfo) { x.Expires = time.Now().Add(-time.Minute) }); ok != nil {
		t.Fatal(ok)
	}
	e.expireShares(t.Context())
	if got := fw.revoked(); len(got) != 1 || got[0] != sh.ID {
		t.Fatalf("expiry pass revokes: %v", got)
	}
	if _, err := os.Stat(filepath.Join(cfg.LocalDir, "Sealdrive", shareFolder, sh.ID+".sds")); !os.IsNotExist(err) {
		t.Fatal("expired copy still there")
	}
	var list []ShareInfo
	c.do("GET", "/shares", nil, &list)
	if len(list) != 0 {
		t.Fatalf("shares: %+v", list)
	}
}
