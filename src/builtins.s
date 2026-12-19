# ============================================================================
# src/builtins.s — Built-in trigger patterns (exact match to master builtins.c)
# ============================================================================
# Resist the urge to re-order these entries; order matters. For instance,
# we want to match "read-only", before matching "only".

.include "src/defs.inc"

.section .rodata
.Lbt_000: .asciz "abnormal"
.Lbt_001: .asciz "abo?rt(d)?"
.Lbt_002: .asciz "addrconf[(].*"
.Lbt_003: .asciz "access[[:space:]]beyond"
.Lbt_004: .asciz "asked[[:space:]]fo"
.Lbt_005: .asciz "avc:.*denied"
.Lbt_006: .asciz "bcm5709"
.Lbt_007: .asciz "martian source.*"
.Lbt_008: .asciz "blocked[[:space:]]for[[:space:]]more"
.Lbt_009: .asciz "badness.*"
.Lbt_010: .asciz "becomes"
.Lbt_011: .asciz "bond(ing|[a-zA-Z]*[0-9.]+)"
.Lbt_012: .asciz "c-state"
.Lbt_013: .asciz "can't contact ldap server"
.Lbt_014: .asciz "call[[:space:]]trace:"
.Lbt_015: .asciz "certificate(s)"
.Lbt_016: .asciz "checker failed path"
.Lbt_017: .asciz "clocksource"
.Lbt_018: .asciz "conflict"
.Lbt_019: .asciz "crs"
.Lbt_020: .asciz "css"
.Lbt_021: .asciz "dazed and confused"
.Lbt_022: .asciz "d-?bus"
.Lbt_023: .asciz "detected virtualization '.*"
.Lbt_024: .asciz "device-mapper"
.Lbt_025: .asciz "(de)?bug"
.Lbt_026: .asciz "dhcpd:.*"
.Lbt_027: .asciz "dlm"
.Lbt_028: .asciz "disagrees.*symbol.*"
.Lbt_029: .asciz "disk.*,.*o:.*$"
.Lbt_030: .asciz "don't"
.Lbt_031: .asciz "drop(ped)?"
.Lbt_032: .asciz "drop_caches:"
.Lbt_033: .asciz "el[0-9]debug"
.Lbt_034: .asciz "energy_perf_bias:.*"
.Lbt_035: .asciz "end_request"
.Lbt_036: .asciz "enforcing=[[:digit:]]*"
.Lbt_037: .asciz "errno([[:space:]]*[[:digit:]][[:digit:]]*)?"
.Lbt_038: .asciz "error"
.Lbt_039: .asciz "/etc/sysconfig/network-scripts"
.Lbt_040: .asciz "eth([[:digit:].:])*"
.Lbt_041: .asciz "fail(ed(:.*)?|ure|ing|-?over)?"
.Lbt_042: .asciz "fenc(e,ing)"
.Lbt_043: .asciz "floating-point"
.Lbt_044: .asciz "fsck"
.Lbt_045: .asciz "general protection rip:"
.Lbt_046: .asciz "[[:space:]]h[au]ng[^[:alnum:]]"
.Lbt_047: .asciz "illegal(:.*)?"
.Lbt_048: .asciz "init:"
.Lbt_049: .asciz "invalid(:.*)?"
.Lbt_050: .asciz "i?scsi([[:digit:]]*)?"
.Lbt_051: .asciz "is down"
.Lbt_052: .asciz "is up"
.Lbt_053: .asciz "kdump(:.*)?"
.Lbt_054: .asciz "kernel: linux version.*"
.Lbt_055: .asciz "kernel: .*[[:space:]]+D[[:space:]]+.*"
.Lbt_056: .asciz "kernel command line:.*"
.Lbt_057: .asciz "khash_super_prune_nolock"
.Lbt_058: .asciz "kill(ing)?"
.Lbt_059: .asciz "link"
.Lbt_060: .asciz "redhat.com"
.Lbt_061: .asciz "leap[[:space:]]*second"
.Lbt_062: .asciz "linux[[:space:]]version"
.Lbt_063: .asciz "ll header:.*"
.Lbt_064: .asciz "lpfc"
.Lbt_065: .asciz "machine check events logged"
.Lbt_066: .asciz "mark as failed"
.Lbt_067: .asciz "(syste)?md(:|[[:digit:]]*|s.*)"
.Lbt_068: .asciz "mismatch(ed)?"
.Lbt_069: .asciz "remaining active paths:[[:space:]]*[[:digit:]]*"
.Lbt_070: .asciz "multipathd"
.Lbt_071: .asciz "netdev"
.Lbt_072: .asciz "nfs server.*"
.Lbt_073: .asciz "nfs:.*not[[:space:]]responding"
.Lbt_074: .asciz "nfsd:"
.Lbt_075: .asciz "nss_ldap:.*"
.Lbt_076: .asciz "no[[:space:]]space[[:space:]]left"
.Lbt_077: .asciz "not[[:space:]]supported"
.Lbt_078: .asciz "not[[:space:]]*within[[:space:]]*permissible[[:space:]]range"
.Lbt_079: .asciz "[^_]nmi"
.Lbt_080: .asciz "numa turned (on|off)"
.Lbt_081: .asciz "o2(cb|hb(monitor)?|net)?"
.Lbt_082: .asciz "ocfs2?"
.Lbt_083: .asciz "oom"
.Lbt_084: .asciz "oops"
.Lbt_085: .asciz "out.*of.*memory"
.Lbt_086: .asciz "own[[:space:]]address"
.Lbt_087: .asciz "panic"
.Lbt_088: .asciz "please"
.Lbt_089: .asciz "page[[:space:]]allocation[[:space:]]failure"
.Lbt_090: .asciz "power[[:space:]]states"
.Lbt_091: .asciz "qla.*loop.*(up|down|ready)"
.Lbt_092: .asciz "\\b[rm]d:.*"
.Lbt_093: .asciz "rds(:|/ib)?"
.Lbt_094: .asciz "read-?only"
.Lbt_095: .asciz "recovered to normal mode"
.Lbt_096: .asciz "shutdown([[].*[]])?:"
.Lbt_097: .asciz "only"
.Lbt_098: .asciz "oracle"
.Lbt_099: .asciz "require"
.Lbt_100: .asciz "restart"
.Lbt_101: .asciz "return code =.*"
.Lbt_102: .asciz "runlevel: [0-9]*"
.Lbt_103: .asciz "segfault"
.Lbt_104: .asciz "selinux"
.Lbt_105: .asciz "setroubleshoot"
.Lbt_106: .asciz "signal([[:space:]]*[0-9]*)"
.Lbt_107: .asciz "snmpd.*Got trap from peer*"
.Lbt_108: .asciz "sysrq.*:"
.Lbt_109: .asciz "taints?"
.Lbt_110: .asciz "terminated"
.Lbt_111: .asciz "time-?out"
.Lbt_112: .asciz "udev:"
.Lbt_113: .asciz "uhhuh"
.Lbt_114: .asciz "unable"
.Lbt_115: .asciz "unauthorized"
.Lbt_116: .asciz "unknown[[:space:]]symbol.*"
.Lbt_117: .asciz "unsupported"
.Lbt_118: .asciz "vfs:"
.Lbt_119: .asciz "warning(:.*)?"
.Lbt_120: .asciz "watchdog"

