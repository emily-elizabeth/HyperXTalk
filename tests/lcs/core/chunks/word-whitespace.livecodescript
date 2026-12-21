script "CoreChunksWordWhitespace"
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
Finding words no longer asks ICU about each char: MCUnicodeIsWhitespace
answers for the code points below U+0100 itself (tab to carriage return,
space, U+0085 next line and U+00A0 no-break space), and the word scanners
read the chars of an immutable native string in place
(libfoundation/src/foundation-chunk.cpp and foundation-unicode.cpp, from
HyperXTalk pull request #628). These tests hold words to what they were:
every kind of whitespace below U+0100 and above it, the chars just beside
them that are not whitespace, native and Unicode text, text being changed,
quoted words and repeat for each word.
*/

private function _Words pText
   local tOut
   repeat for each word tWord in pText
      put "[" & tWord & "]" after tOut
   end repeat
   return the number of words of pText & ":" & tOut
end _Words

on TestASCIIWhitespace
   TestAssert "spaces", _Words("a b  c") is "3:[a][b][c]"
   TestAssert "tab", _Words("a" & tab & "b") is "2:[a][b]"
   TestAssert "return", _Words("a" & return & "b") is "2:[a][b]"
   TestAssert "CR", _Words("a" & numToChar(13) & "b") is "2:[a][b]"
   TestAssert "vertical tab", _Words("a" & numToChar(11) & "b") is "2:[a][b]"
   TestAssert "form feed", _Words("a" & numToChar(12) & "b") is "2:[a][b]"
   TestAssert "leading and trailing", _Words("  a b  ") is "2:[a][b]"
   TestAssert "only spaces", _Words("   ") is "0:"
   TestAssert "empty", _Words("") is "0:"
end TestASCIIWhitespace

on TestNotWhitespace
   -- the chars on either side of the whitespace ranges are not whitespace
   TestAssert "U+0008", _Words("a" & numToChar(8) & "b") is "1:[a" & numToChar(8) & "b]"
   TestAssert "U+000E", _Words("a" & numToChar(14) & "b") is "1:[a" & numToChar(14) & "b]"
   TestAssert "U+001F", _Words("a" & numToChar(31) & "b") is "1:[a" & numToChar(31) & "b]"
   TestAssert "U+0021", _Words("a!b") is "1:[a!b]"
   TestAssert "U+0084", _Words("a" & numToCodepoint(0x84) & "b") is "1:[a" & numToCodepoint(0x84) & "b]"
   TestAssert "U+0086", _Words("a" & numToCodepoint(0x86) & "b") is "1:[a" & numToCodepoint(0x86) & "b]"
   TestAssert "U+009F", _Words("a" & numToCodepoint(0x9F) & "b") is "1:[a" & numToCodepoint(0x9F) & "b]"
   TestAssert "U+00A1", _Words("a" & numToCodepoint(0xA1) & "b") is "1:[a" & numToCodepoint(0xA1) & "b]"
   TestAssert "U+00FF", _Words("a" & numToCodepoint(0xFF) & "b") is "1:[a" & numToCodepoint(0xFF) & "b]"
end TestNotWhitespace

on TestLatin1Whitespace
   TestAssert "U+00A0 no-break space", _Words("a" & numToCodepoint(0xA0) & "b") is "2:[a][b]"
   TestAssert "U+0085 next line", _Words("a" & numToCodepoint(0x85) & "b") is "2:[a][b]"
end TestLatin1Whitespace

on TestUnicodeWhitespace
   TestAssert "U+2003 em space", _Words("a" & numToCodepoint(0x2003) & "b") is "2:[a][b]"
   TestAssert "U+3000 ideographic space", _Words("a" & numToCodepoint(0x3000) & "b") is "2:[a][b]"
   TestAssert "U+2028 line separator", _Words("a" & numToCodepoint(0x2028) & "b") is "2:[a][b]"
   TestAssert "U+200B zero width space is not whitespace", \
         _Words("a" & numToCodepoint(0x200B) & "b") is "1:[a" & numToCodepoint(0x200B) & "b]"
   TestAssert "Unicode words", _Words("caf" & numToCodepoint(0xE9) & " " & numToCodepoint(0x3B1) & numToCodepoint(0x3B2)) \
         is "2:[caf" & numToCodepoint(0xE9) & "][" & numToCodepoint(0x3B1) & numToCodepoint(0x3B2) & "]"
end TestUnicodeWhitespace

on TestWordChunks
   local tText
   put "one  two" & tab & "three" & return & "four" into tText
   TestAssert "word 1", word 1 of tText is "one"
   TestAssert "word 3", word 3 of tText is "three"
   TestAssert "word -1", word -1 of tText is "four"
   TestAssert "word 2 to 3", word 2 to 3 of tText is "two" & tab & "three"
   TestAssert "the number of words", the number of words of tText is 4
   TestAssert "wordOffset", wordOffset("three", tText) is 3
   put "TWO" into word 2 of tText
   TestAssert "a word put into, then the scan again", word 2 of tText is "TWO" and the number of words of tText is 4
   put " extra" after word 4 of tText
   TestAssert "after a change", the number of words of tText is 5 and word 5 of tText is "extra"
end TestWordChunks

on TestQuotedWords
   local tText
   put "say " & quote & "two words" & quote & " end" into tText
   TestAssert "a quoted word", word 2 of tText is quote & "two words" & quote
   TestAssert "three words", the number of words of tText is 3
end TestQuotedWords

on TestLongText
   local tText
   repeat 5000 times
      put "word" & tab & numToCodepoint(0xA0) after tText
   end repeat
   TestAssert "value 5000 words", the number of words of tText is 5000
   put numToCodepoint(0x3B1) after tText
   TestAssert "value 5001 words once it is Unicode", the number of words of tText is 5001
end TestLongText
