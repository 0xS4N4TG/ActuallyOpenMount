package r2

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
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
}

func (p *bucketCredentials) Retrieve(ctx context.Context) (aws.Credentials, error) {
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
		return aws.Credentials{}, fmt.Errorf("couldn't provision an R2 credential. Check the Cloudflare OAuth token-provisioning permission and your account role: %w", err)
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
	return aws.Credentials{
		AccessKeyID: out.Result.ID, SecretAccessKey: hex.EncodeToString(digest[:]),
		Source: "Cloudflare R2 OAuth", CanExpire: true, Expires: expiry,
	}, nil
}

func (p *bucketCredentials) writePermissionGroup(ctx context.Context, tokens string) (string, error) {
	const permission = "Workers R2 Storage Bucket Item Write"
	query := url.Values{
		"scope": {"com.cloudflare.edge.r2.bucket"},
		"name":  {permission},
	}
	res, err := p.client.request(ctx, http.MethodGet, tokens+"/permission_groups?"+query.Encode(), nil)
	if err != nil {
		return "", fmt.Errorf("couldn't look up R2 token permissions. Check the Cloudflare OAuth token-provisioning permission and your account role: %w", err)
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
