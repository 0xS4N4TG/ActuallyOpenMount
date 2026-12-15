// Command sealdrive-engine is the background process of the Sealdrive Mac
// app. It is started by the app, reads its settings as one JSON object on
// stdin, prints {"port":N} on stdout when ready, and serves the control
// API on 127.0.0.1:N. It exits when stdin closes (the app quit) or on
// POST /shutdown.
package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"github.com/0xS4N4TG/ActuallyOpenMount/engine/internal/engine"
	rfs "github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/config"
)

var version = "dev"

func main() {
	if len(os.Args) > 1 && os.Args[1] == "--version" {
		fmt.Println("sealdrive-engine", version)
		return
	}
	in := bufio.NewReader(os.Stdin)
	line, err := in.ReadBytes('\n')
	if err != nil && len(line) == 0 {
		log.Fatalf("read settings: %v", err)
	}
	var cfg engine.Config
	if err := json.Unmarshal(line, &cfg); err != nil {
		log.Fatalf("bad settings: %v", err)
	}
	if len(cfg.APIToken) < 16 {
		log.Fatal("apiToken must be at least 16 characters")
	}
	// rclone must never read or write an rclone.conf on the user's Mac:
	// keep its config in memory only.
	_ = config.SetConfigPath("")
	ci := rfs.GetConfig(context.Background())
	ci.LogLevel = rfs.LogLevelNotice

	e := engine.New(cfg)
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		log.Fatal(err)
	}
	done := make(chan struct{})
	stop := func() {
		select {
		case <-done:
		default:
			close(done)
		}
	}
	srv := &http.Server{Handler: e.Handler(stop), ReadHeaderTimeout: 10 * time.Second}
	go func() { _ = srv.Serve(ln) }()
	port := ln.Addr().(*net.TCPAddr).Port
	// The Finder extension finds the engine through this file (it can't
	// read our stdout). A new engineGen tells it the engine restarted.
	if cfg.SupportDir != "" {
		ep := engine.Endpoint{Port: port, Token: cfg.APIToken, EngineGen: strconv.FormatInt(time.Now().UnixNano(), 36)}
		if err := engine.WriteEndpoint(cfg.SupportDir, ep); err != nil {
			log.Printf("write fp-endpoint.json: %v", err)
		}
		defer engine.RemoveEndpoint(cfg.SupportDir, ep)
	}
	out, _ := json.Marshal(map[string]any{"port": port, "version": version})
	fmt.Println(string(out))

	// Quit when the app goes away (stdin closes) or on a signal.
	go func() {
		_, _ = io.Copy(io.Discard, in)
		stop()
	}()
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGINT, syscall.SIGTERM)
	select {
	case <-done:
	case <-sig:
	}
	_ = e.Eject()
	e.CloseCloudCredentials()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(ctx)
}
