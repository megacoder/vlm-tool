# ============================================================================
# src/stanzas.s — Multi-line stanza definitions & matching (mirrors stanzas.c)
# ============================================================================
.include "src/defs.inc"

.section .rodata
# Oops stanza strings
.Ls_oops_name:    .asciz "oops"
.Ls_oops_s0:      .asciz "---\\[ cut here \\]---"
.Ls_oops_i0:      .asciz "---\\[ end trace .* \\]---"

# Trace stanza strings
.Ls_trace_name:   .asciz "trace"
.Ls_trace_s0:     .asciz "unable to handle"
.Ls_trace_s1:     .asciz "call trace:"
.Ls_trace_s2:     .asciz "kobject_add failed for.*EXIST"
.Ls_trace_i0:     .asciz "[[]<[0-9a-fA-F]*>[]](.*)?"

# Mem-Info stanza strings
.Ls_mem_name:     .asciz "meminfo"
.Ls_mem_s0:       .asciz "^kernel: Mem-Info:"
.Ls_mem_i0:       .asciz ".*pages non-shared"

# Task stanza strings
.Ls_task_name:    .asciz "task"
.Ls_task_s0:      .asciz "INFO: task.*blocked for more than"
.Ls_task_i0:      .asciz ".*"

# PVM stanza strings
.Ls_pvm_name:     .asciz "pvm"
.Ls_pvm_s0:       .asciz "You might have to change the root device.*"
.Ls_pvm_i0:       .asciz ".*"

# Debug format strings
.Lfmt_proc_start: .asciz "processing starters for '%s'"
.Lfmt_proc_items: .asciz "processing items for '%s'"
.Lfmt_comp_start: .asciz "Compiling starters for '%s'"
.Lfmt_matched:    .asciz "matched '%s' by '%s'."

.section .data.rel.ro
    .p2align 3
oops_starters:  .quad .Ls_oops_s0, 0
oops_items:     .quad .Ls_oops_i0, 0

trace_starters: .quad .Ls_trace_s0, .Ls_trace_s1, .Ls_trace_s2, 0
trace_items:    .quad .Ls_trace_i0, 0

mem_starters:   .quad .Ls_mem_s0, 0
mem_items:      .quad .Ls_mem_i0, 0

task_starters:  .quad .Ls_task_s0, 0
task_items:     .quad .Ls_task_i0, 0

pvm_starters:   .quad .Ls_pvm_s0, 0
pvm_items:      .quad .Ls_pvm_i0, 0

.section .data
    .p2align 3
oops_stanza:
    .quad .Ls_oops_name
    .quad oops_starters
    .quad oops_items
    .word (STANZA_STOP | STANZA_ISLAST)
    .word 50
    .long 0
    .quad 0                         # starter_pool
    .quad 0                         # item_pool

trace_stanza:
    .quad .Ls_trace_name
    .quad trace_starters
    .quad trace_items
    .word STANZA_CONT
    .word 50
    .long 0
    .quad 0
    .quad 0

mem_stanza:
    .quad .Ls_mem_name
    .quad mem_starters
    .quad mem_items
    .word (STANZA_STOP | STANZA_ISLAST)
    .word 200
    .long 0
    .quad 0
    .quad 0

task_stanza:
    .quad .Ls_task_name
    .quad task_starters
    .quad task_items
    .word STANZA_CONT
    .word 2
    .long 0
    .quad 0
    .quad 0

pvm_stanza:
    .quad .Ls_pvm_name
    .quad pvm_starters
    .quad pvm_items
    .word STANZA_CONT
    .word 3
    .long 0
    .quad 0
    .quad 0

    .p2align 3
    .globl stanzas
    .type stanzas, @object
stanzas:
    .quad oops_stanza
    .quad trace_stanza
    .quad mem_stanza
    .quad task_stanza
    .quad pvm_stanza
    .quad 0
    .size stanzas, . - stanzas

.section .text

# ----------------------------------------------------------------------------
# static void stanza_setup_pool(char **list, pool_t **pp)
#   rdi = list, rsi = pp
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN stanza_setup_pool
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    push    r14
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48

    mov     r12, rdi                # list
    mov     r13, rsi                # pp

    # *pp = pool_new(sizeof(trigger_t), NULL, NULL)
    mov     edi, SIZEOF_TRIGGER_T
    xor     esi, esi
    xor     edx, edx
    call    pool_new
    mov     [r13], rax
    mov     r14, rax                # pool

    xor     ebx, ebx                # i = 0
