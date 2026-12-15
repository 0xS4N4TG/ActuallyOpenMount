package r2

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"net/http"
	"net/http/httptest"
	"path"
	"sort"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	smithyhttp "github.com/aws/smithy-go/transport/http"
	"github.com/rclone/rclone/backend/crypt"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/cache"
	"github.com/rclone/rclone/fs/config/configmap"
	"github.com/rclone/rclone/fs/config/obscure"
	rcloneobject "github.com/rclone/rclone/fs/object"
	"github.com/rclone/rclone/vfs"
	"github.com/rclone/rclone/vfs/vfscommon"
	"golang.org/x/oauth2"
)

func testBucket(endpoint string) *Bucket {
	return newBucket("lockling-test", endpoint, aws.CredentialsProviderFunc(func(context.Context) (aws.Credentials, error) {
		return aws.Credentials{AccessKeyID: "test-key", SecretAccessKey: "test-secret"}, nil
	}))
}

func TestEncryptedR2RoundTrip(t *testing.T) {
	ctx := context.Background()
	var mu sync.Mutex
	objects := map[string]string{}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		if !strings.Contains(req.Header.Get("Authorization"), "AWS4-HMAC-SHA256 Credential=test-key/") {
			t.Error("R2 request missing its S3 signature")
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		query := req.URL.Query()
		if req.URL.Path == "/lockling-test" && query.Get("list-type") == "2" {
			writeListing(w, objects, query.Get("prefix"), query.Get("delimiter"))
			return
		}
		key, ok := strings.CutPrefix(req.URL.Path, "/lockling-test/")
		if !ok {
			t.Errorf("unexpected endpoint %s", req.URL.Path)
			w.WriteHeader(http.StatusNotFound)
			return
		}
		switch req.Method {
		case http.MethodPut:
			if source := req.Header.Get("X-Amz-Copy-Source"); source != "" {
				value, exists := objects[strings.TrimPrefix(source, "lockling-test/")]
				if !exists {
					w.WriteHeader(http.StatusNotFound)
					return
				}
				objects[key] = value
				_, _ = io.WriteString(w, `<CopyObjectResult><ETag>"test-etag"</ETag></CopyObjectResult>`)
				return
			}
			body, err := io.ReadAll(req.Body)
			if err != nil {
				t.Error(err)
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			objects[key] = string(body)
			w.Header().Set("ETag", `"test-etag"`)
		case http.MethodHead, http.MethodGet:
			body, ok := objects[key]
			if !ok {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			w.Header().Set("Last-Modified", time.Now().UTC().Format(http.TimeFormat))
			opt, err := fs.ParseRangeOption(req.Header.Get("Range"))
			if err == nil {
				start, limit := opt.Decode(int64(len(body)))
				end := min(start+limit, int64(len(body)))
				if limit < 0 {
					end = int64(len(body))
				}
				w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, end-1, len(body)))
				body = body[start:end]
				w.Header().Set("Content-Length", strconv.Itoa(len(body)))
				w.WriteHeader(http.StatusPartialContent)
			} else {
				w.Header().Set("Content-Length", strconv.Itoa(len(body)))
			}
			if req.Method == http.MethodGet {
				_, _ = io.WriteString(w, body)
			}
		case http.MethodDelete:
			delete(objects, key)
			w.WriteHeader(http.StatusNoContent)
		default:
			t.Errorf("unexpected method %s", req.Method)
			w.WriteHeader(http.StatusMethodNotAllowed)
		}
	}))
	defer server.Close()

	raw := testBucket(server.URL).Fs("lockling-r2-test", "Sealdrive/data")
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
	drive := vfs.New(ctx, encrypted, &vfscommon.Opt)
	defer drive.Shutdown()
	const renamed = "private folder/renamed.txt"
	if err := drive.Rename(original, renamed); err != nil {
		t.Fatal(err)
	}
	if err := drive.Rename("private folder", "renamed folder"); err != nil {
		t.Fatal(err)
	}
	o, err := encrypted.NewObject(ctx, "renamed folder/renamed.txt")
	if err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	if len(objects) != 2 || objects["Sealdrive/data/"+o.(fs.ObjectUnWrapper).UnWrap().Remote()] != rawBody {
		t.Error("rename should move the directory and preserve the encrypted bytes")
	}
	mu.Unlock()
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
	if err := encrypted.Rmdir(ctx, "renamed folder"); err != nil {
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

func writeListing(w http.ResponseWriter, objects map[string]string, prefix, delimiter string) {
	_, _ = io.WriteString(w, "<ListBucketResult><IsTruncated>false</IsTruncated>")
	keys := make([]string, 0, len(objects))
	for key := range objects {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	dirs := map[string]bool{}
	for _, key := range keys {
		rest, ok := strings.CutPrefix(key, prefix)
		if !ok {
			continue
		}
		if dir, _, found := strings.Cut(rest, "/"); found && delimiter == "/" {
			group := prefix + dir + "/"
			if !dirs[group] {
				fmt.Fprintf(w, "<CommonPrefixes><Prefix>%s</Prefix></CommonPrefixes>", html.EscapeString(group))
				dirs[group] = true
			}
			continue
		}
		fmt.Fprintf(w, "<Contents><Key>%s</Key><Size>%d</Size></Contents>", html.EscapeString(key), len(objects[key]))
	}
	_, _ = io.WriteString(w, "</ListBucketResult>")
}

type zeroReader struct{}

func (zeroReader) Read(p []byte) (int, error) {
	clear(p)
	return len(p), nil
}

func TestUploadAboveRESTLimit(t *testing.T) {
	const size = 301_000_000
	var mu sync.Mutex
	var total int64
	parts := 0
	completed := false
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		q := req.URL.Query()
		switch {
		case req.Method == http.MethodPost && q.Has("uploads"):
			_, _ = io.WriteString(w, "<InitiateMultipartUploadResult><UploadId>mock-upload</UploadId></InitiateMultipartUploadResult>")
		case req.Method == http.MethodPut && q.Get("uploadId") == "mock-upload" && q.Has("partNumber"):
			n, err := io.Copy(io.Discard, req.Body)
			if err != nil {
				t.Error(err)
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			mu.Lock()
			total += n
			parts++
			mu.Unlock()
			w.Header().Set("ETag", `"part-`+q.Get("partNumber")+`"`)
		case req.Method == http.MethodPost && q.Get("uploadId") == "mock-upload":
			mu.Lock()
			completed = true
			mu.Unlock()
			_, _ = io.WriteString(w, "<CompleteMultipartUploadResult><ETag>\"multipart-19\"</ETag></CompleteMultipartUploadResult>")
		default:
			t.Errorf("unexpected upload request: %s %s", req.Method, req.URL)
			w.WriteHeader(http.StatusBadRequest)
		}
	}))
	defer server.Close()
	f := testBucket(server.URL).Fs("test", "Sealdrive/data")
	src := rcloneobject.NewStaticObjectInfo("large-file", time.Now(), size, true, nil, f)
	if _, err := f.Put(context.Background(), io.LimitReader(zeroReader{}, size), src); err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	defer mu.Unlock()
	if !completed || total != size || parts < 2 {
		t.Fatalf("completed=%v, uploaded=%d, parts=%d", completed, total, parts)
	}
}

