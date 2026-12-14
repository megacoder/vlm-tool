#define _GNU_SOURCE
#include "decompress.h"

#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#ifdef HAVE_ZLIB
#include <zlib.h>
#endif

#define IO_BUF_SIZE (128u * 1024u)

typedef enum reader_kind_e {
	READER_FILE = 0,
	READER_STDIN = 1,
	READER_PROC = 2
#ifdef HAVE_ZLIB
	, READER_GZIP = 3
#endif
} reader_kind_t;

struct log_reader_s {
	reader_kind_t kind;
	FILE *fp;
	pid_t child_pid;
#ifdef HAVE_ZLIB
	gzFile gz;
	char *gz_buf;
	size_t gz_pos;
	size_t gz_len;
#endif
};

static int
has_ext(const char *fn, const char *ext)
{
	const char *bn = strrchr(fn, '/');
	bn = bn ? (bn + 1) : fn;
	const char *ep = strrchr(bn, '.');
	return (ep && strcmp(ep, ext) == 0);
}

/* Safe fork + execvp decompressor without invoking /bin/sh */
static log_reader_t *
open_exec_decompressor(const char *prog, int use_dashdash, const char *path)
{
	/* Verify file exists and is readable before spawning */
	if (access(path, R_OK) != 0) {
		return NULL;
	}

	int pfd[2];
	if (pipe(pfd) != 0) {
		return NULL;
	}

	pid_t pid = fork();
	if (pid < 0) {
		int saved = errno;
		close(pfd[0]);
		close(pfd[1]);
		errno = saved;
		return NULL;
	}

	if (pid == 0) {
		/* Child */
		close(pfd[0]);
		if (dup2(pfd[1], STDOUT_FILENO) < 0) {
			_exit(127);
		}
		close(pfd[1]);
		if (use_dashdash) {
			char *argv[4] = { (char *)prog, "--", (char *)path, NULL };
			execvp(prog, argv);
		} else {
			char *argv[3] = { (char *)prog, (char *)path, NULL };
			execvp(prog, argv);
		}
		_exit(127);
	}

	/* Parent */
	close(pfd[1]);
	FILE *fp = fdopen(pfd[0], "r");
	if (!fp) {
		int saved = errno;
		close(pfd[0]);
		waitpid(pid, NULL, 0);
		errno = saved;
		return NULL;
	}
	(void)setvbuf(fp, NULL, _IOFBF, IO_BUF_SIZE);

	log_reader_t *r = calloc(1, sizeof(*r));
	if (!r) {
		fclose(fp);
		waitpid(pid, NULL, 0);
		errno = ENOMEM;
		return NULL;
	}
	r->kind = READER_PROC;
	r->fp = fp;
	r->child_pid = pid;
	return r;
}

log_reader_t *
log_reader_open(const char *path)
{
	if (strcmp(path, "-") == 0) {
		log_reader_t *r = calloc(1, sizeof(*r));
		if (!r) {
			errno = ENOMEM;
			return NULL;
		}
		r->kind = READER_STDIN;
		r->fp = stdin;
		return r;
	}

	if (has_ext(path, ".gz")) {
#ifdef HAVE_ZLIB
		gzFile gz = gzopen(path, "rb");
		if (!gz) {
			return NULL;
		}
		(void)gzbuffer(gz, IO_BUF_SIZE);
		log_reader_t *r = calloc(1, sizeof(*r));
		if (!r) {
			gzclose(gz);
			errno = ENOMEM;
			return NULL;
		}
		r->kind = READER_GZIP;
		r->gz = gz;
		r->gz_buf = malloc(IO_BUF_SIZE);
		if (!r->gz_buf) {
			gzclose(gz);
			free(r);
			errno = ENOMEM;
			return NULL;
		}
		return r;
#else
		return open_exec_decompressor("zcat", 1, path);
#endif
	}

	if (has_ext(path, ".bz2")) {
		return open_exec_decompressor("bzcat", 1, path);
	}
	if (has_ext(path, ".xz")) {
		return open_exec_decompressor("xzcat", 1, path);
	}
	if (has_ext(path, ".Z")) {
		return open_exec_decompressor("zcat", 0, path);
	}

	FILE *fp = fopen(path, "r");
	if (!fp) {
		return NULL;
	}
	(void)posix_fadvise(fileno(fp), 0, 0, POSIX_FADV_SEQUENTIAL);
	(void)setvbuf(fp, NULL, _IOFBF, IO_BUF_SIZE);

	log_reader_t *r = calloc(1, sizeof(*r));
	if (!r) {
		int saved = errno;
		fclose(fp);
		errno = saved;
		return NULL;
	}
	r->kind = READER_FILE;
	r->fp = fp;
	return r;
}

