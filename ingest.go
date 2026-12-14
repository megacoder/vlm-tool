package main

import (
	"bufio"
	"compress/bzip2"
	"compress/gzip"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
)

type Entry struct {
	TriggerRS  *RuleSet
	TriggerIdx int32
	HostID     uint32
	HostRank   uint32
	SeqNo      uint64
	Timestamp  int64
	ResidStart uint32 // Offset into FileResult.Arena
	ResidLen   uint32
	Arena      []byte // Backing slab slice (set during merge/finalization)
}

func (e *Entry) Resid() []byte {
	return e.Arena[e.ResidStart : e.ResidStart+e.ResidLen]
}

type LogStats struct {
	Read          uint64
	PoorlyFormed  uint64
	Unvetted      uint64
	OutsideWindow uint64
	Dropped       uint64
	Flattened     uint64
	Output        uint64
}

type HostTable struct {
	Names  []string
	Ranks  []uint32
	MaxLen int
	index  map[string]uint32
}

func NewHostTable() *HostTable {
	return &HostTable{index: make(map[string]uint32, 32)}
}

func (ht *HostTable) Intern(name []byte) uint32 {
	if id, ok := ht.index[string(name)]; ok {
		return id
	}
	s := string(name)
	id := uint32(len(ht.Names))
	ht.Names = append(ht.Names, s)
	ht.index[s] = id
	if len(s) > ht.MaxLen {
		ht.MaxLen = len(s)
	}
	return id
}

func (ht *HostTable) InternString(s string) uint32 {
	if id, ok := ht.index[s]; ok {
		return id
	}
	id := uint32(len(ht.Names))
	ht.Names = append(ht.Names, s)
	ht.index[s] = id
	if len(s) > ht.MaxLen {
		ht.MaxLen = len(s)
	}
	return id
}

type FileResult struct {
	Filename    string
	FileIndex   int
	Entries     []Entry
	Arena       []byte
	Hosts       *HostTable
	Stats       LogStats
	TriggerHits []uint64
	Failed      bool
}

type logStream struct {
	reader io.Reader
	closer func() error
}

func openLogStream(path string) (*logStream, error) {
	if path == "-" {
		return &logStream{reader: os.Stdin, closer: func() error { return nil }}, nil
	}

	ext := filepath.Ext(filepath.Base(path))
	switch ext {
	case ".gz":
		f, err := os.Open(path)
		if err != nil {
			return nil, err
		}
		br := bufio.NewReaderSize(f, 128*1024)
		gz, err := gzip.NewReader(br)
		if err != nil {
			f.Close()
			return nil, err
		}
		return &logStream{
			reader: gz,
			closer: func() error {
				err1 := gz.Close()
				err2 := f.Close()
				if err1 != nil {
					return err1
				}
				return err2
			},
		}, nil

	case ".bz2":
		f, err := os.Open(path)
		if err != nil {
			return nil, err
		}
		br := bufio.NewReaderSize(f, 128*1024)
		return &logStream{
			reader: bzip2.NewReader(br),
			closer: f.Close,
		}, nil

	case ".xz":
		return openExecStream(path, "xzcat", "--", path)

	case ".Z":
		return openExecStream(path, "zcat", path)

	default:
		f, err := os.Open(path)
		if err != nil {
			return nil, err
		}
		return &logStream{reader: f, closer: f.Close}, nil
	}
}

func openExecStream(path, prog string, args ...string) (*logStream, error) {
	if _, err := os.Stat(path); err != nil {
		return nil, err
	}
	cmd := exec.Command(prog, args...)
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	return &logStream{
		reader: stdout,
		closer: func() error {
			_ = stdout.Close()
			return cmd.Wait()
		},
	}, nil
}

func isSpaceByte(b byte) bool {
	return b == ' ' || b == '\t' || b == '\n' || b == '\r' || b == '\v' || b == '\f'
}

func isAlphaByte(b byte) bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z')
}

func isDigitByte(b byte) bool {
	return b >= '0' && b <= '9'
}

var stderrMu sync.Mutex

func logError(me, fn string, lineno int, msg string, err error) {
	stderrMu.Lock()
	defer stderrMu.Unlock()
	if err != nil {
		fmt.Fprintf(os.Stderr, "%s: File %q, line %d: %s; %v.\n", me, fn, lineno, msg, err)
	} else {
		fmt.Fprintf(os.Stderr, "%s: File %q, line %d: %s.\n", me, fn, lineno, msg)
	}
}