func TestWaitForCredentialActivation(t *testing.T) {
	checks := 0
	err := waitForCredential(context.Background(), func(context.Context) error {
		checks++
		if checks == 1 {
			return &smithyhttp.ResponseError{
				Response: &smithyhttp.Response{Response: &http.Response{StatusCode: http.StatusForbidden}},
				Err:      errors.New("credential not active"),
			}
		}
		return nil
	})
	if err != nil || checks != 2 {
		t.Fatalf("checks = %d, err = %v", checks, err)
	}
}

func TestProvisionBucketCredential(t *testing.T) {
	const account = "023e105f4ecef8ad9ca31a8372d0c353"
	const resource = "com.cloudflare.edge.r2.bucket." + account + "_default_lockling-test"
	const expired = "abcdefabcdefabcdefabcdefabcdefab"
	const unrelated = "abcdefabcdefabcdefabcdefabcdefac"
	deleted := make(chan string, 3)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.Header.Get("Authorization") != "Bearer mock-oauth" {
			t.Error("Cloudflare token API did not receive the OAuth bearer")
		}
		switch req.Method + " " + req.URL.Path {
		case "GET /accounts/" + account + "/tokens/permission_groups":
			_, _ = io.WriteString(w, `{"success":true,"result":[{"id":"only-group","name":"Workers R2 Storage Bucket Item Write"}]}`)
		case "POST /accounts/" + account + "/tokens":
			var in struct {
				Expires  time.Time `json:"expires_on"`
				Policies []struct {
					Effect    string
					Resources map[string]string
					Groups    []struct{ ID string } `json:"permission_groups"`
				}
			}
			if err := json.NewDecoder(req.Body).Decode(&in); err != nil {
				t.Error(err)
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			if len(in.Policies) != 1 || in.Policies[0].Effect != "allow" ||
				len(in.Policies[0].Resources) != 1 || in.Policies[0].Resources[resource] != "*" ||
				len(in.Policies[0].Groups) != 1 || in.Policies[0].Groups[0].ID != "only-group" ||
				time.Until(in.Expires) <= 0 || time.Until(in.Expires) > 8*time.Hour {
				t.Error("credential policy must grant expiring object access to the chosen bucket only")
			}
			_, _ = io.WriteString(w, `{"success":true,"result":{"id":"mock-id","value":"abc"}}`)
		case "GET /accounts/" + account + "/tokens":
			token := func(id, provisioner string) map[string]string {
				return map[string]string{"id": id, "name": "Lockling R2 lockling-test",
					"provisioner_type": "com.cloudflare.api.oauthtoken", "provisioner_id": provisioner,
					"expires_on": "2020-01-01T00:00:00Z"}
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"success": true,
				"result": []map[string]string{token(expired, "mock-client"), token(unrelated, "other-client")}})
		case "DELETE /accounts/" + account + "/tokens/" + expired,
			"DELETE /accounts/" + account + "/tokens/mock-id":
			deleted <- path.Base(req.URL.Path)
			w.WriteHeader(http.StatusNoContent)
		default:
			t.Errorf("unexpected token endpoint %s %s", req.Method, req.URL)
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer server.Close()
	c := NewClient(OAuthConfig("mock-client", "account.read", ""), &oauth2.Token{AccessToken: "mock-oauth"}, nil)
	c.base = server.URL
	provider := &bucketCredentials{client: c, account: account, bucket: "lockling-test"}
	creds, err := provider.Retrieve(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	const sha256OfABC = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
	if creds.AccessKeyID != "mock-id" || creds.SecretAccessKey != sha256OfABC || !creds.CanExpire {
		t.Fatal("S3 credentials did not use the provisioned token's ID, hashed value and expiration")
	}
	provider.pruneExpired(context.Background())
	provider.close()
	if len(deleted) != 2 || <-deleted != expired || <-deleted != "mock-id" {
		t.Fatal("expected cleanup of the expired app credential and the current credential")
	}
}
