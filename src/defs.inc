# ============================================================================
# src/defs.inc — Shared x86_64 System V AMD64 ABI constants & struct layouts
# ============================================================================
# All offsets and sizes match Linux x86_64 glibc and the master C branch.

.intel_syntax noprefix

# --- Version ---
.equ NUM_MATCHES,           10

# --- glibc / POSIX constants (Linux x86_64) ---
.equ EOF_VAL,               -1
.equ BUFSIZ_VAL,            8192
.equ PATH_MAX_VAL,          4096
.equ REG_EXTENDED,          1
.equ REG_ICASE,             2
.equ REG_FLAGS_DEFAULT,     (REG_EXTENDED | REG_ICASE)
.equ POSIX_FADV_SEQUENTIAL, 2
.equ IOFBF_VAL,             0
.equ S_IFREG_VAL,           0100000

.equ SEC_PER_MINUTE,        60
.equ SEC_PER_HOUR,          3600
.equ SEC_PER_DAY,           86400

# --- glibc struct sizes & offsets (Linux x86_64) ---
.equ SIZEOF_REGEX_T,        64
.equ SIZEOF_REGMATCH_T,     8
.equ REGMATCH_RM_SO,        0
.equ REGMATCH_RM_EO,        4

.equ SIZEOF_STRUCT_TM,      56
.equ TM_YEAR_OFF,           20

.equ SIZEOF_STRUCT_STAT,    144
.equ STAT_ST_MODE_OFF,      24

.equ DIRENT_D_NAME_OFF,     19

# --- trigger_t (size = 80, align = 8) ---
.equ TRIG_S,                0       # const char *s
.equ TRIG_RE,               8       # regex_t re (64 bytes)
.equ TRIG_HITS,             72      # unsigned int hits (4 bytes)
.equ SIZEOF_TRIGGER_T,      80

# --- entry_t (size = 32, align = 8) ---
.equ ENTRY_TRIGGER,         0       # trigger_t *trigger
.equ ENTRY_RESID,           8       # char *resid
.equ ENTRY_HOST_ID,         16      # size_t host_id
.equ ENTRY_TIMESTAMP,       24      # time_t timestamp
.equ SIZEOF_ENTRY_T,        32

# --- pool_chain_t (header = 16 bytes, followed by data[]) ---
.equ PCHAIN_USED,           0       # size_t used
.equ PCHAIN_NEXT,           8       # pool_chain_t *next
.equ PCHAIN_DATA,           16      # char data[]

# --- pool_t (size = 48, align = 8) ---
.equ POOL_HEAD,             0       # pool_chain_t *head
.equ POOL_CHAIN,            8       # pool_chain_t *chain
.equ POOL_SIZE,             16      # size_t size
.equ POOL_QTY,              24      # size_t qty
.equ POOL_CTOR,             32      # int (*ctor)(void *)
.equ POOL_DTOR,             40      # void (*dtor)(void *)
.equ SIZEOF_POOL_T,         48

# --- pool_iter_t (size = 24, align = 8) ---
.equ PITER_POOL,            0       # pool_t *pool
.equ PITER_CHAIN,           8       # pool_chain_t *chain
.equ PITER_POS,             16      # size_t pos
.equ SIZEOF_POOL_ITER_T,    24

# --- stanza_t (size = 48, align = 8) ---
.equ STANZA_NAME,           0       # const char *name
.equ STANZA_STARTERS,       8       # char **starters
.equ STANZA_ITEMS,          16      # char **items
.equ STANZA_FLAGS,          24      # uint16_t flags
.equ STANZA_BUDGET,         26      # uint16_t budget
.equ STANZA_STARTER_POOL,   32      # pool_t *starter_pool
.equ STANZA_ITEM_POOL,      40      # pool_t *item_pool
.equ SIZEOF_STANZA_T,       48

.equ STANZA_CONT,           0
.equ STANZA_STOP,           1
.equ STANZA_ISLAST,         2

# --- log_stats_t (size = 56, align = 8) ---
.equ STATS_READ,            0
.equ STATS_OUTSIDE_WINDOW,  8
.equ STATS_UNVETTED,        16
.equ STATS_DROPPED,         24
.equ STATS_FLATTENED,       32
.equ STATS_OUTPUT,          40
.equ STATS_POORLY_FORMED,   48
.equ SIZEOF_LOG_STATS_T,    56

# --- timekind_t (size = 40, align = 8) ---
.equ TK_NAME,               0       # const char *name
.equ TK_LEN,                8       # size_t len
.equ TK_EXTRA,              16      # size_t extra
.equ TK_IN,                 24      # const char *in
.equ TK_OUT,                32      # const char *out
.equ SIZEOF_TIMEKIND_T,     40

.equ TIMEKIND_USA,          0
.equ TIMEKIND_ISO,          1
.equ NTIMEKINDS,            2

# --- Reusable assembler macros ---
.macro FUNC_BEGIN name
    .p2align 4
    .globl \name
    .type \name, @function
\name:
    .cfi_startproc
.endm

.macro LOCAL_FUNC_BEGIN name
    .p2align 4
    .type \name, @function
\name:
    .cfi_startproc
.endm

.macro FUNC_END name
    .cfi_endproc
    .size \name, . - \name
.endm

.macro NOTE_GNU_STACK
    .section .note.GNU-stack,"",@progbits
.endm