.Lssp_loop:
    mov     rax, [r12 + rbx*8]
    test    rax, rax
    jz      .Lssp_done

    mov     rdi, r14
    call    pool_alloc              # rax = trigger_t *t
    mov     rdi, [r12 + rbx*8]      # list[i]
    mov     rsi, rax                # t
    call    trigger_compile

    inc     rbx
    jmp     .Lssp_loop

.Lssp_done:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END stanza_setup_pool

# ----------------------------------------------------------------------------
# static void stanza_setup_one(stanza_t *stanza)
# ----------------------------------------------------------------------------
LOCAL_FUNC_BEGIN stanza_setup_one
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    sub     rsp, 8
    .cfi_offset rbx, -24

    mov     rbx, rdi                # stanza

    mov     edi, 1
    lea     rsi, [rip + .Lfmt_proc_start]
    mov     rdx, [rbx + STANZA_NAME]
    xor     eax, eax
    call    xprintf

    mov     rdi, [rbx + STANZA_STARTERS]
    lea     rsi, [rbx + STANZA_STARTER_POOL]
    call    stanza_setup_pool

    mov     edi, 1
    lea     rsi, [rip + .Lfmt_proc_items]
    mov     rdx, [rbx + STANZA_NAME]
    xor     eax, eax
    call    xprintf

    mov     rdi, [rbx + STANZA_ITEMS]
    lea     rsi, [rbx + STANZA_ITEM_POOL]
    call    stanza_setup_pool

    add     rsp, 8
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END stanza_setup_one

# ----------------------------------------------------------------------------
# void stanza_setup(void)
# ----------------------------------------------------------------------------
FUNC_BEGIN stanza_setup
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    sub     rsp, 8
    .cfi_offset rbx, -24

    lea     rbx, [rip + stanzas]
.Lss_loop:
    mov     rax, [rbx]
    test    rax, rax
    jz      .Lss_done

    mov     edi, 1
    lea     rsi, [rip + .Lfmt_comp_start]
    mov     rdx, [rax + STANZA_NAME]
    xor     eax, eax
    call    xprintf

    mov     rdi, [rbx]
    call    stanza_setup_one

    add     rbx, 8
    jmp     .Lss_loop

.Lss_done:
    add     rsp, 8
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END stanza_setup

# ----------------------------------------------------------------------------
# stanza_t *stanza_search_one(stanza_t *stanza, entry_t *e, int begin)
#   rdi = stanza, rsi = e, edx = begin
# ----------------------------------------------------------------------------
FUNC_BEGIN stanza_search_one
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    push    r13
    push    r14
    sub     rsp, 16                 # [rbp - 40] = pool_iter_t *iter
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48

    mov     r12, rdi                # stanza
    mov     r13, rsi                # e
    xor     r14d, r14d              # retval = NULL

    test    edx, edx
    jz      .Lsso_item_pool
    mov     rdi, [r12 + STANZA_STARTER_POOL]
    jmp     .Lsso_iter_new
.Lsso_item_pool:
    mov     rdi, [r12 + STANZA_ITEM_POOL]
.Lsso_iter_new:
    call    pool_iter_new
    mov     [rbp - 40], rax

.Lsso_loop:
    mov     rdi, [rbp - 40]
    call    pool_iter_next
    test    rax, rax
    jz      .Lsso_done
    mov     rbx, rax                # trigger_t *t

    mov     rdi, [r13 + ENTRY_RESID]
    mov     rsi, rbx
    xor     edx, edx                # matches = NULL
    call    trigger_match
    test    eax, eax
    jz      .Lsso_loop

    # Match!
    mov     edi, 2
    lea     rsi, [rip + .Lfmt_matched]
    mov     rdx, [rbx + TRIG_S]
    mov     rcx, [r13 + ENTRY_RESID]
    xor     eax, eax
    call    xprintf

    mov     [r13 + ENTRY_TRIGGER], rbx
    mov     r14, r12                # retval = stanza

.Lsso_done:
    lea     rdi, [rbp - 40]
    call    pool_iter_free

    mov     rax, r14
    add     rsp, 16
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END stanza_search_one

# ----------------------------------------------------------------------------
# stanza_t *stanza_search_starters(entry_t *e)
#   rdi = e
# ----------------------------------------------------------------------------
FUNC_BEGIN stanza_search_starters
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    .cfi_offset rbx, -24
    .cfi_offset r12, -32

    mov     r12, rdi                # e
    lea     rbx, [rip + stanzas]

.Lsss_loop:
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .Lsss_none

    mov     rsi, r12
    mov     edx, 1                  # begin = 1
    call    stanza_search_one
    test    rax, rax
    jnz     .Lsss_ret

    add     rbx, 8
    jmp     .Lsss_loop

.Lsss_none:
    xor     eax, eax

.Lsss_ret:
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END stanza_search_starters

NOTE_GNU_STACK
