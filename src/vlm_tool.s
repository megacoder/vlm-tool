# ============================================================================
# src/vlm_tool.s — Core vlm-tool implementation in x86_64 Linux assembly
# ============================================================================
# Mirrors master src/vlm-tool.c with System V AMD64 ABI compliance, PIE-safe
# RIP-relative addressing, and DWARF CFI metadata.

.include "src/defs.inc"

# ============================================================================
# Read-only strings & format literals
# ============================================================================
.section .rodata

str_version:            .asciz "2.2.31"
str_default_me:         .asciz "vlm_tool"
str_default_thumb:      .asciz "- "
str_unknown_file:       .asciz "<unknown>"

str_tk_usa_name:        .asciz "USA"
str_tk_usa_in:          .asciz "%B%n%d%n%T%n"
str_tk_usa_out:         .asciz "%b %d %T"

str_tk_iso_name:        .asciz "ISO"
str_tk_iso_in:          .asciz "%Y-%m-%dT%H:%M:%S"
str_tk_iso_out:         .asciz "%Y-%m-%dT%H:%M:%S%z"

str_sgr_red:            .asciz "\033[1;31;22;47m"
str_sgr_reset:          .asciz "\033[0m"
str_sgr_host_fmt:       .asciz "\033[1;%dm"

str_err_prefix:         .asciz "%s: File \"%s\", line %d: "
str_err_errno:          .asciz "; %s (errno=%d)"
str_err_end:            .asciz ".\n"

str_unknown_date:       .asciz "unknown date format"
str_fmt_dbg:            .asciz "%s: fmt '%s'\n"
str_dat_dbg:            .asciz "%s: dat '%*s'\n"

str_added_host:         .asciz "added host #%u '%s'"
str_mode_rt:            .asciz "rt"
str_mode_r:             .asciz "r"
str_mode_wt:            .asciz "wt"
str_bad_bulk:           .asciz "%s: cannot read bulk file [%s].\n"

str_dbg_when4:          .asciz "when=%lu, future=%lu, incident=%lu, window=%lu"
str_dbg_when2:          .asciz "when=%lu, future=%lu"
str_dbg_sorting:        .asciz "Sorting %u entries"
str_dbg_listing:        .asciz "Listing %u entries"
str_dbg_proc_file:      .asciz "Processing file '%s'"
str_dbg_nfiles:         .asciz "%d message files"
str_dbg_dname:          .asciz "%s"

str_gap_day:            .asciz " %lu-day"
str_gap_hour:           .asciz " %lu-hour"
str_gap_min:            .asciz " %lu-minute"
str_gap_sec:            .asciz " %lu-second"
str_gap_banner:         .asciz "\n%s***%s gap detected. ***\n\n"

str_fmt_s:              .asciz "%s"
str_fmt_s_sp:           .asciz "%s "
str_fmt_lineno:         .asciz "%*lu "
str_fmt_rule:           .asciz "%-15.15s "
str_fmt_host:           .asciz "%-*s "
str_fmt_color_resid:    .asciz "%.*s%s%.*s%s%s"
str_fmt_indent:         .asciz "%*.*s "
str_fmt_seg:            .asciz "%.*s\n"
str_empty:              .asciz ""
str_esc_nl:             .asciz "\\n"

str_ext_gz:             .asciz ".gz"
str_ext_bz2:            .asciz ".bz2"
str_ext_xz:             .asciz ".xz"
str_ext_Z:              .asciz ".Z"
str_cmd_gz:             .asciz "/bin/zcat -- %s"
str_cmd_bz2:            .asciz "/bin/bzcat -- %s"
str_cmd_xz:             .asciz "/bin/xzcat -- %s"
str_cmd_Z:              .asciz "/bin/zcat %s"

str_err_open:           .asciz "could not open file"
str_err_fstat:          .asciz "cannot determine if pipe or not"
str_err_setvbuf:        .asciz "failed to set buffer size"
str_err_close:          .asciz "cannot close file"

str_nl:                 .asciz "\n"
str_hdr_fmt:            .asciz "%40s  %s\n"
str_cnt_fmt:            .asciz "%40s  %u\n"
str_hdr_rule:           .asciz "R U L E"
str_hdr_hits:           .asciz "Hits"
str_hdr_rule_bar:       .asciz "------------------"
str_hdr_hits_bar:       .asciz "-----"

str_messages:           .asciz "messages"
str_shell_only:         .asciz "\n\t $`{}()[]*#\""
str_prompt_root:        .asciz "# "
str_prompt_user:        .asciz "$ "
str_space:              .asciz " "
str_fmt_sq:             .asciz "%s'%s'"
str_fmt_dq:             .asciz "%s\"%s\""
str_fmt_uq:             .asciz "%s%s"
str_semi_nl:            .asciz ";\n"

str_optstring:          .asciz "Xa:A:cd:DG:gi:I:lmnNO:o:rst:w:W:vy:"
str_not_impl:           .asciz "%s: not implemented yet [-%c]\n"
str_unknown_sw:         .asciz "%s: unknown switch [-%c]\n"
str_bad_date_type:      .asciz "Date type not recognized: %s\n"
str_ver_fmt:            .asciz "%s %s\n"
str_bad_scaler:         .asciz "%s: bad scaler '%s'.\n"
str_bad_incident:       .asciz "%s: illegal incident time '%s'.\n"
str_bad_ofile:          .asciz "%s: cannot redirect output to \"%s\".\n"
str_dash:               .asciz "-"
str_var_log:            .asciz "/var/log"
str_path_fmt:           .asciz "%s/%s"

str_stat_fmt:           .asciz "%15lu %s.\n"
str_stat_read:          .asciz "entries read"
str_stat_poor:          .asciz "poorly-formed entries"
str_stat_unvet:         .asciz "unvetted line"
str_stat_outwin:        .asciz "outside consideration window"
str_stat_drop:          .asciz "entries dropped"
str_stat_kept:          .asciz "entries kept"
str_stat_out:           .asciz "entries output"

# ============================================================================
# Initialized data
# ============================================================================
.section .data.rel.ro
    .p2align 3
timekinds:
    # [TIMEKIND_USA]
    .quad str_tk_usa_name
    .quad 16
    .quad 0
    .quad str_tk_usa_in
    .quad str_tk_usa_out
    # [TIMEKIND_ISO]
    .quad str_tk_iso_name
    .quad 33
    .quad 13
    .quad str_tk_iso_in
    .quad str_tk_iso_out

.section .data
    .p2align 3
me:                     .quad str_default_me
thumb:                  .quad str_default_thumb
gap_threshold:          .quad (10 * 60)
    .p2align 2
load_builtin_rules:     .long 1
    .globl date_kind
date_kind:              .long TIMEKIND_USA

# ============================================================================
# Zero-initialized globals (.bss)
# ============================================================================
.section .bss
    .p2align 3
no_thumb:               .quad 0
ofile:                  .quad 0
triggers:               .quad 0
    .globl hosts
hosts:                  .quad 0
    .globl entries
entries:                .quad 0
entries_qty:            .quad 0
flat_entries:           .quad 0
    .globl hlen
hlen:                   .quad 0
ignores:                .quad 0
about:                  .quad 0
incident:               .quad 0
window:                 .quad 0
delta_hours:            .quad 0
in_filename:            .quad 0
gap_last_ts:            .quad 0
out_lineno:             .quad 0
log_stats:              .skip SIZEOF_LOG_STATS_T
calc_last_tm:           .skip SIZEOF_STRUCT_TM

    .p2align 2
nonfatal:               .long 0
list_triggers:          .long 0
mark_entries:           .long 0
show_rules:             .long 0
colorize:               .long 0
    .globl year
year:                   .long 0
    .globl hosts_qty
hosts_qty:              .long 0
    .globl hostsPos
hostsPos:               .long 0
vlm_debug:              .long 0
want_lineno:            .long 0
do_stats:               .long 0
do_gap:                 .long 0
want_dump:              .long 0
in_lineno:              .long 0
out_width:              .long 0

# ============================================================================
# Code section
# ============================================================================
.section .text

# ----------------------------------------------------------------------------
# static void error_intro(int e, const char *fmt, ...)
#   edi = errno (or 0), rsi = fmt, rdx..r9 / xmm0..7 / stack = variadic args
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN error_intro
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    # Frame: 224 bytes (16-aligned)
    #   [rbp - 176 .. rbp - 1]   : reg_save_area (176B)
    #   [rbp - 200 .. rbp - 177] : va_list (24B)
    #   [rbp - 208 .. rbp - 201] : saved rsi (fmt)
    #   [rbp - 216 .. rbp - 209] : saved edi (e)
    sub     rsp, 224

    mov     [rbp - 160], rdx
    mov     [rbp - 152], rcx
    mov     [rbp - 144], r8
    mov     [rbp - 136], r9
    test    al, al
    jz      .Lei_no_xmm
    movaps  [rbp - 128], xmm0
    movaps  [rbp - 112], xmm1
    movaps  [rbp - 96],  xmm2
    movaps  [rbp - 80],  xmm3
    movaps  [rbp - 64],  xmm4
    movaps  [rbp - 48],  xmm5
    movaps  [rbp - 32],  xmm6
    movaps  [rbp - 16],  xmm7
