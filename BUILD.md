# Building `vlm-tool` (Rust Branch)

The Rust implementation uses pure-Rust crates (`regex`, `regex-automata`, `memmap2`, `memchr`, `flate2`, `bzip2-rs`, `chrono`)—no C compiler, autotools, or external compression libraries are required to build.

## Prerequisites

* **Rust 1.85 or later** (Edition 2024) and **Cargo** (`rustc --version`, `cargo --version`)
  * Install via [rustup](https://rustup.rs/): `curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh`
* **Optional runtime tools:**
  * `.gz` and `.bz2` files are decompressed in-process (pure Rust, no external tools needed).
  * Reading `.xz` or legacy `.Z` files requires `xzcat` or `zcat` on your `PATH`.

## Clone and Switch to the Rust Branch

```bash
git clone -b rust git@github.com:megacoder/vlm-tool.git
cd vlm-tool
```

Or in an existing clone:

```bash
git checkout rust
```

## Build

Build the optimized release binary (`opt-level = 3`, thin LTO):

```bash
cargo build --release
```

The compiled binary is placed at `target/release/vlm-tool` (or `target\release\vlm-tool.exe` on Windows).

For maximum throughput on the local CPU (enables native AVX2/SIMD instructions):

```bash
RUSTFLAGS="-C target-cpu=native" cargo build --release
```

On Windows PowerShell:

```powershell
$env:RUSTFLAGS="-C target-cpu=native"
cargo build --release
```

Verify the build:

```bash
./target/release/vlm-tool -v
```

## Install

Install into Cargo's bin directory (`~/.cargo/bin`):

```bash
cargo install --path .
```

Or install system-wide on Linux/macOS:

```bash
sudo install -m 0755 target/release/vlm-tool /usr/local/bin/vlm-tool
sudo install -m 0644 vlm-tool.1 /usr/local/share/man/man1/vlm-tool.1
```

## Run Tests and Checks

```bash
# Run unit and integration tests
cargo test

# Run linter with all warnings treated as errors
cargo clippy --all-targets -- -D warnings
```

## Quick Smoke Tests

```bash
./target/release/vlm-tool -m -y 2026 tests/cut-block
./target/release/vlm-tool -y 2026 -s tests/messages
printf "2026-06-12T21:09:45-05:00 host1 kernel: panic now\n" | ./target/release/vlm-tool -d ISO -m -N -D -
```
