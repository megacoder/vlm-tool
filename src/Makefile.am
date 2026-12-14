bin_PROGRAMS	= vlm-tool
man_MANS	= vlm-tool.1

vlm_tool_SOURCES=ac.c ac.h arena.c arena.h builtins.c builtins.h         \
         decompress.c decompress.h gcc-compat.h hosts.c hosts.h          \
         post-process.c post-process.h stanzas.c stanzas.h               \
         timeparse.c timeparse.h vlm-tool.c vlm-tool.h                   \
         x-funcs.h xprintf.c xprintf.h

AM_CFLAGS	=-std=gnu11 -O3 `getconf LFS_CFLAGS` -DVERSION=\"@VERSION@\" -I. -Wall -Wextra -Werror -g
AM_LDFLAGS	=`getconf LFS_LDFLAGS` -pthread -g

EXTRA_DIST=vlm-tool.1