.Lei_no_xmm:
    mov     [rbp - 208], rsi
    mov     [rbp - 216], edi

    # fprintf(stderr, "%s: File \"%s\", line %d: ", me, in_filename ? : "<unknown>", in_lineno)
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_err_prefix]
    mov     rdx, [rip + me]
    mov     rcx, [rip + in_filename]
    test    rcx, rcx
    jnz     .Lei_have_fn
    lea     rcx, [rip + str_unknown_file]
.Lei_have_fn:
    mov     r8d, dword ptr [rip + in_lineno]
    xor     eax, eax
    call    fprintf@PLT

    # Setup va_list
    mov     dword ptr [rbp - 200], 16
    mov     dword ptr [rbp - 196], 48
    lea     rax, [rbp + 16]
    mov     [rbp - 192], rax
    lea     rax, [rbp - 176]
    mov     [rbp - 184], rax

    # vfprintf(stderr, fmt, ap)
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    mov     rsi, [rbp - 208]
    lea     rdx, [rbp - 200]
    call    vfprintf@PLT

    # if (e != 0) fprintf(stderr, "; %s (errno=%d)", strerror(e), e)
    mov     edi, [rbp - 216]
    test    edi, edi
    jz      .Lei_tail
    call    strerror@PLT
    mov     rdx, rax
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_err_errno]
    mov     ecx, [rbp - 216]
    xor     eax, eax
    call    fprintf@PLT

.Lei_tail:
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_err_end]
    xor     eax, eax
    call    fprintf@PLT

    leave
    .cfi_def_cfa rsp, 8
    ret
FUNC_END error_intro

# ----------------------------------------------------------------------------
# char *calc_timestamp(const char *timestamp, time_t *t)
#   rdi = timestamp, rsi = t
#   returns pointer past parsed timestamp (+ tk->extra) or NULL on error
# ----------------------------------------------------------------------------
FUNC_BEGIN calc_timestamp
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    push    r14
    # struct tm tm at [rbp - 96 .. rbp - 41] (56B); reserve 64B (16-aligned)
    sub     rsp, 64
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48

    mov     r12, rdi                # timestamp
    mov     r13, rsi                # time_t *t

    # tk = &timekinds[date_kind]
    mov     eax, dword ptr [rip + date_kind]
    imul    rax, rax, SIZEOF_TIMEKIND_T
    lea     r14, [rip + timekinds]
    add     r14, rax                # r14 = tk

    # memset(&tm, 0, sizeof(tm))
    lea     rdi, [rbp - 96]
    xor     esi, esi
    mov     edx, SIZEOF_STRUCT_TM
    call    memset@PLT

    # tm.tm_year = year
    mov     eax, dword ptr [rip + year]
    mov     dword ptr [rbp - 96 + TM_YEAR_OFF], eax

    # retval = strptime(timestamp, tk->in, &tm)
    mov     rdi, r12
    mov     rsi, [r14 + TK_IN]
    lea     rdx, [rbp - 96]
    call    strptime@PLT
    mov     rbx, rax                # retval
    test    rbx, rbx
    jnz     .Lct_parsed

    # Unknown date format
    xor     edi, edi
    lea     rsi, [rip + str_unknown_date]
    xor     eax, eax
    call    error_intro

    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_fmt_dbg]
    mov     rdx, [rip + me]
    mov     rcx, [r14 + TK_IN]
    xor     eax, eax
    call    fprintf@PLT

    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_dat_dbg]
    mov     rdx, [rip + me]
    mov     ecx, dword ptr [r14 + TK_LEN]
    mov     r8, r12
    xor     eax, eax
    call    fprintf@PLT

    # memcpy(&tm, &last_tm, sizeof(tm))
    lea     rdi, [rbp - 96]
    lea     rsi, [rip + calc_last_tm]
    mov     edx, SIZEOF_STRUCT_TM
    call    memcpy@PLT

    xor     eax, eax                # return NULL
    jmp     .Lct_done

.Lct_parsed:
    # memcpy(&last_tm, &tm, sizeof(tm))
    lea     rdi, [rip + calc_last_tm]
    lea     rsi, [rbp - 96]
    mov     edx, SIZEOF_STRUCT_TM
    call    memcpy@PLT

    # *t = mktime(&tm)
    lea     rdi, [rbp - 96]
    call    mktime@PLT
    mov     [r13], rax
    cmp     rax, -1
    jne     .Lct_ok
    xor     eax, eax
    jmp     .Lct_done

.Lct_ok:
    mov     rax, rbx
    add     rax, [r14 + TK_EXTRA]

.Lct_done:
    add     rsp, 64
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END calc_timestamp

# ----------------------------------------------------------------------------
# unsigned add_host(const char *name)
#   rdi = name
#   returns host index
# ----------------------------------------------------------------------------
FUNC_BEGIN add_host
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    sub     rsp, 8                  # 16-aligned
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40

    mov     r12, rdi                # name
    xor     ebx, ebx                # retval = 0
    mov     r13d, dword ptr [rip + hostsPos]

.Lah_search:
    cmp     ebx, r13d
    jae     .Lah_add
    mov     rax, [rip + hosts]
    mov     rsi, [rax + rbx*8]
    mov     rdi, r12
    call    strcmp@PLT
    test    eax, eax
    jz      .Lah_ret
    inc     ebx
    jmp     .Lah_search

.Lah_add:
    mov     eax, dword ptr [rip + hostsPos]
    cmp     eax, dword ptr [rip + hosts_qty]
    jb      .Lah_store

    # Grow hosts table by 32 entries
    mov     eax, dword ptr [rip + hosts_qty]
    add     eax, 32
    mov     dword ptr [rip + hosts_qty], eax
    mov     rdi, [rip + hosts]
    mov     esi, eax
    shl     rsi, 3
    call    realloc@PLT
    mov     [rip + hosts], rax

.Lah_store:
    mov     ebx, dword ptr [rip + hostsPos]
    lea     eax, [rbx + 1]
    mov     dword ptr [rip + hostsPos], eax

    mov     rdi, r12
    call    xstrdup
    mov     rcx, [rip + hosts]
    mov     [rcx + rbx*8], rax
    mov     r13, rax                # hosts[retval]

    mov     rdi, r12
    call    strlen@PLT
    cmp     rax, [rip + hlen]
    jbe     .Lah_log
    mov     [rip + hlen], rax

.Lah_log:
    mov     edi, 2
    lea     rsi, [rip + str_added_host]
    mov     edx, ebx
    mov     rcx, r13
    xor     eax, eax
    call    xprintf

.Lah_ret:
    mov     eax, ebx
    add     rsp, 8
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END add_host

# ----------------------------------------------------------------------------
# void add_pattern(pool_t *pool, const char *rule)
#   rdi = pool, rsi = rule
# ----------------------------------------------------------------------------
FUNC_BEGIN add_pattern
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    sub     rsp, 8
    .cfi_offset rbx, -24

    mov     rbx, rsi                # rule
    call    pool_alloc              # rax = trigger_t *t
    mov     rdi, rbx
    mov     rsi, rax
    call    trigger_compile

    add     rsp, 8
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END add_pattern

# ----------------------------------------------------------------------------
# void bulk_load(pool_t *pool, const char *fn)
#   rdi = pool, rsi = fn
# ----------------------------------------------------------------------------
FUNC_BEGIN bulk_load
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    push    r14
    # char buffer[256] at [rbp - 288 .. rbp - 33] (256B, 16-aligned)
    sub     rsp, 256
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48

    mov     r12, rdi                # pool
    mov     r13, rsi                # fn

    mov     rdi, r13
    lea     rsi, [rip + str_mode_rt]
    call    fopen@PLT
    mov     r14, rax                # FILE *fyle
    test    r14, r14
    jnz     .Lbl_loop

    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_bad_bulk]
    mov     rdx, [rip + me]
    mov     rcx, r13
    xor     eax, eax
    call    fprintf@PLT
    mov     edi, 1
    call    exit@PLT

.Lbl_loop:
    lea     rdi, [rbp - 288]
    mov     esi, 256
    mov     rdx, r14
    call    fgets@PLT
    test    rax, rax
    jz      .Lbl_done

    # Strip trailing whitespace
    lea     rdi, [rbp - 288]
    call    strlen@PLT
    lea     rbx, [rbp - 288]
    add     rbx, rax                # bp = buffer + strlen(buffer)
.Lbl_rtrim:
    lea     rax, [rbp - 288]
    cmp     rbx, rax
    jbe     .Lbl_ltrim_init
    movzx   edi, byte ptr [rbx - 1]
    call    isspace@PLT
    test    eax, eax
    jz      .Lbl_ltrim_init
    dec     rbx
    mov     byte ptr [rbx], 0
    jmp     .Lbl_rtrim

