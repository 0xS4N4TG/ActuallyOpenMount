package backblaze

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

const (
	keyID = "000123456789abcdef0000001"
	key   = "K000aBcDeFgHiJkLmNoPqRsTuVwXyZ12"
)

// server answers b2_authorize_account like B2 does.
func server(t *testing.T, status int, body string, gotAuth *string) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/b2api/v4/b2_authorize_account" {
			t.Errorf("unexpected path %s", r.URL.Path)
		}
		if gotAuth != nil {
			u, p, _ := r.BasicAuth()
			*gotAuth = u + ":" + p
		}
		w.WriteHeader(status)
		_, _ = w.Write([]byte(body))
	}))
	t.Cleanup(srv.Close)
	return srv
}

func allowed(caps, buckets, prefix string) string {
	return `{"accountId":"acct1","authorizationToken":"t","apiInfo":{"storageApi":{"allowed":{"capabilities":[` +
		caps + `],"buckets":` + buckets + `,"namePrefix":` + prefix + `}}}}`
}

const allCaps = `"listBuckets","listFiles","readFiles","writeFiles","deleteFiles"`

func TestAuthorizeRestrictedKey(t *testing.T) {
	var auth string
	srv := server(t, 200, allowed(allCaps, `[{"id":"b1","name":"lockling-vault"}]`, `null`), &auth)
	info, err := Authorize(context.Background(), srv.URL, keyID, key)
	if err != nil {
		t.Fatal(err)
	}
	if auth != keyID+":"+key {
		t.Fatal("the key was not sent as basic auth")
	}
	if info.AccountID != "acct1" || !info.Restricted() || len(info.Buckets) != 1 || info.Buckets[0].Name != "lockling-vault" {
		t.Fatalf("info: %+v", info)
	}
	if err := info.Check("lockling-vault", "Sealdrive"); err != nil {
		t.Fatal(err)
	}
	if err := info.Check("", "Sealdrive"); err != nil {
		t.Fatal(err)
	}
	if err := info.Check("other-bucket", "Sealdrive"); err == nil || !strings.Contains(err.Error(), "lockling-vault") {
		t.Fatalf("another bucket: %v", err)
	}
}

func TestAuthorizeUnrestrictedKey(t *testing.T) {
	srv := server(t, 200, allowed(allCaps, `null`, `null`), nil)
	info, err := Authorize(context.Background(), srv.URL, keyID, key)
	if err != nil {
		t.Fatal(err)
	}
	if info.Restricted() {
		t.Fatal("a key with no buckets list is not limited")
	}
	if err := info.Check("any-bucket-name", "Sealdrive"); err != nil {
		t.Fatal(err)
	}
}

func TestBadKeyErrors(t *testing.T) {
	srv := server(t, 401, `{"status":401,"code":"unauthorized","message":"Invalid user name or password"}`, nil)
	_, err := Authorize(context.Background(), srv.URL, keyID, key)
	if !errors.Is(err, ErrBadKey) {
		t.Fatalf("want ErrBadKey, got %v", err)
	}
	if strings.Contains(err.Error(), key) || strings.Contains(err.Error(), keyID) {
		t.Fatalf("error repeats the credentials: %v", err)
	}
	// Other failures say what happened without blaming the key.
	for status, want := range map[int]string{403: "refused", 500: "HTTP 500", 429: "HTTP 429"} {
		srv := server(t, status, `{}`, nil)
		_, err := Authorize(context.Background(), srv.URL, keyID, key)
		if err == nil || errors.Is(err, ErrBadKey) || !strings.Contains(err.Error(), want) {
			t.Errorf("status %d: %v", status, err)
		}
	}
	// Nobody home.
	srv.Close()
	if _, err := Authorize(context.Background(), srv.URL, keyID, key); err == nil || !strings.Contains(err.Error(), "couldn't reach") {
		t.Fatalf("unreachable: %v", err)
	}
	// An answer that isn't B2's.
	junk := server(t, 200, `<html>captive portal</html>`, nil)
	if _, err := Authorize(context.Background(), junk.URL, keyID, key); err == nil {
		t.Fatal("junk accepted")
	}
}

func TestMissingCapabilities(t *testing.T) {
	srv := server(t, 200, allowed(`"listBuckets","listFiles","readFiles"`, `null`, `null`), nil)
	info, err := Authorize(context.Background(), srv.URL, keyID, key)
	if err != nil {
		t.Fatal(err)
	}
	err = info.Check("", "Sealdrive")
	if err == nil || !strings.Contains(err.Error(), "write files") || !strings.Contains(err.Error(), "delete files") {
		t.Fatalf("missing write and delete: %v", err)
	}
	if strings.Contains(err.Error(), "read files") {
		t.Fatalf("names a capability the key has: %v", err)
	}
}

func TestNamePrefixAndDeletedBucket(t *testing.T) {
	srv := server(t, 200, allowed(allCaps, `null`, `"Photos/"`), nil)
	info, err := Authorize(context.Background(), srv.URL, keyID, key)
	if err != nil {
		t.Fatal(err)
	}
	if err := info.Check("", "Sealdrive"); err == nil || !strings.Contains(err.Error(), `"Photos/"`) {
		t.Fatalf("prefix that excludes Sealdrive: %v", err)
	}
	ok := server(t, 200, allowed(allCaps, `null`, `"Seal"`), nil)
	info, _ = Authorize(context.Background(), ok.URL, keyID, key)
	if err := info.Check("", "Sealdrive"); err != nil {
		t.Fatalf("prefix that covers Sealdrive: %v", err)
	}
	gone := server(t, 200, allowed(allCaps, `[{"id":"b1","name":""}]`, `null`), nil)
	if _, err := Authorize(context.Background(), gone.URL, keyID, key); err == nil || !strings.Contains(err.Error(), "no longer exists") {
		t.Fatalf("deleted bucket: %v", err)
	}
}

func TestClean(t *testing.T) {
	c := Credentials{KeyID: "  " + keyID + "\n", Key: " " + key + " ", Bucket: " lockling-vault "}
	if err := c.Clean(); err != nil || c.KeyID != keyID || c.Key != key || c.Bucket != "lockling-vault" {
		t.Fatalf("clean: %+v %v", c, err)
	}
	for name, c := range map[string]Credentials{
		"no key id":    {Key: key},
		"no key":       {KeyID: keyID},
		"key id junk":  {KeyID: "not a key id!", Key: key},
		"key junk":     {KeyID: keyID, Key: "short"},
		"bucket short": {KeyID: keyID, Key: key, Bucket: "ab"},
		"bucket chars": {KeyID: keyID, Key: key, Bucket: "my_bucket/with/slash"},
	} {
		err := c.Clean()
		if err == nil {
			t.Errorf("%s: accepted", name)
		} else if strings.Contains(err.Error(), key) {
			t.Errorf("%s: error repeats the key: %v", name, err)
		}
	}
}
