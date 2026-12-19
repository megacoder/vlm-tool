# ============================================================================
# src/xprintf.s — Debug logging subsystem (mirrors master src/xprintf.c)
# ============================================================================
.include "src/defs.inc"

.section .bss
    .p2align 3
xprintf_out:
    .quad 0                         # FILE *out (lazy-init to stderr)
    .p2align 2
xprintf_debug:
    .long 0                         # unsigned debug

.section .rodata
str_xprintf_fmt:
    .asciz "%s.\n"
str_xprintf_oom:
    .asciz "really out of memory"

.section .text

# ----------------------------------------------------------------------------
# unsigned xprintf_set_debug(unsigned level)
#   edi = new debug level
#   returns eax = previous debug level
# ----------------------------------------------------------------------------
FUNC_BEGIN xprintf_set_debug
    mov     eax, dword ptr [rip + xprintf_debug]
    mov     dword ptr [rip + xprintf_debug], edi
    ret
FUNC_END xprintf_set_debug

# ----------------------------------------------------------------------------
# void xprintf(unsigned level, const char *fmt, ...)
#   edi = level, rsi = fmt, rdx/rcx/r8/r9 + xmm0..xmm7 + stack = variadic args
# ----------------------------------------------------------------------------
FUNC_BEGIN xprintf
    push    rbp
    .cfi_def_cfa_offset 16
    .cfi_offset rbp, -16
    mov     rbp, rsp
    .cfi_def_cfa_register rbp
    # Stack frame layout (224 bytes, 16-byte aligned):
    #   [rbp - 176 .. rbp - 1]   : System V va_list register save area (176B)
    #   [rbp - 200 .. rbp - 177] : va_list struct (24B)
    #   [rbp - 208 .. rbp - 201] : char *buff (8B)
    #   [rbp - 216 .. rbp - 209] : saved rsi (fmt)
    #   [rbp - 224 .. rbp - 217] : saved edi (level)
    sub     rsp, 224

    # Save variadic GP registers immediately
    mov     [rbp - 160], rdx        # reg_save_area + 16
    mov     [rbp - 152], rcx        # reg_save_area + 24
    mov     [rbp - 144], r8         # reg_save_area + 32
    mov     [rbp - 136], r9         # reg_save_area + 40
    # Save variadic XMM registers if al != 0
    test    al, al
    jz      .Lxprintf_no_xmm
    movaps  [rbp - 128], xmm0
    movaps  [rbp - 112], xmm1
    movaps  [rbp - 96],  xmm2
    movaps  [rbp - 80],  xmm3
    movaps  [rbp - 64],  xmm4
    movaps  [rbp - 48],  xmm5
    movaps  [rbp - 32],  xmm6
    movaps  [rbp - 16],  xmm7
.Lxprintf_no_xmm:
    mov     [rbp - 216], rsi
    mov     [rbp - 224], edi

    # Lazy-initialize xprintf_out to stderr
    mov     rax, [rip + xprintf_out]
    test    rax, rax
    jnz     .Lxprintf_have_out
    mov     rax, [rip + stderr@GOTPCREL]
    mov     rax, [rax]
    mov     [rip + xprintf_out], rax
.Lxprintf_have_out:

    # if (level <= debug)
    mov     eax, [rbp - 224]
    cmp     eax, dword ptr [rip + xprintf_debug]
    ja      .Lxprintf_done

    # Initialize va_list at [rbp - 200]
    mov     dword ptr [rbp - 200], 16           # gp_offset (rdi, rsi consumed)
    mov     dword ptr [rbp - 196], 48           # fp_offset
    lea     rax, [rbp + 16]
    mov     [rbp - 192], rax                    # overflow_arg_area
    lea     rax, [rbp - 176]
    mov     [rbp - 184], rax                    # reg_save_area

    mov     qword ptr [rbp - 208], 0            # buff = NULL

    # vasprintf(&buff, fmt, ap)
    lea     rdi, [rbp - 208]
    mov     rsi, [rbp - 216]
    lea     rdx, [rbp - 200]
    call    vasprintf@PLT
    cmp     eax, -1
    jne     .Lxprintf_print
    mov     qword ptr [rbp - 208], 0

.Lxprintf_print:
    mov     rdx, [rbp - 208]
    test    rdx, rdx
    jnz     .Lxprintf_have_buf
    lea     rdx, [rip + str_xprintf_oom]
.Lxprintf_have_buf:
    mov     rdi, [rip + xprintf_out]
    lea     rsi, [rip + str_xprintf_fmt]
    xor     eax, eax
    call    fprintf@PLT

    mov     rdi, [rbp - 208]
    call    free@PLT

.Lxprintf_done:
    leave
    .cfi_def_cfa rsp, 8
    ret
FUNC_END xprintf

NOTE_GNU_STACK
