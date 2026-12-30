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
