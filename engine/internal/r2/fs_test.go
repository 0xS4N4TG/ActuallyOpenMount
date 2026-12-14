package r2

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/rclone/rclone/backend/crypt"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/cache"
	"github.com/rclone/rclone/fs/config/configmap"
	"github.com/rclone/rclone/fs/config/obscure"
	rcloneobject "github.com/rclone/rclone/fs/object"
	"github.com/rclone/rclone/fs/operations"
	"golang.org/x/oauth2"
)

func TestEncryptedR2RoundTrip(t *testing.T) {
	ctx := context.Background()
	const account = "023e105f4ecef8ad9ca31a8372d0c353"
	const endpoint = "/accounts/" + account + "/r2/buckets/lockling-test/objects"
	var mu sync.Mutex
	objects := map[string]string{}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		if req.Header.Get("Authorization") != "Bearer mock-access" {
			t.Error("R2 request missing OAuth bearer token")
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		if req.URL.Path == endpoint {
			query := req.URL.Query()
			var keys []string
			for key := range objects {
				if strings.HasPrefix(key, query.Get("prefix")) {
					keys = append(keys, key)
				}
			}
			sort.Strings(keys)
			var result []objectInfo
			var prefixes []string
			for _, key := range keys {
				rest := strings.TrimPrefix(key, query.Get("prefix"))
				if query.Get("delimiter") == "/" && strings.Contains(rest, "/") {
					prefix := query.Get("prefix") + strings.SplitN(rest, "/", 2)[0] + "/"
					if len(prefixes) == 0 || prefixes[len(prefixes)-1] != prefix {
						prefixes = append(prefixes, prefix)
					}
					continue
				}
				result = append(result, objectInfo{Key: key, Size: int64(len(objects[key])), Modified: time.Now()})
				if query.Get("per_page") == "1" {
					break
				}
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"success": true, "result": result,
				"result_info": map[string]any{"delimited": prefixes}})
			return
		}
		key, ok := strings.CutPrefix(req.URL.Path, endpoint+"/")
		if !ok {
			t.Errorf("unexpected endpoint %s", req.URL.Path)
			w.WriteHeader(http.StatusNotFound)
			return
		}
		switch req.Method {
		case http.MethodPut:
			body, err := io.ReadAll(req.Body)
			if err != nil {
				t.Error(err)
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			objects[key] = string(body)
			_ = json.NewEncoder(w).Encode(map[string]any{"success": true,
				"result": map[string]any{"key": key, "uploaded": time.Now(), "size": strconv.Itoa(len(body))}})
		case http.MethodGet:
			body, ok := objects[key]
			if !ok {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			// Simulate the REST endpoint ignoring a Range header.
			w.Header().Set("Content-Type", "application/octet-stream")
			_, _ = io.WriteString(w, body)
		case http.MethodDelete:
			delete(objects, key)
			_ = json.NewEncoder(w).Encode(map[string]any{"success": true})
		default:
			t.Errorf("unexpected method %s", req.Method)
			w.WriteHeader(http.StatusMethodNotAllowed)
		}
	}))
	defer server.Close()

	client := NewClient(OAuthConfig("mock-client", "account.read", ""), &oauth2.Token{AccessToken: "mock-access"}, nil)
	client.base = server.URL
	raw := client.Fs(account, "lockling-test", "lockling-r2-test", "Sealdrive/data")
	name := raw.Name() + ":" + raw.Root()
	cache.Put(name, raw)
	defer cache.Clear()
	encrypted, err := crypt.NewFs(ctx, "lockling-crypt-test", "", configmap.Simple{
		"remote": name, "password": obscure.MustObscure("test password"),
		"filename_encryption": "standard", "directory_name_encryption": "true",
		"filename_encoding": "base32", "suffix": ".bin",
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := encrypted.Mkdir(ctx, "private folder"); err != nil {
		t.Fatal(err)
	}
	entries, err := encrypted.List(ctx, "")
	if err != nil || len(entries) != 1 || entries[0].Remote() != "private folder" {
		t.Fatalf("empty folder listing: %v, %v", entries, err)
	}

	const original = "private folder/report #1.txt"
	const body = "this text must be encrypted before it reaches Cloudflare"
	src := rcloneobject.NewStaticObjectInfo(original, time.Now(), int64(len(body)), true, nil, encrypted)
	uploaded, err := encrypted.Put(ctx, strings.NewReader(body), src)
	if err != nil {
		t.Fatal(err)
	}
	rawName := uploaded.(fs.ObjectUnWrapper).UnWrap().Remote()
	mu.Lock()
	rawBody := objects["Sealdrive/data/"+rawName]
	mu.Unlock()
	if rawBody == "" || strings.Contains(rawBody, body) || strings.Contains(rawName, "report") {
		t.Fatal("Cloudflare must receive an encrypted key and body")
	}
	o, err := encrypted.NewObject(ctx, original)
	if err != nil {
		t.Fatal(err)
	}
	const renamed = "private folder/renamed.txt"
	o, err = operations.Move(ctx, encrypted, nil, renamed, o)
	if err != nil {
		t.Fatal(err)
	}
	reader, err := o.Open(ctx, &fs.RangeOption{Start: 5, End: 13})
	if err != nil {
		t.Fatal(err)
	}
	part, err := io.ReadAll(reader)
	reader.Close()
	if err != nil || string(part) != body[5:14] {
		t.Fatalf("range read: %q, %v", part, err)
	}
	if err := o.Remove(ctx); err != nil {
		t.Fatal(err)
	}
	if err := encrypted.Rmdir(ctx, "private folder"); err != nil {
		t.Fatal(err)
	}
	entries, err = encrypted.List(ctx, "")
	if err != nil || len(entries) != 0 {
		t.Fatalf("listing after removal: %v, %v", entries, err)
	}
	tooBig := rcloneobject.NewStaticObjectInfo("too-big", time.Now(), MaxObjectSize+1, true, nil, raw)
	if _, err := raw.Put(ctx, strings.NewReader(""), tooBig); !errors.Is(err, ErrObjectTooLarge) {
		t.Fatalf("oversize upload: %v", err)
	}
}

func TestObjectKeyEscaping(t *testing.T) {
	f := (&Client{}).Fs("account", "bucket", "test", "Sealdrive/data").(*filesystem)
	encoded := f.objectURL("a/b #?%.txt")
	want := "/accounts/account/r2/buckets/bucket/objects/Sealdrive/data/a/b%20%23%3F%25.txt"
	if encoded != want {
		t.Fatalf("object URL = %q, want %q", encoded, want)
	}
	parsed, err := url.Parse(encoded)
	if err != nil || parsed.Path != "/accounts/account/r2/buckets/bucket/objects/Sealdrive/data/a/b #?%.txt" {
		t.Fatalf("object path = %v, %v", parsed, err)
	}
}
