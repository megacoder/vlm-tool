# ============================================================================
# src/post_process.s — Stanza post-processing pass (mirrors post-process.c)
# ============================================================================
.include "src/defs.inc"

.section .rodata
.Lpp_postproc:  .asciz "Postprocessing"
.Lpp_starters:  .asciz "applying starters"

.section .text

# ----------------------------------------------------------------------------
# void post_process(void)
#   Iterates `entries` pool, maintaining per-host stanza state arrays sized to
#   `hosts_qty` (allocated safely on heap via calloc to avoid VLA stack risks).
# ----------------------------------------------------------------------------
FUNC_BEGIN post_process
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
    # Locals (40 bytes -> sub rsp, 40; total pushed = 48 + 40 = 88? Wait:
    # push rbp (16) + 5 regs (40) = 56 -> sub rsp, 40 => 96 (16-byte aligned!))
    #   [rbp - 48] = pool_iter_t *iter
    #   [rbp - 56] = stanza_t **in_stanza
    #   [rbp - 64] = uint16_t *stanza_budget
    #   [rbp - 72] = trigger_t **began_with
    #   [rbp - 80] = saved match_ends_stanza / mark_ender flags
    sub     rsp, 40
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48
    .cfi_offset r15, -56

    mov     edi, 1
    lea     rsi, [rip + .Lpp_postproc]
    xor     eax, eax
    call    xprintf

    call    stanza_setup

    # Determine count = max(hosts_qty, 1) so calloc never gets 0
    mov     ebx, dword ptr [rip + hosts_qty]
    test    ebx, ebx
    jnz     .Lpp_alloc
    mov     ebx, 1

.Lpp_alloc:
    mov     rdi, rbx
    mov     esi, 8
    call    calloc@PLT
    mov     [rbp - 56], rax         # in_stanza

    mov     rdi, rbx
    mov     esi, 2
    call    calloc@PLT
    mov     [rbp - 64], rax         # stanza_budget

    mov     rdi, rbx
    mov     esi, 8
    call    calloc@PLT
    mov     [rbp - 72], rax         # began_with

    mov     edi, 1
    lea     rsi, [rip + .Lpp_starters]
    xor     eax, eax
    call    xprintf

    mov     rdi, [rip + entries]
    call    pool_iter_new
    mov     [rbp - 48], rax         # iter

.Lpp_loop:
    mov     rdi, [rbp - 48]
    call    pool_iter_next
    test    rax, rax
    jz      .Lpp_cleanup

    mov     r12, rax                # entry_t *e
    mov     r13, [r12 + ENTRY_HOST_ID]  # hid

    mov     rax, [rbp - 56]         # in_stanza
    mov     r14, [rax + r13*8]      # stanza_t *st = in_stanza[hid]
    test    r14, r14
    jz      .Lpp_check_starter

    # Currently in a stanza for this host
    movzx   eax, word ptr [r14 + STANZA_FLAGS]
    mov     [rbp - 80], eax         # save flags

    # e->trigger = began_with[hid]
    mov     rax, [rbp - 72]
    mov     rax, [rax + r13*8]
    mov     [r12 + ENTRY_TRIGGER], rax

    xor     r15d, r15d              # stanza_ended = 0

    # Check budget: if (stanza_budget[hid] > 0 && --stanza_budget[hid] == 0)
    mov     rax, [rbp - 64]
    movzx   ecx, word ptr [rax + r13*2]
    test    ecx, ecx
    jz      .Lpp_under_budget
    dec     ecx
    mov     word ptr [rax + r13*2], cx
    test    ecx, ecx
    jnz     .Lpp_under_budget
    mov     r15d, 1                 # budget expired
    jmp     .Lpp_check_ended

.Lpp_under_budget:
    # matched_stanza = stanza_search_one(in_stanza[hid], e, 0)
    mov     rdi, r14
    mov     rsi, r12
    xor     edx, edx
    call    stanza_search_one       # rax = matched_stanza

    mov     ecx, [rbp - 80]         # flags
    and     ecx, STANZA_STOP        # match_ends_stanza
    test    rax, rax
    jz      .Lpp_not_matched
    # matched_stanza != NULL: if (match_ends_stanza) stanza_ended = 1
    test    ecx, ecx
    jz      .Lpp_check_ended
    mov     r15d, 1
    jmp     .Lpp_check_ended

.Lpp_not_matched:
    # matched_stanza == NULL: if (!match_ends_stanza) stanza_ended = 1
    test    ecx, ecx
    jnz     .Lpp_check_ended
    mov     r15d, 1

.Lpp_check_ended:
    test    r15d, r15d
    jz      .Lpp_loop               # !stanza_ended -> continue

    # Stanza ends: if (!mark_ender) e->trigger = NULL
    mov     ecx, [rbp - 80]
    test    ecx, STANZA_ISLAST
    jnz     .Lpp_clear_state
    mov     qword ptr [r12 + ENTRY_TRIGGER], 0

.Lpp_clear_state:
    mov     rax, [rbp - 64]
    mov     word ptr [rax + r13*2], 0
    mov     rax, [rbp - 56]
    mov     qword ptr [rax + r13*8], 0
    mov     rax, [rbp - 72]
    mov     qword ptr [rax + r13*8], 0
    # Fall through and consider if this entry starts a new stanza

.Lpp_check_starter:
    mov     rdi, r12
    call    stanza_search_starters
    mov     rcx, [rbp - 56]
    mov     [rcx + r13*8], rax      # in_stanza[hid] = result
    test    rax, rax
    jz      .Lpp_loop

    # New stanza has begun
    mov     rdx, [r12 + ENTRY_TRIGGER]
    mov     rcx, [rbp - 72]
    mov     [rcx + r13*8], rdx      # began_with[hid] = e->trigger
    movzx   edx, word ptr [rax + STANZA_BUDGET]
    mov     rcx, [rbp - 64]
    mov     [rcx + r13*2], dx       # stanza_budget[hid] = in_stanza[hid]->budget
    jmp     .Lpp_loop

.Lpp_cleanup:
    lea     rdi, [rbp - 48]
    call    pool_iter_free
    mov     rdi, [rbp - 56]
    call    free@PLT
    mov     rdi, [rbp - 64]
    call    free@PLT
    mov     rdi, [rbp - 72]
    call    free@PLT

    add     rsp, 40
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END post_process

NOTE_GNU_STACK
