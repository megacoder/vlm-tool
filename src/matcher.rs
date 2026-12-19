use regex::bytes::{Regex, RegexBuilder};
use regex_automata::meta::{Builder as MetaBuilder, Cache, Config as MetaConfig, Regex as MetaRegex};
use regex_automata::nfa::thompson::WhichCaptures;
use regex_automata::util::syntax;
use regex_automata::{Input, PatternSet};
use std::process;

/// Convert POSIX ERE single-char bracket idioms (`[[]`, `[]]`) into syntax
/// accepted by the Rust `regex` / `regex-automata` crates while preserving UTF-8.
pub fn normalize_ere(pat: &str) -> String {
    let bytes = pat.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if i + 2 < bytes.len() && bytes[i] == b'[' && bytes[i + 1] == b']' && bytes[i + 2] == b']' {
            out.extend_from_slice(br"\]");
            i += 3;
            continue;
        }
        if i + 2 < bytes.len() && bytes[i] == b'[' && bytes[i + 1] == b'[' && bytes[i + 2] == b']' {
            out.extend_from_slice(br"\[");
            i += 3;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8(out).unwrap_or_else(|e| String::from_utf8_lossy(e.as_bytes()).into_owned())
}

fn is_pure_ascii_literal(pat: &str) -> bool {
    if pat.is_empty() {
        return false;
    }
    pat.bytes().all(|b| {
        b < 0x80
            && !matches!(
                b,
                b'.' | b'*'
                    | b'+'
                    | b'?'
                    | b'('
                    | b')'
                    | b'['
                    | b']'
                    | b'{'
                    | b'}'
                    | b'|'
                    | b'^'
                    | b'$'
                    | b'\\'
            )
    })
}

pub struct Rule {
    pub pattern: String,
    pub hits: u64,
    literal_lower: Option<Vec<u8>>,
    span_re: Option<Regex>,
}

/// Reusable per-thread scratch space for lock-free, zero-allocation matching.
pub struct MatchScratch {
    cache: Option<Cache>,
    patset: PatternSet,
}

pub struct RuleSet {
    pub rules: Vec<Rule>,
    meta: Option<MetaRegex>,
    need_spans: bool,
}

impl RuleSet {
    pub fn new(need_spans: bool) -> Self {
        Self {
            rules: Vec::new(),
            meta: None,
            need_spans,
        }
    }

    pub fn add(&mut self, pattern: impl Into<String>) -> usize {
        let idx = self.rules.len();
        self.rules.push(Rule {
            pattern: pattern.into(),
            hits: 0,
            literal_lower: None,
            span_re: None,
        });
        idx
    }

    pub fn set_need_spans(&mut self, need_spans: bool) {
        self.need_spans = need_spans;
    }

    pub fn compile(&mut self) {
        if self.rules.is_empty() {
            self.meta = None;
            return;
        }

        let normalized: Vec<String> = self
            .rules
            .iter()
            .map(|r| normalize_ere(&r.pattern))
            .collect();

        let meta = MetaBuilder::new()
            .configure(MetaConfig::new().which_captures(WhichCaptures::None))
            .syntax(
                syntax::Config::new()
                    .case_insensitive(true)
                    .unicode(false)
                    .utf8(false),
            )
            .build_many(&normalized)
            .unwrap_or_else(|e| {
                eprintln!("vlm-tool: failed to compile regex set: {e}");
                process::exit(1);
            });
        self.meta = Some(meta);

        if self.need_spans {
            for (rule, norm) in self.rules.iter_mut().zip(normalized.iter()) {
                if is_pure_ascii_literal(&rule.pattern) {
                    rule.literal_lower = Some(
                        rule.pattern
                            .bytes()
                            .map(|b| b.to_ascii_lowercase())
                            .collect(),
                    );
                } else {
                    let re = RegexBuilder::new(norm)
                        .case_insensitive(true)
                        .unicode(false)
                        .build()
                        .unwrap_or_else(|e| {
                            eprintln!("vlm-tool: failed to compile regex '{}': {e}", rule.pattern);
                            process::exit(1);
                        });
                    rule.span_re = Some(re);
                }
            }
        }
    }

    /// Allocates reusable per-thread scratch space (`Cache` + `PatternSet`).
    pub fn new_scratch(&self) -> MatchScratch {
        let cache = self.meta.as_ref().map(|m| m.create_cache());
        let patset = PatternSet::new(self.rules.len());
        MatchScratch { cache, patset }
    }

    /// Returns `true` if any rule matches `text` without heap allocations or lock contention.
    #[inline]
    pub fn is_match_with(&self, scratch: &mut MatchScratch, text: &[u8]) -> bool {
        let Some(meta) = self.meta.as_ref() else {
            return false;
        };
        let Some(cache) = scratch.cache.as_mut() else {
            return false;
        };
        meta.is_match_with(cache, &Input::new(text))
    }

    /// Returns the lowest matching rule index (first-match-wins) using caller-owned
    /// scratch space — zero heap allocations and zero cross-thread lock contention.
    #[inline]
    pub fn match_first_with(&self, scratch: &mut MatchScratch, text: &[u8]) -> Option<usize> {
        let meta = self.meta.as_ref()?;
        let cache = scratch.cache.as_mut()?;
        scratch.patset.clear();
        meta.which_overlapping_matches_with(cache, &Input::new(text), &mut scratch.patset);
        scratch.patset.iter().next().map(|pid| pid.as_usize())
    }

    /// Convenience wrapper for single-shot callers and tests.
    #[cfg(test)]
    pub fn match_first(&self, text: &[u8]) -> Option<usize> {
        let mut scratch = self.new_scratch();
        self.match_first_with(&mut scratch, text)
    }

    /// Locates the `[start, end)` byte span for a known matching rule index.
    pub fn find_span(&self, rule_idx: usize, text: &[u8]) -> Option<(usize, usize)> {
        let rule = self.rules.get(rule_idx)?;
        if let Some(needle) = &rule.literal_lower {
            let nlen = needle.len();
            if nlen == 0 || nlen > text.len() {
                return None;
            }
            let first = needle[0];
            let limit = text.len() - nlen;
            for i in 0..=limit {
                if text[i].to_ascii_lowercase() == first {
                    let mut k = 1;
                    while k < nlen && text[i + k].to_ascii_lowercase() == needle[k] {
                        k += 1;
                    }
                    if k == nlen {
                        return Some((i, i + nlen));
                    }
                }
            }
            return None;
        }
        let re = rule.span_re.as_ref()?;
        re.find(text).map(|m| (m.start(), m.end()))
    }
}
