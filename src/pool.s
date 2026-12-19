# ============================================================================
# src/pool.s — Memory helpers and chunked object pool (mirrors master pool.c)
# ============================================================================
.include "src/defs.inc"

.section .rodata
str_oom:
    .asciz "out of memory"
str_xstrdup_oom:
    .asciz "out of xstrdup memory.\n"

.section .text

# ----------------------------------------------------------------------------
# void *xmalloc(size_t size)
# ----------------------------------------------------------------------------
FUNC_BEGIN xmalloc
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp

    call    malloc@PLT
    test    rax, rax
    jz      .Lxmalloc_oom
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret

.Lxmalloc_oom:
    lea     rdi, [rip + str_oom]
    call    perror@PLT
    call    abort@PLT
FUNC_END xmalloc

# ----------------------------------------------------------------------------
# char *xstrdup(const char *s)
# ----------------------------------------------------------------------------
FUNC_BEGIN xstrdup
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp

    call    strdup@PLT
    test    rax, rax
    jz      .Lxstrdup_oom
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret

.Lxstrdup_oom:
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rdi, [rax]
    lea     rsi, [rip + str_xstrdup_oom]
    xor     eax, eax
    call    fprintf@PLT
    mov     edi, 1
    call    exit@PLT
FUNC_END xstrdup

# ----------------------------------------------------------------------------
# pool_t *pool_new(size_t size, int (*ctor)(void *), void (*dtor)(void *))
#   rdi = size, rsi = ctor, rdx = dtor
# ----------------------------------------------------------------------------
FUNC_BEGIN pool_new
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

    test    rdi, rdi
    jz      .Lpool_new_null

    mov     r12, rdi                # size
    mov     r13, rsi                # ctor
    mov     r14, rdx                # dtor

    mov     edi, SIZEOF_POOL_T
    call    xmalloc
    mov     rbx, rax                # pool_t *retval

    call    getpagesize@PLT
    movsxd  rax, eax
    shl     rax, 5                  # POOL_CHUNK_SIZE = getpagesize() * 32
    sub     rax, PCHAIN_DATA        # subtract full pool_chain_t header (16B)
    xor     edx, edx
    div     r12                     # rax = qty

    mov     [rbx + POOL_QTY],   rax
    mov     [rbx + POOL_SIZE],  r12
    mov     qword ptr [rbx + POOL_HEAD],  0
    mov     qword ptr [rbx + POOL_CHAIN], 0
    mov     [rbx + POOL_CTOR],  r13
    mov     [rbx + POOL_DTOR],  r14
    mov     rax, rbx
    jmp     .Lpool_new_ret

.Lpool_new_null:
    xor     eax, eax

.Lpool_new_ret:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END pool_new

# ----------------------------------------------------------------------------
# void pool_free(pool_t **pp)
#   rdi = pp
# ----------------------------------------------------------------------------
FUNC_BEGIN pool_free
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
    sub     rsp, 8                  # keep 16-byte alignment
    .cfi_offset rbx, -24
    .cfi_offset r12, -32
    .cfi_offset r13, -40
    .cfi_offset r14, -48
    .cfi_offset r15, -56

    test    rdi, rdi
    jz      .Lpool_free_done
    mov     r12, rdi                # pp
    mov     rbx, [r12]              # pool = *pp
    test    rbx, rbx
    jz      .Lpool_free_done

    mov     r13, [rbx + POOL_HEAD]  # chain = pool->head
.Lpool_free_chain_loop:
    test    r13, r13
    jz      .Lpool_free_desc
    mov     r14, [r13 + PCHAIN_NEXT] # next = chain->next

    mov     rax, [rbx + POOL_DTOR]
    test    rax, rax
    jz      .Lpool_free_chunk

    xor     r15d, r15d              # i = 0
.Lpool_free_dtor_loop:
    cmp     r15, [r13 + PCHAIN_USED]
    jae     .Lpool_free_chunk
    mov     rax, [rbx + POOL_DTOR]
    test    rax, rax
    jz      .Lpool_free_dtor_next
    mov     rdi, r15
    imul    rdi, [rbx + POOL_SIZE]
    lea     rdi, [r13 + rdi + PCHAIN_DATA]
    call    rax
.Lpool_free_dtor_next:
    inc     r15
    jmp     .Lpool_free_dtor_loop

.Lpool_free_chunk:
    mov     rdi, r13
    call    free@PLT
    mov     r13, r14
    jmp     .Lpool_free_chain_loop

.Lpool_free_desc:
    mov     rdi, rbx
    call    free@PLT
    mov     qword ptr [r12], 0

.Lpool_free_done:
    add     rsp, 8
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END pool_free

# ----------------------------------------------------------------------------
# void *pool_alloc(pool_t *pool)
#   rdi = pool
# ----------------------------------------------------------------------------
FUNC_BEGIN pool_alloc
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    push    r12
    .cfi_offset rbx, -24
    .cfi_offset r12, -32

    mov     rbx, rdi                # pool
    mov     rax, [rbx + POOL_CHAIN] # chain = pool->chain
    test    rax, rax
    jz      .Lpool_alloc_new_chain
    mov     rcx, [rax + PCHAIN_USED]
    cmp     rcx, [rbx + POOL_QTY]
    jb      .Lpool_alloc_use_chain

.Lpool_alloc_new_chain:
    call    getpagesize@PLT
    movsxd  rdi, eax
    shl     rdi, 5                  # POOL_CHUNK_SIZE
    call    xmalloc                 # rax = new chain

    mov     rcx, [rbx + POOL_CHAIN]
    test    rcx, rcx
    jz      .Lpool_alloc_no_prev
    mov     [rcx + PCHAIN_NEXT], rax
