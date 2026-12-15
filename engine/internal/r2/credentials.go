package r2

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"sync"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
)

// A short-lived account API token can sign S3 requests. The OAuth grant
// provisions it on demand, and the SDK replaces it before it expires.
type bucketCredentials struct {
	client  *Client
	account string
	bucket  string
	groupID string
	ready   func(context.Context, aws.Credentials) error
	mu      sync.Mutex
	closed  bool
	issued  map[string]time.Time
}

func (p *bucketCredentials) Retrieve(ctx context.Context) (aws.Credentials, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed {
		return aws.Credentials{}, errors.New("the Cloudflare R2 session is closed")
	}
	tokens := "/accounts/" + p.account + "/tokens"
	if p.groupID == "" {
		id, err := p.writePermissionGroup(ctx, tokens)
		if err != nil {
			return aws.Credentials{}, err
		}
		p.groupID = id
	}
	expiry := time.Now().UTC().Add(8 * time.Hour).Truncate(time.Second)
	payload, err := json.Marshal(map[string]any{
		"name":       "Lockling R2 " + p.bucket,
		"expires_on": expiry,
		"policies": []map[string]any{{
			"effect": "allow",
			"resources": map[string]string{
				"com.cloudflare.edge.r2.bucket." + p.account + "_default_" + p.bucket: "*",
			},
			"permission_groups": []map[string]string{{"id": p.groupID}},
		}},
	})
	if err != nil {
		return aws.Credentials{}, err
	}
	res, err := p.client.request(ctx, http.MethodPost, tokens, bytes.NewReader(payload))
	if err != nil {
		return aws.Credentials{}, fmt.Errorf("couldn't provision an R2 credential. Enable Account API Tokens Write on the Cloudflare consent screen and check your account role: %w", err)
	}
	out, err := readJSON[struct {
		ID        string    `json:"id"`
		Value     string    `json:"value"`
		ExpiresOn time.Time `json:"expires_on"`
	}](res)
	if err != nil {
		return aws.Credentials{}, err
	}
	if out.Result.ID == "" || out.Result.Value == "" {
		return aws.Credentials{}, errors.New("Cloudflare did not return the provisioned R2 credential")
	}
	if !out.Result.ExpiresOn.IsZero() && out.Result.ExpiresOn.Before(expiry) {
		expiry = out.Result.ExpiresOn
	}
	digest := sha256.Sum256([]byte(out.Result.Value))
	if p.issued == nil {
		p.issued = make(map[string]time.Time)
	}
	p.issued[out.Result.ID] = expiry
	creds := aws.Credentials{
		AccessKeyID: out.Result.ID, SecretAccessKey: hex.EncodeToString(digest[:]),
		Source: "Cloudflare R2 OAuth", CanExpire: true, Expires: expiry,
	}
	if p.ready != nil {
		if err := p.ready(ctx, creds); err != nil {
			cleanup, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			p.revoke(cleanup, out.Result.ID)
			return aws.Credentials{}, err
		}
	}
	for id, oldExpiry := range p.issued {
		if id != out.Result.ID && time.Now().After(oldExpiry) {
			p.revoke(ctx, id)
		}
	}
	return creds, nil
}

// Remove expired entries left behind by older builds or an abrupt exit.
func (p *bucketCredentials) pruneExpired(ctx context.Context) {
	if p.client.oauthClientID == "" {
		return
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	p.mu.Lock()
	defer p.mu.Unlock()
	var expired []string
	for page := 1; ; page++ {
		endpoint := fmt.Sprintf("/accounts/%s/tokens?page=%d&per_page=50", p.account, page)
		res, err := p.client.request(ctx, http.MethodGet, endpoint, nil)
		if err != nil {
			return // Some OAuth grants can create tokens but cannot list them.
		}
		out, err := readJSON[[]struct {
			ID              string    `json:"id"`
			Name            string    `json:"name"`
			Expires         time.Time `json:"expires_on"`
			ProvisionerID   string    `json:"provisioner_id"`
			ProvisionerType string    `json:"provisioner_type"`
		}](res)
		if err != nil {
			return
		}
		for _, token := range out.Result {
			if accountID.MatchString(token.ID) && token.Name == "Lockling R2 "+p.bucket &&
				token.ProvisionerType == "com.cloudflare.api.oauthtoken" && token.ProvisionerID == p.client.oauthClientID &&
				!token.Expires.IsZero() && time.Now().After(token.Expires) {
				expired = append(expired, token.ID)
			}
		}
		if len(out.Result) == 0 || out.Info.PerPage <= 0 || page*out.Info.PerPage >= out.Info.TotalCount {
			break
		}
	}
	for _, id := range expired {
		p.revoke(ctx, id)
	}
}

func (p *bucketCredentials) close() {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.closed = true
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	for id := range p.issued {
		p.revoke(ctx, id)
	}
}

func (p *bucketCredentials) revoke(ctx context.Context, id string) {
	res, err := p.client.request(ctx, http.MethodDelete, "/accounts/"+p.account+"/tokens/"+url.PathEscape(id), nil)
	if err == nil {
		if res.StatusCode == http.StatusNoContent {
			res.Body.Close()
		} else {
			_, err = readJSON[any](res)
		}
	}
	var failure *apiError
	if err != nil && !(errors.As(err, &failure) && failure.status == http.StatusNotFound) {
		log.Printf("couldn't revoke an expiring Lockling R2 credential: %v", err)
		return
	}
	delete(p.issued, id)
}

func (p *bucketCredentials) writePermissionGroup(ctx context.Context, tokens string) (string, error) {
	const permission = "Workers R2 Storage Bucket Item Write"
	query := url.Values{
		"scope": {"com.cloudflare.edge.r2.bucket"},
		"name":  {permission},
	}
	res, err := p.client.request(ctx, http.MethodGet, tokens+"/permission_groups?"+query.Encode(), nil)
	if err != nil {
		return "", fmt.Errorf("couldn't look up R2 token permissions. Enable Account API Tokens Write on the Cloudflare consent screen and check your account role: %w", err)
	}
	out, err := readJSON[[]struct {
		ID   string `json:"id"`
		Name string `json:"name"`
	}](res)
	if err != nil {
		return "", err
	}
	for _, group := range out.Result {
		if group.Name == permission && group.ID != "" {
			return group.ID, nil
		}
	}
	return "", errors.New("Cloudflare did not offer the R2 bucket item write permission")
}
