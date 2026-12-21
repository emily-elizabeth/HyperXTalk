script "CoreArraySmallIndexKeys"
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
The names of the whole numbers 0 to 4095, which tArray[i] needs as keys,
are now kept once made (MCNameCreateWithIndex in
libfoundation/src/foundation-name.cpp, from HyperXTalk pull request #628).
These tests hold keys made from numbers to what they were: the same key
from a number and from its text, negative and large indices, the edges of
the kept range, and keys that only look like numbers.
*/

on TestSmallIndexKeys
   local tArray
   repeat with i = 0 to 4100
      put i into tArray[i]
   end repeat
   TestAssert "value 4101 keys", the number of elements of tArray is 4101
   TestAssert "value 0", tArray[0] is 0 and tArray["0"] is 0
   TestAssert "value 4095, the last kept", tArray[4095] is 4095 and tArray["4095"] is 4095
   TestAssert "value 4096, the first not kept", tArray[4096] is 4096 and tArray["4096"] is 4096
   TestAssert "a key from text and a key from a number are one", tArray[2 + 3] is tArray["5"]
   local tSum
   repeat for each key tKey in tArray
      add tKey to tSum
   end repeat
   TestAssert "the keys are the numbers", tSum is 4100 * 4101 / 2
end TestSmallIndexKeys

on TestKeysThatLookLikeNumbers
   local tArray
   put "one" into tArray[1]
   put "zero-one" into tArray["01"]
   put "one-point" into tArray["1.0"]
   put "spaced" into tArray[" 1"]
   TestAssert "value 1 and 01 are different keys", tArray[1] is "one" and tArray["01"] is "zero-one"
   TestAssert "value 1 and 1.0 are different keys", tArray["1.0"] is "one-point"
   TestAssert "value 1 and ' 1' are different keys", tArray[" 1"] is "spaced"
   TestAssert "four keys", the number of elements of tArray is 4
end TestKeysThatLookLikeNumbers

on TestNegativeAndComputedIndices
   local tArray
   put "minus" into tArray[-1]
   put "big" into tArray[100000]
   put "half" into tArray[1/2]
   TestAssert "-1", tArray["-1"] is "minus"
   TestAssert "value 100000", tArray["100000"] is "big"
   TestAssert "value 1/2 is the key 0.5", tArray["0.5"] is "half"
   TestAssert "value 2.0 computed is the key 2", _KeyOf(4/2) is "2"
end TestNegativeAndComputedIndices

private function _KeyOf pIndex
   local tArray
   put "x" into tArray[pIndex]
   return the keys of tArray
end _KeyOf

on TestVectorsAndSplit
   local tArray
   put "a,b,c" into tArray
   split tArray by comma
   TestAssert "split makes keys 1 to 3", tArray[1] is "a" and tArray[3] is "c"
   TestAssert "an array of keys 1 to 3 is a sequence", the extents of tArray is "1,3"
   combine tArray using comma
   TestAssert "combine puts them back in order", tArray is "a,b,c"
end TestVectorsAndSplit

on TestKeysAcrossHandlers
   -- a kept key is shared: keys made in one array are used in another
   local tA, tB
   put "a" into tA[7]
   put "b" into tB[7]
   delete variable tA
   TestAssert "a key outlives the array that made it", tB[7] is "b"
end TestKeysAcrossHandlers