.Lbl_ltrim_init:
    lea     rbx, [rbp - 288]
.Lbl_ltrim:
    movzx   edi, byte ptr [rbx]
    test    edi, edi
    jz      .Lbl_add
    call    isspace@PLT
    test    eax, eax
    jz      .Lbl_add
    inc     rbx
    jmp     .Lbl_ltrim

.Lbl_add:
    mov     rdi, rbx
    call    xstrdup
    mov     rdi, r12
    mov     rsi, rax
    call    add_pattern
    jmp     .Lbl_loop

.Lbl_done:
    mov     rdi, r14
    call    fclose@PLT

    add     rsp, 256
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END bulk_load

# ----------------------------------------------------------------------------
# static void process(FILE *fyle)
#   rdi = fyle
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN process
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    # Stack frame:
    #   push rbp (16) + 5 regs (40) = 56 -> sub rsp, 8248 => 8304 (16-aligned!)
    #   [rbp - 48]   = FILE *fyle
    #   [rbp - 56]   = time_t future
    #   [rbp - 64]   = time_t when
    #   [rbp - 72]   = pool_iter_t *iter
    #   [rbp - 80]   = char *host
    #   [rbp - 88]   = char *resid
    #   [rbp - 96]   = int keep
    #   [rbp - 8288 .. rbp - 97] = char buf[BUFSIZ_VAL = 8192]
    sub     rsp, 8248
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48
    .cfi_offset r15, -56

    mov     [rbp - 48], rdi         # fyle

    # future = time(NULL) + delta_hours * 3600
    xor     edi, edi
    call    time@PLT
    mov     rcx, [rip + delta_hours]
    imul    rcx, rcx, SEC_PER_HOUR
    add     rax, rcx
    mov     [rbp - 56], rax         # future

.Lproc_loop:
    lea     rdi, [rbp - 8288]       # buf
    mov     esi, BUFSIZ_VAL
    mov     rdx, [rbp - 48]         # fyle
    call    fgets@PLT
    test    rax, rax
    jz      .Lproc_done

    # in_lineno += 1; log_stats.read += 1
    inc     dword ptr [rip + in_lineno]
    inc     qword ptr [rip + log_stats + STATS_READ]

    # Vet first character: isdigit for ISO, isalpha for USA
    movzx   edi, byte ptr [rbp - 8288]
    cmp     dword ptr [rip + date_kind], TIMEKIND_ISO
    je      .Lproc_vet_iso
    call    isalpha@PLT
    jmp     .Lproc_vet_check
.Lproc_vet_iso:
    call    isdigit@PLT
.Lproc_vet_check:
    test    eax, eax
    jnz     .Lproc_rtrim
    inc     qword ptr [rip + log_stats + STATS_UNVETTED]
    jmp     .Lproc_loop

.Lproc_rtrim:
    lea     rdi, [rbp - 8288]
    call    strlen@PLT
    mov     r12, rax                # l
    lea     rbx, [rbp - 8288]
    add     rbx, r12                # bp = buf + l
.Lproc_rtrim_loop:
    lea     rax, [rbp - 8288]
    cmp     rbx, rax
    jbe     .Lproc_timestamp
    movzx   edi, byte ptr [rbx - 1]
    call    isspace@PLT
    test    eax, eax
    jz      .Lproc_timestamp
    dec     rbx
    mov     byte ptr [rbx], 0
    jmp     .Lproc_rtrim_loop

.Lproc_timestamp:
    lea     rdi, [rbp - 8288]
    lea     rsi, [rbp - 64]         # &when
    call    calc_timestamp
    test    rax, rax
    jnz     .Lproc_have_host

    # Bad date: poorly_formed++, when = 0, host = buf + min(16, strlen(buf))
    inc     qword ptr [rip + log_stats + STATS_POORLY_FORMED]
    mov     qword ptr [rbp - 64], 0
    lea     rdi, [rbp - 8288]
    call    strlen@PLT
    cmp     rax, 16
    jbe     .Lproc_short_bad
    mov     eax, 16
.Lproc_short_bad:
    lea     rcx, [rbp - 8288]
    add     rax, rcx

.Lproc_have_host:
    mov     [rbp - 80], rax         # host

    # xprintf(3, "when=%lu, future=%lu, incident=%lu, window=%lu", when, future, incident, window)
    mov     edi, 3
    lea     rsi, [rip + str_dbg_when4]
    mov     rdx, [rbp - 64]
    mov     rcx, [rbp - 56]
    mov     r8,  [rip + incident]
    mov     r9,  [rip + window]
    xor     eax, eax
    call    xprintf

    # if (when > future) continue
    mov     rax, [rbp - 64]
    cmp     rax, [rbp - 56]
    jle     .Lproc_check_window
    mov     edi, 3
    lea     rsi, [rip + str_dbg_when2]
    mov     rdx, [rbp - 64]
    mov     rcx, [rbp - 56]
    xor     eax, eax
    call    xprintf
    jmp     .Lproc_loop

.Lproc_check_window:
    mov     rcx, [rip + window]
    test    rcx, rcx
    jz      .Lproc_split_host
    # 64-bit |when - incident| > window
    mov     rax, [rbp - 64]
    sub     rax, [rip + incident]
    cqo
    xor     rax, rdx
    sub     rax, rdx
    cmp     rax, rcx
    jle     .Lproc_split_host
    inc     qword ptr [rip + log_stats + STATS_OUTSIDE_WINDOW]
    jmp     .Lproc_loop

.Lproc_split_host:
    mov     rbx, [rbp - 80]         # resid = host
.Lproc_host_scan:
    movzx   edi, byte ptr [rbx]
    test    edi, edi
    jz      .Lproc_host_end
    call    isspace@PLT
    test    eax, eax
    jnz     .Lproc_host_term
    inc     rbx
    jmp     .Lproc_host_scan

.Lproc_host_term:
    mov     byte ptr [rbx], 0
    inc     rbx
.Lproc_host_end:
    mov     [rbp - 88], rbx         # resid

    # Check ignores pool
    mov     rdi, [rip + ignores]
    call    pool_iter_new
    mov     [rbp - 72], rax
    xor     r13d, r13d              # fired = NULL
.Lproc_ign_loop:
    mov     rdi, [rbp - 72]
    call    pool_iter_next
    test    rax, rax
    jz      .Lproc_ign_done
    mov     r14, rax                # candidate trigger
    mov     rdi, [rbp - 88]         # resid
    mov     rsi, r14
    xor     edx, edx
    call    trigger_match
    test    eax, eax
    jz      .Lproc_ign_loop
    mov     r13, r14                # matched ignore!
.Lproc_ign_done:
    lea     rdi, [rbp - 72]
    call    pool_iter_free

    test    r13, r13
    jz      .Lproc_triggers
    inc     qword ptr [rip + log_stats + STATS_DROPPED]
    jmp     .Lproc_loop

.Lproc_triggers:
    mov     eax, dword ptr [rip + mark_entries]
    mov     [rbp - 96], eax         # keep = mark_entries
    xor     r13d, r13d              # fired = NULL

    mov     rdi, [rip + triggers]
    call    pool_iter_new
    mov     [rbp - 72], rax
.Lproc_trig_loop:
    mov     rdi, [rbp - 72]
    call    pool_iter_next
    test    rax, rax
    jz      .Lproc_trig_done
    mov     r14, rax
    mov     rdi, [rbp - 88]
    mov     rsi, r14
    xor     edx, edx
    call    trigger_match
    test    eax, eax
    jz      .Lproc_trig_loop
    # Match!
    inc     dword ptr [r14 + TRIG_HITS]
    mov     dword ptr [rbp - 96], 1 # keep = 1
    mov     r13, r14                # fired = r14
.Lproc_trig_done:
    lea     rdi, [rbp - 72]
    call    pool_iter_free

    cmp     dword ptr [rbp - 96], 0
    je      .Lproc_loop

    # Keep entry: allocate from entries pool
    mov     rdi, [rip + entries]
    call    pool_alloc
    mov     r15, rax                # entry_t *e

    mov     rdi, [rbp - 80]         # host
    call    add_host
    mov     eax, eax
    mov     [r15 + ENTRY_HOST_ID], rax
    mov     rax, [rbp - 64]
    mov     [r15 + ENTRY_TIMESTAMP], rax
    mov     [r15 + ENTRY_TRIGGER], r13

    mov     rdi, [rbp - 88]         # resid
    call    xstrdup
    mov     [r15 + ENTRY_RESID], rax
    inc     qword ptr [rip + entries_qty]
    jmp     .Lproc_loop

.Lproc_done:
    add     rsp, 8248
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END process

