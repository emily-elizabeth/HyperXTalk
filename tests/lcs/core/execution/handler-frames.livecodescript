script "CoreExecutionHandlerFrames"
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
Handler calls take the storage for their parameters, locals and argument
containers from a recycled pool (MCFrameAllocate in engine/src/variable.cpp,
from HyperXTalk pull request #628). These tests hold what a call sees to
what it saw before: parameters by value and by reference, more arguments
than declared, locals made while a handler runs (by "do"), deep recursion,
calls through send, dispatch, call, value() and the log command, and a
frame big enough to bypass the pool.
*/

local sLogged

private function _Sum pA, pB, pC
   return pA + pB + pC
end _Sum

private function _ParamList
   local tList
   repeat with i = 1 to paramCount()
      put param(i) & comma after tList
   end repeat
   return paramCount() & ":" & tList
end _ParamList

private command _AddOne @xValue
   add 1 to xValue
end _AddOne

private command _SetElement @xArray, pKey
   put "set" into xArray[pKey]
end _SetElement

private function _Depth pLevel
   local tLocal
   put pLevel into tLocal
   if pLevel <= 0 then return 0
   return _Depth(pLevel - 1) + 1 + (tLocal - pLevel)
end _Depth

private function _DoLocals pCount
   local tResult
   repeat with i = 1 to pCount
      do "local tDone" & i & ";put" && i && "into tDone" & i
   end repeat
   repeat with i = 1 to pCount
      do "put tDone" & i & " & comma after tResult"
   end repeat
   return tResult
end _DoLocals

private function _ManyLocals p1, p2, p3, p4, p5, p6, p7, p8, p9, p10, \
      p11, p12, p13, p14, p15, p16, p17, p18, p19, p20, \
      p21, p22, p23, p24, p25, p26, p27, p28, p29, p30, \
      p31, p32, p33, p34, p35, p36, p37, p38, p39, p40
   local l1, l2, l3, l4, l5, l6, l7, l8, l9, l10
   local l11, l12, l13, l14, l15, l16, l17, l18, l19, l20
   local l21, l22, l23, l24, l25, l26, l27, l28, l29, l30
   local l31, l32, l33, l34, l35, l36, l37, l38, l39, l40
   put p1 into l1
   put p40 into l40
   return l1 + l40 + p20 + paramCount()
end _ManyLocals

function frameTargetSum pA, pB
   return pA + pB
end frameTargetSum

on frameTargetCommand pA, pB
   return pA & "-" & pB
end frameTargetCommand

on TestParametersByValue
   TestAssert "three parameters", _Sum(1, 2, 3) is 6
   TestAssert "a missing parameter is empty", _Sum(1, 2) is 3
   TestAssert "no parameters", _Sum() is 0
   local tA
   put 5 into tA
   get _Sum(tA, tA, tA)
   TestAssert "a variable passed by value is unchanged", tA is 5 and it is 15
end TestParametersByValue

on TestParametersMoreThanDeclared
   TestAssert "paramCount with no arguments", _ParamList() is "0:"
   TestAssert "paramCount and param() with five arguments", \
         _ParamList("a", "b", "", "d", 5) is "5:a,b,,d,5,"
   local tLong
   repeat with i = 1 to 60
      put i & comma after tLong
   end repeat
   delete the last char of tLong
   get value("_ParamList(" & tLong & ")")
   TestAssert "sixty arguments through value()", it is "60:" & tLong & comma
end TestParametersMoreThanDeclared

on TestParametersByReference
   local tValue, tArray
   put 1 into tValue
   _AddOne tValue
   _AddOne tValue
   TestAssert "a reference parameter changes the caller's variable", tValue is 3
   put "x" into tArray["a"]
   _SetElement tArray, "b"
   TestAssert "an array passed by reference", tArray["a"] is "x" and tArray["b"] is "set"
   put 10 into tArray["n"]
   _AddOne tArray["n"]
   TestAssert "an array element passed by reference", tArray["n"] is 11
end TestParametersByReference

on TestDeepRecursion
   TestAssert "recursion 150 deep keeps each frame's locals", _Depth(150) is 150
   -- each call returns its frame to the pool and the next call reuses it
   repeat 3
      get _Depth(100)
   end repeat
   TestAssert "frames reused after returning", it is 100
end TestDeepRecursion

on TestLocalsMadeWhileRunning
   TestAssert "locals made by do while the handler runs", _DoLocals(3) is "1,2,3,"
   TestAssert "forty locals made by do", the number of items of _DoLocals(40) is 40
   TestAssert "again, with storage from the pool", item 40 of _DoLocals(40) is 40
end TestLocalsMadeWhileRunning

on TestBigFrame
   TestAssert "forty parameters and forty locals", \
         _ManyLocals(1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20, \
         21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40) is 1 + 40 + 20 + 40
end TestBigFrame

on TestCallsThroughOtherRoutes
   local tObject
   put the long id of me into tObject
   TestAssert "value() of a function", value("frameTargetSum(2, 3)", tObject) is 5
   send "frameTargetCommand 7, 8" to tObject
   TestAssert "send", the result is "7-8"
   dispatch "frameTargetCommand" to tObject with "a", "b"
   TestAssert "dispatch", the result is "a-b"
   dispatch function "frameTargetSum" to tObject with 4, 6
   TestAssert "dispatch function", the result is 10
   call "frameTargetCommand 1, 2" of tObject
   TestAssert "call", the result is "1-2"
end TestCallsThroughOtherRoutes

on TestLogCommand
   put empty into sLogged
   set the logMessage to "frameLogged"
   log "one", 2
   set the logMessage to "log"
   TestAssert "log passes its arguments", sLogged is "one|2"
end TestLogCommand

on frameLogged pA, pB
   put pA & "|" & pB into sLogged
end frameLogged
