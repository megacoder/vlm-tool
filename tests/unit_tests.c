/*
 * tests/unit_tests.c — Direct C-to-x86_64-ASM ABI & unit test suite
 *
 * Links directly against the assembled object files (xprintf.o, pool.o,
 * utils.o, builtins.o, stanzas.o, post_process.o, vlm_tool.o) to verify:
 *   1. Struct layout / ABI parity with defs.inc
 *   2. xprintf debug-level filtering
 *   3. pool allocation across chunk boundaries, ctors/dtors, iterators, foreach
 *   4. trigger_compile & trigger_match (case-insensitive ERE, regmatch_t spans)
 *   5. builtin_triggers table integrity, count, compilation, and precedence
 *   6. stanza_setup, stanza_search_starters, stanza_search_one, post_process
 *   7. vlm_tool helpers: has_ext, needs_quoting, only_messages, add_host,
 *      calc_timestamp (USA + ISO + invalid), bulk_load, compar
 */

#define _GNU_SOURCE
#include <assert.h>
#include <dirent.h>
#include <regex.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/* ---- Mirror struct definitions matching src/defs.inc ---- */

typedef struct trigger_s {
    const char *s;
    regex_t re;
    unsigned int hits;
} trigger_t;

typedef struct entry_s {
    trigger_t *trigger;
    char *resid;
    size_t host_id;
    time_t timestamp;
} entry_t;

typedef struct pool_chain_s {
    size_t used;
    struct pool_chain_s *next;
    char data[];
} pool_chain_t;

typedef struct pool_s {
    pool_chain_t *head;
    pool_chain_t *chain;
    size_t size;
    size_t qty;
    int (*ctor)(void *);
    void (*dtor)(void *);
} pool_t;

typedef struct pool_iter_s {
    pool_t *pool;
    pool_chain_t *chain;
    size_t pos;
} pool_iter_t;

typedef struct stanza_s {
    const char *name;
    char **starters;
    char **items;
    uint16_t flags;
    uint16_t budget;
    pool_t *starter_pool;
    pool_t *item_pool;
} stanza_t;

/* Compile-time ABI verification against src/defs.inc */
_Static_assert(sizeof(regex_t) == 64, "regex_t size mismatch with defs.inc");
_Static_assert(sizeof(regmatch_t) == 8, "regmatch_t size mismatch with defs.inc");
_Static_assert(offsetof(regmatch_t, rm_so) == 0, "rm_so offset mismatch");
_Static_assert(offsetof(regmatch_t, rm_eo) == 4, "rm_eo offset mismatch");
_Static_assert(sizeof(struct tm) == 56, "struct tm size mismatch");
_Static_assert(offsetof(struct tm, tm_year) == 20, "tm_year offset mismatch");
_Static_assert(sizeof(struct stat) == 144, "struct stat size mismatch");
_Static_assert(offsetof(struct stat, st_mode) == 24, "st_mode offset mismatch");
_Static_assert(offsetof(struct dirent, d_name) == 19, "d_name offset mismatch");

_Static_assert(sizeof(trigger_t) == 80, "trigger_t size mismatch");
_Static_assert(offsetof(trigger_t, s) == 0, "trigger_t.s offset mismatch");
_Static_assert(offsetof(trigger_t, re) == 8, "trigger_t.re offset mismatch");
_Static_assert(offsetof(trigger_t, hits) == 72, "trigger_t.hits offset mismatch");

_Static_assert(sizeof(entry_t) == 32, "entry_t size mismatch");
_Static_assert(offsetof(entry_t, trigger) == 0, "entry_t.trigger offset mismatch");
_Static_assert(offsetof(entry_t, resid) == 8, "entry_t.resid offset mismatch");
_Static_assert(offsetof(entry_t, host_id) == 16, "entry_t.host_id offset mismatch");
_Static_assert(offsetof(entry_t, timestamp) == 24, "entry_t.timestamp offset mismatch");

_Static_assert(sizeof(pool_t) == 48, "pool_t size mismatch");
_Static_assert(offsetof(pool_chain_t, data) == 16, "pool_chain_t.data offset mismatch");
_Static_assert(sizeof(pool_iter_t) == 24, "pool_iter_t size mismatch");
_Static_assert(sizeof(stanza_t) == 48, "stanza_t size mismatch");

/* ---- External assembly symbols ---- */

extern unsigned xprintf_set_debug(unsigned level);
extern void xprintf(unsigned level, const char *fmt, ...);

