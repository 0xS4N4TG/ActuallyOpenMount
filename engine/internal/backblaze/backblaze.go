// Package backblaze checks a Backblaze B2 application key before Lockling
// uses it. B2 has no sign-in page: the person makes an application key in
// the Backblaze web UI and pastes its two halves into Lockling. The file
// calls themselves go through rclone's b2 backend.
package backblaze

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"strings"
	"time"
)

// Endpoint is where application keys are checked.
const Endpoint = "https://api.backblazeb2.com"

// Credentials is what Lockling keeps in the Keychain: the key and the
// bucket it was set up with.
type Credentials struct {
	KeyID  string `json:"keyId"`
	Key    string `json:"applicationKey"`
	Bucket string `json:"bucket,omitempty"`
}

// Errors the app shows as they are.
var (
	ErrBadKey = errors.New("Backblaze didn't accept that Key ID and Application Key. Check both and try again")
)

var (
	keyIDPattern  = regexp.MustCompile(`^[A-Za-z0-9]{8,64}$`)
	keyPattern    = regexp.MustCompile(`^[A-Za-z0-9+/_=.-]{16,128}$`)
	bucketPattern = regexp.MustCompile(`^[A-Za-z0-9-]{6,63}$`)
)

// Clean trims pasted text and checks its shape. It never repeats the
// key in an error.
func (c *Credentials) Clean() error {
	c.KeyID, c.Key, c.Bucket = strings.TrimSpace(c.KeyID), strings.TrimSpace(c.Key), strings.TrimSpace(c.Bucket)
	if c.KeyID == "" || c.Key == "" {
		return errors.New("enter both the Key ID and the Application Key")
	}
	if !keyIDPattern.MatchString(c.KeyID) {
		return errors.New("that Key ID doesn't look right. It is a string of letters and numbers (the keyID Backblaze shows next to your key)")
	}
	if !keyPattern.MatchString(c.Key) {
		return errors.New("that Application Key doesn't look right. Paste the applicationKey exactly as Backblaze showed it once, when you made the key")
	}
	if c.Bucket != "" && !bucketPattern.MatchString(c.Bucket) {
		return errors.New("that bucket name doesn't look right. B2 bucket names are 6 to 63 letters, numbers and dashes")
	}
	return nil
}

// Bucket is a B2 bucket the key can reach.
type Bucket struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

// Info is what B2 says about an application key.
type Info struct {
	AccountID    string
	Capabilities []string
	// Buckets is set when the key is limited to some buckets.
	Buckets []Bucket
	// NamePrefix is set when the key only reaches files whose names start
	// with it.
	NamePrefix string
}

// Restricted reports whether the key is limited to certain buckets.
func (i *Info) Restricted() bool { return len(i.Buckets) > 0 }

// Has reports whether the key has a capability.
func (i *Info) Has(capability string) bool {
	for _, c := range i.Capabilities {
		if c == capability {
			return true
		}
	}
	return false
}

// needed are the capabilities Lockling uses, with plain names for errors.
var needed = []struct{ capability, what string }{
	{"listFiles", "list files"},
	{"readFiles", "read files"},
	{"writeFiles", "write files"},
	{"deleteFiles", "delete files"},
}

// Authorize asks B2 whether the key works and what it allows. endpoint is
// Endpoint unless a test passes another.
func Authorize(ctx context.Context, endpoint, keyID, key string) (*Info, error) {
	if endpoint == "" {
		endpoint = Endpoint
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint+"/b2api/v4/b2_authorize_account", nil)
	if err != nil {
		return nil, err
	}
	req.SetBasicAuth(keyID, key)
	client := &http.Client{
		Timeout:       30 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	res, err := client.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errors.New("couldn't reach Backblaze. Check your internet connection and try again")
	}
	defer res.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	switch {
	case res.StatusCode == http.StatusUnauthorized:
		return nil, ErrBadKey
	case res.StatusCode == http.StatusForbidden:
		return nil, errors.New("Backblaze refused this key. The account may be suspended or the key may have expired")
	case res.StatusCode != http.StatusOK:
		return nil, fmt.Errorf("Backblaze answered with HTTP %d. Try again in a moment", res.StatusCode)
	}
	var out struct {
		AccountID string `json:"accountId"`
		APIInfo   struct {
			Storage struct {
				Allowed struct {
					Capabilities []string `json:"capabilities"`
					Buckets      []Bucket `json:"buckets"`
					NamePrefix   *string  `json:"namePrefix"`
				} `json:"allowed"`
			} `json:"storageApi"`
		} `json:"apiInfo"`
	}
	if err := json.Unmarshal(body, &out); err != nil || out.AccountID == "" {
		return nil, errors.New("Backblaze sent an answer Lockling doesn't understand")
	}
	a := out.APIInfo.Storage.Allowed
	info := &Info{AccountID: out.AccountID, Capabilities: a.Capabilities}
	for _, b := range a.Buckets {
		// A bucket that was deleted after the key was made has no name.
		if b.Name != "" {
			info.Buckets = append(info.Buckets, b)
		}
	}
	if len(a.Buckets) > 0 && len(info.Buckets) == 0 {
		return nil, errors.New("the bucket this key was made for no longer exists. Make a new key")
	}
	if a.NamePrefix != nil {
		info.NamePrefix = *a.NamePrefix
	}
	return info, nil
}

// Check says whether the key can run Lockling in the folder (a top folder
// name such as "Sealdrive") of the bucket. An empty bucket checks only
// what does not depend on it.
func (i *Info) Check(bucket, folder string) error {
	var missing []string
	for _, n := range needed {
		if !i.Has(n.capability) {
			missing = append(missing, n.what)
		}
	}
	if len(missing) > 0 {
		return fmt.Errorf("this key can't %s. Make a new key with Read and Write access", strings.Join(missing, " or "))
	}
	if i.NamePrefix != "" && !strings.HasPrefix(folder+"/", i.NamePrefix) {
		return fmt.Errorf("this key only reaches files that start with %q, but Lockling keeps its files in %q. Make a key without a file name prefix", i.NamePrefix, folder+"/")
	}
	if bucket != "" && i.Restricted() {
		for _, b := range i.Buckets {
			if b.Name == bucket {
				return nil
			}
		}
		return fmt.Errorf("this key is limited to %s, not %q", bucketNames(i.Buckets), bucket)
	}
	return nil
}

func bucketNames(bs []Bucket) string {
	names := make([]string, len(bs))
	for i, b := range bs {
		names[i] = fmt.Sprintf("%q", b.Name)
	}
	return strings.Join(names, " or ")
}
