package main

import (
	"bytes"
	"compress/gzip"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestBuiltinRulesCompileAndPrecedence(t *testing.T) {
	rs := &RuleSet{}
	for _, p := range builtinTriggers {
		rs.Add(p)
	}
	rs.Compile()

	tested := make([]uint32, len(rs.Rules))
	var stamp uint32

	// "read-only" must match before "only"
	idx := rs.Match([]byte("EXT4-fs: remounting filesystem read-only"), tested, &stamp)
	if idx == noMatch || rs.Rules[idx].Pattern != "read-?only" {
		t.Fatalf("expected read-?only match, got idx=%d", idx)
	}

	// Fixed typos: "certificate", "fencing", "peer"
	for _, sample := range []string{
		"ssl: invalid certificate expired",
		"dlm: fencing node02",
		"snmpd: Got trap from peer 10.0.0.1",
	} {
		if rs.Match([]byte(sample), tested, &stamp) == noMatch {
			t.Fatalf("expected match for %q", sample)
		}
	}

	// Unanchored top-level alternation user rule
	userRS := &RuleSet{}
	userRS.Add("foo|bar")
	userRS.Compile()
	ut := make([]uint32, 1)
	var us uint32
	if userRS.Match([]byte("hello BAR world"), ut, &us) != 0 {
		t.Fatalf("expected top-level alternation match")
	}
}

func TestTimeParseUSAAndISO(t *testing.T) {
	var tc TimeCache
	ts1, off1, ok1 := tc.ParseFast(TimeKindUSA, 2026, []byte("Jun 12 21:09:45 tristr12db1 kernel: hi"))
	if !ok1 || off1 != 16 {
		t.Fatalf("USA parse failed: ok=%v off=%d", ok1, off1)
	}
	fmtUSA := string(tc.FormatFast(TimeKindUSA, ts1))
	if fmtUSA != "Jun 12 21:09:45" {
		t.Fatalf("expected Jun 12 21:09:45 (DST preserved), got %q", fmtUSA)
	}

	ts2, off2, ok2 := tc.ParseFast(TimeKindISO, 2026, []byte("2026-06-12T21:09:45-05:00 host1 kernel: panic"))
	if !ok2 || off2 != 26 || ts2 == 0 {
		t.Fatalf("ISO parse failed: ok=%v off=%d ts=%d", ok2, off2, ts2)
	}
}

func TestEndToEndMergeStanzasAndGzip(t *testing.T) {
	dir := t.TempDir()
	gzPath := filepath.Join(dir, "node1.gz")
	f, err := os.Create(gzPath)
	if err != nil {
		t.Fatal(err)
	}
	gw := gzip.NewWriter(f)
	_, _ = gw.Write([]byte("Jun 12 21:09:45 h1 kernel: ------------[ cut here ]------------\n"))
	_, _ = gw.Write([]byte("Jun 12 21:09:45 h1 kernel: inner oops line\n"))
	_, _ = gw.Write([]byte("Jun 12 21:09:45 h1 kernel: ---[ end trace 1234 ]---\n"))
	_, _ = gw.Write([]byte("Jun 12 21:09:45 h1 kernel: normal trailing line\n"))
	_ = gw.Close()
	_ = f.Close()

	cfg := &Config{
		Me:               "vlm-tool",
		Thumb:            "- ",
		MarkEntries:      true,
		Colorize:         true,
		LoadBuiltinRules: true,
		Year:             2026,
		DateKind:         TimeKindUSA,
		FutureCutoff:     1 << 60,
		Workers:          2,
	}
	triggers := &RuleSet{}
	for _, p := range builtinTriggers {
		triggers.Add(p)
	}
	triggers.Compile()
	ignores := &RuleSet{}
	ignores.Compile()

	results := ingestFiles(cfg, triggers, ignores, []string{gzPath})
	var stats LogStats
	nonfatal := 0
	flat, hosts := mergeResults(results, triggers, &stats, &nonfatal)
	postProcess(flat, len(hosts.Names))

	var out bytes.Buffer
	printEntries(&out, cfg, flat, hosts, &stats)
	lines := strings.Split(strings.TrimSuffix(out.String(), "\n"), "\n")
	if len(lines) != 4 {
		t.Fatalf("expected 4 output lines, got %d:\n%s", len(lines), out.String())
	}
	if !strings.HasPrefix(lines[0], "- ") || !strings.HasPrefix(lines[1], "- ") || !strings.HasPrefix(lines[2], "- ") {
		t.Fatalf("expected first 3 lines marked by oops stanza:\n%s", out.String())
	}
	if !strings.HasPrefix(lines[3], "  ") {
		t.Fatalf("expected 4th line unmarked:\n%s", out.String())
	}
}