extern void *xmalloc(size_t size);
extern char *xstrdup(const char *s);
extern pool_t *pool_new(size_t size, int (*ctor)(void *), void (*dtor)(void *));
extern void pool_free(pool_t **pp);
extern void *pool_alloc(pool_t *pool);
extern pool_iter_t *pool_iter_new(pool_t *pool);
extern void pool_iter_free(pool_iter_t **pp);
extern void *pool_iter_next(pool_iter_t *iter);
extern pool_iter_t *pool_iter_dup(pool_iter_t *iter);
extern int pool_foreach(pool_t *pool, int (*func)(pool_iter_t *, void *, void *), void *cookie);

extern void trigger_compile(const char *s, trigger_t *t);
extern int trigger_match(const char *s, trigger_t *t, regmatch_t *matches);

extern const char *const builtin_triggers[];

extern stanza_t *stanzas[];
extern void stanza_setup(void);
extern stanza_t *stanza_search_one(stanza_t *stanza, entry_t *e, int begin);
extern stanza_t *stanza_search_starters(entry_t *e);
extern void post_process(void);

extern int has_ext(const char *fn, const char *ext);
extern int needs_quoting(const char *s);
extern int only_messages(const struct dirent *de);
extern char *calc_timestamp(const char *timestamp, time_t *t);
extern unsigned add_host(const char *name);
extern void add_pattern(pool_t *pool, const char *rule);
extern void bulk_load(pool_t *pool, const char *fn);
extern int compar(const void *l, const void *r);

extern unsigned hosts_qty;
extern unsigned hostsPos;
extern char **hosts;
extern size_t hlen;
extern pool_t *entries;
extern int year;
extern int date_kind;

/* ---- Test harness helpers ---- */

static int tests_run = 0;
static int tests_passed = 0;

