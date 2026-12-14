package main

import (
	"bufio"
	"bytes"
	"fmt"
	"io"
	"os"
	"strconv"
	"strings"
)

const (
	secPerMinute = 60
	secPerHour   = 3600
	secPerDay    = 86400
)

var (
	sgrRed     = []byte("\033[1;31;22;47m")
	sgrReset   = []byte("\033[0m")
	hostColors = [6][]byte{
		[]byte("\033[1;31m"),
		[]byte("\033[1;32m"),
		[]byte("\033[1;33m"),
		[]byte("\033[1;34m"),
		[]byte("\033[1;35m"),
		[]byte("\033[1;36m"),
	}
	spaces64   = bytes.Repeat([]byte{' '}, 64)
	escNewline = []byte(`\n`)
)

func writeSpaces(bw *bufio.Writer, count int) {
	for count > 0 {
		chunk := count
		if chunk > len(spaces64) {
			chunk = len(spaces64)
		}
		_, _ = bw.Write(spaces64[:chunk])
		count -= chunk
	}
}

func writeGapBanner(bw *bufio.Writer, noThumb []byte, delta int64) {
	seconds := delta
	days := seconds / secPerDay
	seconds -= days * secPerDay
	hours := seconds / secPerHour
	seconds -= hours * secPerHour
	minutes := seconds / secPerMinute
	seconds -= minutes * secPerMinute

	var b strings.Builder
	if days > 0 {
		fmt.Fprintf(&b, " %d-day", days)
	}
	if hours > 0 {
		fmt.Fprintf(&b, " %d-hour", hours)
	}
	if minutes > 0 {
		fmt.Fprintf(&b, " %d-minute", minutes)
	}
	if seconds > 0 || b.Len() == 0 {
		v := seconds
		if b.Len() == 0 {
			v = delta
		}
		fmt.Fprintf(&b, " %d-second", v)
	}
	_ = bw.WriteByte('\n')
	_, _ = bw.Write(noThumb)
	_, _ = bw.WriteString("***")
	_, _ = bw.WriteString(b.String())
	_, _ = bw.WriteString(" gap detected. ***\n\n")
}

func emitResidLines(bw *bufio.Writer, s []byte, indent int) {
	if len(s) == 0 {
		_ = bw.WriteByte('\n')
		return
	}
	p := s
	doIndent := false
	for len(p) > 0 {
		idx := bytes.Index(p, escNewline)
		var seg []byte
		if idx < 0 {
			seg = p
			p = nil
		} else {
			seg = p[:idx]
			p = p[idx+2:]
		}
		if doIndent {
			writeSpaces(bw, indent)
			_ = bw.WriteByte(' ')
		}
		_, _ = bw.Write(seg)
		_ = bw.WriteByte('\n')
		doIndent = true
	}
}

