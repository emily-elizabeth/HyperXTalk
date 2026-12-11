script "CoreEngineWorkers"
/*
Copyright (C) 2026 HyperXTalk contributors

This file is part of LiveCode.

LiveCode is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

LiveCode is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with LiveCode.  If not see <http://www.gnu.org/licenses/>.  */

/*
Regression tests for workers (create worker / dispatch to worker /
dispatch to caller) running at the same time as the main script.

Replies from a worker are delivered to the default stack that was current
when the worker was called, and that is not necessarily the stack that holds
this test script.  So every test makes a small stack of its own, whose script
receives the replies, and makes it the default stack until the test is over.
State shared between the test and that stack's script is kept in globals.
Every wait gives up after 10 seconds, so a hang fails a test instead of
stalling the suite.
*/

global gHxtDoneA, gHxtDoneB, gHxtInner, gHxtFront, gHxtCard, gHxtCtx
global gHxtCounter

local sSavedStack, sCounter

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------

-- Scripts below are written with ` where a double quote is needed.
function _WorkerQuote pScript
   replace "`" with quote in pScript
   return pScript
end _WorkerQuote

function _WorkerNewName
   add 1 to sCounter
   return "hxtTestWorker" & sCounter & "x" & the milliseconds
end _WorkerNewName

-- The script of the stack that receives replies.  hxtDoneA / hxtDoneB just
-- record that the reply arrived; hxtDoneA also records the execution contexts.
function _WorkerStackScript
   return "global gHxtDoneA, gHxtDoneB, gHxtCtx" & return & \
         "on hxtDoneA" & return & \
         "   put the executionContexts into gHxtCtx" & return & \
         "   put true into gHxtDoneA" & return & \
         "end hxtDoneA" & return & \
         "on hxtDoneB" & return & \
         "   put true into gHxtDoneB" & return & \
         "end hxtDoneB" & return
end _WorkerStackScript

on _WorkerBegin pStackScript
   put the defaultStack into sSavedStack
   create stack "HxtWorkerTest"
   set the script of stack "HxtWorkerTest" to _WorkerQuote(pStackScript)
   set the defaultStack to "HxtWorkerTest"
   put false into gHxtDoneA
   put false into gHxtDoneB
   put false into gHxtInner
   put empty into gHxtCard
   put empty into gHxtCtx
end _WorkerBegin

on _WorkerEnd
   set the defaultStack to sSavedStack
   delete stack "HxtWorkerTest"
end _WorkerEnd

-- Make a worker from a script held in a string.
on _WorkerCreate pName, pScript
   local tPath
   put specialFolderPath("temporary") & "/" & pName & ".txt" into tPath
   put _WorkerQuote(pScript) into url ("file:" & tPath)
   create worker pName from tPath
   delete file tPath
end _WorkerCreate

on _WorkerWait pWhich
   local tGiveUp
   put the milliseconds + 10000 into tGiveUp
   repeat until the milliseconds > tGiveUp
      if pWhich is "A" and gHxtDoneA is true then exit repeat
      if pWhich is "B" and gHxtDoneB is true then exit repeat
      wait 5 milliseconds with messages
   end repeat
end _WorkerWait

----------------------------------------------------------------
-- Tests
----------------------------------------------------------------

on TestWorkerReply
   local tWorker
   put _WorkerNewName() into tWorker

   _WorkerBegin _WorkerStackScript()
   _WorkerCreate tWorker, "on ping" & return & \
         "dispatch `hxtDoneA` to caller" & return & "end ping"

   dispatch "ping" to worker tWorker
   _WorkerWait "A"

   TestAssert "worker reply is delivered to the calling stack", gHxtDoneA is true

   delete worker tWorker
   _WorkerEnd
end TestWorkerReply

-- A reply handler that itself calls another worker and waits for its reply
-- with 'wait with messages'.  The second reply has to be delivered while the
-- first reply handler is still on the stack.
on TestWorkerReplyWhileWaiting
   local tWorkerA, tWorkerB, tScript
   put _WorkerNewName() into tWorkerA
   put _WorkerNewName() into tWorkerB

   put "global gHxtDoneA, gHxtDoneB, gHxtInner" & return & \
         "on hxtDoneA" & return & \
         "   put true into gHxtDoneA" & return & \
         "   dispatch `ping` to worker `" & tWorkerB & "`" & return & \
         "   local tGiveUp" & return & \
         "   put the milliseconds + 10000 into tGiveUp" & return & \
         "   repeat until gHxtDoneB is true or the milliseconds > tGiveUp" & return & \
         "      wait 5 milliseconds with messages" & return & \
         "   end repeat" & return & \
         "   put gHxtDoneB into gHxtInner" & return & \
         "end hxtDoneA" & return & \
         "on hxtDoneB" & return & \
         "   put true into gHxtDoneB" & return & \
         "end hxtDoneB" & return into tScript

   _WorkerBegin tScript
   _WorkerCreate tWorkerA, "on ping" & return & \
         "dispatch `hxtDoneA` to caller" & return & "end ping"
   _WorkerCreate tWorkerB, "on ping" & return & \
         "dispatch `hxtDoneB` to caller" & return & "end ping"

   dispatch "ping" to worker tWorkerA
   _WorkerWait "A"
   _WorkerWait "B"

   TestAssert "second worker reply is delivered while the first reply handler waits", \
         gHxtInner is true
   TestAssert "both replies arrive", gHxtDoneA is true and gHxtDoneB is true

   delete worker tWorkerA
   delete worker tWorkerB
   _WorkerEnd