# ----------------------------------------------------------------------------
# int compar(const void *l, const void *r)
#   rdi = &le[0], rsi = &re[0] (pointers to entry_t *)
# ----------------------------------------------------------------------------
FUNC_BEGIN compar
    mov     rcx, [rdi]              # entry_t *le
    mov     rdx, [rsi]              # entry_t *re
    mov     r8,  [rcx + ENTRY_TIMESTAMP]
    mov     r9,  [rdx + ENTRY_TIMESTAMP]
    cmp     r8, r9
    jl      .Lcmp_less
    jg      .Lcmp_greater

    # Equal timestamp -> strcmp(hosts[le->host_id], hosts[re->host_id])
    mov     rax, [rip + hosts]
    mov     r8,  [rcx + ENTRY_HOST_ID]
    mov     r9,  [rdx + ENTRY_HOST_ID]
    mov     rdi, [rax + r8*8]
    mov     rsi, [rax + r9*8]
    jmp     strcmp@PLT              # tail call!

.Lcmp_less:
    mov     eax, -1
    ret
.Lcmp_greater:
    mov     eax, 1
    ret
FUNC_END compar

# ----------------------------------------------------------------------------
# static void flatten_and_sort_entries(void)
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN flatten_and_sort_entries
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    sub     rsp, 16                 # [rbp - 24] = pool_iter_t *iter
    .cfi_offset rbx, -24
    .cfi_offset r12, -32

    mov     rdi, [rip + entries_qty]
    test    rdi, rdi
    jnz     .Lfse_alloc
    mov     edi, 1                  # avoid malloc(0) returning NULL on some platforms
.Lfse_alloc:
    shl     rdi, 3
    call    xmalloc
    mov     [rip + flat_entries], rax
    mov     rbx, rax                # etp = flat_entries

    mov     rdi, [rip + entries]
    call    pool_iter_new
    mov     [rbp - 24], rax

.Lfse_fill:
    mov     rdi, [rbp - 24]
    call    pool_iter_next
    test    rax, rax
    jz      .Lfse_sort
    mov     [rbx], rax
    add     rbx, 8
    jmp     .Lfse_fill

.Lfse_sort:
    mov     edi, 1
    lea     rsi, [rip + str_dbg_sorting]
    mov     edx, dword ptr [rip + entries_qty]
    xor     eax, eax
    call    xprintf

    mov     rdi, [rip + flat_entries]
    mov     rsi, [rip + entries_qty]
    mov     edx, 8
    lea     rcx, [rip + compar]
    call    qsort@PLT

    mov     rax, [rip + entries_qty]
    mov     [rip + log_stats + STATS_FLATTENED], rax

    lea     rdi, [rbp - 24]
    call    pool_iter_free

    add     rsp, 16
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END flatten_and_sort_entries

# ----------------------------------------------------------------------------
# static void sgr_host(unsigned host_id)
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN sgr_host
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp

    lea     eax, [rdi + 1]
    xor     edx, edx
    mov     ecx, 6
    div     ecx                     # edx = (host_id + 1) % 6
    lea     esi, [rdx + 31]
    lea     rdi, [rip + str_sgr_host_fmt]
    xor     eax, eax
    call    printf@PLT

    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END sgr_host

# ----------------------------------------------------------------------------
# static void print_one_entry(entry_t *e)
#   rdi = e
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN print_one_entry
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    # Stack frame:
    #   push rbp (16) + 5 regs (40) = 56
    #   Locals needed:
    #     when[80]           : 80B  [rbp - 128 .. rbp - 49]
    #     matches[10]        : 80B  [rbp - 208 .. rbp - 129]
    #     new_resid (8B)     :  8B  [rbp - 216]
    #     delta (8B)         :  8B  [rbp - 224]
    #     gap_days/hrs/min/s : 32B  [rbp - 256 .. rbp - 225]
    #     gap_buf[8208]      : 8208B [rbp - 8464 .. rbp - 257]
    #     extra 32B outgoing args for 9-arg asprintf at [rsp + 0..23]
    #   56 + 8456 = 8512 (8512 % 16 == 0!)
    sub     rsp, 8456
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48
    .cfi_offset r15, -56

    mov     r12, rdi                # entry_t *e
    xor     r13d, r13d              # indent = 0
    inc     qword ptr [rip + log_stats + STATS_OUTPUT]

    # --- Gap detection ---
    cmp     dword ptr [rip + do_gap], 0
    je      .Lpoe_thumb
    mov     rax, [rip + gap_last_ts]
    test    rax, rax
    jz      .Lpoe_gap_save
    mov     rcx, [r12 + ENTRY_TIMESTAMP]
    sub     rcx, rax                # delta
    cmp     rcx, [rip + gap_threshold]
    jl      .Lpoe_gap_save

    mov     [rbp - 224], rcx        # save original delta
    # days = seconds / 86400; seconds %= 86400
    mov     rax, rcx
    cqo
    mov     r8, SEC_PER_DAY
    idiv    r8
    mov     [rbp - 232], rax        # days
    # hours = rem / 3600
    mov     rax, rdx
    cqo
    mov     r8, SEC_PER_HOUR
    idiv    r8
    mov     [rbp - 240], rax        # hours
    # minutes = rem / 60; seconds = rem % 60
    mov     rax, rdx
    cqo
    mov     r8, SEC_PER_MINUTE
    idiv    r8
    mov     [rbp - 248], rax        # minutes
    mov     [rbp - 256], rdx        # seconds

    lea     r14, [rbp - 8464]       # bp = buffer
    mov     byte ptr [r14], 0

    mov     rdx, [rbp - 232]        # days
    test    rdx, rdx
    jz      .Lpoe_gap_h
    mov     rdi, r14
    lea     rsi, [rip + str_gap_day]
    xor     eax, eax
    call    sprintf@PLT
    movsxd  rax, eax
    add     r14, rax

.Lpoe_gap_h:
    mov     rdx, [rbp - 240]        # hours
    test    rdx, rdx
    jz      .Lpoe_gap_m
    mov     rdi, r14
    lea     rsi, [rip + str_gap_hour]
    xor     eax, eax
    call    sprintf@PLT
    movsxd  rax, eax
    add     r14, rax

.Lpoe_gap_m:
    mov     rdx, [rbp - 248]        # minutes
    test    rdx, rdx
    jz      .Lpoe_gap_s
    mov     rdi, r14
    lea     rsi, [rip + str_gap_min]
    xor     eax, eax
    call    sprintf@PLT
    movsxd  rax, eax
    add     r14, rax

.Lpoe_gap_s:
    mov     rdx, [rbp - 256]        # seconds
    test    rdx, rdx
    jz      .Lpoe_gap_zero
    mov     rdi, r14
    lea     rsi, [rip + str_gap_sec]
    xor     eax, eax
    call    sprintf@PLT
    movsxd  rax, eax
    add     r14, rax

.Lpoe_gap_zero:
    lea     rax, [rbp - 8464]
    cmp     r14, rax
    jne     .Lpoe_gap_print
    mov     rdi, r14
    lea     rsi, [rip + str_gap_sec]
    mov     rdx, [rbp - 224]
    xor     eax, eax
    call    sprintf@PLT

.Lpoe_gap_print:
    lea     rdi, [rip + str_gap_banner]
    mov     rsi, [rip + no_thumb]
    lea     rdx, [rbp - 8464]
    xor     eax, eax
    call    printf@PLT

.Lpoe_gap_save:
    mov     rax, [r12 + ENTRY_TIMESTAMP]
    mov     [rip + gap_last_ts], rax

    # --- Thumb ---
.Lpoe_thumb:
    cmp     dword ptr [rip + mark_entries], 0
    je      .Lpoe_lineno
    cmp     qword ptr [r12 + ENTRY_TRIGGER], 0
    je      .Lpoe_no_thumb
    mov     rsi, [rip + thumb]
    jmp     .Lpoe_print_thumb
.Lpoe_no_thumb:
    mov     rsi, [rip + no_thumb]
.Lpoe_print_thumb:
    lea     rdi, [rip + str_fmt_s]
    xor     eax, eax
    call    printf@PLT
    mov     rdi, [rip + thumb]
    call    strlen@PLT
    add     r13, rax

    # --- Line number (-N) ---
.Lpoe_lineno:
    cmp     dword ptr [rip + want_lineno], 0
    je      .Lpoe_rules
    mov     eax, dword ptr [rip + out_width]
    test    eax, eax
    jnz     .Lpoe_have_width
    mov     rax, [rip + entries_qty]
    cvtsi2sd xmm0, rax
    call    log10@PLT
    cvttsd2si eax, xmm0
    mov     dword ptr [rip + out_width], eax
.Lpoe_have_width:
    inc     qword ptr [rip + out_lineno]
    lea     rdi, [rip + str_fmt_lineno]
    mov     esi, dword ptr [rip + out_width]
    mov     rdx, [rip + out_lineno]
    xor     eax, eax
    call    printf@PLT
    mov     eax, dword ptr [rip + out_width]
    add     r13, rax

    # --- Show rules (-r) ---
.Lpoe_rules:
    cmp     dword ptr [rip + show_rules], 0
    je      .Lpoe_date
    mov     rax, [r12 + ENTRY_TRIGGER]
    test    rax, rax
    jz      .Lpoe_rule_empty
    mov     rsi, [rax + TRIG_S]
    jmp     .Lpoe_rule_print