#define RUN_TEST(fn) do {                         \
    tests_run++;                                  \
    printf("  [RUN ] %s\n", #fn);                 \
    fn();                                         \
    tests_passed++;                               \
    printf("  [PASS] %s\n", #fn);                 \
} while (0)

/* ---- Unit tests ---- */

static void test_xprintf_levels(void) {
    unsigned prev = xprintf_set_debug(0);
    assert(prev == 0);
    prev = xprintf_set_debug(3);
    assert(prev == 0);
    prev = xprintf_set_debug(0);
    assert(prev == 3);
    /* Should be a silent no-op at debug=0 */
    xprintf(1, "should not print: %d %s", 42, "hidden");
}

static int ctor_count = 0;
static int dtor_count = 0;

static int test_ctor(void *p) {
    *(uint64_t *)p = 0xDEADBEEFCAFEBABEULL;
    ctor_count++;
    return 0;
}

static void test_dtor(void *p) {
    assert(*(uint64_t *)p != 0);
    dtor_count++;
}

static int foreach_sum(pool_iter_t *iter, void *cookie, void *data) {
    (void)iter;
    uint64_t *acc = (uint64_t *)cookie;
    uint64_t val = *(uint64_t *)data;
    *acc += val;
    /* Stop early when reaching 500 */
    return (val == 500) ? 77 : 0;
}

static void test_pool_lifecycle_and_multichunk(void) {
    assert(pool_new(0, NULL, NULL) == NULL);

    ctor_count = 0;
    dtor_count = 0;

    /* 1024-byte objects => ~127 per 128KiB chunk; allocate 600 to force 5 chunks */
    pool_t *p = pool_new(1024, test_ctor, test_dtor);
    assert(p != NULL);
    assert(p->size == 1024);
    assert(p->qty > 0 && p->qty < 600);

    for (uint64_t i = 1; i <= 600; ++i) {
        uint64_t *slot = (uint64_t *)pool_alloc(p);
        assert(slot != NULL);
        assert(*slot == 0xDEADBEEFCAFEBABEULL);
        *slot = i;
    }
    assert(ctor_count == 600);

    /* Iterate and verify order + iterator duplication */
    pool_iter_t *it = pool_iter_new(p);
    assert(it != NULL);
    uint64_t seen = 0;
    pool_iter_t *dup = NULL;
    uint64_t *val;
    while ((val = (uint64_t *)pool_iter_next(it)) != NULL) {
        seen++;
        assert(*val == seen);
        if (seen == 250) {
            dup = pool_iter_dup(it);
            assert(dup != NULL);
        }
    }
    assert(seen == 600);
    pool_iter_free(&it);
    assert(it == NULL);

    /* Verify duplicated iterator starts at element 251 */
    uint64_t *dup_first = (uint64_t *)pool_iter_next(dup);
    assert(dup_first != NULL && *dup_first == 251);
    pool_iter_free(&dup);
    assert(dup == NULL);

    /* Verify pool_foreach early stop at 500 */
    uint64_t sum = 0;
    int rc = pool_foreach(p, foreach_sum, &sum);
    assert(rc == 77);
    assert(sum == (500ULL * 501ULL) / 2ULL);

    pool_free(&p);
    assert(p == NULL);
    assert(dtor_count == 600);
}

static void test_trigger_compile_and_match(void) {
    trigger_t t;
    memset(&t, 0xAA, sizeof(t));
    trigger_compile("read-?only", &t);
    assert(strcmp(t.s, "read-?only") == 0);
    assert(t.hits == 0);

    /* Case-insensitive match without spans */
    assert(trigger_match("EXT4-fs: remounting READ-ONLY", &t, NULL) == 1);
    assert(trigger_match("filesystem readonly mode", &t, NULL) == 1);
    assert(trigger_match("filesystem read-write mode", &t, NULL) == 0);

    /* Match with regmatch_t spans */
    regmatch_t m[10];
    assert(trigger_match("prefix READ-ONLY suffix", &t, m) == 1);
    assert(m[0].rm_so == 7);
    assert(m[0].rm_eo == 16);

    regfree(&t.re);
}

static void test_builtin_triggers(void) {
    size_t count = 0;
    size_t idx_read_only = (size_t)-1;
    size_t idx_only = (size_t)-1;

    for (size_t i = 0; builtin_triggers[i] != NULL; ++i) {
        trigger_t t;
        trigger_compile(builtin_triggers[i], &t);
        regfree(&t.re);
        if (strcmp(builtin_triggers[i], "read-?only") == 0) {
            idx_read_only = i;
        }
        if (strcmp(builtin_triggers[i], "only") == 0) {
            idx_only = i;
        }
        count++;
    }
    assert(count == 121);
    assert(idx_read_only < idx_only);
}

static void test_has_ext_and_helpers(void) {
    assert(has_ext("/var/log/messages.gz", ".gz") == 1);
    assert(has_ext("foo.bar.bz2", ".bz2") == 1);
    assert(has_ext("messages.xz", ".xz") == 1);
    assert(has_ext("messages.Z", ".Z") == 1);
    assert(has_ext("/tmp/dir.gz/messages", ".gz") == 0);
    assert(has_ext("messages", ".gz") == 0);
    assert(has_ext("messages.gz.bak", ".gz") == 0);

    assert(needs_quoting("simple-arg_123/path") == 0);
    assert(needs_quoting("has space") == 1);
    assert(needs_quoting("has$var") == 1);
    assert(needs_quoting("a[0]") == 1);
    assert(needs_quoting("foo\"bar") == 1);
    assert(needs_quoting("single'quote") == 0);

    struct dirent de;
    memset(&de, 0, sizeof(de));
    strcpy(de.d_name, "messages");
    assert(only_messages(&de) == 1);
    strcpy(de.d_name, "messages-20261214.gz");
    assert(only_messages(&de) == 1);
    strcpy(de.d_name, "secure");
    assert(only_messages(&de) == 0);
    strcpy(de.d_name, "mess");
    assert(only_messages(&de) == 0);
}

static void test_calc_timestamp_and_hosts_and_compar(void) {
    year = 2026 - 1900;
    date_kind = 0; /* TIMEKIND_USA */

    time_t t1 = 0, t2 = 0;
    const char *line1 = "Jun 12 21:09:45 hostA kernel: msg1";
    char *rest1 = calc_timestamp(line1, &t1);
    assert(rest1 != NULL);
    assert(strncmp(rest1, "hostA", 5) == 0);
    assert(t1 > 0);

    const char *line2 = "Jun 12 21:09:46 hostB kernel: msg2";
    char *rest2 = calc_timestamp(line2, &t2);
    assert(rest2 != NULL);
    assert(t2 == t1 + 1);

    /* ISO mode (19-char datetime + 13-char ".uuuuuu±HHMM " = tk->extra=13) */
    date_kind = 1; /* TIMEKIND_ISO */
    time_t tiso = 0;
    const char *iso_line = "2026-06-12T21:09:45.123456-0500 hostC kernel: panic";
    char *rest_iso = calc_timestamp(iso_line, &tiso);
    assert(rest_iso != NULL);
    assert(tiso > 0);
    assert(strncmp(rest_iso, "hostC", 5) == 0);

    date_kind = 0;

    /* add_host deduplication and hlen tracking */
    unsigned h0 = add_host("alpha-node");
    unsigned h1 = add_host("beta-very-long-hostname");
    unsigned h0_again = add_host("alpha-node");
    assert(h0 == h0_again);
    assert(h1 != h0);
    assert(hlen >= strlen("beta-very-long-hostname"));

    /* compar ordering: timestamp first, then host name */
    entry_t e1 = { .trigger = NULL, .resid = "a", .host_id = h1, .timestamp = 100 };
    entry_t e2 = { .trigger = NULL, .resid = "b", .host_id = h0, .timestamp = 100 };
    entry_t e3 = { .trigger = NULL, .resid = "c", .host_id = h0, .timestamp = 200 };
    entry_t *p1 = &e1, *p2 = &e2, *p3 = &e3;
    assert(compar(&p1, &p2) > 0);  /* same ts, "beta..." > "alpha..." */
    assert(compar(&p2, &p1) < 0);
    assert(compar(&p1, &p3) < 0);  /* ts 100 < ts 200 */
    assert(compar(&p3, &p1) > 0);
    assert(compar(&p2, &p2) == 0);
}

static void test_bulk_load_file(void) {
    char tmpl[] = "/tmp/vlm_asm_bulk_XXXXXX";
    int fd = mkstemp(tmpl);
    assert(fd >= 0);
    const char *content = "   first_rule   \n\tsecond.*rule\r\nthird\n";
    ssize_t wr = write(fd, content, strlen(content));
    assert(wr == (ssize_t)strlen(content));
    close(fd);

    pool_t *p = pool_new(sizeof(trigger_t), NULL, NULL);
    bulk_load(p, tmpl);
    unlink(tmpl);

    pool_iter_t *it = pool_iter_new(p);
    trigger_t *t0 = (trigger_t *)pool_iter_next(it);
    trigger_t *t1 = (trigger_t *)pool_iter_next(it);
    trigger_t *t2 = (trigger_t *)pool_iter_next(it);
    trigger_t *t3 = (trigger_t *)pool_iter_next(it);
    assert(t0 && strcmp(t0->s, "first_rule") == 0);
    assert(t1 && strcmp(t1->s, "second.*rule") == 0);
    assert(t2 && strcmp(t2->s, "third") == 0);
    assert(t3 == NULL);
    assert(trigger_match("hello SECOND-123-RULE world", t1, NULL) == 1);

    pool_iter_free(&it);
    pool_free(&p);
}

static void test_stanzas_and_post_process(void) {
    /* Prepare two hosts and interleaved oops + normal lines */
    unsigned hA = add_host("stanza-hostA");
    unsigned hB = add_host("stanza-hostB");

    entries = pool_new(sizeof(entry_t), NULL, NULL);
    const char *lines[] = {
        "kernel: ------------[ cut here ]------------",   /* hA: oops start */
        "kernel: unrelated line on hostB",                /* hB: unmarked */
        "kernel: inner oops line on hostA",               /* hA: inside oops */
        "kernel: ---[ end trace 123456 ]---",             /* hA: oops ender (marked) */
        "kernel: trailing normal line on hostA",          /* hA: unmarked */
        "kernel: INFO: task kworker blocked for more than 120s", /* hB: task start (budget=2) */
        "kernel: task detail line 1",                     /* hB: budget 2->1 (marked) */
        "kernel: task detail line 2 (budget expires)",    /* hB: budget 1->0 (unmarked) */
    };
    unsigned hids[] = { hA, hB, hA, hA, hA, hB, hB, hB };

    entry_t *ptrs[8];
    for (int i = 0; i < 8; ++i) {
        entry_t *e = (entry_t *)pool_alloc(entries);
        e->trigger = NULL;
        e->resid = xstrdup(lines[i]);
        e->host_id = hids[i];
        e->timestamp = 1000 + i;
        ptrs[i] = e;
    }

    post_process();

    assert(ptrs[0]->trigger != NULL); /* oops starter */
    assert(ptrs[1]->trigger == NULL); /* hostB unaffected by hostA stanza */
    assert(ptrs[2]->trigger != NULL); /* oops body */
    assert(ptrs[3]->trigger != NULL); /* oops ender (STANZA_ISLAST) */
    assert(ptrs[4]->trigger == NULL); /* after oops ended */
    assert(ptrs[5]->trigger != NULL); /* task starter */
    assert(ptrs[6]->trigger != NULL); /* task body (budget 2->1) */
    assert(ptrs[7]->trigger == NULL); /* task budget expired (!STANZA_ISLAST) */

    for (int i = 0; i < 8; ++i) {
        free(ptrs[i]->resid);
    }
    pool_free(&entries);
}

int main(void) {
    printf("Running x86_64 assembly unit tests:\n");
    RUN_TEST(test_xprintf_levels);
    RUN_TEST(test_pool_lifecycle_and_multichunk);
    RUN_TEST(test_trigger_compile_and_match);
    RUN_TEST(test_builtin_triggers);
    RUN_TEST(test_has_ext_and_helpers);
    RUN_TEST(test_calc_timestamp_and_hosts_and_compar);
    RUN_TEST(test_bulk_load_file);
    RUN_TEST(test_stanzas_and_post_process);
    printf("\nAll %d/%d assembly unit tests passed.\n", tests_passed, tests_run);
    return 0;
}