.section .data.rel.ro
    .p2align 3
    .globl builtin_triggers
    .type builtin_triggers, @object
builtin_triggers:
    .quad .Lbt_000, .Lbt_001, .Lbt_002, .Lbt_003, .Lbt_004, .Lbt_005, .Lbt_006, .Lbt_007
    .quad .Lbt_008, .Lbt_009, .Lbt_010, .Lbt_011, .Lbt_012, .Lbt_013, .Lbt_014, .Lbt_015
    .quad .Lbt_016, .Lbt_017, .Lbt_018, .Lbt_019, .Lbt_020, .Lbt_021, .Lbt_022, .Lbt_023
    .quad .Lbt_024, .Lbt_025, .Lbt_026, .Lbt_027, .Lbt_028, .Lbt_029, .Lbt_030, .Lbt_031
    .quad .Lbt_032, .Lbt_033, .Lbt_034, .Lbt_035, .Lbt_036, .Lbt_037, .Lbt_038, .Lbt_039
    .quad .Lbt_040, .Lbt_041, .Lbt_042, .Lbt_043, .Lbt_044, .Lbt_045, .Lbt_046, .Lbt_047
    .quad .Lbt_048, .Lbt_049, .Lbt_050, .Lbt_051, .Lbt_052, .Lbt_053, .Lbt_054, .Lbt_055
    .quad .Lbt_056, .Lbt_057, .Lbt_058, .Lbt_059, .Lbt_060, .Lbt_061, .Lbt_062, .Lbt_063
    .quad .Lbt_064, .Lbt_065, .Lbt_066, .Lbt_067, .Lbt_068, .Lbt_069, .Lbt_070, .Lbt_071
    .quad .Lbt_072, .Lbt_073, .Lbt_074, .Lbt_075, .Lbt_076, .Lbt_077, .Lbt_078, .Lbt_079
    .quad .Lbt_080, .Lbt_081, .Lbt_082, .Lbt_083, .Lbt_084, .Lbt_085, .Lbt_086, .Lbt_087
    .quad .Lbt_088, .Lbt_089, .Lbt_090, .Lbt_091, .Lbt_092, .Lbt_093, .Lbt_094, .Lbt_095
    .quad .Lbt_096, .Lbt_097, .Lbt_098, .Lbt_099, .Lbt_100, .Lbt_101, .Lbt_102, .Lbt_103
    .quad .Lbt_104, .Lbt_105, .Lbt_106, .Lbt_107, .Lbt_108, .Lbt_109, .Lbt_110, .Lbt_111
    .quad .Lbt_112, .Lbt_113, .Lbt_114, .Lbt_115, .Lbt_116, .Lbt_117, .Lbt_118, .Lbt_119
    .quad .Lbt_120
    .quad 0
    .size builtin_triggers, . - builtin_triggers

NOTE_GNU_STACK
