# ============================================================================
# src/utils.s — Trigger regex compilation & matching (mirrors master utils.c)
# ============================================================================
.include "src/defs.inc"

.section .rodata
str_compiling:
    .asciz "compiling pattern '%s'."
str_pat_oom:
    .asciz "out of pattern memory"

.section .text

# ----------------------------------------------------------------------------
# void trigger_compile(const char *s, trigger_t *t)
#   rdi = s, rsi = t
# ----------------------------------------------------------------------------
FUNC_BEGIN trigger_compile
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    .cfi_offset rbx, -24
    .cfi_offset r12, -32

    mov     r12, rdi                # s
    mov     rbx, rsi                # t

    # xprintf(2, "compiling pattern '%s'.", s)
    mov     edi, 2
    lea     rsi, [rip + str_compiling]
    mov     rdx, r12
    xor     eax, eax
    call    xprintf

    mov     [rbx + TRIG_S], r12
    mov     dword ptr [rbx + TRIG_HITS], 0

    # regcomp(&t->re, t->s, REG_EXTENDED | REG_ICASE)
    lea     rdi, [rbx + TRIG_RE]
    mov     rsi, r12
    mov     edx, REG_FLAGS_DEFAULT
    call    regcomp@PLT
    test    eax, eax
    jnz     .Ltrig_compile_fail

    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret

.Ltrig_compile_fail:
    lea     rdi, [rip + str_pat_oom]
    call    perror@PLT
    call    abort@PLT
FUNC_END trigger_compile

# ----------------------------------------------------------------------------
# int trigger_match(const char *s, trigger_t *t, regmatch_t *matches)
#   rdi = s, rsi = t, rdx = matches (nullable)
#   returns 1 on match, 0 on no match
# ----------------------------------------------------------------------------
FUNC_BEGIN trigger_match
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    # regmatch_t dummies[NUM_MATCHES] = 80 bytes -> reserve 80 bytes (16-aligned)
    sub     rsp, 80

    mov     rcx, rdx                # matches
    test    rcx, rcx
    jnz     .Ltrig_match_have_buf
    lea     rcx, [rbp - 80]         # dummies
.Ltrig_match_have_buf:
    # regexec(&t->re, s, NUM_MATCHES, pmatch, 0)
    mov     rax, rsi                # t
    mov     rsi, rdi                # s
    lea     rdi, [rax + TRIG_RE]    # &t->re
    mov     edx, NUM_MATCHES
    xor     r8d, r8d                # eflags = 0
    call    regexec@PLT
    test    eax, eax
    sete    al
    movzx   eax, al

    leave
    .cfi_def_cfa rsp, 8
    ret
FUNC_END trigger_match

NOTE_GNU_STACK
