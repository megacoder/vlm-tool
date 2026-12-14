package main

const (
	stanzaCont   uint16 = 0
	stanzaStop   uint16 = 1 << 0
	stanzaIsLast uint16 = 1 << 1
)

type Stanza struct {
	Name     string
	Starters []string
	Items    []string
	Flags    uint16
	Budget   uint16
	ItemRS   RuleSet
}

func buildStanzas() ([]*Stanza, *RuleSet, []*Stanza) {
	stanzas := []*Stanza{
		{
			Name:     "oops",
			Starters: []string{`---\[ cut here \]---`},
			Items:    []string{`---\[ end trace .* \]---`},
			Flags:    stanzaStop | stanzaIsLast,
			Budget:   50,
		},
		{
			Name: "trace",
			Starters: []string{
				"unable to handle",
				"call trace:",
				"kobject_add failed for.*EXIST",
			},
			Items:  []string{`[[]<[0-9a-fA-F]*>[]](.*)?`},
			Flags:  stanzaCont,
			Budget: 50,
		},
		{
			Name:     "meminfo",
			Starters: []string{"^kernel: Mem-Info:"},
			Items:    []string{".*pages non-shared"},
			Flags:    stanzaStop | stanzaIsLast,
			Budget:   200,
		},
		{
			Name:     "task",
			Starters: []string{"INFO: task.*blocked for more than"},
			Items:    []string{".*"},
			Flags:    stanzaCont,
			Budget:   2,
		},
		{
			Name:     "pvm",
			Starters: []string{"You might have to change the root device.*"},
			Items:    []string{".*"},
			Flags:    stanzaCont,
			Budget:   3,
		},
	}

	allStarters := &RuleSet{}
	var starterToStanza []*Stanza
	for _, s := range stanzas {
		for _, pat := range s.Starters {
			allStarters.Add(pat)
			starterToStanza = append(starterToStanza, s)
		}
		for _, pat := range s.Items {
			s.ItemRS.Add(pat)
		}
		s.ItemRS.Compile()
	}
	allStarters.Compile()
	return stanzas, allStarters, starterToStanza
}

func postProcess(flat []*Entry, numHosts int) {
	if len(flat) == 0 || numHosts == 0 {
		return
	}

	_, allStarters, starterToStanza := buildStanzas()

	inStanza := make([]*Stanza, numHosts)
	budget := make([]uint16, numHosts)
	beganRS := make([]*RuleSet, numHosts)
	beganIdx := make([]int32, numHosts)
	for i := range beganIdx {
		beganIdx[i] = noMatch
	}

	starterTested := make([]uint32, len(allStarters.Rules))
	var starterStamp uint32
	itemTested := make([]uint32, 8)
	var itemStamp uint32

	for _, e := range flat {
		hid := e.HostID
		resid := e.Resid()

		if st := inStanza[hid]; st != nil {
			matchEnds := (st.Flags & stanzaStop) != 0
			markEnder := (st.Flags & stanzaIsLast) != 0
			stanzaEnded := false

			e.TriggerRS = beganRS[hid]
			e.TriggerIdx = beganIdx[hid]

			if budget[hid] > 0 {
				budget[hid]--
				if budget[hid] == 0 {
					stanzaEnded = true
				}
			}

			if !stanzaEnded {
				if len(itemTested) < len(st.ItemRS.Rules) {
					itemTested = make([]uint32, len(st.ItemRS.Rules))
				}
				m := st.ItemRS.Match(resid, itemTested, &itemStamp)
				matched := m != noMatch
				if matched {
					e.TriggerRS = &st.ItemRS
					e.TriggerIdx = int32(m)
				}
				if matched && matchEnds {
					stanzaEnded = true
				} else if !matched && !matchEnds {
					stanzaEnded = true
				}
			}

			if !stanzaEnded {
				continue
			}

			if !markEnder {
				e.TriggerRS = nil
				e.TriggerIdx = noMatch
			}
			budget[hid] = 0
			inStanza[hid] = nil
			beganRS[hid] = nil
			beganIdx[hid] = noMatch
			// Fall through to test whether this entry starts a new stanza.
		}

		if m := allStarters.Match(resid, starterTested, &starterStamp); m != noMatch {
			s := starterToStanza[m]
			e.TriggerRS = allStarters
			e.TriggerIdx = int32(m)
			inStanza[hid] = s
			beganRS[hid] = allStarters
			beganIdx[hid] = int32(m)
			budget[hid] = s.Budget
		}
	}
}
