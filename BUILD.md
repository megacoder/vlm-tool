# Building `vlm-tool` (Go Branch)

The Go implementation of `vlm-tool` uses only the Go standard library—no third-party modules, C compiler, or autotools are required.

## Prerequisites

* **Go 1.24 or later** (`go version`)
* **Optional runtime tools:**
  * `.gz` and `.bz2` files are decompressed in-process (no external tools needed).
  * Reading `.xz` or legacy `.Z` files requires `xzcat` or `zcat` on your `PATH`.

## Clone and Switch to the Go Branch

```bash
git clone -b go git@github.com:megacoder/vlm-tool.git
cd vlm-tool
```

Or in an existing clone:

```bash
git checkout go
```

## Build

Build a native binary in the repository root:

```bash
go build -o vlm-tool .
```

For a smaller, stripped static release binary (recommended for deployment):

```bash
CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o vlm-tool .
```

On Windows PowerShell:

```powershell
$env:CGO_ENABLED="0"
go build -trimpath -ldflags="-s -w" -o vlm-tool.exe .
```

Verify the build:

```bash
./vlm-tool -v
```

## Cross-Compiling

Because there are no CGo dependencies, you can cross-compile from any OS:

```bash
# Linux x86_64
GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o vlm-tool-linux-amd64 .

# Linux ARM64
GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o vlm-tool-linux-arm64 .

# macOS Apple Silicon
GOOS=darwin GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o vlm-tool-darwin-arm64 .

# Windows x86_64
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o vlm-tool.exe .
```

## Install

Install into your Go bin directory (`$GOPATH/bin` or `$HOME/go/bin`):

```bash
go install .
```

Or install system-wide on Linux/macOS:

```bash
sudo install -m 0755 vlm-tool /usr/local/bin/vlm-tool
sudo install -m 0644 vlm-tool.1 /usr/local/share/man/man1/vlm-tool.1
```

## Run Tests and Checks

```bash
# Run unit and integration tests
go test -v ./...

# Run with the Go race detector (requires a C compiler / CGO_ENABLED=1)
go test -race -v ./...

# Static analysis
go vet ./...
```

## Quick Smoke Test

```bash
./vlm-tool -m -y 2026 tests/cut-block
./vlm-tool -y 2026 -s tests/messages
```
