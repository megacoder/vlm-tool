package main

import (
	"fmt"
	"os"
	"regexp"
	"strings"
)

const noMatch = -1

type ruleKind uint8

const (
	ruleLiteral ruleKind = iota
	ruleAnchoredRE
	ruleFallbackRE
)

type Rule struct {
	Pattern string
	kind    ruleKind
	lower   []byte
	re      *regexp.Regexp
	Hits    uint64
}

type acOut struct {
	ruleIdx int32
	next    int32
}

type RuleSet struct {
	Rules []Rule

	charClass   [256]uint8
	alphaSize   uint32
	numStates   uint32
	trans       []uint32
	outHead     []int32
	outNodes    []acOut
	fallbackIDs []int
	compiled    bool
}

func asciiLower(b byte) byte {
	if b >= 'A' && b <= 'Z' {
		return b + ('a' - 'A')
	}
	return b
}

func isASCIIPunct(b byte) bool {
	return (b >= '!' && b <= '/') || (b >= ':' && b <= '@') ||
		(b >= '[' && b <= '`') || (b >= '{' && b <= '~')
}

// normalizeEREForRE2 converts POSIX ERE single-char bracket idioms like
// [[] and []] into RE2-compatible escapes so legacy vlm-tool rules compile cleanly.
func normalizeEREForRE2(pat string) string {
	var b strings.Builder
	b.Grow(len(pat))
	for i := 0; i < len(pat); {
		if i+2 < len(pat) && pat[i] == '[' && pat[i+1] == ']' && pat[i+2] == ']' {
			b.WriteString(`\]`)
			i += 3
			continue
		}
		if i+2 < len(pat) && pat[i] == '[' && pat[i+1] == '[' && pat[i+2] == ']' {
			b.WriteString(`\[`)
			i += 3
			continue
		}
		b.WriteByte(pat[i])
		i++
	}
	return b.String()
}

// extractRequiredLiteral analyzes a POSIX ERE pattern and returns:
//   - (literal, true) if the entire pattern is an unquantified ASCII literal
//   - (anchor, false) for the longest literal substring guaranteed to appear in every match
//   - ("", false) if no >=2 byte mandatory literal can be safely extracted.
func extractRequiredLiteral(pat string) (string, bool) {
	plen := len(pat)
	if plen == 0 {
		return "", false
	}

	pdepth := 0
	inBracket := false
	hasMeta := false
	for i := 0; i < plen; i++ {
		c := pat[i]
		if c >= 0x80 {
			return "", false
		}
		if inBracket {
			if c == '[' && i+1 < plen && (pat[i+1] == ':' || pat[i+1] == '.' || pat[i+1] == '=') {
				delim := pat[i+1]
				i += 2
				for i+1 < plen && !(pat[i] == delim && pat[i+1] == ']') {
					i++
				}
				if i+1 < plen {
					i++
				}
			} else if c == ']' {
				inBracket = false
			}
			continue
		}
		switch c {
		case '\\':
			hasMeta = true
			if i+1 < plen {
				i++
			}
		case '[':
			hasMeta = true
			inBracket = true
			if i+1 < plen && pat[i+1] == '^' {
				i++
			}
			if i+1 < plen && pat[i+1] == ']' {
				i++
			}
		case '(':
			hasMeta = true
			pdepth++
		case ')':
			hasMeta = true
			if pdepth > 0 {
				pdepth--
			}
		case '|':
			if pdepth == 0 {
				return "", false
			}
			hasMeta = true
		case '.', '*', '+', '?', '{', '}', '^', '$':
			hasMeta = true
		}
	}

	if !hasMeta {
		return pat, true
	}

	var cur []byte
	var best []byte

	for i := 0; i < plen; {
		c := pat[i]
		atomIsLit := false
		var litChar byte
		nextI := i + 1

		switch c {
		case '(':
			d := 1
			br := false
			for nextI < plen && d > 0 {
				ch := pat[nextI]
				if br {
					if ch == '[' && nextI+1 < plen && (pat[nextI+1] == ':' || pat[nextI+1] == '.' || pat[nextI+1] == '=') {
						dl := pat[nextI+1]
						nextI += 2
						for nextI+1 < plen && !(pat[nextI] == dl && pat[nextI+1] == ']') {
							nextI++
						}
						if nextI+1 < plen {
							nextI += 2
						}
						continue
					}
					if ch == ']' {
						br = false
					}
					nextI++
					continue
				}
				if ch == '\\' && nextI+1 < plen {
					nextI += 2
					continue
				}
				if ch == '[' {
					br = true
					nextI++
					if nextI < plen && pat[nextI] == '^' {
						nextI++
					}
					if nextI < plen && pat[nextI] == ']' {
						nextI++
					}
					continue
				}
				if ch == '(' {
					d++
				} else if ch == ')' {
					d--
				}
				nextI++
			}
		case '[':
			if i+2 < plen && pat[i+1] != '^' && pat[i+2] == ']' {
				atomIsLit = true
				litChar = pat[i+1]
				nextI = i + 3
			} else {
				if nextI < plen && pat[nextI] == '^' {
					nextI++
				}
				if nextI < plen && pat[nextI] == ']' {
					nextI++
				}
				for nextI < plen && pat[nextI] != ']' {
					if pat[nextI] == '[' && nextI+1 < plen && (pat[nextI+1] == ':' || pat[nextI+1] == '.' || pat[nextI+1] == '=') {
						dl := pat[nextI+1]
						nextI += 2
						for nextI+1 < plen && !(pat[nextI] == dl && pat[nextI+1] == ']') {
							nextI++
						}
						if nextI+1 < plen {
							nextI += 2
						}
						continue
					}
					nextI++
				}
				if nextI < plen && pat[nextI] == ']' {
					nextI++
				}
			}
		case '\\':
			if i+1 < plen {
				esc := pat[i+1]
				nextI = i + 2
				if isASCIIPunct(esc) {
					atomIsLit = true
					litChar = esc
				}
			}
		case '.', '^', '$', '*', '+', '?', '{', '}', '|':
			atomIsLit = false
		default:
			atomIsLit = true
			litChar = c
		}

		optional := false
		repeats := false
		if nextI < plen {
			switch pat[nextI] {
			case '?', '*':
				optional = true
				nextI++
			case '+':
				repeats = true
				nextI++
			case '{':
				qi := nextI + 1
				minRep := 0
				haveDigits := false
				for qi < plen && pat[qi] >= '0' && pat[qi] <= '9' {
					minRep = minRep*10 + int(pat[qi]-'0')
					haveDigits = true
					qi++
				}
				for qi < plen && pat[qi] != '}' {
					qi++
				}
				if qi < plen && pat[qi] == '}' && haveDigits {
					if minRep == 0 {
						optional = true
					} else {
						repeats = true
					}
					nextI = qi + 1
				}
			}
		}

		if atomIsLit && !optional {
			cur = append(cur, litChar)
			if len(cur) > len(best) {
				best = append(best[:0], cur...)
			}
			if repeats {
				cur = cur[:0]
			}
		} else {
			cur = cur[:0]
		}
		i = nextI
	}

	if len(best) >= 2 {
		return string(best), false
	}
	return "", false
}

