script "_stderrOutput"
/*
Run by stderr-output.livecodescript in an engine of its own, with -ui. It
writes a line to its standard output, a line to its standard error, then
more to standard error than a pipe holds (64 KiB) and a last line, and
quits.
*/

on startup
   local tLong
   write "written to stdout" & return to stdout
   write "written to stderr" & return to stderr
   repeat 70000 times
      put "x" after tLong
   end repeat
   write tLong & return & "end of 70000 bytes" & return to stderr
   quit 0
end startup