.Lpoe_rule_empty:
    lea     rsi, [rip + str_empty]
.Lpoe_rule_print:
    lea     rdi, [rip + str_fmt_rule]
    xor     eax, eax
    call    printf@PLT
    add     r13, 16

    # --- Date ---
.Lpoe_date:
    lea     rdi, [r12 + ENTRY_TIMESTAMP]
    call    localtime@PLT
    mov     rcx, rax                # struct tm *tm

    mov     eax, dword ptr [rip + date_kind]
    imul    rax, rax, SIZEOF_TIMEKIND_T
    lea     rdx, [rip + timekinds]
    add     rdx, rax
    mov     rax, [rdx + TK_OUT]
    test    rax, rax
    jnz     .Lpoe_strftime
    mov     rax, [rdx + TK_IN]
.Lpoe_strftime:
    lea     rdi, [rbp - 128]        # when
    mov     esi, 79
    mov     rdx, rax                # fmt
    # rcx = tm
    call    strftime@PLT

    lea     rdi, [rip + str_fmt_s_sp]
    lea     rsi, [rbp - 128]
    xor     eax, eax
    call    printf@PLT

    lea     rdi, [rbp - 128]
    call    strlen@PLT
    lea     r13, [r13 + rax + 1]

    # --- Host name ---
    mov     rax, [rip + hosts]
    mov     rcx, [r12 + ENTRY_HOST_ID]
    mov     r14, [rax + rcx*8]      # hosts[e->host_id]
    cmp     dword ptr [rip + colorize], 0
    je      .Lpoe_host_plain

    mov     edi, ecx
    call    sgr_host
    lea     rdi, [rip + str_fmt_host]
    mov     esi, dword ptr [rip + hlen]
    mov     rdx, r14
    xor     eax, eax
    call    printf@PLT
    lea     rdi, [rip + str_fmt_s]
    lea     rsi, [rip + str_sgr_reset]
    xor     eax, eax
    call    printf@PLT
    jmp     .Lpoe_host_done

.Lpoe_host_plain:
    lea     rdi, [rip + str_fmt_host]
    mov     esi, dword ptr [rip + hlen]
    mov     rdx, r14
    xor     eax, eax
    call    printf@PLT

.Lpoe_host_done:
    add     r13, [rip + hlen]

    # --- Colorize trigger match span in residual text ---
    cmp     dword ptr [rip + colorize], 0
    je      .Lpoe_emit_lines
    mov     rax, [r12 + ENTRY_TRIGGER]
    test    rax, rax
    jz      .Lpoe_emit_lines

    lea     rdi, [rax + TRIG_RE]
    mov     rsi, [r12 + ENTRY_RESID]
    mov     edx, NUM_MATCHES
    lea     rcx, [rbp - 208]        # matches
    xor     r8d, r8d
    call    regexec@PLT
    test    eax, eax
    jnz     .Lpoe_emit_lines

    mov     r14, [r12 + ENTRY_RESID]    # old resid
    movsxd  rax, dword ptr [rbp - 208 + REGMATCH_RM_SO]
    movsxd  rcx, dword ptr [rbp - 208 + REGMATCH_RM_EO]
    mov     r9, rcx
    sub     r9, rax                     # rm_eo - rm_so

    # Build stack args for 9-arg asprintf:
    #   [rsp+0]  = resid + rm_so
    #   [rsp+8]  = sgr_reset
    #   [rsp+16] = resid + rm_eo
    lea     r10, [r14 + rax]
    mov     [rsp + 0], r10
    lea     r10, [rip + str_sgr_reset]
    mov     [rsp + 8], r10
    lea     r10, [r14 + rcx]
    mov     [rsp + 16], r10

    lea     rdi, [rbp - 216]            # &new_resid
    lea     rsi, [rip + str_fmt_color_resid]
    mov     edx, eax                    # rm_so
    mov     rcx, r14                    # resid
    lea     r8,  [rip + str_sgr_red]    # sgr_red
    # r9 = rm_eo - rm_so
    xor     eax, eax
    call    asprintf@PLT
    cmp     eax, -1
    je      .Lpoe_emit_lines

    mov     rax, [rbp - 216]
    mov     [r12 + ENTRY_RESID], rax
    mov     rdi, r14
    call    free@PLT

    # --- Emit residual text, splitting literal "\n" ---
.Lpoe_emit_lines:
    mov     rbx, [r12 + ENTRY_RESID]    # bp = e->resid
    xor     r14d, r14d                  # do_indent = 0

.Lpoe_seg_loop:
    test    rbx, rbx
    jz      .Lpoe_done
    cmp     byte ptr [rbx], 0
    je      .Lpoe_done

    mov     rdi, rbx
    lea     rsi, [rip + str_esc_nl]
    call    strstr@PLT
    mov     r15, rax                    # eos
    test    r15, r15
    jnz     .Lpoe_have_eos
    mov     rdi, rbx
    call    strlen@PLT
    lea     r15, [rbx + rax]

.Lpoe_have_eos:
    test    r14, r14
    jz      .Lpoe_print_seg
    lea     rdi, [rip + str_fmt_indent]
    mov     esi, r13d
    mov     edx, r13d
    lea     rcx, [rip + str_empty]
    xor     eax, eax
    call    printf@PLT

.Lpoe_print_seg:
    mov     rsi, r15
    sub     rsi, rbx                    # stride = eos - bp
    lea     rdi, [rip + str_fmt_seg]
    mov     rdx, rbx
    xor     eax, eax
    call    printf@PLT

    cmp     byte ptr [r15], 0
    je      .Lpoe_next_seg
    add     r15, 2                      # skip "\\n"
.Lpoe_next_seg:
    mov     rbx, r15
    mov     r14, r13                    # do_indent = indent
    jmp     .Lpoe_seg_loop

.Lpoe_done:
    add     rsp, 8456
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END print_one_entry

# ----------------------------------------------------------------------------
# static void print_entries(void)
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN print_entries
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    .cfi_offset rbx, -24
    .cfi_offset r12, -32

    mov     rdi, [rip + thumb]
    call    xstrdup
    mov     [rip + no_thumb], rax
    mov     rbx, rax
    mov     rdi, rbx
    call    strlen@PLT
    mov     rdi, rbx
    mov     esi, ' '
    mov     rdx, rax
    call    memset@PLT

    mov     edi, 1
    lea     rsi, [rip + str_dbg_listing]
    mov     edx, dword ptr [rip + entries_qty]
    xor     eax, eax
    call    xprintf

    xor     ebx, ebx                # i = 0
    mov     r12, [rip + entries_qty]
.Lpe_loop:
    cmp     rbx, r12
    jae     .Lpe_done
    mov     rax, [rip + flat_entries]
    mov     rdi, [rax + rbx*8]
    call    print_one_entry
    inc     rbx
    jmp     .Lpe_loop

.Lpe_done:
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END print_entries

# ----------------------------------------------------------------------------
# int has_ext(const char *fn, const char *ext)
#   rdi = fn, rsi = ext
#   returns 1 if basename(fn) ends with ext (at last '.'), else 0
# ----------------------------------------------------------------------------
FUNC_BEGIN has_ext
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    .cfi_offset rbx, -24
    .cfi_offset r12, -32

    mov     rbx, rdi                # fn
    mov     r12, rsi                # ext

    mov     esi, '/'
    call    strrchr@PLT
    test    rax, rax
    jz      .Lhe_use_fn
    lea     rdi, [rax + 1]          # bn = slash + 1
    jmp     .Lhe_find_dot
.Lhe_use_fn:
    mov     rdi, rbx
.Lhe_find_dot:
    mov     esi, '.'
    call    strrchr@PLT
    test    rax, rax
    jz      .Lhe_false

    mov     rdi, rax
    mov     rsi, r12
    call    strcmp@PLT
    test    eax, eax
    sete    al
    movzx   eax, al
    jmp     .Lhe_ret

.Lhe_false:
    xor     eax, eax
.Lhe_ret:
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END has_ext

# ----------------------------------------------------------------------------
# static void do_file(const char *fn)
#   rdi = fn
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN do_file
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    push    r14
    # Stack frame:
    #   push rbp (16) + 4 regs (32) = 48 (16-aligned)
    #   cmd[8192]  at [rbp - 8224 .. rbp - 33]
    #   st[144]    at [rbp - 8368 .. rbp - 8225]
    #   Total sub = 8336 (8336 % 16 == 0!)
    sub     rsp, 8336
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48

    mov     r12, rdi                # fn

    mov     edi, 1
    lea     rsi, [rip + str_dbg_proc_file]
    mov     rdx, r12
    xor     eax, eax
    call    xprintf

    # Check compressed extensions in order: .gz, .bz2, .xz, .Z
    mov     rdi, r12
    lea     rsi, [rip + str_ext_gz]
    call    has_ext
    test    eax, eax
    jz      .Ldf_chk_bz2
    lea     rdx, [rip + str_cmd_gz]
    jmp     .Ldf_popen

