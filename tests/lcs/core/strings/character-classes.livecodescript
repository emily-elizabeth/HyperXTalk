script "CoreStringsCharacterClasses"
/*
Copyright (C) 2026 OXT-Beyond contributors.

This file is part of OXT-Beyond, a fork of LiveCode Community.

LiveCode is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

LiveCode is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with LiveCode.  If not see <http://www.gnu.org/licenses/>.  */

-- The engine asks whether a character is a letter, a digit or a space,
-- and on Linux and the web it looks the answer up in a table of the first
-- 256 characters (engine/src/sysdefs.h). It asked about Unicode characters
-- (in dates) and about the bytes of text made native, which are negative
-- where char is signed (x86, the web), and read past the table: a URL
-- starting with an accented letter ended the engine on Linux (signal 11),
-- and Unicode characters had the classes of whatever followed the table.
-- Neither has a class now, as on macOS and Windows. engine/test/test_ctype.cpp
-- tests the table itself.

-- Whether char is unsigned in this engine (Arm on Linux and Android), where
-- a byte over 127 was always looked up as a character of the table
private function __CharIsUnsigned
   return the platform is "android" or \
         (the platform is "Linux" and the processor begins with "arm")
end __CharIsUnsigned

on TestURLStartingWithAnAccentedLetter
   local tURL, tValue, tResult
   put numToCodepoint(233) & "lan:x" into tURL

   put url tURL into tValue
   put the result into tResult
   TestAssert "get url did not end the engine", true
   if __CharIsUnsigned() then
      TestDiagnostic "the result:" && tResult
   else
      TestAssert "not a URL, as on macOS and Windows", tResult is ("invalid URL:" && tURL)
      TestAssert "and its value is empty", tValue is empty
   end if

   try
      put "data" into url tURL
      post "data" to url tURL
      delete url tURL
   catch tResult
   end try
   TestAssert "put, post and delete did not end the engine", true

   -- a URL with a letter of the ASCII range is one, as before
   put url ("e" & "lan:x") into tValue
   TestAssert "a scheme of ASCII letters is still a URL", \
         the result is not ("invalid URL: elan:x")
end TestURLStartingWithAnAccentedLetter

on TestUnicodeDigitsAreNotDigitsOfADate
   local tArabicIndic, tDate
   -- 1/2/2020 in Arabic-Indic digits
   put numToCodepoint(0x661) & "/" & numToCodepoint(0x662) & "/" & \
         numToCodepoint(0x662) & numToCodepoint(0x660) & numToCodepoint(0x662) & numToCodepoint(0x660) \
         into tArabicIndic
   TestAssert "Arabic-Indic digits are not a date", tArabicIndic is not a date
   put tArabicIndic into tDate
   convert tDate to seconds
   TestAssert "and do not convert", the result is "invalid date" and tDate is tArabicIndic

   TestAssert "the date 1/2/2020 is one, as before", "1/2/2020" is a date
end TestUnicodeDigitsAreNotDigitsOfADate

on TestEveryUnicodeCharacterInADateIsNotADigit
   -- each character over 255 of the Basic Multilingual Plane, except the
   -- surrogates, in the place of the day's digit: never a date
   local tCount, tCode
   put 0 into tCount
   repeat with tCode = 256 to 65535
      if tCode >= 0xD800 and tCode <= 0xDFFF then
         next repeat
      end if
      if ("1/" & numToCodepoint(tCode) & "/2020") is a date then
         add 1 to tCount
         if tCount <= 5 then
            TestDiagnostic "a date with the character" && tCode
         end if
      end if
   end repeat
   TestAssert "no character over 255 makes a date", tCount is 0
end TestEveryUnicodeCharacterInADateIsNotADigit
