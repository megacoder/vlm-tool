#!/usr/bin/env bash
# ============================================================================
# tests/e2e_tests.sh — End-to-end CLI, ingest, and parsing tests for vlm-tool
# ============================================================================
set -euo pipefail

BIN="${1:-./vlm-tool}"
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

PASS=0
FAIL=0

assert_eq() {
    local desc="$1"
    local expected="$2"
    local actual="$3"
    if [[ "$expected" == "$actual" ]]; then
        echo "  [PASS] $desc"
        PASS=$((PASS + 1))
    else
        echo "  [FAIL] $desc"
        echo "    expected: $expected"
        echo "    actual:   $actual"
        FAIL=$((FAIL + 1))
    fi
}

assert_contains() {
    local desc="$1"
    local needle="$2"
    local haystack="$3"
    if [[ "$haystack" == *"$needle"* ]]; then
        echo "  [PASS] $desc"
        PASS=$((PASS + 1))
    else
        echo "  [FAIL] $desc (missing: $needle)"
        FAIL=$((FAIL + 1))
    fi
}

echo "Running end-to-end CLI & parsing tests against: $BIN"

# 1. Version flag (-v)
ver_out="$("$BIN" -v)"
assert_eq "version output (-v)" "vlm-tool 2.2.31" "$ver_out"

# 2. List built-in triggers (-l with empty stdin)
trig_cnt="$("$BIN" -l - < /dev/null | wc -l | tr -d ' ')"
assert_eq "list built-in triggers count (-l)" "121" "$trig_cnt"

# 3. Disable built-ins (-n) + custom trigger (-a)
cat > "$TMPDIR/custom.log" << 'EOF'
Jun 12 10:00:01 node1 app: normal message
Jun 12 10:00:02 node1 app: special_needle occurred
Jun 12 10:00:03 node1 app: panic should not match with -n
EOF
out_na="$("$BIN" -y 2026 -n -a special_needle "$TMPDIR/custom.log")"
assert_contains "-n -a matches custom rule" "special_needle occurred" "$out_na"
if [[ "$out_na" == *"panic"* ]]; then
    echo "  [FAIL] -n should disable builtin 'panic' trigger"
    FAIL=$((FAIL + 1))
else
    echo "  [PASS] -n suppresses builtin triggers"
    PASS=$((PASS + 1))
fi

# 4. Option ingest files (-A bulk triggers and -I bulk ignores)
cat > "$TMPDIR/bulk_triggers.txt" << 'EOF'
   custom_alpha
	custom_beta   
EOF
cat > "$TMPDIR/bulk_ignores.txt" << 'EOF'
  ignore_me
EOF
cat > "$TMPDIR/bulk.log" << 'EOF'
Jun 12 10:00:01 node1 app: custom_alpha event
Jun 12 10:00:02 node1 app: custom_beta ignore_me dropped
Jun 12 10:00:03 node1 app: custom_beta kept
EOF
out_bulk="$("$BIN" -y 2026 -n -A "$TMPDIR/bulk_triggers.txt" -I "$TMPDIR/bulk_ignores.txt" "$TMPDIR/bulk.log")"
assert_contains "-A matches custom_alpha" "custom_alpha event" "$out_bulk"
assert_contains "-A matches custom_beta" "custom_beta kept" "$out_bulk"
if [[ "$out_bulk" == *"ignore_me"* ]]; then
    echo "  [FAIL] -I failed to drop ignore_me line"
    FAIL=$((FAIL + 1))
else
    echo "  [PASS] -I drops ignored pattern from bulk file"
    PASS=$((PASS + 1))
fi

# 5. Stanza highlighting on tests/cut-block and tests/mem-info
cut_out="$("$BIN" -y 2026 -m tests/cut-block)"
cut_marked="$(printf '%s\n' "$cut_out" | grep -c '^- ' || true)"
assert_eq "cut-block stanza marked lines" "20" "$cut_marked"

mem_out="$("$BIN" -y 2026 -m tests/mem-info)"
assert_contains "mem-info stanza starts with Mem-Info" "- " "$mem_out"

# 6. Multi-node chronological merge & host clustering
cat > "$TMPDIR/node2.log" << 'EOF'
Jun 12 10:00:05 nodeB kernel: panic B1
Jun 12 10:00:01 nodeB kernel: panic B0
EOF
cat > "$TMPDIR/node1.log" << 'EOF'
Jun 12 10:00:01 nodeA kernel: panic A0
Jun 12 10:00:03 nodeA kernel: panic A1
EOF
merge_out="$("$BIN" -y 2026 "$TMPDIR/node2.log" "$TMPDIR/node1.log")"
expected_order="$(printf '%s\n' "$merge_out" | awk '{print $4, $7}')"
assert_eq "multi-node sort by timestamp then host" "$(printf 'nodeA A0\nnodeB B0\nnodeA A1\nnodeB B1')" "$expected_order"

