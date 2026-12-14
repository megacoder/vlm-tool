# Building `vlm-tool` (C Branch)

The refactored C11 implementation builds with zero mandatory third-party libraries (POSIX `pthreads` + standard C/POSIX libc only), and automatically enables in-process gzip decompression when `zlib` development headers are installed.

## Prerequisites

* **C11 compiler:** `gcc` (recommended) or `clang`
* **GNU Make** (`make`)
* **Recommended (for in-process `.gz` decompression):** `zlib` development headers and `pkg-config`
  * Fedora / RHEL / Rocky / Alma: `sudo dnf install gcc make zlib-devel pkgconf-pkg-config`
  * Debian / Ubuntu: `sudo apt install build-essential zlib1g-dev pkg-config`
* **Optional (only if building via Autotools):** `autoconf`, `automake`
* **Optional runtime tools:**
  * `.gz` is handled in-process when built with `zlib` (otherwise falls back to `zcat`).
  * `.bz2`, `.xz`, and legacy `.Z` files use `bzcat`, `xzcat`, and `zcat` directly via `execvp` (no shell).

## Clone and Switch to the C Branch

```bash
git clone -b c git@github.com:megacoder/vlm-tool.git
cd vlm-tool
```

Or in an existing clone:

```bash
git checkout c
```

## Build Option 1: Direct Make *(Fastest, no Autotools required)*

```bash
make -f Makefile.direct
```

This compiles with `-std=gnu11 -O3 -march=native -Wall -Wextra -Werror -pthread` and automatically detects `zlib` via `pkg-config`.

To build a portable binary (without `-march=native`) or with `clang`:

```bash
make -f Makefile.direct CC=clang CFLAGS='-std=gnu11 -O3 -Wall -Wextra -Werror -DVERSION="2.3.0-c" -Isrc'
```

Verify the build:

```bash
./vlm-tool -v
```

## Build Option 2: Autotools (`./configure && make`)

```bash
./autogen.sh
./configure
make
```

## Install

If built with `Makefile.direct`:

```bash
sudo install -m 0755 vlm-tool /usr/local/bin/vlm-tool
sudo install -m 0644 vlm-tool.1 /usr/local/share/man/man1/vlm-tool.1
```

If built with Autotools:

```bash
sudo make install
```

## Sanitizer / Debug Build

To build with AddressSanitizer and UndefinedBehaviorSanitizer:

```bash
make -f Makefile.direct clean
make -f Makefile.direct \
  CFLAGS='-std=gnu11 -O1 -g -fsanitize=address,undefined -Wall -Wextra -Werror -DVERSION="2.3.0-c" -Isrc' \
  LDFLAGS='-pthread -fsanitize=address,undefined'
```

## Quick Smoke Tests

```bash
./vlm-tool -m -y 2026 tests/cut-block
./vlm-tool -y 2026 -s tests/messages
printf "2026-06-12T21:09:45-05:00 host1 kernel: panic now\n" | ./vlm-tool -d ISO -m -N -D -
```
