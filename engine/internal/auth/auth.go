// Package auth runs browser sign-in for a desktop app: the browser
// opens the provider's page (Google, Cloudflare or Dropbox), the provider
// sends the user back to a one-time listener on this Mac, and the code is
// exchanged with PKCE. No password or token ever passes through anyone but
// the provider and this Mac.
package auth

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"net"
	"net/http"
	"sync"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/cloud"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/dropbox"
	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/r2"
	"golang.org/x/oauth2"
)

// Result is a finished sign-in.
type Result struct {
	TokenJSON string
	Err       error
}

// Flow is one sign-in attempt.
type Flow struct {
	URL      string
	done     chan Result
	srv      *http.Server
	listener net.Listener
	once     sync.Once
	finished Result
}

func random(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

const page = `<!doctype html><meta charset="utf-8"><title>Lockling</title>
<style>body{font:16px -apple-system,system-ui,sans-serif;display:grid;place-items:center;height:90vh;color:#222}
@media(prefers-color-scheme:dark){body{background:#1e1e1e;color:#eee}}</style>
<div><h2>%s</h2><p>%s</p></div>`

// Start begins a sign-in and returns the URL to open in the browser.
func Start(clientID, clientSecret string, timeout time.Duration) (*Flow, error) {
	if clientID == "" {
		return nil, errors.New("this build has no Google client ID; see docs/google-setup.md")
	}
	return start("Google", "127.0.0.1:0", "", "/", timeout, func(redirect string) *oauth2.Config {
		return cloud.OAuthConfig(clientID, clientSecret, redirect)
	}, []oauth2.AuthCodeOption{oauth2.AccessTypeOffline, oauth2.SetAuthURLParam("prompt", "consent")})
}

func StartCloudflare(clientID, scopes string, timeout time.Duration) (*Flow, error) {
	if clientID == "" || scopes == "" {
		return nil, errors.New("this build has no Cloudflare OAuth client; see docs/cloudflare-setup.md")
	}
	return start("Cloudflare", r2.CallbackAddress, "", r2.CallbackPath, timeout, func(redirect string) *oauth2.Config {
		return r2.OAuthConfig(clientID, scopes, redirect)
	}, nil)
}

// StartDropbox begins Dropbox sign-in (code flow with PKCE, no client
// secret). A refresh token is requested so Lockling stays signed in.
func StartDropbox(appKey string, timeout time.Duration) (*Flow, error) {
	return startDropbox(appKey, dropbox.CallbackAddress, timeout)
}

func startDropbox(appKey, address string, timeout time.Duration) (*Flow, error) {
	if appKey == "" {
		return nil, errors.New("this build has no Dropbox app key; see docs/dropbox-setup.md")
	}
	return start("Dropbox", address, dropbox.CallbackHost, dropbox.CallbackPath, timeout, func(redirect string) *oauth2.Config {
		return dropbox.OAuthConfig(appKey, redirect)
	}, []oauth2.AuthCodeOption{oauth2.SetAuthURLParam("token_access_type", "offline")})
}

// start listens on address and builds the sign-in URL. The redirect URI
// names redirectHost when it is set, else the address that was opened.
func start(provider, address, redirectHost, callback string, timeout time.Duration,
	config func(string) *oauth2.Config, options []oauth2.AuthCodeOption) (*Flow, error) {
	ln, err := net.Listen("tcp4", address)
	if err != nil {
		return nil, fmt.Errorf("couldn't open the local %s sign-in callback: %w", provider, err)
	}
	redirect := "http://" + ln.Addr().String() + callback
	if redirectHost != "" {
		_, port, _ := net.SplitHostPort(ln.Addr().String())
		redirect = "http://" + net.JoinHostPort(redirectHost, port) + callback
	}
	conf := config(redirect)
	state := random(24)
	verifier := oauth2.GenerateVerifier()
	f := &Flow{done: make(chan Result, 1), listener: ln}
	f.URL = conf.AuthCodeURL(state, append(options, oauth2.S256ChallengeOption(verifier))...)
	var exchange sync.Once

	mux := http.NewServeMux()
	mux.HandleFunc("GET "+callback, func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		if r.URL.Path != callback || q.Get("state") != state {
			http.Error(w, "unexpected request", http.StatusBadRequest)
			return
		}
		accepted := false
		exchange.Do(func() { accepted = true })
		if !accepted {
			http.Error(w, "sign-in callback already received", http.StatusConflict)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		if e := q.Get("error"); e != "" {
			fmt.Fprintf(w, page, "Sign-in cancelled", "You can close this tab and try again in Lockling.")
			f.finish(Result{Err: fmt.Errorf("%s sign-in was cancelled (%s)", provider, html.EscapeString(e))})
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
		defer cancel()
		tok, err := conf.Exchange(ctx, q.Get("code"), oauth2.VerifierOption(verifier))
		if err != nil {
			fmt.Fprintf(w, page, "Sign-in didn't finish", "Go back to Lockling and try again.")
			f.finish(Result{Err: fmt.Errorf("couldn't finish %s sign-in", provider)})
			return
		}
		if tok.RefreshToken == "" {
			fmt.Fprintf(w, page, "Sign-in didn't finish", "Offline access was unavailable. Try again.")
			f.finish(Result{Err: fmt.Errorf("%s returned no refresh token", provider)})
			return
		}
		if granted, _ := tok.Extra("scope").(string); provider == "Google" && granted != "" {
			if miss := cloud.MissingScopes(granted); len(miss) > 0 {
				fmt.Fprintf(w, page, "Lockling needs both permissions", "Go back to Lockling, sign in again, and leave both Google Drive boxes ticked.")
				f.finish(Result{Err: errors.New("Google sign-in left out a permission Lockling needs; sign in again and keep both Drive boxes ticked")})
				return
			}
		}
		if granted, _ := tok.Extra("scope").(string); provider == "Dropbox" && granted != "" {
			if miss := dropbox.MissingScopes(granted); len(miss) > 0 {
				fmt.Fprintf(w, page, "Lockling needs every permission", "Go back to Lockling, connect Dropbox again, and allow everything it asks for.")
				f.finish(Result{Err: errors.New("Dropbox sign-in left out a permission Lockling needs; connect again and allow everything it asks for")})
				return
			}
		}
		b, _ := json.Marshal(tok)
		fmt.Fprintf(w, page, "You're signed in", "You can close this tab and go back to Lockling.")
		f.finish(Result{TokenJSON: string(b)})
	})
	f.srv = &http.Server{Handler: mux, ReadHeaderTimeout: 10 * time.Second}
	go func() { _ = f.srv.Serve(ln) }()
	go func() {
		time.Sleep(timeout)
		f.finish(Result{Err: errors.New("sign-in timed out")})
	}()
	return f, nil
}

func (f *Flow) finish(r Result) {
	f.once.Do(func() {
		f.finished = r
		_ = f.listener.Close()
		f.done <- r
		go func() {
			time.Sleep(time.Second) // let the browser get its page
			_ = f.srv.Close()
		}()
	})
}

// Cancel stops the flow.
func (f *Flow) Cancel() { f.finish(Result{Err: errors.New("sign-in cancelled")}) }

// Wait blocks until sign-in ends or ctx is done.
func (f *Flow) Wait(ctx context.Context) Result {
	select {
	case r := <-f.done:
		f.done <- r // let later callers see it too
		return r
	case <-ctx.Done():
		return Result{Err: ctx.Err()}
	}
}
