script "CoreLogicNumberComparisons"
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
Two changes from HyperXTalk pull request #628 meet here. A string that has
failed to convert to a number is marked, so that comparing it again does
not parse it again (MCStringSetIsNotNumeric); and = <> < > <= >= compare
two sides that are already numbers, or text whose number is known, directly
(MCComparisonOperatorCtxt in engine/src/operator.h). These tests hold every
comparison to the results it gave before: numbers within MC_EPSILON,
numbers as text, empty and zero, text that is no number, arrays, the same
variable on both sides, convertOctals, errors on either side, and NANs.
(OXT-Beyond's copy also tests a NAN in a stack whose hyperTalkCompatible,
a property only OXT-Beyond has, is true; that test is left out here.)
*/

local sOrder

on TestNumbersCompared
   TestAssert "value 1 = 1", 1 = 1
   TestAssert "value 1 = 2 is false", not (1 = 2)
   TestAssert "value 1 < 2", 1 < 2
   TestAssert "value 2 > 1", 2 > 1
   TestAssert "value 2 >= 2", 2 >= 2
   TestAssert "value 2 <= 2", 2 <= 2
   TestAssert "value 1 <> 2", 1 <> 2
   TestAssert "-1 < 0", -1 < 0
   TestAssert "value 0.1 + 0.2 = 0.3", 0.1 + 0.2 = 0.3
   TestAssert "value 0.1 + 0.2 <= 0.3", 0.1 + 0.2 <= 0.3
   TestAssert "value 0.1 + 0.2 >= 0.3", 0.1 + 0.2 >= 0.3
   TestAssert "value 0.1 + 0.2 > 0.3 is false", not (0.1 + 0.2 > 0.3)
   TestAssert "numbers within MC_EPSILON are equal", 1 = 1 + 10^-15
   TestAssert "numbers further apart are not", not (1 = 1 + 10^-9)
   TestAssert "tiny numbers near zero", 10^-16 = 0
   TestAssert "but not 10^-14", not (10^-14 = 0)
   TestAssert "big numbers compared relatively", 10^20 = 10^20 + 1
end TestNumbersCompared

on TestNumbersAsText
   local tA, tB
   put "10" into tA
   put "9" into tB
   TestAssert "text that is a number is compared as one", tA > tB
   TestAssert "and again, with its number known", tA > tB and tB < tA
   TestAssert "value 1.0 = 1", "1.0" = 1
   TestAssert "value 1e3 = 1000", "1e3" = 1000
   TestAssert "spaces around a number", " 5 " = 5
   TestAssert "value 0x10 = 16", "0x10" = 16
   put "007" into tA
   TestAssert "value 007 = 7", tA = 7
   TestAssert "value 007 = 7 again", tA = 7 and 7 = tA
end TestNumbersAsText

on TestTextThatIsNoNumber
   local tA, tB
   put "apple" into tA
   put "banana" into tB
   repeat 3 times
      TestAssert "text compared as text", tA < tB and tA <> tB and not (tA = tB)
   end repeat
   TestAssert "text against a number", "abc" > 5 and not ("abc" = 5)
   TestAssert "value 10 against 9a, as text", "10" < "9a"
   set the caseSensitive to false
   TestAssert "case is ignored", "ABC" = "abc"
   set the caseSensitive to true
   TestAssert "case counts", not ("ABC" = "abc")
end TestTextThatIsNoNumber

on TestTextBecomesNumber
   local tVar
   put "12abc" into tVar
   TestAssert "value 12abc is no number", not (tVar is a number) and tVar <> 12
   delete char -3 to -1 of tVar
   TestAssert "value 12 once abc is deleted", tVar is a number and tVar = 12
   put "1x" into tVar
   TestAssert "value 1x is no number", not (tVar = 1)
   replace "x" with "" in tVar
   TestAssert "value 1 once x is replaced", tVar = 1
   put "x" into tVar
   get tVar = 0
   put "5" into char 1 of tVar
   TestAssert "a char put into it", tVar = 5
end TestTextBecomesNumber

on TestEmptyAndZero
   TestAssert "empty is not 0", not (empty = 0)
   TestAssert "value 0 is not empty", not (0 = empty)
   TestAssert "empty is empty", empty = empty
   TestAssert "empty < 0 is false", not (empty < 0)
   local tA
   put 0 into tA
   TestAssert "a variable holding 0 is not empty", tA <> empty
