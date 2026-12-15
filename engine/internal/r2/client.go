// Package r2 connects Lockling to Cloudflare R2 using OAuth and S3.
package r2

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"

	"golang.org/x/oauth2"
)

const (
	apiURL          = "https://api.cloudflare.com/client/v4"
	CallbackAddress = "127.0.0.1:8976"
	CallbackPath    = "/cloudflare/callback"
	// MaxObjectSize is the maximum size of an encrypted R2 object.
	MaxObjectSize = (5 << 40) - (5 << 30)
)

var (
	ErrObjectTooLarge = errors.New("Cloudflare R2 supports up to 4.995 TiB per encrypted object")
	accountID         = regexp.MustCompile(`^[a-f0-9]{32}$`)
	bucketName        = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$`)
)

func OAuthConfig(id, scopes, redirect string) *oauth2.Config {
	return &oauth2.Config{
		ClientID: id, RedirectURL: redirect, Scopes: append(strings.Fields(scopes), "offline_access"),
		Endpoint: oauth2.Endpoint{
			AuthURL:   "https://dash.cloudflare.com/oauth2/auth",
			TokenURL:  "https://dash.cloudflare.com/oauth2/token",
			AuthStyle: oauth2.AuthStyleInParams,
		},
	}
}

type Account struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type Session struct {
	Token   oauth2.Token `json:"token"`
	Account Account      `json:"account"`
	Bucket  string       `json:"bucket"`
}

type Client struct {
	base          string
	oauthClientID string
	http          *http.Client
}

func NewClient(config *oauth2.Config, token *oauth2.Token, onRefresh func(oauth2.Token)) *Client {
	ctx := context.WithValue(context.Background(), oauth2.HTTPClient, &http.Client{
		Timeout:       30 * time.Second,
		CheckRedirect: refuseRedirect,
	})
	initial := *token
	source := savedSource{config.TokenSource(ctx, &initial), &initial, onRefresh}
	return &Client{base: apiURL, oauthClientID: config.ClientID, http: &http.Client{
		Transport:     &oauth2.Transport{Source: oauth2.ReuseTokenSource(&initial, &source)},
		CheckRedirect: refuseRedirect,
		Timeout:       30 * time.Second,
	}}
}

func refuseRedirect(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }

type savedSource struct {
	source oauth2.TokenSource
	last   *oauth2.Token
	save   func(oauth2.Token)
}

// ReuseTokenSource serializes calls to this source, including the save callback.
func (s *savedSource) Token() (*oauth2.Token, error) {
	token, err := s.source.Token()
	if err != nil {
		return nil, errors.New("Cloudflare sign-in could not be refreshed")
	}
	if token != s.last {
		s.last = token
		if s.save != nil {
			s.save(*token)
		}
	}
	return token, nil
}

type apiError struct {
	status int
	code   int
}

func (e *apiError) Error() string {
	return fmt.Sprintf("Cloudflare API returned HTTP %d (code %d)", e.status, e.code)
}

type response[T any] struct {
	Success bool                 `json:"success"`
	Result  T                    `json:"result"`
	Errors  []struct{ Code int } `json:"errors"`
	Info    struct {
		Cursor     string `json:"cursor"`
		TotalPages int    `json:"total_pages"`
		PerPage    int    `json:"per_page"`
		TotalCount int    `json:"total_count"`
	} `json:"result_info"`
}

func (c *Client) request(ctx context.Context, method, endpoint string, body io.Reader) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, method, c.base+endpoint, body)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	res, err := c.http.Do(req)
	if err != nil {
		return nil, err
	}
	if res.StatusCode >= 200 && res.StatusCode < 300 {
		return res, nil
	}
	defer res.Body.Close()
	var out response[json.RawMessage]
	_ = json.NewDecoder(io.LimitReader(res.Body, 64<<10)).Decode(&out)
	failure := &apiError{status: res.StatusCode}
	if len(out.Errors) != 0 {
		failure.code = out.Errors[0].Code
	}
	return nil, failure
}

func readJSON[T any](res *http.Response) (response[T], error) {
	defer res.Body.Close()
	var out response[T]
	if err := json.NewDecoder(res.Body).Decode(&out); err != nil {
		return out, err
	}
	if !out.Success {
		return out, fmt.Errorf("Cloudflare API did not confirm the operation")
	}
	return out, nil
}

func (c *Client) Accounts(ctx context.Context) ([]Account, error) {
	var accounts []Account
	for page := 1; ; page++ {
		res, err := c.request(ctx, http.MethodGet, fmt.Sprintf("/accounts?per_page=50&page=%d", page), nil)
		if err != nil {
			return nil, err
		}
		out, err := readJSON[[]Account](res)
		if err != nil {
			return nil, err
		}
		accounts = append(accounts, out.Result...)
		if page >= out.Info.TotalPages {
			return accounts, nil
		}
	}
}

func (c *Client) Buckets(ctx context.Context, account string) ([]string, error) {
	if !accountID.MatchString(account) {
		return nil, errors.New("invalid Cloudflare account ID")
	}
	var buckets []string
	query := url.Values{"per_page": {"100"}}
	for {
		res, err := c.request(ctx, http.MethodGet, "/accounts/"+account+"/r2/buckets?"+query.Encode(), nil)
		if err != nil {
			return nil, err
		}
		out, err := readJSON[struct {
			Buckets []struct{ Name string } `json:"buckets"`
		}](res)
		if err != nil {
			return nil, err
		}
		for _, bucket := range out.Result.Buckets {
			buckets = append(buckets, bucket.Name)
		}
		if out.Info.Cursor == "" {
			return buckets, nil
		}
		if out.Info.Cursor == query.Get("cursor") {
			return nil, errors.New("Cloudflare R2 returned an invalid bucket listing cursor")
		}
		query.Set("cursor", out.Info.Cursor)
	}
}
