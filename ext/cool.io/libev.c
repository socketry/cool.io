/*
 * Copyright (C) 2007 Tony Arcieri
 * You may redistribute this under the terms of the Ruby license.
 * See LICENSE for details
 */

/* ruby.h includes winsock2.h, which defaults to 64. Sockets beyond that are
 * silently never watched. RubyInstaller stopped setting it in Ruby 3.4. */
#if defined(_WIN32) && !defined(FD_SETSIZE)
# define FD_SETSIZE 2048
#endif

#include "ev_wrap.h"
#include "../libev/ev.c"

/* Cool.io creates independent loops with ev_loop_new. The default loop and
 * signal and child watchers use process-wide state and are not exposed here.
 *
 * Probe clock support once at extension load, before Ractors create loops.
 * If a probe fails, libev uses its fallback clock for the life of the process.
 * libev_clock_init.diff removes the per-loop probe from the vendored source.
 * Keep this after ev.c so its clock flags can stay private. */
void coolio_init_clocks(void)
{
#if EV_USE_REALTIME || EV_USE_MONOTONIC
  struct timespec ts;
#endif
#if EV_USE_REALTIME
  have_realtime = !clock_gettime(CLOCK_REALTIME, &ts);
#endif
#if EV_USE_MONOTONIC
  have_monotonic = !clock_gettime(CLOCK_MONOTONIC, &ts);
#endif
}

int coolio_libev_secure_mode(void)
{
  return enable_secure();
}
