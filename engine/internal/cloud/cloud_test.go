package cloud

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strconv"
	"strings"
	"testing"

	drive "google.golang.org/api/drive/v3"
	"google.golang.org/api/option"
)

// Sealdrive asks only for app-only access: files it made, and its hidden
// app folder. Both are non-sensitive scopes, so the Google client needs only
// basic verification. Full Drive access must never be added.
func TestScopesAreAppOnly(t *testing.T) {
	want := []string{
		"https://www.googleapis.com/auth/drive.file",
		"https://www.googleapis.com/auth/drive.appdata",
	}
	if !reflect.DeepEqual(Scopes, want) {
		t.Fatalf("Scopes = %v, want %v", Scopes, want)
	}
	for _, s := range Scopes {
		if strings.HasSuffix(s, "/auth/drive") || strings.Contains(s, "drive.readonly") || strings.Contains(s, "drive.metadata") {
			t.Fatalf("restricted scope requested: %s", s)
		}
	}
}

func TestMissingScopes(t *testing.T) {
	both := strings.Join(Scopes, " ")
	if m := MissingScopes(both + " openid"); len(m) != 0 {
		t.Fatalf("both granted, got missing %v", m)
	}
	if m := MissingScopes("https://www.googleapis.com/auth/drive.appdata"); len(m) != 1 || m[0] != Scopes[0] {
		t.Fatalf("drive.file left out, got %v", m)
	}
	if m := MissingScopes(""); len(m) != 2 {
		t.Fatalf("nothing granted, got %v", m)
	}
}

// fakeDrive answers just enough of the Drive API for ReserveID and Upload:
// files.generateIds, and file creation as a multipart or resumable upload.
type fakeDrive struct {
	t        *testing.T
	meta     map[string]any // the file resource sent with the upload
	body     []byte         // what was uploaded
	resumed  bool
	srv      *httptest.Server
	sessions int
}

func (f *fakeDrive) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	switch {
	case r.URL.Path == "/drive/v3/files/generateIds":
		if r.URL.Query().Get("count") != "1" || r.URL.Query().Get("space") != "drive" {
			f.t.Errorf("generateIds query: %v", r.URL.RawQuery)
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"ids": []string{"reserved-id-123"}, "space": "drive"})
	case r.Method == "POST" && r.URL.Path == "/upload/drive/v3/files" && r.URL.Query().Get("uploadType") == "multipart":
		mt, params, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
		if !strings.HasPrefix(mt, "multipart/") {
			f.t.Errorf("multipart content type %q", mt)
		}
		mr := multipart.NewReader(r.Body, params["boundary"])
		p1, _ := mr.NextPart()
		b1, _ := io.ReadAll(p1)
		_ = json.Unmarshal(b1, &f.meta)
		p2, _ := mr.NextPart()
		f.body, _ = io.ReadAll(p2)
		_ = json.NewEncoder(w).Encode(map[string]any{"id": f.meta["id"]})
	case r.Method == "POST" && r.URL.Path == "/upload/drive/v3/files" && r.URL.Query().Get("uploadType") == "resumable":
		f.resumed = true
		b, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(b, &f.meta)
		f.sessions++
		w.Header().Set("Location", f.srv.URL+"/session/1")
	case (r.Method == "PUT" || r.Method == "POST") && r.URL.Path == "/session/1":
		b, _ := io.ReadAll(r.Body)
		f.body = append(f.body, b...)
		cr := r.Header.Get("Content-Range") // bytes a-b/total or bytes a-b/*
		if strings.HasSuffix(cr, "/*") {
			w.Header().Set("Range", "bytes=0-"+strconv.Itoa(len(f.body)-1))
			// Google answers 200 plus this header when asked not to send 308.
			w.Header().Set("X-Http-Status-Code-Override", "308")
			w.WriteHeader(200)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"id": f.meta["id"]})
	default:
		f.t.Errorf("unexpected request %s %s", r.Method, r.URL)
		w.WriteHeader(404)
	}
}

func newFakeDrive(t *testing.T) (*Drive, *fakeDrive) {
	f := &fakeDrive{t: t}
	f.srv = httptest.NewServer(f)
	t.Cleanup(f.srv.Close)
	svc, err := drive.NewService(context.Background(), option.WithEndpoint(f.srv.URL+"/drive/v3/"), option.WithHTTPClient(f.srv.Client()))
	if err != nil {
		t.Fatal(err)
	}
	return &Drive{svc: svc}, f
}

func TestReserveIDAndUploadUnderIt(t *testing.T) {
	d, f := newFakeDrive(t)
	ctx := context.Background()
	id, err := d.ReserveID(ctx)
	if err != nil || id != "reserved-id-123" {
		t.Fatalf("ReserveID = %q, %v", id, err)
	}
	// A small copy goes up in one request, under the reserved ID, in the
	// shares folder.
	if err := d.Upload(ctx, id, "abc.sds", "folder-1", strings.NewReader("sealed bytes")); err != nil {
		t.Fatal(err)
	}
	if f.meta["id"] != id || f.meta["name"] != "abc.sds" || fmt.Sprint(f.meta["parents"]) != "[folder-1]" {
		t.Fatalf("file resource: %v", f.meta)
	}
	if string(f.body) != "sealed bytes" {
		t.Fatalf("body %q", f.body)
	}
}

// A copy of unknown length, bigger than one step, goes up resumably.
func TestUploadStreamOfUnknownLength(t *testing.T) {
	d, f := newFakeDrive(t)
	big := make([]byte, 20<<20+5)
	for i := range big {
		big[i] = byte(i * 7)
	}
	pr, pw := io.Pipe() // like the engine: a producer writing, Upload reading
	go func() { _, err := pw.Write(big); pw.CloseWithError(err) }()
	if err := d.Upload(context.Background(), "reserved-id-123", "big.sds", "folder-1", pr); err != nil {
		t.Fatal(err)
	}
	if !f.resumed || f.meta["id"] != "reserved-id-123" || !bytes.Equal(f.body, big) {
		t.Fatalf("resumed=%v meta=%v got %d bytes", f.resumed, f.meta, len(f.body))
	}
}
