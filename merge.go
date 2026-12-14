package main

import (
	"slices"
	"sort"
)

func (ht *HostTable) ComputeRanks() {
	n := len(ht.Names)
	if n == 0 {
		ht.Ranks = nil
		return
	}
	type item struct {
		id   int
		name string
	}
	items := make([]item, n)
	for i, name := range ht.Names {
		items[i] = item{id: i, name: name}
	}
	sort.Slice(items, func(i, j int) bool {
		return items[i].name < items[j].name
	})
	ht.Ranks = make([]uint32, n)
	for rank, it := range items {
		ht.Ranks[it.id] = uint32(rank)
	}
}

func entryLess(a, b *Entry) bool {
	if a.Timestamp != b.Timestamp {
		return a.Timestamp < b.Timestamp
	}
	if a.HostRank != b.HostRank {
		return a.HostRank < b.HostRank
	}
	return a.SeqNo < b.SeqNo
}

type mergeNode struct {
	fileIdx int
	pos     int
	entry   *Entry
}

func siftDown(h []mergeNode, i int) {
	n := len(h)
	for {
		l := 2*i + 1
		r := l + 1
		smallest := i
		if l < n && entryLess(h[l].entry, h[smallest].entry) {
			smallest = l
		}
		if r < n && entryLess(h[r].entry, h[smallest].entry) {
			smallest = r
		}
		if smallest == i {
			break
		}
		h[i], h[smallest] = h[smallest], h[i]
		i = smallest
	}
}

func mergeResults(results []FileResult, triggers *RuleSet, stats *LogStats, nonfatal *int) ([]*Entry, *HostTable) {
	globalHosts := NewHostTable()
	remaps := make([][]uint32, len(results))
	total := 0

	for fi := range results {
		fr := &results[fi]
		if fr.Failed {
			*nonfatal++
		}
		stats.Read += fr.Stats.Read
		stats.PoorlyFormed += fr.Stats.PoorlyFormed
		stats.Unvetted += fr.Stats.Unvetted
		stats.OutsideWindow += fr.Stats.OutsideWindow
		stats.Dropped += fr.Stats.Dropped
		total += len(fr.Entries)

		for ti, h := range fr.TriggerHits {
			triggers.Rules[ti].Hits += h
		}

		if len(fr.Hosts.Names) > 0 {
			rm := make([]uint32, len(fr.Hosts.Names))
			for lid, name := range fr.Hosts.Names {
				rm[lid] = globalHosts.InternString(name)
			}
			remaps[fi] = rm
		}
	}

	globalHosts.ComputeRanks()

	activeFiles := 0
	singleIdx := 0
	for fi := range results {
		fr := &results[fi]
		if len(fr.Entries) == 0 {
			continue
		}
		activeFiles++
		singleIdx = fi

		rm := remaps[fi]
		arena := fr.Arena
		sorted := true
		for i := range fr.Entries {
			e := &fr.Entries[i]
			gid := rm[e.HostID]
			e.HostID = gid
			e.HostRank = globalHosts.Ranks[gid]
			e.Arena = arena
			if sorted && i > 0 && entryLess(e, &fr.Entries[i-1]) {
				sorted = false
			}
		}

		if !sorted {
			slices.SortFunc(fr.Entries, func(a, b Entry) int {
				if a.Timestamp != b.Timestamp {
					if a.Timestamp < b.Timestamp {
						return -1
					}
					return 1
				}
				if a.HostRank != b.HostRank {
					if a.HostRank < b.HostRank {
						return -1
					}
					return 1
				}
				if a.SeqNo != b.SeqNo {
					if a.SeqNo < b.SeqNo {
						return -1
					}
					return 1
				}
				return 0
			})
		}
	}

	stats.Flattened = uint64(total)
	if total == 0 {
		return nil, globalHosts
	}

	flat := make([]*Entry, total)
	if activeFiles == 1 {
		fr := &results[singleIdx]
		for i := range fr.Entries {
			flat[i] = &fr.Entries[i]
		}
		return flat, globalHosts
	}

	heap := make([]mergeNode, 0, activeFiles)
	for fi := range results {
		if len(results[fi].Entries) > 0 {
			heap = append(heap, mergeNode{
				fileIdx: fi,
				pos:     0,
				entry:   &results[fi].Entries[0],
			})
		}
	}
	for i := len(heap)/2 - 1; i >= 0; i-- {
		siftDown(heap, i)
	}

	out := 0
	for len(heap) > 0 {
		top := heap[0]
		flat[out] = top.entry
		out++
		nextPos := top.pos + 1
		if nextPos < len(results[top.fileIdx].Entries) {
			heap[0].pos = nextPos
			heap[0].entry = &results[top.fileIdx].Entries[nextPos]
			siftDown(heap, 0)
		} else {
			last := len(heap) - 1
			heap[0] = heap[last]
			heap = heap[:last]
			if len(heap) > 0 {
				siftDown(heap, 0)
			}
		}
	}

	return flat, globalHosts
}
