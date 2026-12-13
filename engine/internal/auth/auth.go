// Package auth runs "Sign in with Google" for a desktop app: the browser
// opens Google's page, Google sends the user back to a one-time listener
// on 127.0.0.1, and the code is exchanged with PKCE. No password or token
// ever passes through anyone but Google and this Mac.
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
	once     sync.Once
	finished Result
}

func random(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

const page = `<!doctype html><meta charset="utf-8"><title>Sealdrive</title>
<style>body{font:16px -apple-system,system-ui,sans-serif;display:grid;place-items:center;height:90vh;color:#222}
@media(prefers-color-scheme:dark){body{background:#1e1e1e;color:#eee}}</style>
<div><h2>%s</h2><p>%s</p></div>`

// Start begins a sign-in and returns the URL to open in the browser.
func Start(clientID, clientSecret string, timeout time.Duration) (*Flow, error) {
	if clientID == "" {
		return nil, errors.New("this build has no Google client ID; see docs/google-setup.md")
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	redirect := fmt.Sprintf("http://127.0.0.1:%d/", ln.Addr().(*net.TCPAddr).Port)
	conf := cloud.OAuthConfig(clientID, clientSecret, redirect)
	state := random(24)
	verifier := oauth2.GenerateVerifier()
	f := &Flow{done: make(chan Result, 1)}
	f.URL = conf.AuthCodeURL(state,
		oauth2.AccessTypeOffline,
		oauth2.SetAuthURLParam("prompt", "consent"),
		oauth2.S256ChallengeOption(verifier))

	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		if q.Get("state") != state {
			http.Error(w, "unexpected request", http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		if e := q.Get("error"); e != "" {
			fmt.Fprintf(w, page, "Sign-in cancelled", "You can close this tab and try again in Sealdrive.")
			f.finish(Result{Err: fmt.Errorf("Google sign-in was cancelled (%s)", html.EscapeString(e))})
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
		defer cancel()
		tok, err := conf.Exchange(ctx, q.Get("code"), oauth2.VerifierOption(verifier))
		if err != nil {
			fmt.Fprintf(w, page, "Sign-in didn't finish", "Go back to Sealdrive and try again.")
			f.finish(Result{Err: fmt.Errorf("finish Google sign-in: %w", err)})
			return
		}
		if tok.RefreshToken == "" {
			fmt.Fprintf(w, page, "Sign-in didn't finish", "Google didn't allow offline access. Try again.")
			f.finish(Result{Err: errors.New("Google returned no refresh token")})
			return
		}
		if granted, _ := tok.Extra("scope").(string); granted != "" {
			if miss := cloud.MissingScopes(granted); len(miss) > 0 {
				fmt.Fprintf(w, page, "Sealdrive needs both permissions", "Go back to Sealdrive, sign in again, and leave both Google Drive boxes ticked.")
				f.finish(Result{Err: errors.New("Google sign-in left out a permission Sealdrive needs; sign in again and keep both Drive boxes ticked")})
				return
			}
		}
		b, _ := json.Marshal(tok)
		fmt.Fprintf(w, page, "You're signed in", "You can close this tab and go back to Sealdrive.")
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
