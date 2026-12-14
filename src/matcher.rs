use regex::bytes::{Regex, RegexBuilder, RegexSet, RegexSetBuilder};
use std::process;

/// Convert POSIX ERE single-char bracket idioms (`[[]`, `[]]`) into syntax
/// accepted by the Rust `regex` crate.
pub fn normalize_ere(pat: &str) -> String {
    let bytes = pat.as_bytes();
    let mut out = String::with_capacity(pat.len());
    let mut i = 0;
    while i < bytes.len() {
        if i + 2 < bytes.len() && bytes[i] == b'[' && bytes[i + 1] == b']' && bytes[i + 2] == b']' {
            out.push_str(r"\]");
            i += 3;
            continue;
        }
        if i + 2 < bytes.len() && bytes[i] == b'[' && bytes[i + 1] == b'[' && bytes[i + 2] == b']' {
            out.push_str(r"\[");
            i += 3;
            continue;
        }
        out.push(bytes[i] as char);
        i += 1;
    }
    out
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

pub struct RuleSet {
    pub rules: Vec<Rule>,
    set: Option<RegexSet>,
    need_spans: bool,
}

impl RuleSet {
    pub fn new(need_spans: bool) -> Self {
        Self {
            rules: Vec::new(),
            set: None,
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
            self.set = None;
            return;
        }

        let normalized: Vec<String> = self
            .rules
            .iter()
            .map(|r| normalize_ere(&r.pattern))
            .collect();

        let set = RegexSetBuilder::new(&normalized)
            .case_insensitive(true)
            .unicode(false)
            .build()
            .unwrap_or_else(|e| {
                eprintln!("vlm-tool: failed to compile regex set: {e}");
                process::exit(1);
            });
        self.set = Some(set);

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

    /// Returns the lowest matching rule index (first-match-wins) in a single
    /// multi-pattern SIMD/DFA pass.
    #[inline]
    pub fn match_first(&self, text: &[u8]) -> Option<usize> {
        let set = self.set.as_ref()?;
        set.matches(text).iter().next()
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