.Ldf_chk_bz2:
    mov     rdi, r12
    lea     rsi, [rip + str_ext_bz2]
    call    has_ext
    test    eax, eax
    jz      .Ldf_chk_xz
    lea     rdx, [rip + str_cmd_bz2]
    jmp     .Ldf_popen

.Ldf_chk_xz:
    mov     rdi, r12
    lea     rsi, [rip + str_ext_xz]
    call    has_ext
    test    eax, eax
    jz      .Ldf_chk_Z
    lea     rdx, [rip + str_cmd_xz]
    jmp     .Ldf_popen

.Ldf_chk_Z:
    mov     rdi, r12
    lea     rsi, [rip + str_ext_Z]
    call    has_ext
    test    eax, eax
    jz      .Ldf_plain
    lea     rdx, [rip + str_cmd_Z]

.Ldf_popen:
    # snprintf(cmd, BUFSIZ_VAL, fmt, fn)
    lea     rdi, [rbp - 8224]
    mov     esi, BUFSIZ_VAL
    mov     rcx, r12
    xor     eax, eax
    call    snprintf@PLT
    cmp     eax, BUFSIZ_VAL
    jb      .Ldf_run_popen
    mov     rdi, r12
    call    perror@PLT
    mov     edi, 1
    call    exit@PLT

.Ldf_run_popen:
    lea     rdi, [rbp - 8224]
    lea     rsi, [rip + str_mode_r]
    call    popen@PLT
    mov     r13, rax                # fyle
    mov     r14, [rip + pclose@GOTPCREL]
    jmp     .Ldf_opened

.Ldf_plain:
    mov     rdi, r12
    lea     rsi, [rip + str_mode_rt]
    call    fopen@PLT
    mov     r13, rax
    mov     r14, [rip + fclose@GOTPCREL]

.Ldf_opened:
    mov     [rip + in_filename], r12
    mov     dword ptr [rip + in_lineno], 0

    test    r13, r13
    jnz     .Ldf_have_file

    call    __errno_location@PLT
    mov     edi, [rax]
    lea     rsi, [rip + str_err_open]
    xor     eax, eax
    call    error_intro
    inc     dword ptr [rip + nonfatal]
    jmp     .Ldf_done

.Ldf_have_file:
    mov     rdi, r13
    call    fileno@PLT
    mov     ebx, eax                # fd

    mov     edi, ebx
    lea     rsi, [rbp - 8368]       # &st
    call    fstat@PLT
    test    eax, eax
    jz      .Ldf_fadvise

    call    __errno_location@PLT
    mov     edi, [rax]
    lea     rsi, [rip + str_err_fstat]
    xor     eax, eax
    call    error_intro
    mov     dword ptr [rbp - 8368 + STAT_ST_MODE_OFF], S_IFREG_VAL

.Ldf_fadvise:
    mov     edi, ebx
    xor     esi, esi
    xor     edx, edx
    mov     ecx, POSIX_FADV_SEQUENTIAL
    call    posix_fadvise@PLT

    call    getpagesize@PLT
    movsxd  rcx, eax
    shl     rcx, 4                  # getpagesize() * 16
    mov     rdi, r13
    xor     esi, esi
    mov     edx, IOFBF_VAL
    call    setvbuf@PLT
    test    eax, eax
    jz      .Ldf_process
    call    __errno_location@PLT
    mov     edi, [rax]
    lea     rsi, [rip + str_err_setvbuf]
    xor     eax, eax
    call    error_intro

.Ldf_process:
    mov     rdi, r13
    call    process

    mov     rdi, r13
    call    r14                     # closer(fyle)
    test    eax, eax
    jz      .Ldf_clear_fn
    call    __errno_location@PLT
    mov     edi, [rax]
    lea     rsi, [rip + str_err_close]
    xor     eax, eax
    call    error_intro
    inc     dword ptr [rip + nonfatal]

.Ldf_clear_fn:
    mov     qword ptr [rip + in_filename], 0
    mov     dword ptr [rip + in_lineno], -1

.Ldf_done:
    add     rsp, 8336
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END do_file

# ----------------------------------------------------------------------------
# static void dump_rules(void)
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN dump_rules
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    sub     rsp, 24                 # [rbp - 16] = pool_iter_t *iter (total 48 = 16-aligned)
    .cfi_offset rbx, -24

    mov     rdi, [rip + triggers]
    call    pool_iter_new
    mov     [rbp - 16], rax

    lea     rdi, [rip + str_nl]
    xor     eax, eax
    call    printf@PLT

    lea     rdi, [rip + str_hdr_fmt]
    lea     rsi, [rip + str_hdr_rule]
    lea     rdx, [rip + str_hdr_hits]
    xor     eax, eax
    call    printf@PLT

    lea     rdi, [rip + str_hdr_fmt]
    lea     rsi, [rip + str_hdr_rule_bar]
    lea     rdx, [rip + str_hdr_hits_bar]
    xor     eax, eax
    call    printf@PLT

.Ldr_loop:
    mov     rdi, [rbp - 16]
    call    pool_iter_next
    test    rax, rax
    jz      .Ldr_done
    mov     rbx, rax
    mov     edx, dword ptr [rbx + TRIG_HITS]
    test    edx, edx
    jz      .Ldr_loop

    lea     rdi, [rip + str_cnt_fmt]
    mov     rsi, [rbx + TRIG_S]
    xor     eax, eax
    call    printf@PLT
    jmp     .Ldr_loop

.Ldr_done:
    lea     rdi, [rbp - 16]
    call    pool_iter_free

    add     rsp, 24
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END dump_rules

# ----------------------------------------------------------------------------
# int only_messages(const struct dirent *de)
#   rdi = de
#   returns 1 if d_name starts with "messages", else 0
# ----------------------------------------------------------------------------
FUNC_BEGIN only_messages
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp

    add     rdi, DIRENT_D_NAME_OFF
    lea     rsi, [rip + str_messages]
    mov     edx, 8
    call    strncmp@PLT
    test    eax, eax
    sete    al
    movzx   eax, al

    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END only_messages

# ----------------------------------------------------------------------------
# int needs_quoting(const char *s)
#   rdi = s
#   returns 1 if s contains any shell-special character, else 0
# ----------------------------------------------------------------------------
FUNC_BEGIN needs_quoting
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    sub     rsp, 8
    .cfi_offset rbx, -24

    mov     rbx, rdi
.Lnq_loop:
    movzx   esi, byte ptr [rbx]
    test    esi, esi
    jz      .Lnq_false
    inc     rbx
    lea     rdi, [rip + str_shell_only]
    call    strchr@PLT
    test    rax, rax
    jz      .Lnq_loop
    mov     eax, 1
    jmp     .Lnq_ret

.Lnq_false:
    xor     eax, eax
.Lnq_ret:
    add     rsp, 8
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END needs_quoting

# ----------------------------------------------------------------------------
# static void introspect(int argc, char **argv)
#   edi = argc, rsi = argv
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN introspect
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    sub     rsp, 8
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40

    mov     r12, rsi                # thumb = argv
    call    getuid@PLT
    test    eax, eax
    jnz     .Li_user
    lea     r13, [rip + str_prompt_root]
    jmp     .Li_loop
.Li_user:
    lea     r13, [rip + str_prompt_user]

.Li_loop:
    mov     rbx, [r12]              # token = *thumb
    test    rbx, rbx
    jz      .Li_done

    mov     rdi, rbx
    call    needs_quoting
    test    eax, eax
    jz      .Li_unquoted

    mov     rdi, rbx
    mov     esi, '\''
    call    strchr@PLT
    test    rax, rax
    jnz     .Li_dquote
    lea     rdi, [rip + str_fmt_sq]
    jmp     .Li_print
.Li_dquote:
    lea     rdi, [rip + str_fmt_dq]
    jmp     .Li_print
.Li_unquoted:
    lea     rdi, [rip + str_fmt_uq]

.Li_print:
    mov     rsi, r13
    mov     rdx, rbx
    xor     eax, eax
    call    printf@PLT

    lea     r13, [rip + str_space]
    add     r12, 8
    jmp     .Li_loop

.Li_done:
    lea     rdi, [rip + str_semi_nl]
    xor     eax, eax
    call    printf@PLT

    add     rsp, 8
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END introspect

