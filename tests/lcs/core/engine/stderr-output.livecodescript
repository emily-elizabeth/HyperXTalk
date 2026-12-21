script "CoreEngineStderrOutput"
/*
Copyright (C) 2026 HyperXTalk contributors.

This file is part of HyperXTalk.

HyperXTalk is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

HyperXTalk is distributed in the hope that it will be useful, but WITHOUT
ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with HyperXTalk.  If not see <http://www.gnu.org/licenses/>.  */

/*
What a Linux engine writes to its standard error must reach it, whether or
not a browser was ever made. libbrowser's filter of GTK's warnings
(libbrowser_webkitgtk.cpp) used to send stderr into a pipe from the moment
the engine started, and only a browser's runloop action read that pipe: an
engine that made no browser lost everything it wrote there, a script's
"write ... to stderr" and the "exiting on signal" message of a crash
included, and once 64 KiB were in the pipe every later write failed.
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

-- Runs _stderr-output.livecodescript in an engine of its own, with -ui,
-- and returns what it wrote to its standard error alone (its standard
-- output goes to /dev/null).
private function _StderrOfAnEngine
   local tEnginePath, tStack, tCommand
   set the itemDelimiter to ":"
   -- The address is <host>:<engine path>
   put item 2 to -1 of the address into tEnginePath
   put the effective filename of me into tStack
   set the itemDelimiter to slash
   put "_stderr-output.livecodescript" into item -1 of tStack
   put format("timeout -k 5 60 \"%s\" -ui \"%s\" 2>&1 >/dev/null", \
         tEnginePath, tStack) into tCommand
   return shell(tCommand)
end _StderrOfAnEngine

on TestWriteToStderrReachesStderr
   _RequireLinuxEngine
   local tOutput
   put _StderrOfAnEngine() into tOutput
   TestDiagnostic "stderr:" && the number of chars of tOutput && "chars"
   TestAssert "a write to stderr reaches stderr", \
         tOutput contains "written to stderr"
   TestAssert "a write to stdout does not", \
         "written to stdout" is not in tOutput
   TestAssert "more than a pipe holds arrives whole", \
         tOutput contains "end of 70000 bytes"
end TestWriteToStderrReachesStderr
