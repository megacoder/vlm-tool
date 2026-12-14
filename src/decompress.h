#ifndef VLM_DECOMPRESS_H
#define VLM_DECOMPRESS_H

#include <stddef.h>
#include <stdio.h>
#include <sys/types.h>

typedef struct log_reader_s log_reader_t;

/*
 * Open a log file (plain, .gz, .bz2, .xz, .Z, or "-" for stdin).
 * Uses in-process zlib (if HAVE_ZLIB) and safe fork/execvp (no shell!)
 * for external decompressors.
 * Returns NULL on failure (with errno set).
 */
log_reader_t *log_reader_open(const char *path);

/*
 * Read next line into dynamically grown buffer (*buf, *cap).
 * Strips trailing '\n' / '\r' and NUL-terminates.
 * Returns line length (>= 0), or -1 on EOF / error.
 */
ssize_t log_reader_getline(log_reader_t *r, char **buf, size_t *cap);

/* Close reader and release resources. Returns 0 on success, -1 on error. */
int log_reader_close(log_reader_t *r);

#endif /* VLM_DECOMPRESS_H */
