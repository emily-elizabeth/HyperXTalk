script "CoreStringsNativeText"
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

-- Text made native (as the binary functions do: base64Encode, the digests,
-- byte chunks) when its characters are not all native but compose to
-- native ones: "e" and a combining acute accent (U+0301) are a native
-- "e acute". macOS gives file names in this decomposed form. The engine
-- used to read the composed copy's bytes as 16-bit characters, past its
-- end, so this text came out as garbage, different from run to run.
-- (textEncode to "native" maps one character at a time, without composing
-- them, and is not changed: it gives "e?" for the pair, as it always has.)

-- "Cafe au lait" with its e acute decomposed, and composed
private function _Decomposed
   return "Caf" & "e" & numToCodepoint(0x301) & " au lait"
end _Decomposed

private function _Composed
   return "Caf" & numToCodepoint(0xE9) & " au lait"
end _Composed

on TestNativeTextOfComposedCharacters
   TestAssert "the two are equal as text", _Decomposed() is _Composed()
   TestAssert "base64Encode", base64Encode(_Decomposed()) is base64Encode(_Composed())
   TestAssert "md5Digest", md5Digest(_Decomposed()) is md5Digest(_Composed())
   TestAssert "its bytes", byte 1 to -1 of _Decomposed() is byte 1 to -1 of _Composed()
   TestAssert "twelve bytes", the number of bytes of _Decomposed() is 12
   TestAssert "textEncode to native, unchanged", textEncode(_Decomposed(), "native") is ("Cafe?" && "au lait")
end TestNativeTextOfComposedCharacters

on TestNativeTextWithUnmappableCharacter
   -- A character with no native form still becomes "?", next to one that
   -- composes.
   local tText
   put "e" & numToCodepoint(0x301) & numToCodepoint(0x1F600) & "x" into tText
   TestAssert "e acute, ?, x", base64Encode(tText) is base64Encode(numToCodepoint(0xE9) & "?x")
end TestNativeTextWithUnmappableCharacter
