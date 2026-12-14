package main

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"
)

const version = "2.3.0-go"

type Config struct {
	Me               string
	Thumb            string
	ListTriggers     bool
	MarkEntries      bool
	LoadBuiltinRules bool
	OutputFile       string
	ShowRules        bool
	Colorize         bool
	Year             int
	Debug            int
	WantLineno       bool
	DoStats          int
	GapThreshold     int64
	DoGap            bool
	DateKind         TimeKind
	About            string
	Incident         int64
	Window           int64
	DeltaHours       int64
	FutureCutoff     int64
	WantDump         bool
	Workers          int
	AddTriggers      []string
	BulkTriggers     []string
	AddIgnores       []string
	BulkIgnores      []string
	Files            []string
}

func parseWindow(arg string) (int64, error) {
	i := 0
	for i < len(arg) && arg[i] >= '0' && arg[i] <= '9' {
		i++
	}
	val, err := strconv.ParseInt(arg[:i], 10, 64)
	if err != nil {
		return 0, fmt.Errorf("bad window %q", arg)
	}
	suffix := strings.ToLower(arg[i:])
	switch suffix {
	case "", "s":
		return val, nil
	case "m":
		return val * 60, nil
	case "h":
		return val * 3600, nil
	case "d":
		return val * 86400, nil
	case "w":
		return val * 7 * 86400, nil
	default:
		return 0, fmt.Errorf("bad scaler '%s'", arg[i:])
	}
}

// parseCLI implements GNU getopt-compatible short flag parsing (including bundled
// flags like -mr and interleaved flags/positional arguments).
func parseCLI(args []string) (*Config, int) {
	cfg := &Config{
		Me:               filepath.Base(args[0]),
		Thumb:            "- ",
		LoadBuiltinRules: true,
		GapThreshold:     10 * 60,
		DateKind:         TimeKindUSA,
		Workers:          runtime.GOMAXPROCS(0),
	}

	nonfatal := 0
	takesArg := map[byte]bool{
		'a': true, 'A': true, 'd': true, 'G': true, 'i': true,
		'I': true, 'o': true, 'O': true, 't': true, 'w': true,
		'W': true, 'y': true,
	}

	stopOpts := false
	for idx := 1; idx < len(args); idx++ {
		arg := args[idx]
		if stopOpts || len(arg) < 2 || arg[0] != '-' {
			cfg.Files = append(cfg.Files, arg)
			continue
		}
		if arg == "--" {
			stopOpts = true
			continue
		}

		for j := 1; j < len(arg); j++ {
			ch := arg[j]
			var optarg string
			if takesArg[ch] {
				if j+1 < len(arg) {
					optarg = arg[j+1:]
					j = len(arg)
				} else if idx+1 < len(args) {
					idx++
					optarg = args[idx]
				} else {
					fmt.Fprintf(os.Stderr, "%s: option requires an argument -- '%c'\n", cfg.Me, ch)
					nonfatal++
					break
				}
			}

			switch ch {
			case 'D':
				cfg.WantDump = true
			case 'X':
				cfg.Debug++
			case 'a':
				cfg.AddTriggers = append(cfg.AddTriggers, optarg)
			case 'A':
				cfg.BulkTriggers = append(cfg.BulkTriggers, optarg)
			case 'c':
				cfg.Colorize = true
				cfg.MarkEntries = true
			case 'd':
				switch strings.ToUpper(optarg) {
				case "USA":
					cfg.DateKind = TimeKindUSA
				case "ISO":
					cfg.DateKind = TimeKindISO
				default:
					fmt.Fprintf(os.Stderr, "Date type not recognized: %s\n", optarg)
					os.Exit(1)
				}
			case 'g':
				cfg.DoGap = true
				cfg.MarkEntries = true
			case 'G':
				v, err := strconv.ParseInt(optarg, 10, 64)
				if err != nil {
					fmt.Fprintf(os.Stderr, "%s: bad gap threshold '%s'.\n", cfg.Me, optarg)
					os.Exit(1)
				}
				cfg.GapThreshold = v
			case 'i':
				cfg.AddIgnores = append(cfg.AddIgnores, optarg)
			case 'I':
				cfg.BulkIgnores = append(cfg.BulkIgnores, optarg)
			case 'l':
				cfg.ListTriggers = true
			case 'm':
				cfg.MarkEntries = true
			case 'n':
				cfg.LoadBuiltinRules = false
			case 'N':
				cfg.WantLineno = true
			case 'o':
				cfg.OutputFile = optarg
			case 'O':
				v, err := strconv.ParseInt(optarg, 0, 64)
				if err != nil {
					fmt.Fprintf(os.Stderr, "%s: bad delta hours '%s'.\n", cfg.Me, optarg)
					os.Exit(1)
				}
				cfg.DeltaHours = v
			case 'r':
				cfg.ShowRules = true
				cfg.MarkEntries = true
			case 's':
				cfg.DoStats++
			case 't':
				cfg.Thumb = optarg
			case 'v':
				fmt.Printf("%s %s (AC+goroutines+gzip/bzip2)\n", cfg.Me, version)
				os.Exit(0)
			case 'w':
				cfg.About = optarg
			case 'W':
				w, err := parseWindow(optarg)
				if err != nil {
					fmt.Fprintf(os.Stderr, "%s: %v.\n", cfg.Me, err)
					os.Exit(1)
				}
				cfg.Window = w
			case 'y':
				y, err := strconv.Atoi(optarg)
				if err != nil {
					fmt.Fprintf(os.Stderr, "%s: bad year '%s'.\n", cfg.Me, optarg)
					os.Exit(1)
				}
				cfg.Year = y
			default:
				fmt.Fprintf(os.Stderr, "%s: unknown switch [-%c]\n", cfg.Me, ch)
				nonfatal++
			}
		}
	}

	if cfg.Year <= 0 {
		cfg.Year = time.Now().Year()
	}
	cfg.FutureCutoff = time.Now().Unix() + cfg.DeltaHours*3600

	if cfg.About != "" {
		var tc TimeCache
		ts, _, ok := tc.ParseFast(cfg.DateKind, cfg.Year, []byte(cfg.About))
		if !ok {
			fmt.Fprintf(os.Stderr, "%s: illegal incident time '%s'.\n", cfg.Me, cfg.About)
			os.Exit(1)
		}
		cfg.Incident = ts
		if cfg.Window == 0 {
			cfg.Window = 24 * 3600
		}
	}

	return cfg, nonfatal
}

