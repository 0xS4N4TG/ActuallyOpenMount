#!/usr/bin/env bash
# Runs the engine's tests. They need no Google account: they use a local
# folder in place of Google Drive.
set -euo pipefail
cd "$(dirname "$0")/../engine"
go vet ./...
go test ./...