#ifdef HAVE_ZLIB
static ssize_t
gz_getline_buffered(log_reader_t *r, char **buf, size_t *cap)
{
	if (!*buf || *cap == 0) {
		*cap = 4096;
		*buf = malloc(*cap);
		if (!*buf) {
			return -1;
		}
	}

	size_t out_len = 0;
	for (;;) {
		if (r->gz_pos >= r->gz_len) {
			int n = gzread(r->gz, r->gz_buf, IO_BUF_SIZE);
			if (n <= 0) {
				if (out_len == 0) {
					return -1;
				}
				(*buf)[out_len] = '\0';
				return (ssize_t)out_len;
			}
			r->gz_pos = 0;
			r->gz_len = (size_t)n;
		}

		const char *start = r->gz_buf + r->gz_pos;
		size_t avail = r->gz_len - r->gz_pos;
		const char *nl = memchr(start, '\n', avail);
		size_t chunk = nl ? (size_t)(nl - start) : avail;

		if (out_len + chunk + 2 > *cap) {
			size_t new_cap = *cap * 2;
			while (new_cap < out_len + chunk + 2) {
				new_cap *= 2;
			}
			char *nb = realloc(*buf, new_cap);
			if (!nb) {
				return -1;
			}
			*buf = nb;
			*cap = new_cap;
		}

		memcpy(*buf + out_len, start, chunk);
		out_len += chunk;
		r->gz_pos += chunk + (nl ? 1 : 0);

		if (nl) {
			(*buf)[out_len] = '\0';
			return (ssize_t)out_len;
		}
	}
}
#endif

ssize_t
log_reader_getline(log_reader_t *r, char **buf, size_t *cap)
{
	ssize_t n;
#ifdef HAVE_ZLIB
	if (r->kind == READER_GZIP) {
		n = gz_getline_buffered(r, buf, cap);
		if (n < 0) {
			return -1;
		}
	} else
#endif
	{
		n = getline(buf, cap, r->fp);
		if (n < 0) {
			return -1;
		}
	}

	/* Strip trailing whitespace/newlines cleanly */
	while (n > 0) {
		unsigned char c = (unsigned char)(*buf)[n - 1];
		if (c == '\n' || c == '\r' || c == ' ' || c == '\t' || c == '\v' || c == '\f') {
			(*buf)[--n] = '\0';
		} else {
			break;
		}
	}
	return n;
}

int
log_reader_close(log_reader_t *r)
{
	int rc = 0;
	if (!r) {
		return 0;
	}
	switch (r->kind) {
	case READER_STDIN:
		break;
	case READER_FILE:
		if (fclose(r->fp) != 0) {
			rc = -1;
		}
		break;
	case READER_PROC: {
		int f_rc = fclose(r->fp);
		int status = 0;
		while (waitpid(r->child_pid, &status, 0) < 0 && errno == EINTR) {
		}
		if (f_rc != 0 || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
			rc = -1;
		}
		break;
	}
#ifdef HAVE_ZLIB
	case READER_GZIP:
		free(r->gz_buf);
		if (gzclose(r->gz) != Z_OK) {
			rc = -1;
		}
		break;
#endif
	}
	free(r);
	return rc;
}
