/* Copyright (C) 2026 OXT-Beyond contributors.

This file is part of OXT-Beyond.

OXT-Beyond is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

OXT-Beyond is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with OXT-Beyond.  If not see <http://www.gnu.org/licenses/>.  */

/* Built and preloaded into an engine (LD_PRELOAD) by
   tests/lcs/core/engine/crashexit.livecodescript, on Linux: it writes
   "exit handlers ran" to stderr when the engine's exit handlers run, so
   the test can tell how the engine ended. After a crash they must not run
   (the engine ends with _exit()): after a crash in malloc or free, an exit
   handler or C++ destructor that frees memory waits forever for the heap's
   lock the crash left held. When the engine is asked to end (SIGINT,
   SIGTERM, quit) they run, as they always have.

   It takes LD_PRELOAD out of the environment at once, so that the
   programs the engine starts (the shell) do not load it too. */

#include <stdlib.h>
#include <unistd.h>

static void report_exit_handlers(void)
{
    static const char k_marker[] = "exit handlers ran\n";
    if (write(2, k_marker, sizeof(k_marker) - 1) < 0)
        return;
}

__attribute__((constructor)) static void install_exit_handler(void)
{
    unsetenv("LD_PRELOAD");
    atexit(report_exit_handlers);
}
