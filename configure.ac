#                                               -*- Autoconf -*-
# Process this file with autoconf to produce a configure script.

AC_PREREQ([2.4])
AC_INIT([vlm-tool], [2.3.0], [Oldest.Software.Guy@gmail.com])
AC_CONFIG_SRCDIR([src/gcc-compat.h])

AM_INIT_AUTOMAKE([ 1.12 -Wall -Werror ])

# Checks for programs.
AC_PROG_CC
AC_PROG_INSTALL

# Checks for libraries.
AC_CHECK_LIB([pthread], [pthread_create])
AC_CHECK_LIB([z], [gzopen], [
	AC_DEFINE([HAVE_ZLIB], [1], [Define if zlib is available])
	LIBS="-lz $LIBS"
])

# Checks for header files.
AC_CONFIG_HEADERS([config.h])
AC_CHECK_HEADERS([limits.h stdlib.h string.h unistd.h pthread.h zlib.h])

# Checks for typedefs, structures, and compiler characteristics.
AC_TYPE_SIZE_T

# Checks for library functions.
AC_FUNC_MKTIME
AC_FUNC_REALLOC
AC_CHECK_FUNCS([getline memset regcomp strdup strrchr strtol strtoul])

AC_CONFIG_FILES([
	 Makefile
	 src/Makefile
	 src/vlm-tool.1
	 vlm-tool.spec
])
AC_OUTPUT