# ----------------------------------------------------------------------------
# int vlm_main(int argc, char **argv)
#   edi = argc, rsi = argv
# ----------------------------------------------------------------------------
FUNC_BEGIN vlm_main
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    # Stack frame:
    #   push rbp (16) + 5 regs (40) = 56
    #   Locals:
    #     [rbp - 48] = char *eos (for -W)
    #     [rbp - 56] = time_t now (for default year)
    #     [rbp - 64] = pool_iter_t *iter (for -l)
    #     [rbp - 72] = struct dirent **namelist (for scandir)
    #     [rbp - 4168 .. rbp - 73] = char path[PATH_MAX_VAL = 4096]
    #   56 + 4136 = 4192 (4192 % 16 == 0!)
    sub     rsp, 4136
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48
    .cfi_offset r15, -56

    mov     r12d, edi               # argc
    mov     r13,  rsi               # argv

    # me = strrchr(argv[0], '/') + 1; if (me == (char *)1) me = argv[0];
    mov     rdi, [r13]
    mov     esi, '/'
    call    strrchr@PLT
    test    rax, rax
    jz      .Lvm_me_argv0
    inc     rax
    mov     [rip + me], rax
    jmp     .Lvm_init_pools
.Lvm_me_argv0:
    mov     rax, [r13]
    mov     [rip + me], rax

.Lvm_init_pools:
    mov     edi, SIZEOF_TRIGGER_T
    xor     esi, esi
    xor     edx, edx
    call    pool_new
    mov     [rip + triggers], rax

    mov     edi, SIZEOF_ENTRY_T
    xor     esi, esi
    xor     edx, edx
    call    pool_new
    mov     [rip + entries], rax

    mov     edi, SIZEOF_TRIGGER_T
    xor     esi, esi
    xor     edx, edx
    call    pool_new
    mov     [rip + ignores], rax

    # --- getopt loop ---
.Lvm_getopt_loop:
    mov     edi, r12d
    mov     rsi, r13
    lea     rdx, [rip + str_optstring]
    call    getopt@PLT
    cmp     eax, EOF_VAL
    je      .Lvm_getopt_done
    mov     ebx, eax                # c

    cmp     ebx, '?'
    je      .Lopt_unknown
    cmp     ebx, 'D'
    je      .Lopt_D
    cmp     ebx, 'X'
    je      .Lopt_X
    cmp     ebx, 'a'
    je      .Lopt_a
    cmp     ebx, 'A'
    je      .Lopt_A
    cmp     ebx, 'c'
    je      .Lopt_c
    cmp     ebx, 'd'
    je      .Lopt_d
    cmp     ebx, 'g'
    je      .Lopt_g
    cmp     ebx, 'G'
    je      .Lopt_G
    cmp     ebx, 'i'
    je      .Lopt_i
    cmp     ebx, 'I'
    je      .Lopt_I
    cmp     ebx, 'l'
    je      .Lopt_l
    cmp     ebx, 'm'
    je      .Lopt_m
    cmp     ebx, 'n'
    je      .Lopt_n
    cmp     ebx, 'N'
    je      .Lopt_N
    cmp     ebx, 'o'
    je      .Lopt_o
    cmp     ebx, 'O'
    je      .Lopt_O
    cmp     ebx, 'r'
    je      .Lopt_r
    cmp     ebx, 's'
    je      .Lopt_s
    cmp     ebx, 't'
    je      .Lopt_t
    cmp     ebx, 'v'
    je      .Lopt_v
    cmp     ebx, 'w'
    je      .Lopt_w
    cmp     ebx, 'W'
    je      .Lopt_W
    cmp     ebx, 'y'
    je      .Lopt_y

    # default: not implemented yet
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_not_impl]
    mov     rdx, [rip + me]
    mov     ecx, ebx
    xor     eax, eax
    call    fprintf@PLT
    inc     dword ptr [rip + nonfatal]
    jmp     .Lvm_getopt_loop

.Lopt_unknown:
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_unknown_sw]
    mov     rdx, [rip + me]
    mov     ecx, ebx
    xor     eax, eax
    call    fprintf@PLT
    inc     dword ptr [rip + nonfatal]
    jmp     .Lvm_getopt_loop

.Lopt_D:
    mov     dword ptr [rip + want_dump], 1
    jmp     .Lvm_getopt_loop

.Lopt_X:
    inc     dword ptr [rip + vlm_debug]
    mov     edi, dword ptr [rip + vlm_debug]
    call    xprintf_set_debug
    jmp     .Lvm_getopt_loop

.Lopt_a:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rsi, [rax]
    mov     rdi, [rip + triggers]
    call    add_pattern
    jmp     .Lvm_getopt_loop

.Lopt_A:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rsi, [rax]
    mov     rdi, [rip + triggers]
    call    bulk_load
    jmp     .Lvm_getopt_loop

.Lopt_c:
    mov     dword ptr [rip + colorize], 1
    mov     dword ptr [rip + mark_entries], 1
    jmp     .Lvm_getopt_loop

.Lopt_d:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     r14, [rax]              # optarg
    xor     r15d, r15d              # date_kind idx = 0
.Lopt_d_loop:
    cmp     r15d, NTIMEKINDS
    jae     .Lopt_d_bad
    mov     rax, r15
    imul    rax, rax, SIZEOF_TIMEKIND_T
    lea     rcx, [rip + timekinds]
    mov     rsi, [rcx + rax + TK_NAME]
    mov     rdi, r14
    call    strcasecmp@PLT
    test    eax, eax
    jz      .Lopt_d_found
    inc     r15d
    jmp     .Lopt_d_loop
.Lopt_d_found:
    mov     dword ptr [rip + date_kind], r15d
    jmp     .Lvm_getopt_loop
.Lopt_d_bad:
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_bad_date_type]
    mov     rdx, r14
    xor     eax, eax
    call    fprintf@PLT
    mov     edi, 1
    call    exit@PLT

.Lopt_g:
    mov     dword ptr [rip + do_gap], 1
    mov     dword ptr [rip + mark_entries], 1
    jmp     .Lvm_getopt_loop

.Lopt_G:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rdi, [rax]
    xor     esi, esi
    mov     edx, 10
    call    strtoul@PLT
    mov     [rip + gap_threshold], rax
    jmp     .Lvm_getopt_loop

.Lopt_i:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rsi, [rax]
    mov     rdi, [rip + ignores]
    call    add_pattern
    jmp     .Lvm_getopt_loop

.Lopt_I:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rsi, [rax]
    mov     rdi, [rip + ignores]
    call    bulk_load
    jmp     .Lvm_getopt_loop

.Lopt_l:
    mov     dword ptr [rip + list_triggers], 1
    jmp     .Lvm_getopt_loop

.Lopt_m:
    mov     dword ptr [rip + mark_entries], 1
    jmp     .Lvm_getopt_loop

.Lopt_n:
    mov     dword ptr [rip + load_builtin_rules], 0
    jmp     .Lvm_getopt_loop

.Lopt_N:
    mov     dword ptr [rip + want_lineno], 1
    jmp     .Lvm_getopt_loop

.Lopt_o:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rax, [rax]
    mov     [rip + ofile], rax
    jmp     .Lvm_getopt_loop

.Lopt_O:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rdi, [rax]
    xor     esi, esi
    xor     edx, edx                # base = 0
    call    strtol@PLT
    mov     [rip + delta_hours], rax
    jmp     .Lvm_getopt_loop

.Lopt_r:
    mov     dword ptr [rip + show_rules], 1
    mov     dword ptr [rip + mark_entries], 1
    jmp     .Lvm_getopt_loop

.Lopt_s:
    inc     dword ptr [rip + do_stats]
    jmp     .Lvm_getopt_loop

.Lopt_t:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rax, [rax]
    mov     [rip + thumb], rax
    jmp     .Lvm_getopt_loop

.Lopt_v:
    lea     rdi, [rip + str_ver_fmt]
    mov     rsi, [rip + me]
    lea     rdx, [rip + str_version]
    xor     eax, eax
    call    printf@PLT
    xor     edi, edi
    call    exit@PLT

.Lopt_w:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rax, [rax]
    mov     [rip + about], rax
    jmp     .Lvm_getopt_loop

.Lopt_W:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rbp - 48]         # &eos
    mov     edx, 10
    call    strtoul@PLT
    mov     [rip + window], rax
    mov     r14, [rbp - 48]         # eos
    movzx   edi, byte ptr [r14]
    call    tolower@PLT
    cmp     eax, 0
    je      .Lvm_getopt_loop
    cmp     eax, 's'
    je      .Lvm_getopt_loop
    cmp     eax, 'm'
    je      .Lopt_W_m
    cmp     eax, 'h'
    je      .Lopt_W_h
    cmp     eax, 'd'
    je      .Lopt_W_d
    cmp     eax, 'w'
    je      .Lopt_W_w

    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_bad_scaler]
    mov     rdx, [rip + me]
    mov     rcx, r14
    xor     eax, eax
    call    fprintf@PLT
    mov     edi, 1
    call    exit@PLT

.Lopt_W_w:
    imul    rax, qword ptr [rip + window], 7
    mov     [rip + window], rax
.Lopt_W_d:
    imul    rax, qword ptr [rip + window], 24
    mov     [rip + window], rax
.Lopt_W_h:
    imul    rax, qword ptr [rip + window], 60
    mov     [rip + window], rax
.Lopt_W_m:
    imul    rax, qword ptr [rip + window], 60
    mov     [rip + window], rax
    jmp     .Lvm_getopt_loop

