package main

import (
	"bytes"
	"time"
)

type TimeKind int

const (
	TimeKindUSA TimeKind = iota
	TimeKindISO
)

type TimeCache struct {
	lastRaw    [40]byte
	lastRawLen int
	lastTS     int64
	hasLast    bool

	cachedYear  int
	cachedMon   int
	cachedDay   int
	dayStart    int64
	dayIsNormal bool

	fmtTS  int64
	hasFmt bool
	fmtBuf []byte
}

func parse2d(b []byte) int {
	d0 := b[0] - '0'
	d1 := b[1] - '0'
	if d0 > 9 || d1 > 9 {
		return -1
	}
	return int(d0)*10 + int(d1)
}

func parse4d(b []byte) int {
	hi := parse2d(b)
	lo := parse2d(b[2:])
	if hi < 0 || lo < 0 {
		return -1
	}
	return hi*100 + lo
}

func daysFromCivil(y, m, d int) int64 {
	if m <= 2 {
		y--
	}
	var era int
	if y >= 0 {
		era = y / 400
	} else {
		era = (y - 399) / 400
	}
	yoe := uint(y - era*400)
	var mp uint
	if m > 2 {
		mp = uint(m - 3)
	} else {
		mp = uint(m + 9)
	}
	doy := (153*mp+2)/5 + uint(d) - 1
	doe := yoe*365 + yoe/4 - yoe/100 + doy
	return int64(era)*146097 + int64(doe) - 719468
}

func parseMonthUSA(b []byte) int {
	c0 := uint32(b[0] | 0x20)
	c1 := uint32(b[1] | 0x20)
	c2 := uint32(b[2] | 0x20)
	switch (c0 << 16) | (c1 << 8) | c2 {
	case ('j' << 16) | ('a' << 8) | 'n':
		return 1
	case ('f' << 16) | ('e' << 8) | 'b':
		return 2
	case ('m' << 16) | ('a' << 8) | 'r':
		return 3
	case ('a' << 16) | ('p' << 8) | 'r':
		return 4
	case ('m' << 16) | ('a' << 8) | 'y':
		return 5
	case ('j' << 16) | ('u' << 8) | 'n':
		return 6
	case ('j' << 16) | ('u' << 8) | 'l':
		return 7
	case ('a' << 16) | ('u' << 8) | 'g':
		return 8
	case ('s' << 16) | ('e' << 8) | 'p':
		return 9
	case ('o' << 16) | ('c' << 8) | 't':
		return 10
	case ('n' << 16) | ('o' << 8) | 'v':
		return 11
	case ('d' << 16) | ('e' << 8) | 'c':
		return 12
	default:
		return -1
	}
}

func (tc *TimeCache) localYMDHMS(year, mon, day, hh, mm, ss int) int64 {
	if tc.cachedYear != year || tc.cachedMon != mon || tc.cachedDay != day {
		start := time.Date(year, time.Month(mon), day, 0, 0, 0, 0, time.Local).Unix()
		next := time.Date(year, time.Month(mon), day+1, 0, 0, 0, 0, time.Local).Unix()
		tc.cachedYear = year
		tc.cachedMon = mon
		tc.cachedDay = day
		tc.dayStart = start
		tc.dayIsNormal = (next - start) == 86400
	}
	if tc.dayIsNormal {
		return tc.dayStart + int64(hh*3600+mm*60+ss)
	}
	return time.Date(year, time.Month(mon), day, hh, mm, ss, 0, time.Local).Unix()
}

// ParseFast parses a timestamp at the beginning of line and returns (epoch, restOffset, ok).
func (tc *TimeCache) ParseFast(kind TimeKind, defaultYear int, line []byte) (int64, int, bool) {
	if kind == TimeKindISO {
		return tc.parseISO(line)
	}
	return tc.parseUSA(defaultYear, line)
}

func (tc *TimeCache) parseUSA(defaultYear int, line []byte) (int64, int, bool) {
	n := len(line)
	if n < 15 {
		return 0, 0, false
	}

	if tc.hasLast && tc.lastRawLen == 15 && bytes.Equal(line[:15], tc.lastRaw[:15]) {
		p := 15
		for p < n && (line[p] == ' ' || line[p] == '\t') {
			p++
		}
		return tc.lastTS, p, true
	}

	mon := parseMonthUSA(line)
	if mon < 0 {
		return 0, 0, false
	}

	p := 3
	if p >= n || (line[p] != ' ' && line[p] != '\t') {
		return 0, 0, false
	}
	for p < n && (line[p] == ' ' || line[p] == '\t') {
		p++
	}

	if p >= n || line[p] < '0' || line[p] > '9' {
		return 0, 0, false
	}
	day := int(line[p] - '0')
	p++
	if p < n && line[p] >= '0' && line[p] <= '9' {
		day = day*10 + int(line[p]-'0')
		p++
	}
	if day < 1 || day > 31 {
		return 0, 0, false
	}

	if p >= n || (line[p] != ' ' && line[p] != '\t') {
		return 0, 0, false
	}
	for p < n && (line[p] == ' ' || line[p] == '\t') {
		p++
	}

	if n-p < 8 || line[p+2] != ':' || line[p+5] != ':' {
		return 0, 0, false
	}
	hh := parse2d(line[p:])
	mm := parse2d(line[p+3:])
	ss := parse2d(line[p+6:])
	if hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 60 {
		return 0, 0, false
	}
	p += 8

	ts := tc.localYMDHMS(defaultYear, mon, day, hh, mm, ss)
	if p == 15 {
		copy(tc.lastRaw[:15], line[:15])
		tc.lastRawLen = 15
		tc.lastTS = ts
		tc.hasLast = true
	}

	for p < n && (line[p] == ' ' || line[p] == '\t') {
		p++
	}
	return ts, p, true
}

