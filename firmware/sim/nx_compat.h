/* Simulator only (MinGW): the POSIX calls the NOCTIS UI uses on the board. */
#pragma once
#ifdef _WIN32
#include <stdlib.h>
#include <time.h>
static inline struct tm *nx_localtime_r(const time_t *t, struct tm *out) { return localtime_s(out, t) ? NULL : out; }
#define localtime_r nx_localtime_r
static inline int nx_setenv(const char *k, const char *v, int o) { (void)o; return _putenv_s(k, v); }
#define setenv nx_setenv
#endif