.Lopt_y:
    mov     rax, [rip + optarg@GOTPCREL]
    mov     rdi, [rax]
    xor     esi, esi
    mov     edx, 10
    call    strtol@PLT
    sub     eax, 1900
    mov     dword ptr [rip + year], eax
    jmp     .Lvm_getopt_loop

    # --- Post-option setup ---
.Lvm_getopt_done:
    # Default year to current year if year <= 0
    cmp     dword ptr [rip + year], 0
    jg      .Lvm_check_about
    xor     edi, edi
    call    time@PLT
    mov     [rbp - 56], rax
    lea     rdi, [rbp - 56]
    call    localtime@PLT
    mov     eax, dword ptr [rax + TM_YEAR_OFF]
    mov     dword ptr [rip + year], eax

.Lvm_check_about:
    mov     rdi, [rip + about]
    test    rdi, rdi
    jz      .Lvm_builtins
    lea     rsi, [rip + incident]
    call    calc_timestamp
    test    rax, rax
    jnz     .Lvm_about_ok
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_bad_incident]
    mov     rdx, [rip + me]
    mov     rcx, [rip + about]
    xor     eax, eax
    call    fprintf@PLT
    mov     edi, 1
    call    exit@PLT

.Lvm_about_ok:
    cmp     qword ptr [rip + window], 0
    jne     .Lvm_builtins
    mov     qword ptr [rip + window], SEC_PER_DAY

.Lvm_builtins:
    cmp     dword ptr [rip + load_builtin_rules], 0
    je      .Lvm_list_triggers
    lea     r14, [rip + builtin_triggers]
.Lvm_bt_loop:
    mov     rsi, [r14]
    test    rsi, rsi
    jz      .Lvm_list_triggers
    cmp     rsi, -1
    je      .Lvm_bt_next
    mov     rdi, [rip + triggers]
    call    add_pattern
.Lvm_bt_next:
    add     r14, 8
    jmp     .Lvm_bt_loop

.Lvm_list_triggers:
    cmp     dword ptr [rip + list_triggers], 0
    je      .Lvm_ofile
    mov     rdi, [rip + triggers]
    call    pool_iter_new
    mov     [rbp - 64], rax
.Lvm_lt_loop:
    mov     rdi, [rbp - 64]
    call    pool_iter_next
    test    rax, rax
    jz      .Lvm_lt_done
    mov     rdi, [rax + TRIG_S]
    call    puts@PLT
    jmp     .Lvm_lt_loop
.Lvm_lt_done:
    lea     rdi, [rbp - 64]
    call    pool_iter_free

.Lvm_ofile:
    mov     rdi, [rip + ofile]
    test    rdi, rdi
    jz      .Lvm_introspect
    lea     rsi, [rip + str_mode_wt]
    mov     rax, [rip + stdout@GOTPCREL]
    mov     rdx, [rax]
    call    freopen@PLT
    mov     rcx, [rip + stdout@GOTPCREL]
    cmp     rax, [rcx]
    je      .Lvm_introspect
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_bad_ofile]
    mov     rdx, [rip + me]
    mov     rcx, [rip + ofile]
    xor     eax, eax
    call    fprintf@PLT
    mov     edi, 1
    call    exit@PLT

.Lvm_introspect:
    cmp     dword ptr [rip + mark_entries], 0
    je      .Lvm_inputs
    mov     edi, r12d
    mov     rsi, r13
    call    introspect
    lea     rdi, [rip + str_nl]
    xor     eax, eax
    call    printf@PLT

    # --- Process input files ---
.Lvm_inputs:
    mov     rax, [rip + optind@GOTPCREL]
    mov     r14d, dword ptr [rax]   # idx = optind
    cmp     r14d, r12d
    jge     .Lvm_default_varlog

.Lvm_file_loop:
    cmp     r14d, r12d
    jge     .Lvm_after_inputs
    mov     r15, [r13 + r14*8]      # fn = argv[idx]
    inc     r14d

    mov     rdi, r15
    lea     rsi, [rip + str_dash]
    call    strcmp@PLT
    test    eax, eax
    jnz     .Lvm_named_file

    mov     rax, [rip + stdin@GOTPCREL]
    mov     rdi, [rax]
    call    process
    jmp     .Lvm_file_loop

.Lvm_named_file:
    mov     rdi, r15
    call    do_file
    jmp     .Lvm_file_loop

.Lvm_default_varlog:
    lea     rdi, [rip + str_var_log]
    lea     rsi, [rbp - 72]         # &namelist
    lea     rdx, [rip + only_messages]
    mov     rcx, [rip + versionsort@GOTPCREL]
    call    scandir@PLT
    mov     r14d, eax               # nfiles
    cmp     r14d, -1
    jne     .Lvm_scandir_ok
    lea     rdi, [rip + str_var_log]
    call    perror@PLT
    call    abort@PLT

.Lvm_scandir_ok:
    mov     edi, 1
    lea     rsi, [rip + str_dbg_nfiles]
    mov     edx, r14d
    xor     eax, eax
    call    xprintf

    xor     r15d, r15d              # i = 0
.Lvm_sd_loop:
    cmp     r15d, r14d
    jge     .Lvm_sd_free
    mov     rax, [rbp - 72]         # namelist
    mov     rbx, [rax + r15*8]      # de = namelist[i]

    mov     edi, 2
    lea     rsi, [rip + str_dbg_dname]
    lea     rdx, [rbx + DIRENT_D_NAME_OFF]
    xor     eax, eax
    call    xprintf

    lea     rdi, [rbx + DIRENT_D_NAME_OFF]
    lea     rsi, [rip + str_messages]
    mov     edx, 8
    call    strncmp@PLT
    test    eax, eax
    jnz     .Lvm_sd_next

    lea     rdi, [rbp - 4168]       # path
    mov     esi, PATH_MAX_VAL
    lea     rdx, [rip + str_path_fmt]
    lea     rcx, [rip + str_var_log]
    lea     r8,  [rbx + DIRENT_D_NAME_OFF]
    xor     eax, eax
    call    snprintf@PLT

    lea     rdi, [rbp - 4168]
    call    do_file

.Lvm_sd_next:
    mov     rdi, rbx
    call    free@PLT
    inc     r15d
    jmp     .Lvm_sd_loop

.Lvm_sd_free:
    mov     rdi, [rbp - 72]
    call    free@PLT

    # --- Sort, post-process, output ---
.Lvm_after_inputs:
    call    flatten_and_sort_entries

    cmp     dword ptr [rip + mark_entries], 0
    je      .Lvm_print
    call    post_process

.Lvm_print:
    call    print_entries

    cmp     dword ptr [rip + want_dump], 0
    je      .Lvm_stats
    call    dump_rules

.Lvm_stats:
    cmp     dword ptr [rip + do_stats], 0
    je      .Lvm_exit

    mov     rax, [rip + stderr@GOTPCREL]
    mov     r14, [rax]              # FILE *stderr

    mov     rdi, r14
    lea     rsi, [rip + str_stat_fmt]
    mov     rdx, [rip + log_stats + STATS_READ]
    lea     rcx, [rip + str_stat_read]
    xor     eax, eax
    call    fprintf@PLT

    mov     rdi, r14
    lea     rsi, [rip + str_stat_fmt]
    mov     rdx, [rip + log_stats + STATS_POORLY_FORMED]
    lea     rcx, [rip + str_stat_poor]
    xor     eax, eax
    call    fprintf@PLT

    mov     rdi, r14
    lea     rsi, [rip + str_stat_fmt]
    mov     rdx, [rip + log_stats + STATS_UNVETTED]
    lea     rcx, [rip + str_stat_unvet]
    xor     eax, eax
    call    fprintf@PLT

    mov     rdi, r14
    lea     rsi, [rip + str_stat_fmt]
    mov     rdx, [rip + log_stats + STATS_OUTSIDE_WINDOW]
    lea     rcx, [rip + str_stat_outwin]
    xor     eax, eax
    call    fprintf@PLT

    mov     rdi, r14
    lea     rsi, [rip + str_stat_fmt]
    mov     rdx, [rip + log_stats + STATS_DROPPED]
    lea     rcx, [rip + str_stat_drop]
    xor     eax, eax
    call    fprintf@PLT

    mov     rdi, r14
    lea     rsi, [rip + str_stat_fmt]
    mov     rdx, [rip + log_stats + STATS_FLATTENED]
    lea     rcx, [rip + str_stat_kept]
    xor     eax, eax
    call    fprintf@PLT

    mov     rdi, r14
    lea     rsi, [rip + str_stat_fmt]
    mov     rdx, [rip + log_stats + STATS_OUTPUT]
    lea     rcx, [rip + str_stat_out]
    xor     eax, eax
    call    fprintf@PLT

.Lvm_exit:
    xor     eax, eax
    cmp     dword ptr [rip + nonfatal], 0
    setne   al

    add     rsp, 4136
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END vlm_main

NOTE_GNU_STACK
