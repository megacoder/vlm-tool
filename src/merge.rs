use crate::ingest::{Entry, FileResult, HostTable, LogStats};
use crate::matcher::RuleSet;
use std::cmp::Ordering;
use std::collections::BinaryHeap;

#[inline]
fn entry_cmp(a: &Entry, b: &Entry) -> Ordering {
    a.timestamp
        .cmp(&b.timestamp)
        .then_with(|| a.host_rank.cmp(&b.host_rank))
        .then_with(|| a.seq_no.cmp(&b.seq_no))
}

struct HeapItem {
    file_idx: usize,
    pos: usize,
    entry: Entry,
}

impl PartialEq for HeapItem {
    fn eq(&self, other: &Self) -> bool {
        entry_cmp(&self.entry, &other.entry) == Ordering::Equal
    }
}

impl Eq for HeapItem {}

impl PartialOrd for HeapItem {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for HeapItem {
    fn cmp(&self, other: &Self) -> Ordering {
        // Reverse for min-heap
        entry_cmp(&other.entry, &self.entry)
    }
}

pub fn merge_results(
    results: &mut [FileResult],
    triggers: &mut RuleSet,
    stats: &mut LogStats,
    nonfatal: &mut u32,
) -> (Vec<Entry>, HostTable) {
    let mut global_hosts = HostTable::new();
    let mut remaps: Vec<Vec<u32>> = Vec::with_capacity(results.len());
    let mut total = 0usize;

    for fr in results.iter() {
        if fr.failed {
            *nonfatal += 1;
        }
        stats.read += fr.stats.read;
        stats.poorly_formed += fr.stats.poorly_formed;
        stats.unvetted += fr.stats.unvetted;
        stats.outside_window += fr.stats.outside_window;
        stats.dropped += fr.stats.dropped;
        total += fr.entries.len();

        for (ti, &h) in fr.trigger_hits.iter().enumerate() {
            triggers.rules[ti].hits += h;
        }

        let mut rm = Vec::with_capacity(fr.hosts.names.len());
        for name in &fr.hosts.names {
            rm.push(global_hosts.intern_string(name.clone()));
        }
        remaps.push(rm);
    }

    global_hosts.compute_ranks();

    let mut active_files = 0usize;
    let mut single_idx = 0usize;

    for (fi, fr) in results.iter_mut().enumerate() {
        if fr.entries.is_empty() {
            continue;
        }
        active_files += 1;
        single_idx = fi;

        let rm = &remaps[fi];
        let mut sorted = true;
        for i in 0..fr.entries.len() {
            let gid = rm[fr.entries[i].host_id as usize];
            fr.entries[i].host_id = gid;
            fr.entries[i].host_rank = global_hosts.ranks[gid as usize];
            if sorted && i > 0 && entry_cmp(&fr.entries[i], &fr.entries[i - 1]) == Ordering::Less {
                sorted = false;
            }
        }

        if !sorted {
            fr.entries.sort_unstable_by(entry_cmp);
        }
    }

    stats.flattened = total as u64;
    if total == 0 {
        return (Vec::new(), global_hosts);
    }

    if active_files == 1 {
        let flat = std::mem::take(&mut results[single_idx].entries);
        return (flat, global_hosts);
    }

    let mut heap = BinaryHeap::with_capacity(active_files);
    for (fi, fr) in results.iter().enumerate() {
        if !fr.entries.is_empty() {
            heap.push(HeapItem {
                file_idx: fi,
                pos: 0,
                entry: fr.entries[0],
            });
        }
    }

    let mut flat = Vec::with_capacity(total);
    while let Some(top) = heap.pop() {
        flat.push(top.entry);
        let next_pos = top.pos + 1;
        if next_pos < results[top.file_idx].entries.len() {
            heap.push(HeapItem {
                file_idx: top.file_idx,
                pos: next_pos,
                entry: results[top.file_idx].entries[next_pos],
            });
        }
    }

    (flat, global_hosts)
}