func (rs *RuleSet) Add(pattern string) int {
	idx := len(rs.Rules)
	rs.Rules = append(rs.Rules, Rule{Pattern: pattern})
	return idx
}

func (rs *RuleSet) Compile() {
	if rs.compiled {
		return
	}
	rs.compiled = true
	if len(rs.Rules) == 0 {
		return
	}

	anchors := make([][]byte, len(rs.Rules))
	var usedChar [256]bool
	acPatterns := 0

	for i := range rs.Rules {
		r := &rs.Rules[i]
		lit, isPure := extractRequiredLiteral(r.Pattern)
		if isPure && len(lit) > 0 {
			r.kind = ruleLiteral
			lb := make([]byte, len(lit))
			for k := 0; k < len(lit); k++ {
				lc := asciiLower(lit[k])
				lb[k] = lc
				usedChar[lc] = true
			}
			r.lower = lb
			anchors[i] = lb
			acPatterns++
			continue
		}

		norm := normalizeEREForRE2(r.Pattern)
		re, err := regexp.Compile("(?i)" + norm)
		if err != nil {
			fmt.Fprintf(os.Stderr, "vlm-tool: failed to compile regex '%s': %v\n", r.Pattern, err)
			os.Exit(1)
		}
		r.re = re

		if len(lit) >= 2 {
			r.kind = ruleAnchoredRE
			lb := make([]byte, len(lit))
			for k := 0; k < len(lit); k++ {
				lc := asciiLower(lit[k])
				lb[k] = lc
				usedChar[lc] = true
			}
			anchors[i] = lb
			acPatterns++
		} else {
			r.kind = ruleFallbackRE
			rs.fallbackIDs = append(rs.fallbackIDs, i)
		}
	}

	if acPatterns == 0 {
		return
	}

	// Build compact case-folded alphabet (0 = other).
	alpha := uint32(1)
	for c := 0; c < 256; c++ {
		if usedChar[c] {
			rs.charClass[c] = uint8(alpha)
			if c >= 'a' && c <= 'z' {
				rs.charClass[c-('a'-'A')] = uint8(alpha)
			}
			alpha++
		}
	}
	rs.alphaSize = alpha

	// Build Aho-Corasick trie.
	numStates := uint32(1)
	trans := make([]uint32, alpha)
	fail := make([]uint32, 1)
	outHead := []int32{-1}
	outNodes := make([]acOut, 0, acPatterns*2)

	for i, anc := range anchors {
		if len(anc) == 0 {
			continue
		}
		st := uint32(0)
		for _, b := range anc {
			cls := uint32(rs.charClass[b])
			nxt := trans[st*alpha+cls]
			if nxt == 0 {
				nxt = numStates
				numStates++
				trans = append(trans, make([]uint32, alpha)...)
				fail = append(fail, 0)
				outHead = append(outHead, -1)
				trans[st*alpha+cls] = nxt
			}
			st = nxt
		}
		outIdx := int32(len(outNodes))
		outNodes = append(outNodes, acOut{ruleIdx: int32(i), next: outHead[st]})
		outHead[st] = outIdx
	}

	// BFS to build failure links and direct DFA transitions.
	queue := make([]uint32, 0, numStates)
	for cls := uint32(0); cls < alpha; cls++ {
		nxt := trans[cls]
		if nxt != 0 {
			fail[nxt] = 0
			queue = append(queue, nxt)
		}
	}

	for qh := 0; qh < len(queue); qh++ {
		u := queue[qh]
		f := fail[u]

		for oi := outHead[f]; oi != -1; oi = outNodes[oi].next {
			newIdx := int32(len(outNodes))
			outNodes = append(outNodes, acOut{ruleIdx: outNodes[oi].ruleIdx, next: outHead[u]})
			outHead[u] = newIdx
		}

		uBase := u * alpha
		fBase := f * alpha
		for cls := uint32(0); cls < alpha; cls++ {
			v := trans[uBase+cls]
			if v != 0 {
				fail[v] = trans[fBase+cls]
				queue = append(queue, v)
			} else {
				trans[uBase+cls] = trans[fBase+cls]
			}
		}
	}

	rs.numStates = numStates
	rs.trans = trans
	rs.outHead = outHead
	rs.outNodes = outNodes
}

