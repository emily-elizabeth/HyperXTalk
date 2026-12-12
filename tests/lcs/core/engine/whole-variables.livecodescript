script "CoreEngineWholeVariables"
/*
Copyright (C) 2026 OXT-Beyond contributors.

This file is part of OXT-Beyond.

OXT-Beyond is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

OXT-Beyond is distributed in the hope that it will be useful, but WITHOUT
ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with OXT-Beyond.  If not see <http://www.gnu.org/licenses/>.  */

/*
A variable read or written as a whole, with no chunk and no array key, now
skips the container and chunk machinery (MCVarref::eval_ctxt, set and
give_value, MCChunk::set; from HyperXTalk pull request #628), and a
variable that is neither an environment variable, the message box nor
watched no longer brings anything up to date when it is stored. These tests
hold each kind of variable to what it did before: locals, parameters by
value and by reference, globals, script locals (also through a behavior),
environment variables, the message box and "it".
*/

global gWholeGlobal
local sWholeLocal

private command _PutAll @xVar, pInto, pBefore, pAfter
   put pInto into xVar
   put pBefore before xVar
   put pAfter after xVar
end _PutAll

private function _ByValue pVar
   put "changed" into pVar
   put "!" after pVar
   put "<" before pVar
   return pVar
end _ByValue

on TestWholeLocal
   local tVar
   put "b" into tVar
   put "a" before tVar
   put "c" after tVar
   TestAssert "into, before, after a local", tVar is "abc"
   put 5 into tVar
   add 2 to tVar
   multiply tVar by 3
   TestAssert "arithmetic commands on a local", tVar is 21
   put tVar into tVar
   TestAssert "a local put into itself", tVar is 21
   put tVar & tVar after tVar
   TestAssert "a local put after itself", tVar is "212121"
   put empty into tVar
   TestAssert "empty into a local", tVar is empty
end TestWholeLocal

on TestWholeParameters
   local tVar
   _PutAll tVar, "m", "<", ">"
   TestAssert "into, before, after a reference parameter", tVar is "<m>"
   put "keep" into tVar
   TestAssert "a parameter by value", _ByValue(tVar) is "<changed!" and tVar is "keep"
end TestWholeParameters

on TestWholeGlobal
   put "g" into gWholeGlobal
   put "[" before gWholeGlobal
   put "]" after gWholeGlobal
   TestAssert "into, before, after a global", gWholeGlobal is "[g]"
   TestAssert "the global as another handler sees it", value("gWholeGlobal") is "[g]" or \
         _GlobalElsewhere() is "[g]"
end TestWholeGlobal

private function _GlobalElsewhere
   global gWholeGlobal
   return gWholeGlobal
end _GlobalElsewhere

on TestWholeScriptLocal
   put 1 into sWholeLocal
   put 0 before sWholeLocal
   put 2 after sWholeLocal
   TestAssert "into, before, after a script local", sWholeLocal is "012"
end TestWholeScriptLocal

on TestWholeScriptLocalOfBehavior
   local tStack
   put "WholeVarBehavior" & the milliseconds into tStack
   create invisible stack tStack
   set the defaultStack to tStack
   create button "Behavior"
   set the script of button "Behavior" to "local sCount" & return \
         & "on bump" & return & "put 1 after sCount" & return & "put sCount into field 1" & return & "end bump"
   create field "Out"
   create button "One"
   create button "Two"
   set the behavior of button "One" to the long id of button "Behavior"
   set the behavior of button "Two" to the long id of button "Behavior"
   send "bump" to button "One"
   send "bump" to button "One"
   send "bump" to button "Two"
   TestAssert "each object of a behavior has its own script locals", field "Out" is "1"
   send "bump" to button "One"
   TestAssert "and keeps them", field "Out" is "111"
   delete stack tStack
end TestWholeScriptLocalOfBehavior

on TestWholeEnvironmentVariable
   put "first" into $OXT_WHOLE_VARIABLE_TEST
   TestAssert "an environment variable is set", $OXT_WHOLE_VARIABLE_TEST is "first"
   put "-second" after $OXT_WHOLE_VARIABLE_TEST
   TestAssert "put after an environment variable", $OXT_WHOLE_VARIABLE_TEST is "first-second"
end TestWholeEnvironmentVariable

-- A child process sees a whole put into an environment variable: the
-- variable is still brought up to date. (Android and the web have no shell.)
on TestWholeEnvironmentVariableInAChild
   TestSkipIfNot "shell"
   put "first" into $OXT_WHOLE_VARIABLE_TEST
   put "-second" after $OXT_WHOLE_VARIABLE_TEST
   local tShell
   if the platform is not "Win32" then
      put shell("printf %s " & quote & "$OXT_WHOLE_VARIABLE_TEST" & quote) into tShell
      TestAssert "a child process sees it", tShell is "first-second"
   else
      put shell("echo %OXT_WHOLE_VARIABLE_TEST%") into tShell
      TestAssert "a child process sees it", word 1 of tShell is "first-second"
   end if
end TestWholeEnvironmentVariableInAChild

on TestWholeMessageBox
   put "one" into msg
   put "two" after msg
   TestAssert "msg into and after", msg is "onetwo"
   put empty into msg
end TestWholeMessageBox

on TestWholeIt
   get "x"
   put "y" after it
   TestAssert "it", it is "xy"
end TestWholeIt

on TestArrayVersusWhole
   local tVar
   put "a" into tVar["k"]
   put "b" after tVar["k"]
   TestAssert "an element is still put into as an element", tVar["k"] is "ab"
   put "whole" into tVar
   TestAssert "a whole put replaces the array", tVar is "whole" and tVar is not an array
   put "x" into tVar["k"]["j"]
   TestAssert "a nested element", tVar["k"]["j"] is "x"
   local tCopy
   put tVar into tCopy
   put "y" into tCopy["k"]["j"]
   TestAssert "a whole copy of an array is its own", tVar["k"]["j"] is "x" and tCopy["k"]["j"] is "y"
end TestArrayVersusWhole

on TestChunkStillMarks
   local tVar
   put "one two three" into tVar
   put "TWO" into word 2 of tVar
   put "!" after tVar
   put ">" before word 1 of tVar
   TestAssert "chunks of a variable are still marked", tVar is ">one TWO three!"
   put "abc" into tVar
   put "X" into char 2 of tVar
   TestAssert "a char of a variable", tVar is "aXc"
end TestChunkStillMarks

on TestWholeVariableNumbers
   local tVar
   put 1 into tVar
   repeat 999 times
      add 1 to tVar
   end repeat
   TestAssert "a counter", tVar is 1000
   put tVar / 8 into tVar
   TestAssert "a number stored as a whole", tVar is 125
   put 0.1 + 0.2 into tVar
   TestAssert "a fraction stored as a whole", tVar is 0.3
end TestWholeVariableNumbers
