# ============================================================================
# src/main.s — Program entry point delegating to vlm_main
# ============================================================================
# Kept separate from vlm_tool.s so unit tests can link directly against all
# assembly modules without a duplicate `main` symbol.

.include "src/defs.inc"

.section .text

FUNC_BEGIN main
    jmp     vlm_main
FUNC_END main

NOTE_GNU_STACK
