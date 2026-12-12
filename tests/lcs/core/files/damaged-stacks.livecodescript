script "CoreFilesDamagedStacks"
/*
Copyright (C) 2026 OXT-Beyond contributors.

This file is part of OXT-Beyond.

OXT-Beyond is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

OXT-Beyond is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with OXT-Beyond.  If not see <http://www.gnu.org/licenses/>.  */

-- Damaged stack files (lcs-input-files/damaged-stacks, whose README says
-- what each one is and what it did): stacks of this repository, each
-- with the one change of a mutation fuzzer that crashed OXT-Beyond
-- 0.2.8-dp.4 when it was opened, so such a test failed by the engine
-- ending, before any assertion. A stack the engine cannot read is
-- refused, as it always was, and leaves nothing behind; the others open
-- with the text their fields had. The readers are also given the damage
-- itself, from memory (engine/test/test_stackfile.cpp), and a stack the
-- engine wrote opens as before, in every format (stack-formats).

-- A damaged stack file, as a script names one: "refused" when the engine
-- cannot read it (the reference throws, as for any stack file it cannot
-- read), else the name of its stack, now in memory
private function _Open pFile
   local tName
   lock messages
   try
      put the short name of stack TestGetInputFile("damaged-stacks/" & pFile) into tName
   catch tError
      put "refused" into tName
   end try
   unlock messages
   return tName
end _Open

private command _Refused pFile, pWhat
   local tStacks, tName
   put the mainStacks into tStacks
   put _Open(pFile) into tName
   TestDiagnostic pFile & ":" && tName
   TestAssert pWhat & ": the stack is refused", tName is "refused"
   TestAssert pWhat & ": nothing of it is left in memory", the mainStacks is tStacks
   if tName is not "refused" then
      delete stack tName
   end if
end _Refused

on TestSetIndexPastTheEndIsRefused
   -- it made empty custom property sets up to 1,836,077,923 until memory
   -- ran out, and went on with the one it could not make
   _Refused "set-index-past-the-end.livecode", "a custom property set index past the end of the file"
end TestSetIndexPastTheEndIsRefused

on TestEffectsOnAStackAreRefused
   -- the stack's bitmap effects and layerMode, which only a control has,
   -- were written into it as if it were one, over its list of substacks
   _Refused "effects-on-a-stack.rev", "bitmap effects on a stack"
end TestEffectsOnAStackAreRefused

on TestSetThatIsNotAnArrayIsRefused
   -- the set, an empty name, was copied as if it were an array
   _Refused "set-not-an-array.livecode", "a custom property set that is not an array"
end TestSetThatIsNotAnArrayIsRefused

on TestUnreadableArrayKeyIsRefused
   -- the element after the key was stored with no key
   _Refused "unreadable-array-key.livecode", "an array key that cannot be read"
end TestUnreadableArrayKeyIsRefused

on TestNamedSetFirstOpens
   -- a card's named set came without the set with no name before it, and
   -- the loader went on from that set, which was not there. It is made
   -- first now, as it is when there is one
   local tName
   put _Open("named-set-first.rev") into tName
   TestAssert "a card's named set without the set with no name: the stack opens", tName is "Printer Chooser"
   if tName is not "Printer Chooser" then
      exit TestNamedSetFirstOpens
   end if
   TestAssert "its card's sets", the customPropertySets of card 1 of stack tName is "cREVGeneral"
   TestAssert "the set with no name is empty", the customKeys of card 1 of stack tName is empty
   TestAssert "its fields' text", the text of field 1 of card 1 of stack tName is "Command:" \
         and the text of field "Command" of card 1 of stack tName is empty
   delete stack tName
end TestNamedSetFirstOpens

on TestCardIdWithTheCompactBitOpens
   -- the top bit of a field's text's card id marks the compact text of
   -- old stack files: the empty text of a field on a card whose id had
   -- that bit was taken for compact text with no string, and strtok went
   -- on from the string it had read last, or from none. It is an empty
   -- field now, as it was before the change
   local tName
   put _Open("card-id-with-the-compact-bit.rev") into tName
   TestAssert "a card id with the compact bit: the stack opens", tName is "Printer Chooser"
   if tName is not "Printer Chooser" then
      exit TestCardIdWithTheCompactBitOpens
   end if
   TestAssert "the empty field is empty", the text of field "Command" of card 1 of stack tName is empty
   TestAssert "its htmlText", the htmlText of field "Command" of card 1 of stack tName is "<p></p>"
   TestAssert "the other field keeps its text", the text of field 1 of card 1 of stack tName is "Command:"
   delete stack tName
end TestCardIdWithTheCompactBitOpens

on TestTextPastItsParagraphIsCut
   -- a style run of 524,294 characters in a paragraph of 6, and the
   -- htmlText read on past the end of the text. The run is cut at its end
   local tName, tField, tStyled
   put _Open("text-past-its-paragraph.livecode") into tName
   TestAssert "a style past its paragraph: the stack opens", tName is "com.livecode.pi.svgiconfilter"
   if tName is not "com.livecode.pi.svgiconfilter" then
      exit TestTextPastItsParagraphIsCut
   end if
   put the long id of field "filterText" of card 1 of stack tName into tField
   TestAssert "the field keeps its text", the text of tField is "Search"
   TestAssert "its htmlText", the htmlText of tField is "<p>Search</p>"
   put the styledText of tField into tStyled
   TestAssert "its styledText: one run, of the text", \
         the number of elements of tStyled[1]["runs"] is 1 and tStyled[1]["runs"][1]["text"] is "Search"
   delete stack tName
end TestTextPastItsParagraphIsCut