func printEntries(w io.Writer, cfg *Config, flat []*Entry, hosts *HostTable, stats *LogStats) {
	bw := bufio.NewWriterSize(w, 256*1024)
	defer bw.Flush()

	thumbBytes := []byte(cfg.Thumb)
	noThumb := bytes.Repeat([]byte{' '}, len(thumbBytes))

	linenoWidth := 1
	if cfg.WantLineno {
		for n := len(flat); n >= 10; n /= 10 {
			linenoWidth++
		}
	}

	hlen := hosts.MaxLen
	var tc TimeCache
	var numBuf [32]byte
	var colorScratch []byte

	var lastTS int64
	haveLastTS := false

	for i, e := range flat {
		indent := 0
		stats.Output++

		if cfg.DoGap {
			if haveLastTS {
				delta := e.Timestamp - lastTS
				if delta >= cfg.GapThreshold {
					writeGapBanner(bw, noThumb, delta)
				}
			}
			lastTS = e.Timestamp
			haveLastTS = true
		}

		if cfg.MarkEntries {
			if e.TriggerRS == nil {
				_, _ = bw.Write(noThumb)
			} else {
				_, _ = bw.Write(thumbBytes)
			}
			indent += len(thumbBytes)
		}

		if cfg.WantLineno {
			nb := strconv.AppendInt(numBuf[:0], int64(i+1), 10)
			if len(nb) < linenoWidth {
				writeSpaces(bw, linenoWidth-len(nb))
			}
			_, _ = bw.Write(nb)
			_ = bw.WriteByte(' ')
			indent += linenoWidth
		}

		if cfg.ShowRules {
			var rname string
			if e.TriggerRS != nil && e.TriggerIdx >= 0 {
				rname = e.TriggerRS.Rules[e.TriggerIdx].Pattern
			}
			if len(rname) > 15 {
				_, _ = bw.WriteString(rname[:15])
			} else {
				_, _ = bw.WriteString(rname)
				if len(rname) < 15 {
					writeSpaces(bw, 15-len(rname))
				}
			}
			_ = bw.WriteByte(' ')
			indent += 16
		}

		when := tc.FormatFast(cfg.DateKind, e.Timestamp)
		_, _ = bw.Write(when)
		_ = bw.WriteByte(' ')
		indent += len(when) + 1

		hname := hosts.Names[e.HostID]
		if cfg.Colorize {
			_, _ = bw.Write(hostColors[(e.HostID+1)%6])
			_, _ = bw.WriteString(hname)
			if hlen > len(hname) {
				writeSpaces(bw, hlen-len(hname))
			}
			_ = bw.WriteByte(' ')
			_, _ = bw.Write(sgrReset)
		} else {
			_, _ = bw.WriteString(hname)
			if hlen > len(hname) {
				writeSpaces(bw, hlen-len(hname))
			}
			_ = bw.WriteByte(' ')
		}
		indent += hlen

		resid := e.Resid()
		if cfg.Colorize && e.TriggerRS != nil && e.TriggerIdx >= 0 {
			if so, eo, ok := e.TriggerRS.FindSpan(int(e.TriggerIdx), resid); ok {
				if !bytes.Contains(resid, escNewline) {
					_, _ = bw.Write(resid[:so])
					_, _ = bw.Write(sgrRed)
					_, _ = bw.Write(resid[so:eo])
					_, _ = bw.Write(sgrReset)
					_, _ = bw.Write(resid[eo:])
					_ = bw.WriteByte('\n')
					continue
				}
				colorScratch = colorScratch[:0]
				colorScratch = append(colorScratch, resid[:so]...)
				colorScratch = append(colorScratch, sgrRed...)
				colorScratch = append(colorScratch, resid[so:eo]...)
				colorScratch = append(colorScratch, sgrReset...)
				colorScratch = append(colorScratch, resid[eo:]...)
				emitResidLines(bw, colorScratch, indent)
				continue
			}
		}

		emitResidLines(bw, resid, indent)
	}
}

func dumpRules(w io.Writer, triggers *RuleSet) {
	fmt.Fprintf(w, "\n%40s  %s\n", "R U L E", "Hits")
	fmt.Fprintf(w, "%40s  %s\n", "------------------", "-----")
	for _, r := range triggers.Rules {
		if r.Hits > 0 {
			fmt.Fprintf(w, "%40s  %d\n", r.Pattern, r.Hits)
		}
	}
}

func needsQuoting(s string) bool {
	return strings.ContainsAny(s, "\n\t $`{}()[]*#\"")
}

func printIntrospect(w io.Writer, args []string) {
	sep := "$ "
	if os.Geteuid() == 0 {
		sep = "# "
	}
	for _, tok := range args {
		if needsQuoting(tok) {
			if !strings.ContainsRune(tok, '\'') {
				fmt.Fprintf(w, "%s'%s'", sep, tok)
			} else {
				fmt.Fprintf(w, "%s\"%s\"", sep, tok)
			}
		} else {
			fmt.Fprintf(w, "%s%s", sep, tok)
		}
		sep = " "
	}
	fmt.Fprintln(w, ";")
}
