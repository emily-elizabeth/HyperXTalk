script "_crashExit"
/*
Run by crashexit.livecodescript in an engine of its own, with -ui. It
writes a line to its standard output, which the engine keeps in its buffer
(the output is a pipe), and then has the shell send the engine the signal
its argument names: SEGV (as a crash would), ABRT (as abort() would), INT
or TERM (a request to end). The engine must end on it: nothing after the
shell runs.
*/

on startup
   local tSignal
   put "SEGV" into tSignal
   -- (the commandArguments is an array: its elements are the arguments)
   repeat for each element tArgument in the commandArguments
      if tArgument is among the items of "ABRT,INT,TERM" then
         put tArgument into tSignal
      end if
   end repeat
   write "written before the signal" & return to stdout
   get shell("kill -s" && tSignal && the processID)
   write "the engine went on after the signal" & return to stdout
   quit 0
end startup