end TestWorkerReplyWhileWaiting

-- A frontscript is main-thread glue (the IDE inserts several), so it must not
-- run for a message that is handled on a worker thread.
on TestWorkerFrontscriptDoesNotRun
   TestSkipIf "environment", "server"

   local tWorker
   put _WorkerNewName() into tWorker

   _WorkerBegin _WorkerStackScript()
   create button "hxtFront"
   set the script of button "hxtFront" to _WorkerQuote( \
         "global gHxtFront" & return & \
         "on hxtWork" & return & \
         "   put `yes` into gHxtFront" & return & \
         "   pass hxtWork" & return & \
         "end hxtWork")
   put "no" into gHxtFront
   insert the script of button "hxtFront" into front

   _WorkerCreate tWorker, "on hxtWork" & return & \
         "dispatch `hxtDoneA` to caller" & return & "end hxtWork"
   dispatch "hxtWork" to worker tWorker
   _WorkerWait "A"

   remove the script of button "hxtFront" from front

   TestAssert "worker replied", gHxtDoneA is true
   TestAssert "frontscript did not run on the worker thread", gHxtFront is "no"

   delete worker tWorker
   _WorkerEnd
end TestWorkerFrontscriptDoesNotRun

-- 'dispatch to caller' goes through the normal message path of the calling
-- stack, so the current card sees it before the stack does.
on TestWorkerReplyReachesCardFirst
   TestSkipIf "environment", "server"

   local tWorker
   put _WorkerNewName() into tWorker

   _WorkerBegin _WorkerStackScript()
   set the script of card 1 of stack "HxtWorkerTest" to _WorkerQuote( \
         "global gHxtCard" & return & \
         "on hxtDoneA" & return & \
         "   put `card` into gHxtCard" & return & \
         "   pass hxtDoneA" & return & \
         "end hxtDoneA")

   _WorkerCreate tWorker, "on ping" & return & \
         "dispatch `hxtDoneA` to caller" & return & "end ping"
   dispatch "ping" to worker tWorker
   _WorkerWait "A"

   TestAssert "card script handled the worker reply", gHxtCard is "card"
   TestAssert "reply continued up to the stack script", gHxtDoneA is true

   delete worker tWorker
   _WorkerEnd
end TestWorkerReplyReachesCardFirst

-- The execution contexts inside a handler run for a worker reply must be
-- sane: they name the handler, and reading them must not crash.
on TestWorkerReplyExecutionContexts
   local tWorker
   put _WorkerNewName() into tWorker

   _WorkerBegin _WorkerStackScript()
   _WorkerCreate tWorker, "on ping" & return & \
         "dispatch `hxtDoneA` to caller" & return & "end ping"
   dispatch "ping" to worker tWorker
   _WorkerWait "A"

   TestAssert "execution contexts name the reply handler", gHxtCtx contains "hxtDoneA"

   delete worker tWorker
   _WorkerEnd
end TestWorkerReplyExecutionContexts

-- A global written by a worker is the same global the main script sees, and a
-- worker may be the first to declare a global.
on TestWorkerSharesGlobals
   local tWorker
   put _WorkerNewName() into tWorker

   _WorkerBegin _WorkerStackScript()
   _WorkerCreate tWorker, "global gHxtWorkerMadeThis" & return & \
         "on setIt" & return & \
         "   put `from the worker` into gHxtWorkerMadeThis" & return & \
         "   dispatch `hxtDoneA` to caller" & return & "end setIt"

   dispatch "setIt" to worker tWorker
   _WorkerWait "A"

   -- Declared only now, after the worker has already created it.
   global gHxtWorkerMadeThis
   TestAssert "main script sees a global created and set by a worker", \
         gHxtWorkerMadeThis is "from the worker"

   delete worker tWorker
   _WorkerEnd
end TestWorkerSharesGlobals

-- The main script and a worker updating the same global at the same time must
-- not crash or corrupt the value.  Updates may be lost, because 'add 1 to' a
-- global is a read followed by a write and is not atomic across threads, so
-- the final count is only required to be a sane number.
on TestWorkerGlobalUpdatesDoNotCrash
   local tWorker, tCount
   put _WorkerNewName() into tWorker
   put 5000 into tCount

   _WorkerBegin _WorkerStackScript()
   put 0 into gHxtCounter

   _WorkerCreate tWorker, "global gHxtCounter" & return & \
         "on bump" & return & \
         "   repeat " & tCount & " times" & return & \
         "      add 1 to gHxtCounter" & return & \
         "   end repeat" & return & \
         "   dispatch `hxtDoneA` to caller" & return & "end bump"

   dispatch "bump" to worker tWorker
   repeat tCount times
      add 1 to gHxtCounter
   end repeat
   _WorkerWait "A"

   TestAssert "worker finished while the main script updated the same global", \
         gHxtDoneA is true
   TestAssert "global holds a sane count after concurrent updates", \
         gHxtCounter is a number and gHxtCounter >= 1 and gHxtCounter <= 2 * tCount

   delete worker tWorker
   _WorkerEnd
end TestWorkerGlobalUpdatesDoNotCrash