.Lpool_alloc_no_prev:
    mov     [rbx + POOL_CHAIN], rax
    cmp     qword ptr [rbx + POOL_HEAD], 0
    jne     .Lpool_alloc_have_head
    mov     [rbx + POOL_HEAD], rax
.Lpool_alloc_have_head:
    mov     qword ptr [rax + PCHAIN_USED], 0
    mov     qword ptr [rax + PCHAIN_NEXT], 0

.Lpool_alloc_use_chain:
    mov     rcx, [rax + PCHAIN_USED]
    mov     rdx, rcx
    imul    rdx, [rbx + POOL_SIZE]
    lea     r12, [rax + rdx + PCHAIN_DATA]
    inc     rcx
    mov     [rax + PCHAIN_USED], rcx

    mov     rax, [rbx + POOL_CTOR]
    test    rax, rax
    jz      .Lpool_alloc_ret
    mov     rdi, r12
    call    rax

.Lpool_alloc_ret:
    mov     rax, r12
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END pool_alloc

# ----------------------------------------------------------------------------
# pool_iter_t *pool_iter_new(pool_t *pool)
# ----------------------------------------------------------------------------
FUNC_BEGIN pool_iter_new
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    sub     rsp, 8
    .cfi_offset rbx, -24

    test    rdi, rdi
    jz      .Lpool_iter_new_null
    mov     rbx, rdi
    mov     edi, SIZEOF_POOL_ITER_T
    call    xmalloc
    mov     [rax + PITER_POOL], rbx
    mov     rcx, [rbx + POOL_HEAD]
    mov     [rax + PITER_CHAIN], rcx
    mov     qword ptr [rax + PITER_POS], 0
    jmp     .Lpool_iter_new_ret

.Lpool_iter_new_null:
    xor     eax, eax

.Lpool_iter_new_ret:
    add     rsp, 8
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END pool_iter_new

# ----------------------------------------------------------------------------
# void pool_iter_free(pool_iter_t **pp)
# ----------------------------------------------------------------------------
FUNC_BEGIN pool_iter_free
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    sub     rsp, 8
    .cfi_offset rbx, -24

    test    rdi, rdi
    jz      .Lpool_iter_free_done
    mov     rbx, rdi
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .Lpool_iter_free_done
    call    free@PLT
    mov     qword ptr [rbx], 0

.Lpool_iter_free_done:
    add     rsp, 8
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END pool_iter_free

# ----------------------------------------------------------------------------
# void *pool_iter_next(pool_iter_t *iter)
# ----------------------------------------------------------------------------
FUNC_BEGIN pool_iter_next
    xor     eax, eax
.Lpool_iter_next_loop:
    mov     rcx, [rdi + PITER_CHAIN]
    test    rcx, rcx
    jz      .Lpool_iter_next_done
    mov     rdx, [rdi + PITER_POS]
    cmp     rdx, [rcx + PCHAIN_USED]
    jb      .Lpool_iter_next_found
    mov     rcx, [rcx + PCHAIN_NEXT]
    mov     [rdi + PITER_CHAIN], rcx
    mov     qword ptr [rdi + PITER_POS], 0
    jmp     .Lpool_iter_next_loop

.Lpool_iter_next_found:
    mov     r8, [rdi + PITER_POOL]
    mov     r9, rdx
    imul    r9, [r8 + POOL_SIZE]
    lea     rax, [rcx + r9 + PCHAIN_DATA]
    inc     rdx
    mov     [rdi + PITER_POS], rdx

.Lpool_iter_next_done:
    ret
FUNC_END pool_iter_next

# ----------------------------------------------------------------------------
# pool_iter_t *pool_iter_dup(pool_iter_t *iter)
# ----------------------------------------------------------------------------
FUNC_BEGIN pool_iter_dup
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    push    rbx
    sub     rsp, 8
    .cfi_offset rbx, -24

    test    rdi, rdi
    jz      .Lpool_iter_dup_null
    mov     rbx, rdi
    mov     edi, SIZEOF_POOL_ITER_T
    call    xmalloc
    mov     rdi, rax
    mov     rsi, rbx
    mov     edx, SIZEOF_POOL_ITER_T
    call    memcpy@PLT
    jmp     .Lpool_iter_dup_ret

.Lpool_iter_dup_null:
    xor     eax, eax

.Lpool_iter_dup_ret:
    add     rsp, 8
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END pool_iter_dup

# ----------------------------------------------------------------------------
# int pool_foreach(pool_t *pool, int (*func)(pool_iter_t *, void *, void *), void *cookie)
#   rdi = pool, rsi = func, rdx = cookie
# ----------------------------------------------------------------------------
FUNC_BEGIN pool_foreach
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

    mov     r12, rsi                # func
    mov     r13, rdx                # cookie
    xor     r14d, r14d              # retval = 0

    call    pool_iter_new
    mov     [rbp - 40], rax         # iter

.Lpool_foreach_loop:
    mov     rdi, [rbp - 40]
    call    pool_iter_next
    test    rax, rax
    jz      .Lpool_foreach_end

    mov     rdi, [rbp - 40]         # iter
    mov     rsi, r13                # cookie
    mov     rdx, rax                # data
    call    r12
    mov     r14d, eax
    test    r14d, r14d
    jz      .Lpool_foreach_loop

.Lpool_foreach_end:
    lea     rdi, [rbp - 40]
    call    pool_iter_free
    mov     eax, r14d

    add     rsp, 16
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    .cfi_def_cfa rsp, 8
    ret
FUNC_END pool_foreach

NOTE_GNU_STACK