func bulkLoadRules(me string, rs *RuleSet, path string) {
	f, err := os.Open(path)
	if err != nil {
		fmt.Fprintf(os.Stderr, "%s: cannot read bulk file [%s].\n", me, path)
		os.Exit(1)
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line != "" {
			rs.Add(line)
		}
	}
}

// versionLess approximates GNU versionsort for /var/log/messages* filenames.
func versionLess(a, b string) bool {
	ia, ib := 0, 0
	for ia < len(a) && ib < len(b) {
		da := isDigitByte(a[ia])
		db := isDigitByte(b[ib])
		if da && db {
			sa, sb := ia, ib
			for ia < len(a) && isDigitByte(a[ia]) {
				ia++
			}
			for ib < len(b) && isDigitByte(b[ib]) {
				ib++
			}
			na, _ := strconv.Atoi(a[sa:ia])
			nb, _ := strconv.Atoi(b[sb:ib])
			if na != nb {
				return na < nb
			}
			continue
		}
		if a[ia] != b[ib] {
			return a[ia] < b[ib]
		}
		ia++
		ib++
	}
	return len(a) < len(b)
}

func defaultVarLogFiles() ([]string, error) {
	const vdir = "/var/log"
	entries, err := os.ReadDir(vdir)
	if err != nil {
		return nil, err
	}
	var names []string
	for _, de := range entries {
		if isMessagesFile(de.Name()) {
			names = append(names, de.Name())
		}
	}
	sort.Slice(names, func(i, j int) bool {
		return versionLess(names[i], names[j])
	})
	paths := make([]string, len(names))
	for i, name := range names {
		paths[i] = filepath.Join(vdir, name)
	}
	return paths, nil
}

func main() {
	cfg, nonfatal := parseCLI(os.Args)

	triggers := &RuleSet{}
	ignores := &RuleSet{}

	for _, p := range cfg.AddTriggers {
		triggers.Add(p)
	}
	for _, fn := range cfg.BulkTriggers {
		bulkLoadRules(cfg.Me, triggers, fn)
	}
	for _, p := range cfg.AddIgnores {
		ignores.Add(p)
	}
	for _, fn := range cfg.BulkIgnores {
		bulkLoadRules(cfg.Me, ignores, fn)
	}
	if cfg.LoadBuiltinRules {
		for _, p := range builtinTriggers {
			triggers.Add(p)
		}
	}

	if cfg.ListTriggers {
		for _, r := range triggers.Rules {
			fmt.Println(r.Pattern)
		}
	}

	triggers.Compile()
	ignores.Compile()

	out := os.Stdout
	if cfg.OutputFile != "" {
		f, err := os.Create(cfg.OutputFile)
		if err != nil {
			fmt.Fprintf(os.Stderr, "%s: cannot redirect output to %q.\n", cfg.Me, cfg.OutputFile)
			os.Exit(1)
		}
		defer f.Close()
		out = f
	}

	if cfg.MarkEntries {
		printIntrospect(out, os.Args)
		fmt.Fprintln(out)
	}

	files := cfg.Files
	if len(files) == 0 {
		var err error
		files, err = defaultVarLogFiles()
		if err != nil {
			fmt.Fprintf(os.Stderr, "%s: /var/log: %v\n", cfg.Me, err)
			os.Exit(1)
		}
	}

	results := ingestFiles(cfg, triggers, ignores, files)

	var stats LogStats
	flat, hosts := mergeResults(results, triggers, &stats, &nonfatal)

	if cfg.MarkEntries {
		postProcess(flat, len(hosts.Names))
	}

	printEntries(out, cfg, flat, hosts, &stats)

	if cfg.WantDump {
		dumpRules(out, triggers)
	}

	if cfg.DoStats > 0 {
		fmt.Fprintf(os.Stderr, "%15d %s.\n", stats.Read, "entries read")
		fmt.Fprintf(os.Stderr, "%15d %s.\n", stats.PoorlyFormed, "poorly-formed entries")
		fmt.Fprintf(os.Stderr, "%15d %s.\n", stats.Unvetted, "unvetted line")
		fmt.Fprintf(os.Stderr, "%15d %s.\n", stats.OutsideWindow, "outside consideration window")
		fmt.Fprintf(os.Stderr, "%15d %s.\n", stats.Dropped, "entries dropped")
		fmt.Fprintf(os.Stderr, "%15d %s.\n", stats.Flattened, "entries kept")
		fmt.Fprintf(os.Stderr, "%15d %s.\n", stats.Output, "entries output")
	}

	if nonfatal > 0 {
		os.Exit(1)
	}
}
