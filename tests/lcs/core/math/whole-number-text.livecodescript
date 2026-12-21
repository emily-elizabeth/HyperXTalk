script "CoreMathWholeNumberText"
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
A whole number turned into text is now formatted directly rather than by
sprintf (MCU_r8tos_whole in engine/src/util.cpp, from HyperXTalk pull
request #628). These tests hold the text to what sprintf gave, for every
kind of numberFormat: no places, forced and optional places, field widths,
negative numbers, minus zero, the largest whole numbers held exactly and
the first ones past them, and formats wider than the direct route takes.
*/

on TestWholeNumbersDefaultFormat
   TestAssert "value 0", (0 + 0) & empty is "0"
   TestAssert "value 1", (0 + 1) & empty is "1"
   TestAssert "-1", (0 - 1) & empty is "-1"
   TestAssert "value 1000000", (999999 + 1) & empty is "1000000"
   TestAssert "-123456789", (0 - 123456789) & empty is "-123456789"
   TestAssert "value 2^53", (2^53) & empty is "9007199254740992"
   TestAssert "-(2^53)", (-(2^53)) & empty is "-9007199254740992"
   TestAssert "value 2^53 - 1", (2^53 - 1) & empty is "9007199254740991"
   TestAssert "value 2^53 + 2, past the direct route", (2^53 + 2) & empty is "9007199254740994"
   TestAssert "value 10^16", (10^16) & empty is "10000000000000000"
   TestAssert "value 10^20", (10^20) & empty is "100000000000000000000"
   TestAssert "a whole number from a division", (10 / 2) & empty is "5"
   TestAssert "a fraction is unchanged", (1 / 4) & empty is "0.25"
   TestAssert "a fraction rounded to a whole number by the numberFormat", (1 - 0.0000001) & empty is "1"
end TestWholeNumbersDefaultFormat

on TestMinusZero
   local tZero
   put -0 * 1 into tZero
   TestAssert "minus zero shows as 0", tZero & empty is "0"
   put 0 * -5 into tZero
   TestAssert "value 0 * -5 shows as 0", tZero & empty is "0"
   set the numberFormat to "0.00"
   TestAssert "minus zero with two forced places", (0 * -5) & empty is "0.00"
   set the numberFormat to "000"
   TestAssert "minus zero with a field width", (0 * -5) & empty is "000"
end TestMinusZero

on TestWholeNumbersWithNumberFormat
   set the numberFormat to "0.00"
   TestAssert "value 0.00: 5", (2 + 3) & empty is "5.00"
   TestAssert "value 0.00: -5", (2 - 7) & empty is "-5.00"
   TestAssert "value 0.00: 2.5 is unchanged", (5 / 2) & empty is "2.50"
   set the numberFormat to "0.##"
   TestAssert "value 0.xx: 5", (2 + 3) & empty is "5"
   TestAssert "value 0.xx: 5.5", (11 / 2) & empty is "5.5"
   set the numberFormat to "0.0#"
   TestAssert "value 0.0x: 5", (2 + 3) & empty is "5.0"
   set the numberFormat to "#.00"
   TestAssert "x.00: 5", (2 + 3) & empty is "5.00"
   set the numberFormat to "00000"
   TestAssert "value 00000: 42", (40 + 2) & empty is "00042"
   TestAssert "value 00000: -42", (0 - 42) & empty is "-0042"
   TestAssert "value 00000: a number wider than the field", (123456 + 1) & empty is "123457"
   set the numberFormat to "000.00"
   TestAssert "value 000.00: 7", (3 + 4) & empty is "007.00"
   TestAssert "value 000.00: -7", (3 - 10) & empty is "-07.00"
   set the numberFormat to "0.000000"
   TestAssert "value 0.000000: 3", (1 + 2) & empty is "3.000000"
   set the numberFormat to "0.#######"
   TestAssert "value 0.xxxxxxx: 3", (1 + 2) & empty is "3"
   set the numberFormat to "0.###############"
   TestAssert "fifteen optional places: 1", (0 + 1) & empty is "1"
   TestAssert "fifteen optional places: 1/3", (1 / 3) & empty is "0.333333333333333"
end TestWholeNumbersWithNumberFormat

on TestWideFormats
   -- a format wider than 64 places is left to sprintf, as before
   local tFormat, tExpected
   put "0." into tFormat
   repeat 70 times
      put "0" after tFormat
   end repeat
   set the numberFormat to tFormat
   put "5." into tExpected
   repeat 70 times
      put "0" after tExpected
   end repeat
   TestAssert "seventy forced places", (2 + 3) & empty is tExpected
   put "0." into tFormat
   repeat 64 times
      put "0" after tFormat
   end repeat
   set the numberFormat to tFormat
   put "5." into tExpected
   repeat 64 times
      put "0" after tExpected
   end repeat
   TestAssert "sixty-four forced places", (2 + 3) & empty is tExpected
   put empty into tFormat
   repeat 30 times
      put "0" after tFormat
   end repeat
   set the numberFormat to tFormat
   TestAssert "a field of thirty", (0 - 9) & empty is "-00000000000000000000000000009"
end TestWideFormats

on TestWholeNumbersAsKeysAndText
   local tArray
   repeat with i = -3 to 3
      put i into tArray[i * 2]
   end repeat
   local tKeys
   put the keys of tArray into tKeys
   sort lines of tKeys numeric
   TestAssert "keys made from whole numbers", tKeys is \
         "-6" & return & "-4" & return & "-2" & return & "0" & return & "2" & return & "4" & return & "6"
   TestAssert "a key from a computed whole number", tArray[-4] is -2 and tArray["4"] is 2
   TestAssert "length of a number's text", the length of (2^40) is 13
   TestAssert "format() is unchanged", format("%d", 12) is "12"
end TestWholeNumbersAsKeysAndText