func processOneFile(cfg *Config, triggers, ignores *RuleSet, fr *FileResult) {
	fr.Hosts = NewHostTable()
	if len(triggers.Rules) > 0 {
		fr.TriggerHits = make([]uint64, len(triggers.Rules))
	}
	fr.Arena = make([]byte, 0, 256*1024)
	fr.Entries = make([]Entry, 0, 1024)

	stream, err := openLogStream(fr.Filename)
	if err != nil {
		logError(cfg.Me, fr.Filename, 0, "could not open file", err)
		fr.Failed = true
		return
	}

	br := bufio.NewReaderSize(stream.reader, 128*1024)
	var tc TimeCache

	ignoreTested := make([]uint32, len(ignores.Rules))
	var ignoreStamp uint32
	trigTested := make([]uint32, len(triggers.Rules))
	var trigStamp uint32

	haveIgnores := len(ignores.Rules) > 0
	haveTriggers := len(triggers.Rules) > 0
	seqBase := uint64(fr.FileIndex) << 40

	var longBuf []byte
	lineno := 0

	for {
		line, err := br.ReadSlice('\n')
		if err == bufio.ErrBufferFull {
			longBuf = append(longBuf[:0], line...)
			for err == bufio.ErrBufferFull {
				line, err = br.ReadSlice('\n')
				longBuf = append(longBuf, line...)
			}
			line = longBuf
		}
		if len(line) == 0 && err == io.EOF {
			break
		}
		if err != nil && err != io.EOF {
			logError(cfg.Me, fr.Filename, lineno, "read error", err)
			fr.Failed = true
			break
		}

		lineno++
		fr.Stats.Read++

		// Trim trailing whitespace/newlines
		end := len(line)
		for end > 0 && isSpaceByte(line[end-1]) {
			end--
		}
		line = line[:end]

		if len(line) == 0 {
			fr.Stats.Unvetted++
			continue
		}

		first := line[0]
		if cfg.DateKind == TimeKindUSA {
			if !isAlphaByte(first) {
				fr.Stats.Unvetted++
				continue
			}
		} else {
			if !isDigitByte(first) {
				fr.Stats.Unvetted++
				continue
			}
		}

		when, hostOff, ok := tc.ParseFast(cfg.DateKind, cfg.Year, line)
		if !ok {
			logError(cfg.Me, fr.Filename, lineno, "unknown date format", nil)
			fr.Stats.PoorlyFormed++
			when = 0
			if len(line) > 16 {
				hostOff = 16
			} else {
				hostOff = len(line)
			}
		}

		if when > cfg.FutureCutoff {
			continue
		}

		if cfg.Window > 0 {
			diff := when - cfg.Incident
			if diff < 0 {
				diff = -diff
			}
			if diff > cfg.Window {
				fr.Stats.OutsideWindow++
				continue
			}
		}

		// Split hostname and residual message
		p := hostOff
		for p < len(line) && !isSpaceByte(line[p]) {
			p++
		}
		hostBytes := line[hostOff:p]
		residOff := p
		if residOff < len(line) {
			residOff++
		}
		resid := line[residOff:]

		if haveIgnores && ignores.Match(resid, ignoreTested, &ignoreStamp) != noMatch {
			fr.Stats.Dropped++
			continue
		}

		firedIdx := noMatch
		keep := cfg.MarkEntries
		if haveTriggers {
			firedIdx = triggers.Match(resid, trigTested, &trigStamp)
			if firedIdx != noMatch {
				fr.TriggerHits[firedIdx]++
				keep = true
			}
		}

		if keep {
			start := uint32(len(fr.Arena))
			fr.Arena = append(fr.Arena, resid...)
			var trigRS *RuleSet
			if firedIdx != noMatch {
				trigRS = triggers
			}
			fr.Entries = append(fr.Entries, Entry{
				TriggerRS:  trigRS,
				TriggerIdx: int32(firedIdx),
				HostID:     fr.Hosts.Intern(hostBytes),
				SeqNo:      seqBase | uint64(lineno),
				Timestamp:  when,
				ResidStart: start,
				ResidLen:   uint32(len(resid)),
			})
		}

		if err == io.EOF {
			break
		}
	}

	if cerr := stream.closer(); cerr != nil {
		logError(cfg.Me, fr.Filename, lineno, "cannot close file", cerr)
		fr.Failed = true
	}
}

func ingestFiles(cfg *Config, triggers, ignores *RuleSet, files []string) []FileResult {
	results := make([]FileResult, len(files))
	hasStdin := false
	for i, fn := range files {
		results[i].Filename = fn
		results[i].FileIndex = i
		if fn == "-" {
			hasStdin = true
		}
	}

	if len(files) <= 1 || hasStdin {
		for i := range results {
			processOneFile(cfg, triggers, ignores, &results[i])
		}
		return results
	}

	workers := cfg.Workers
	if workers > len(files) {
		workers = len(files)
	}
	if workers < 1 {
		workers = 1
	}

	jobs := make(chan int, len(files))
	for i := range files {
		jobs <- i
	}
	close(jobs)

	var wg sync.WaitGroup
	wg.Add(workers)
	for w := 0; w < workers; w++ {
		go func() {
			defer wg.Done()
			for idx := range jobs {
				processOneFile(cfg, triggers, ignores, &results[idx])
			}
		}()
	}
	wg.Wait()
	return results
}

func isMessagesFile(name string) bool {
	return strings.HasPrefix(name, "messages")
}
