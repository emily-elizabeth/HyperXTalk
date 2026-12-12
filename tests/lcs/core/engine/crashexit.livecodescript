script "CoreEngineCrashExit"
/*
Copyright (C) 2026 OXT-Beyond contributors.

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

/*
How a Linux engine with no UI ends on a signal (handle_signal, dsklnx.cpp).
A crash (SIGSEGV, SIGBUS, SIGILL, or SIGABRT, which abort() raises) used to
end it with exit(), which runs the C++ destructors and the atexit
handlers. After a crash in malloc or free they wait forever for the heap's
lock the crash left held, so the engine hung instead of ending: every
heap-corruption crash found by fuzzing HyperCard import did, and the test
runner then waited out its time limit. A crash now ends it with _exit(),
which runs none of them. A request to end (SIGINT, SIGTERM) ends it as it
always has.

What a person or a script can see is the same either way: the message, the
exit status, and the output the engine had buffered, which is still
written. TestCrashEndsAsBefore holds that; it passes with an engine from
before the change too. TestCrashRunsNoExitHandlers holds which exit
handlers run, with lcs-input-files/crash-exit/exit_handler_marker.c built
here with the C compiler and preloaded: it writes a line when they run.

_crashexit.livecodescript runs in an engine of its own, with -ui, and has
the shell send that engine the signal.
*/

private command _RequireLinuxEngine
   TestSkipIfNot "platform", "Linux"
   TestSkipIfNot "shell"
   if the environment is "server" then
      throw "SKIP test runs a stack with -ui, which the server engine does not"
   end if
   if shell("command -v timeout") is empty then
      throw "SKIP test needs timeout (coreutils) to stop an engine that hangs"
   end if
end _RequireLinuxEngine

-- Runs _crashexit.livecodescript in an engine of its own, with -ui, which
-- has the shell send it pSignal (SEGV, ABRT, INT or TERM), with pPreload,
-- if any, preloaded. Returns the engine's exit status on line 1 and then
-- what it wrote to stdout and stderr. An engine that has not ended after
-- a minute is stopped: its status is then timeout's, 124 (or 137).
private function _RunSignal pSignal, pPreload
   local tEnginePath, tStack, tCommand, tOutput, tStatus
   set the itemDelimiter to ":"
   -- The address is <host>:<engine path>
   put item 2 to -1 of the address into tEnginePath
   put the effective filename of me into tStack
   set the itemDelimiter to slash
   put "_crashexit.livecodescript" into item -1 of tStack

   put "timeout -k 5 60" into tCommand
   if pPreload is not empty then
      put " env LD_PRELOAD=" & quote & pPreload & quote after tCommand
   end if
   put format(" \"%s\" -ui \"%s\" %s", tEnginePath, tStack, pSignal) after tCommand
   put shell(tCommand) into tOutput
   put the result into tStatus
   if tStatus is empty then
      put 0 into tStatus
   end if
   TestDiagnostic "SIG" & pSignal & ": status" && tStatus & "," && \
         "output:" && tOutput
   return tStatus & return & tOutput
end _RunSignal

-- Builds exit_handler_marker.c into a library in the temporary folder:
-- its path, or empty when there is no C compiler to build it with.
private function _BuildMarker
   local tSource, tLibrary, tOutput
   put TestGetInputFile("crash-exit/exit_handler_marker.c") into tSource
   put specialFolderPath("temporary") & "/oxt-exit-handler-marker-" & \
         the processID & ".so" into tLibrary
   if shell("command -v cc") is empty then
      return empty
   end if
   put shell(format("cc -shared -fPIC -o \"%s\" \"%s\"", tLibrary, tSource)) into tOutput
   if the result is not empty or there is not a file tLibrary then
      TestDiagnostic "cc could not build the marker:" && tOutput
      return empty
   end if
   return tLibrary
end _BuildMarker

on TestCrashEndsAsBefore
   _RequireLinuxEngine

   local tResult
   put _RunSignal("SEGV") into tResult
   TestAssert "SIGSEGV: the engine ends with status 255", line 1 of tResult is 255
   TestAssert "SIGSEGV: it says why on stderr", \
         tResult contains "exiting on signal 11"
   TestAssert "SIGSEGV: the output it had buffered is written", \
         tResult contains "written before the signal"
   TestAssert "SIGSEGV: nothing runs after the signal", \
         "went on after the signal" is not in tResult

   put _RunSignal("ABRT") into tResult
   TestAssert "SIGABRT: the engine ends with status 1", line 1 of tResult is 1
   TestAssert "SIGABRT: it says so on stderr", tResult contains "Got SIGIOT"
   TestAssert "SIGABRT: the output it had buffered is written", \
         tResult contains "written before the signal"
   TestAssert "SIGABRT: nothing runs after the signal", \
         "went on after the signal" is not in tResult
end TestCrashEndsAsBefore

on TestCrashRunsNoExitHandlers
   _RequireLinuxEngine

   local tMarker
   put _BuildMarker() into tMarker
   if tMarker is empty then
      TestSkip "the exit handlers after a crash", \
            "there is no C compiler (cc) to build the marker with"
      exit TestCrashRunsNoExitHandlers
   end if

   local tResult
   -- A crash: the exit handlers do not run
   put _RunSignal("SEGV", tMarker) into tResult
   TestAssert "SIGSEGV: the engine ends with status 255", line 1 of tResult is 255
   TestAssert "SIGSEGV: no exit handler runs", \
         "exit handlers ran" is not in tResult
   TestAssert "SIGSEGV: the output it had buffered is still written", \
         tResult contains "written before the signal"

   put _RunSignal("ABRT", tMarker) into tResult
   TestAssert "SIGABRT: the engine ends with status 1", line 1 of tResult is 1
   TestAssert "SIGABRT: no exit handler runs", \
         "exit handlers ran" is not in tResult
   TestAssert "SIGABRT: the output it had buffered is still written", \
         tResult contains "written before the signal"

   -- A request to end: they run, as they always have
   put _RunSignal("INT", tMarker) into tResult
   TestAssert "SIGINT: the engine ends with status 1", line 1 of tResult is 1
   TestAssert "SIGINT: the exit handlers run", tResult contains "exit handlers ran"

   put _RunSignal("TERM", tMarker) into tResult
   TestAssert "SIGTERM: the engine ends with status 255", line 1 of tResult is 255
   TestAssert "SIGTERM: it says why on stderr", \
         tResult contains "exiting on signal 15"
   TestAssert "SIGTERM: the exit handlers run", tResult contains "exit handlers ran"

   delete file tMarker
end TestCrashRunsNoExitHandlers
