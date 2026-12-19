use crate::ingest::{Entry, FileResult, TriggerRef};
use crate::matcher::{MatchScratch, RuleSet};

const STANZA_CONT: u16 = 0;
const STANZA_STOP: u16 = 1 << 0;
const STANZA_ISLAST: u16 = 1 << 1;

pub struct Stanza {
    pub flags: u16,
    pub budget: u16,
    pub item_rs: RuleSet,
}

pub struct StanzaEngine {
    pub stanzas: Vec<Stanza>,
    pub all_starters: RuleSet,
    starter_to_stanza: Vec<usize>,
}

impl StanzaEngine {
    pub fn new(need_spans: bool) -> Self {
        let specs: &[(&[&str], &[&str], u16, u16)] = &[
            (
                &[r"---\[ cut here \]---"],
                &[r"---\[ end trace .* \]---"],
                STANZA_STOP | STANZA_ISLAST,
                50,
            ),
            (
                &["unable to handle", "call trace:", "kobject_add failed for.*EXIST"],
                &[r"[[]<[0-9a-fA-F]*>[]](.*)?"],
                STANZA_CONT,
                50,
            ),
            (
                &["^kernel: Mem-Info:"],
                &[".*pages non-shared"],
                STANZA_STOP | STANZA_ISLAST,
                200,
            ),
            (
                &["INFO: task.*blocked for more than"],
                &[".*"],
                STANZA_CONT,
                2,
            ),
            (
                &["You might have to change the root device.*"],
                &[".*"],
                STANZA_CONT,
                3,
            ),
        ];

        let mut all_starters = RuleSet::new(need_spans);
        let mut starter_to_stanza = Vec::new();
        let mut stanzas = Vec::with_capacity(specs.len());

        for (s_idx, &(starters, items, flags, budget)) in specs.iter().enumerate() {
            for &p in starters {
                all_starters.add(p);
                starter_to_stanza.push(s_idx);
            }
            let mut item_rs = RuleSet::new(need_spans);
            for &p in items {
                item_rs.add(p);
            }
            item_rs.compile();
            stanzas.push(Stanza {
                flags,
                budget,
                item_rs,
            });
        }
        all_starters.compile();

        Self {
            stanzas,
            all_starters,
            starter_to_stanza,
        }
    }

    pub fn post_process(&self, flat: &mut [Entry], results: &[FileResult], num_hosts: usize) {
        if flat.is_empty() || num_hosts == 0 {
            return;
        }

        let mut in_stanza: Vec<Option<usize>> = vec![None; num_hosts];
        let mut budget: Vec<u16> = vec![0; num_hosts];
        let mut began_trigger: Vec<TriggerRef> = vec![TriggerRef::None; num_hosts];
        let mut starter_scratch: MatchScratch = self.all_starters.new_scratch();
        let mut item_scratches: Vec<MatchScratch> = self
            .stanzas
            .iter()
            .map(|st| st.item_rs.new_scratch())
            .collect();

        for e in flat.iter_mut() {
            let hid = e.host_id as usize;
            let arena = &results[e.file_idx as usize].arena;
            let resid = &arena[e.resid_start as usize..(e.resid_start + e.resid_len) as usize];

            if let Some(s_idx) = in_stanza[hid] {
                let st = &self.stanzas[s_idx];
                let match_ends = (st.flags & STANZA_STOP) != 0;
                let mark_ender = (st.flags & STANZA_ISLAST) != 0;
                let mut stanza_ended = false;

                e.trigger = began_trigger[hid];

                if budget[hid] > 0 {
                    budget[hid] -= 1;
                    if budget[hid] == 0 {
                        stanza_ended = true;
                    }
                }

                if !stanza_ended {
                    let matched = if let Some(r_idx) =
                        st.item_rs.match_first_with(&mut item_scratches[s_idx], resid)
                    {
                        e.trigger = TriggerRef::StanzaItem {
                            stanza_idx: s_idx as u16,
                            rule_idx: r_idx as u16,
                        };
                        true
                    } else {
                        false
                    };

                    if (matched && match_ends) || (!matched && !match_ends) {
                        stanza_ended = true;
                    }
                }

                if !stanza_ended {
                    continue;
                }

                if !mark_ender {
                    e.trigger = TriggerRef::None;
                }
                budget[hid] = 0;
                in_stanza[hid] = None;
                began_trigger[hid] = TriggerRef::None;
                // Fall through to test whether this entry starts a new stanza
            }

            if let Some(m_idx) = self.all_starters.match_first_with(&mut starter_scratch, resid) {
                let s_idx = self.starter_to_stanza[m_idx];
                let trig = TriggerRef::StanzaStarter(m_idx as u32);
                e.trigger = trig;
                in_stanza[hid] = Some(s_idx);
                began_trigger[hid] = trig;
                budget[hid] = self.stanzas[s_idx].budget;
            }
        }
    }
}
