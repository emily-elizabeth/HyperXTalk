script "CoreMathModWholeNumbers"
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
mod on two whole numbers is now done in integer arithmetic (mc_mod in
engine/src/exec-math.cpp, from HyperXTalk pull request #628), with the
result fmod gave: the sign of the dividend, a zero remainder of a negative
dividend included, fractions and huge numbers through fmod as before, and
mod by zero still an error.
*/

on TestModSigns
   TestAssert "value 7 mod 3", 7 mod 3 is 1
   TestAssert "-7 mod 3", -7 mod 3 is -1
   TestAssert "value 7 mod -3", 7 mod -3 is 1
   TestAssert "-7 mod -3", -7 mod -3 is -1
   TestAssert "value 6 mod 3", 6 mod 3 is 0
   TestAssert "-6 mod 3 shows as 0", (-6 mod 3) & empty is "0"
   TestAssert "value 0 mod 5", 0 mod 5 is 0
   TestAssert "value 1 mod 1", 1 mod 1 is 0
end TestModSigns

on TestModLargeAndFractional
   TestAssert "value 2^53 mod 7", 2^53 mod 7 is 4
   TestAssert "-(2^53) mod 10", -(2^53) mod 10 is -2
   TestAssert "(2^53 + 2) mod 10, past exact whole numbers", (2^53 + 2) mod 10 is 4
   TestAssert "value 10^20 mod 7", 10^20 mod 7 is 2
   TestAssert "value 5.5 mod 2", 5.5 mod 2 is 1.5
   TestAssert "-5.5 mod 2", -5.5 mod 2 is -1.5
   TestAssert "value 7 mod 2.5", 7 mod 2.5 is 2
   TestAssert "a counter mod 4", _Pattern() is "1230123012"
end TestModLargeAndFractional

private function _Pattern
   local tOut
   repeat with i = 1 to 10
      put i mod 4 after tOut
   end repeat
   return tOut
end _Pattern

private command _ModByZero
   get 5 mod 0
end _ModByZero

on TestModByZero
   local tError
   try
      _ModByZero
   catch tError
   end try
   TestAssert "mod by zero is an error", tError is not empty
   try
      get 5.5 mod 0
      put empty into tError
   catch tError
   end try
   TestAssert "a fraction mod zero is an error", tError is not empty
end TestModByZero

on TestModOfArrays
   local tArray
   put 7 into tArray[1]
   put -7 into tArray[2]
   put tArray mod 3 into tArray
   TestAssert "an array mod a number", tArray[1] is 1 and tArray[2] is -1
end TestModOfArrays