// Match returns the lowest matching rule index (first-match-wins), or -1.
// Safe for concurrent use across goroutines.
func (rs *RuleSet) Match(text []byte, testedBuf []uint32, stamp *uint32) int {
	n := len(rs.Rules)
	if n == 0 {
		return noMatch
	}

	*stamp++
	curStamp := *stamp
	if curStamp == 0 {
		clear(testedBuf)
		*stamp = 1
		curStamp = 1
	}

	best := n
	if rs.numStates > 0 {
		cc := &rs.charClass
		alpha := rs.alphaSize
		trans := rs.trans
		outHead := rs.outHead
		outNodes := rs.outNodes
		st := uint32(0)

		for i := 0; i < len(text); i++ {
			st = trans[st*alpha+uint32(cc[text[i]])]
			oi := outHead[st]
			if oi != -1 {
				for oi != -1 {
					ridx := int(outNodes[oi].ruleIdx)
					if ridx < best {
						r := &rs.Rules[ridx]
						if r.kind == ruleLiteral {
							best = ridx
							if best == 0 {
								return 0
							}
						} else if testedBuf[ridx] != curStamp {
							testedBuf[ridx] = curStamp
							if r.re.Match(text) {
								best = ridx
								if best == 0 {
									return 0
								}
							}
						}
					}
					oi = outNodes[oi].next
				}
			}
		}
	}

	for _, ridx := range rs.fallbackIDs {
		if ridx >= best {
			break
		}
		if rs.Rules[ridx].re.Match(text) {
			best = ridx
			break
		}
	}

	if best == n {
		return noMatch
	}
	return best
}

// FindSpan locates the [start, end) byte span of a known matching rule.
func (rs *RuleSet) FindSpan(ruleIdx int, text []byte) (int, int, bool) {
	if ruleIdx < 0 || ruleIdx >= len(rs.Rules) {
		return 0, 0, false
	}
	r := &rs.Rules[ruleIdx]
	if r.kind == ruleLiteral {
		needle := r.lower
		nlen := len(needle)
		if nlen == 0 || nlen > len(text) {
			return 0, 0, false
		}
		first := needle[0]
		limit := len(text) - nlen
		for i := 0; i <= limit; i++ {
			if asciiLower(text[i]) == first {
				k := 1
				for k < nlen && asciiLower(text[i+k]) == needle[k] {
					k++
				}
				if k == nlen {
					return i, i + nlen, true
				}
			}
		}
		return 0, 0, false
	}
	loc := r.re.FindIndex(text)
	if loc == nil {
		return 0, 0, false
	}
	return loc[0], loc[1], true
}
