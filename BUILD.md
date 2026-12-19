# Building `vlm-tool` (x86_64 Assembly Branch)

The `asm` branch implements `vlm-tool` in modular **x86_64 Linux assembly** (GNU Assembler, Intel syntax, System V AMD64 ABI, PIE-clean, non-executable stack, DWARF `.cfi_*` unwind metadata), linking directly against standard `libc` and `libm` with exact command-line, option-file, and log-parsing parity with `master`.

## Prerequisites

* **Linux x86_64** (native or WSL2 Ubuntu/Debian/Fedora)
* **GCC / GNU Binutils (`as`, `ld`)** and **GNU Make** (`gcc`, `make`)
* **Optional runtime tools** (matching `master`):
  * `/bin/zcat` (`.gz`, `.Z`), `/bin/bzcat` (`.bz2`), `/bin/xzcat` (`.xz`)

## Clone and Switch to the Assembly Branch

```bash
git clone -b asm git@github.com:megacoder/vlm-tool.git
cd vlm-tool
```

Or in an existing clone:

```bash
git checkout asm
```

## Build

```bash
make
```

This assembles the modular sources under `src/`:

* `src/defs.inc` — System V AMD64 ABI constants, struct offsets, and assembler macros
* `src/xprintf.s` — Variadic debug logging (`va_list` register save area + `vasprintf`)
* `src/pool.s` — `xmalloc`, `xstrdup`, and chunked object pool allocator/iterators
* `src/utils.s` — POSIX ERE compilation and matching (`regcomp`/`regexec`)
* `src/builtins.s` — All 121 built-in trigger patterns (exact `master` order)
* `src/stanzas.s` — Multi-line stanza tables and rule matching (`oops`, `trace`, `meminfo`, `task`, `pvm`)
* `src/post_process.s` — Per-host stanza state-machine pass
* `src/vlm_tool.s` — CLI parsing (`getopt`), bulk option ingest (`-A`/`-I`), file/pipe ingestion, timestamp parsing, sorting, colorized/gap/line-numbered formatting, and statistics
* `src/main.s` — Entry point delegating to `vlm_main` (kept separate for direct unit-test linking)

Verify the build:

```bash
./vlm-tool -v
```

## Run Unit and End-to-End Tests

```bash
# Run both direct C-to-ASM ABI/unit tests and end-to-end CLI/parsing tests
make test

# Or run individually:
make unit-test
make e2e-test
```

## Install

```bash
sudo make install
```

## Quick Smoke Tests

```bash
./vlm-tool -y 2026 -m tests/cut-block
./vlm-tool -y 2026 -m -c -r -N -D -s tests/messages
```
