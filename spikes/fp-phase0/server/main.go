// Command spike-server is the stand-in engine for the File Provider phase 0
// spike (docs/prd-file-provider.md, section 10). It serves one folder over
// HTTP on 127.0.0.1 with a bearer token, honours Range requests, accepts
// uploads, and prints every request the extension makes, so each check can
// be read off this terminal.
//
//	go run ./spikes/fp-phase0/server -dir ~/SpikeFiles
//
// It writes ~/Library/Application Support/SealdriveSpike/engine.json
// (mode 0600) with the port and token, the way the real engine will write
// fp-endpoint.json.
package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

type entry struct {
	Name    string `json:"name"`
	Size    int64  `json:"size"`
	ModTime int64  `json:"modTime"`
}

func main() {
	dir := flag.String("dir", "", "folder to serve (files only, no subfolders)")
	flag.Parse()
	if *dir == "" {
		log.Fatal("give -dir, a folder with a few files and one large video")
	}
	root, err := filepath.Abs(*dir)
	if err != nil {
		log.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(root, "uploads"), 0o755); err != nil {
		log.Fatal(err)
	}
	tok := make([]byte, 32)
	if _, err := rand.Read(tok); err != nil {
		log.Fatal(err)
	}
	token := hex.EncodeToString(tok)

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		log.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	writeEndpoint(port, token)

	mux := http.NewServeMux()
	mux.HandleFunc("GET /list", func(w http.ResponseWriter, r *http.Request) {
		des, err := os.ReadDir(root)
		if err != nil {
			http.Error(w, err.Error(), 500)
			return
		}
		var out []entry
		for _, de := range des {
			if de.IsDir() || strings.HasPrefix(de.Name(), ".") {
				continue
			}
			fi, err := de.Info()
			if err != nil {
				continue
			}
			out = append(out, entry{de.Name(), fi.Size(), fi.ModTime().Unix()})
		}
		sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
		_ = json.NewEncoder(w).Encode(out)
	})
	mux.HandleFunc("GET /file/{name}", func(w http.ResponseWriter, r *http.Request) {
		name := filepath.Base(r.PathValue("name"))
		f, err := os.Open(filepath.Join(root, name))
		if err != nil {
			http.Error(w, "no such file", 404)
			return
		}
		defer f.Close()
		fi, _ := f.Stat()
		rng := r.Header.Get("Range")
		if rng == "" {
			rng = "whole file"
		}
		log.Printf("CHECK 1  fetch %s: %s of %d bytes", name, rng, fi.Size())
		http.ServeContent(w, r, name, fi.ModTime(), f)
	})
	mux.HandleFunc("PUT /upload/{name}", func(w http.ResponseWriter, r *http.Request) {
		name := filepath.Base(r.PathValue("name"))
		dst, err := os.Create(filepath.Join(root, "uploads", name))
		if err != nil {
			http.Error(w, err.Error(), 500)
			return
		}
		n, err := io.Copy(dst, r.Body)
		dst.Close()
		if err != nil {
			http.Error(w, err.Error(), 500)
			return
		}
		log.Printf("CHECK 2  upload %s: received %d bytes (saved in uploads/)", name, n)
		_ = json.NewEncoder(w).Encode(entry{name, n, time.Now().Unix()})
	})
	mux.HandleFunc("POST /log", func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(io.LimitReader(r.Body, 4096))
		log.Printf("extension: %s", b)
	})

	auth := func(h http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Header.Get("Authorization") != "Bearer "+token {
				log.Printf("refused %s %s: bad token", r.Method, r.URL.Path)
				http.Error(w, "unauthorized", 401)
				return
			}
			h.ServeHTTP(w, r)
		})
	}
	fmt.Printf("Serving %s on 127.0.0.1:%d. Leave this running and watch for CHECK lines.\n", root, port)
	log.Fatal(http.Serve(ln, auth(mux)))
}

func writeEndpoint(port int, token string) {
	home, err := os.UserHomeDir()
	if err != nil {
		log.Fatal(err)
	}
	d := filepath.Join(home, "Library", "Application Support", "SealdriveSpike")
	if err := os.MkdirAll(d, 0o700); err != nil {
		log.Fatal(err)
	}
	b, _ := json.Marshal(map[string]any{"port": port, "token": token})
	if err := os.WriteFile(filepath.Join(d, "engine.json"), b, 0o600); err != nil {
		log.Fatal(err)
	}
}