end TestEmptyAndZero

on TestSameValueBothSides
   local tVar
   put 5 into tVar
   TestAssert "a number is equal to itself", tVar = tVar
   put "word" into tVar
   TestAssert "text is equal to itself", tVar = tVar
   put "nan" + 0 into tVar
   TestAssert "a NAN in one variable is not equal to itself", not (tVar = tVar)
   TestAssert "a NAN is not equal to a NAN made again", not (tVar = "nan" + 0)
end TestSameValueBothSides

on TestArraysCompared
   local tA, tB
   put 1 into tA["x"]
   put "1.0" into tB["x"]
   TestAssert "arrays with numerically equal elements", tA = tB
   put 2 into tB["y"]
   TestAssert "arrays of different sizes", not (tA = tB)
   TestAssert "an array against a number", not (tA = 1)
end TestArraysCompared

on TestConvertOctals
   local tA, tB
   put "010" into tA
   TestAssert "value 010 = 10 without convertOctals", tA = 10
   set the convertOctals to true
   -- the number worked out for this text without convertOctals is kept
   TestAssert "value 010 + 0 is still 10 with convertOctals once known", tA + 0 = 10
   put "0" & "11" into tB
   TestAssert "fresh text 011 + 0 with convertOctals is 9", tB + 0 = 9
   put "0" & "12" into tB
   TestAssert "fresh text 012 = 10 with convertOctals", tB = 10
   put "0" & "8x" into tA
   TestAssert "value 08x is no number with convertOctals", not (tA = 8)
   set the convertOctals to false
   TestAssert "value 08x is still no number without", not (tA = 8)
   put "0" & "8x" into tA
   get tA = 8
   set the convertOctals to true
   TestAssert "value 08x marked as no number is no number with convertOctals", not (tA = 8)
end TestConvertOctals

private function _Throws
   throw "right side"
end _Throws

private function _LeftThenRight pSide
   put pSide after sOrder
   return 1
end _LeftThenRight

on TestEvaluationOrder
   put empty into sOrder
   get _LeftThenRight("L") < _LeftThenRight("R")
   TestAssert "the left side is evaluated first", sOrder is "LR"
   put empty into sOrder
   get _LeftThenRight("L") = 1 + _LeftThenRight("R")
   TestAssert "and with a number on the left", sOrder is "LR"
   local tError
   try
      get 1 = _Throws()
   catch tError
   end try
   TestAssert "an error on the right still stops the comparison", tError contains "right side"
end TestEvaluationOrder

-- A NAN in a stack whose hyperTalkCompatible is true is compared as text
-- (MCLogicIsEqualTo); a NAN that is already a number on both sides still
-- goes that way, not the direct route
-- The stack's script makes NANs two ways: "nan" + 0 with hyperTalkCompatible
-- off, and 0/0 with it on (off, 0/0 is an error).
private function nanStack
   local tStack
   put "NANCompare" & the milliseconds into tStack
   create invisible stack tStack
   set the script of stack tStack to "function nanOff" & return \
         & "local tA, tB" & return & "put " & quote & "nan" & quote & " + 0 into tA" & return \
         & "put " & quote & "nan" & quote & " + 0 into tB" & return \
         & "return (tA = tB) & comma & (tA = tA) & comma & (tA < tB)" & return \
         & "end nanOff" & return \
         & "function nanOn" & return \
         & "local tA, tB" & return & "put 0/0 into tA" & return & "put 0/0 into tB" & return \
         & "return (tA = tB) & comma & ((-8)^(1/3) is " & quote & "NAN(037)" & quote & ")" & return \
         & "end nanOn"
   return tStack
end nanStack

on TestNANByStack
   local tStack, tValue
   put nanStack() into tStack
   put value("nanOff()", stack tStack) into tValue
   TestAssert "off: two NANs are not equal", item 1 of tValue is "false"
   TestAssert "off: a NAN is not equal to itself", item 2 of tValue is "false"
   TestAssert "off: a NAN is not less than a NAN", item 3 of tValue is "false"
   delete stack tStack
end TestNANByStack