# 7. Compressed inputs (.gz, .bz2, .xz)
gzip -c "$TMPDIR/node1.log" > "$TMPDIR/node1.log.gz"
gz_out="$("$BIN" -y 2026 "$TMPDIR/node1.log.gz")"
assert_contains "gzip (.gz) input" "panic A1" "$gz_out"

if command -v bzip2 >/dev/null 2>&1; then
    bzip2 -c "$TMPDIR/node1.log" > "$TMPDIR/node1.log.bz2"
    bz2_out="$("$BIN" -y 2026 "$TMPDIR/node1.log.bz2")"
    assert_contains "bzip2 (.bz2) input" "panic A1" "$bz2_out"
fi

if command -v xz >/dev/null 2>&1; then
    xz -c "$TMPDIR/node1.log" > "$TMPDIR/node1.log.xz"
    xz_out="$("$BIN" -y 2026 "$TMPDIR/node1.log.xz")"
    assert_contains "xz (.xz) input" "panic A1" "$xz_out"
fi

# 8. Gap detection (-g -G), custom thumb (-t), line numbers (-N), rules (-r), colors (-c), dump (-D), stats (-s)
cat > "$TMPDIR/gap.log" << 'EOF'
Jun 12 10:00:00 host1 kernel: panic first\ncontinued line
Jun 12 11:05:10 host1 kernel: normal after gap
EOF
gap_out="$("$BIN" -y 2026 -g -G 60 -t ">> " -N -r -c -D -s "$TMPDIR/gap.log" 2>"$TMPDIR/gap.err")"
assert_contains "-g gap banner" "1-hour 5-minute 10-second gap detected." "$gap_out"
assert_contains "-t custom thumb" ">> " "$gap_out"
assert_contains "-D rule hit table" "R U L E" "$gap_out"
assert_contains "literal \\n continuation split" "continued line" "$gap_out"
assert_contains "-s stats output on stderr" "entries read." "$(cat "$TMPDIR/gap.err")"

# 9. Incident window (-w -W) and output redirect (-o)
cat > "$TMPDIR/win.log" << 'EOF'
Jun 12 08:00:00 host1 kernel: panic too_early
Jun 12 10:05:00 host1 kernel: panic inside_window
Jun 12 12:00:00 host1 kernel: panic too_late
EOF
"$BIN" -y 2026 -w "Jun 12 10:00:00" -W 10m -o "$TMPDIR/win.out" "$TMPDIR/win.log"
win_text="$(cat "$TMPDIR/win.out")"
assert_contains "-w/-W keeps in-window entry" "inside_window" "$win_text"
if [[ "$win_text" == *"too_early"* || "$win_text" == *"too_late"* ]]; then
    echo "  [FAIL] -w/-W leaked out-of-window entry"
    FAIL=$((FAIL + 1))
else
    echo "  [PASS] -w/-W filters out-of-window entries and -o writes file"
    PASS=$((PASS + 1))
fi

# 10. ISO-8601 date mode (-d ISO) via stdin (-)
iso_out="$(printf '2026-06-12T21:09:45.000000-0500 host1 kernel: panic iso_ok\n' | "$BIN" -d ISO -)"
assert_contains "-d ISO stdin parsing" "panic iso_ok" "$iso_out"

# 11. Error handling & exit codes
if "$BIN" -y 2026 "$TMPDIR/does_not_exist.log" >/dev/null 2>&1; then
    echo "  [FAIL] missing input file should return exit code 1"
    FAIL=$((FAIL + 1))
else
    echo "  [PASS] missing input file returns non-zero exit code"
    PASS=$((PASS + 1))
fi

if "$BIN" -d BOGUS "$TMPDIR/custom.log" >/dev/null 2>&1; then
    echo "  [FAIL] invalid -d date type should fail"
    FAIL=$((FAIL + 1))
else
    echo "  [PASS] invalid -d date type returns non-zero"
    PASS=$((PASS + 1))
fi

if "$BIN" -A "$TMPDIR/no_such_bulk" "$TMPDIR/custom.log" >/dev/null 2>&1; then
    echo "  [FAIL] missing -A bulk file should fail"
    FAIL=$((FAIL + 1))
else
    echo "  [PASS] missing -A bulk file returns non-zero"
    PASS=$((PASS + 1))
fi

echo ""
echo "End-to-end tests: $PASS passed, $FAIL failed."
[[ "$FAIL" -eq 0 ]]