func (tc *TimeCache) parseISO(line []byte) (int64, int, bool) {
	n := len(line)
	if n < 19 {
		return 0, 0, false
	}
	if line[4] != '-' || line[7] != '-' ||
		(line[10] != 'T' && line[10] != 't' && line[10] != ' ') ||
		line[13] != ':' || line[16] != ':' {
		return 0, 0, false
	}

	p := 19
	if p < n && (line[p] == '.' || line[p] == ',') {
		p++
		for p < n && line[p] >= '0' && line[p] <= '9' {
			p++
		}
	}

	hasTZ := false
	tzOffset := 0
	tzStart := p
	if p < n && (line[p] == 'Z' || line[p] == 'z') {
		hasTZ = true
		p++
	} else if p < n && (line[p] == '+' || line[p] == '-') {
		sign := 1
		if line[p] == '-' {
			sign = -1
		}
		p++
		if n-p >= 5 && line[p+2] == ':' {
			tzh := parse2d(line[p:])
			tzm := parse2d(line[p+3:])
			if tzh >= 0 && tzh <= 23 && tzm >= 0 && tzm <= 59 {
				hasTZ = true
				tzOffset = sign * (tzh*3600 + tzm*60)
				p += 5
			}
		} else if n-p >= 4 {
			tzh := parse2d(line[p:])
			tzm := parse2d(line[p+2:])
			if tzh >= 0 && tzh <= 23 && tzm >= 0 && tzm <= 59 {
				hasTZ = true
				tzOffset = sign * (tzh*3600 + tzm*60)
				p += 4
			}
		}
	}

	tzLen := p - tzStart
	keyLen := 19 + tzLen
	if keyLen <= len(tc.lastRaw) && tc.hasLast && tc.lastRawLen == keyLen &&
		bytes.Equal(line[:19], tc.lastRaw[:19]) &&
		(tzLen == 0 || bytes.Equal(line[tzStart:p], tc.lastRaw[19:keyLen])) {
		for p < n && (line[p] == ' ' || line[p] == '\t') {
			p++
		}
		return tc.lastTS, p, true
	}

	year := parse4d(line)
	mon := parse2d(line[5:])
	day := parse2d(line[8:])
	hh := parse2d(line[11:])
	mm := parse2d(line[14:])
	ss := parse2d(line[17:])
	if year < 1970 || mon < 1 || mon > 12 || day < 1 || day > 31 ||
		hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 60 {
		return 0, 0, false
	}

	var ts int64
	if hasTZ {
		days := daysFromCivil(year, mon, day)
		ts = days*86400 + int64(hh*3600+mm*60+ss-tzOffset)
	} else {
		ts = tc.localYMDHMS(year, mon, day, hh, mm, ss)
	}

	if keyLen <= len(tc.lastRaw) {
		copy(tc.lastRaw[:19], line[:19])
		if tzLen > 0 {
			copy(tc.lastRaw[19:keyLen], line[tzStart:p])
		}
		tc.lastRawLen = keyLen
		tc.lastTS = ts
		tc.hasLast = true
	}

	for p < n && (line[p] == ' ' || line[p] == '\t') {
		p++
	}
	return ts, p, true
}

var monthNames = [12]string{
	"Jan", "Feb", "Mar", "Apr", "May", "Jun",
	"Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
}

func append2d(dst []byte, v int) []byte {
	return append(dst, byte('0'+v/10), byte('0'+v%10))
}

func (tc *TimeCache) FormatFast(kind TimeKind, ts int64) []byte {
	if tc.hasFmt && tc.fmtTS == ts {
		return tc.fmtBuf
	}

	t := time.Unix(ts, 0).In(time.Local)
	buf := tc.fmtBuf[:0]
	if kind == TimeKindUSA {
		buf = append(buf, monthNames[t.Month()-1]...)
		buf = append(buf, ' ')
		buf = append2d(buf, t.Day())
		buf = append(buf, ' ')
		buf = append2d(buf, t.Hour())
		buf = append(buf, ':')
		buf = append2d(buf, t.Minute())
		buf = append(buf, ':')
		buf = append2d(buf, t.Second())
	} else {
		buf = t.AppendFormat(buf, "2006-01-02T15:04:05-0700")
	}
	tc.fmtBuf = buf
	tc.fmtTS = ts
	tc.hasFmt = true
	return tc.fmtBuf
}
