script "CoreStringsCodepointChunk"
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

-- Codepoint chunks of text with characters outside the Basic Multilingual
-- Plane (emoji and others, two UTF-16 code units each). Each codepoint is
-- one character of the text wherever it is: the chunk used to count code
-- units to find where to stop, so after an emoji it came out short, empty
-- or as half of a character. "repeat for each codepoint" was always right.

-- "a", U+1F600, "b", U+1F601, "c"
private function _Text
   return "a" & numToCodepoint(0x1F600) & "b" & numToCodepoint(0x1F601) & "c"
end _Text

on TestCodepointChunkAfterSurrogatePair
   local tText
   put _Text() into tText
   TestAssert "number of codepoints", the number of codepoints of tText is 5
   TestAssert "codepoint 1", codepoint 1 of tText is "a"
   TestAssert "codepoint 2 is the first emoji", codepointToNum(codepoint 2 of tText) is 0x1F600
   TestAssert "codepoint 3 is b", codepoint 3 of tText is "b"
   TestAssert "codepoint 4 is the second emoji", codepointToNum(codepoint 4 of tText) is 0x1F601
   TestAssert "codepoint 5 is c", codepoint 5 of tText is "c"
   TestAssert "codepoint 6 is empty", codepoint 6 of tText is empty
   TestAssert "codepoint -1 is c", codepoint -1 of tText is "c"
   TestAssert "codepoints 2 to 3", codepoint 2 to 3 of tText is (numToCodepoint(0x1F600) & "b")
   TestAssert "codepoints 3 to -1", codepoint 3 to -1 of tText is ("b" & numToCodepoint(0x1F601) & "c")
end TestCodepointChunkAfterSurrogatePair

on TestCodepointChunkMatchesRepeatForEach
   local tText, tByIndex, tByEach, i, tCodepoint
   put _Text() into tText
   repeat with i = 1 to the number of codepoints of tText
      put codepointToNum(codepoint i of tText) & comma after tByIndex
   end repeat
   repeat for each codepoint tCodepoint in tText
      put codepointToNum(tCodepoint) & comma after tByEach
   end repeat
   TestAssert "codepoint i of is what repeat for each codepoint gives", tByIndex is tByEach
   TestAssert "every codepoint", tByIndex is "97,128512,98,128513,99,"
end TestCodepointChunkMatchesRepeatForEach

on TestCodepointChunkChange
   local tText
   put _Text() into tText
   delete codepoint 3 of tText
   TestAssert "delete codepoint 3", tText is ("a" & numToCodepoint(0x1F600) & numToCodepoint(0x1F601) & "c")
   put _Text() into tText
   put "X" into codepoint 5 of tText
   TestAssert "put into codepoint 5", tText is ("a" & numToCodepoint(0x1F600) & "b" & numToCodepoint(0x1F601) & "X")
   put _Text() into tText
   put "Y" before codepoint 4 of tText
   TestAssert "put before codepoint 4", tText is ("a" & numToCodepoint(0x1F600) & "bY" & numToCodepoint(0x1F601) & "c")
end TestCodepointChunkChange

on TestCodepointChunkBeforeSurrogatePair
   -- The codepoints before the first pair were always right, and so is
   -- text with none.
   local tText
   put "abc" & numToCodepoint(0x1F600) into tText
   TestAssert "codepoints 1 to 3", codepoint 1 to 3 of tText is "abc"
   TestAssert "codepoint 2", codepoint 2 of tText is "b"
   TestAssert "codepoint 4 is the emoji", codepointToNum(codepoint 4 of tText) is 0x1F600
   TestAssert "text with no pair", codepoint 3 of ("ab" & numToCodepoint(0x3B1)) is numToCodepoint(0x3B1)
end TestCodepointChunkBeforeSurrogatePair
