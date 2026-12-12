script "CoreFilesStackFormats"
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

-- What a stack holds comes back from its file, in every format the engine
-- writes (save with format, as save.livecodescript does), read from the
-- file and from its data. The stack has what the readers that were
-- hardened against damaged files (damaged-stacks.livecodescript) read:
-- custom property sets, with nested arrays in the set with no name and in
-- named sets after sets without any (in the formats before 7.0, those
-- arrays are kept apart, by the index of their set); bitmap effects and
-- layerModes on controls; styled, Unicode field text. And the compact
-- field text of old stack files, which no engine writes any more, made
-- here from a stack saved in the 2.7 format. The formats before 7.0 keep
-- the text of custom properties native: a character that has no native
-- form is "?" in their files, and must stay what it was in memory.

constant kFormats = "2.7,5.5,7.0,8.0,8.1"

local sFiles

on TestTearDown
   local tFile
   repeat for each element tFile in sFiles
      if there is a file tFile then
         delete file tFile
      end if
   end repeat
   put empty into sFiles
end TestTearDown

-- A file to save a stack in, deleted after the test
private function _TempFile
   local tFile
   put the tempName into tFile
   put tFile into sFiles[the number of elements of sFiles + 1]
   return tFile
end _TempFile

private command _MakeStack pName
   local tArray, tText, tDefault
   put the defaultStack into tDefault
   lock messages
   create invisible stack pName
   set the defaultStack to pName
   put "plain" into tArray["e"]
   put 1 into tArray["a"]["b"]
   put "x" into tArray["a"]["c"]["d"]
   set the customProperties of stack pName to tArray
   delete variable tArray["a"]
   set the customProperties["s1"] of stack pName to tArray
   put "two" into tArray["n"]["m"]
   set the customProperties["s2"] of stack pName to tArray
   delete variable tArray["n"]
   set the customProperties["s3"] of stack pName to tArray
   put "five" into tArray["deep"]["er"]["est"]
   -- (native characters, which every format keeps)
   put "caf" & numToCodepoint(233) into tArray["deep"]["k" & numToCodepoint(233)]
   set the customProperties["s4"] of stack pName to tArray
   create button "Shadowed"
   set the dropShadow["color"] of button "Shadowed" to "255,0,0"
   set the dropShadow["distance"] of button "Shadowed" to 7
   set the layerMode of button "Shadowed" to "dynamic"
   set the customProperties["b"] of button "Shadowed" to tArray
   create graphic "Glowing"
   set the style of graphic "Glowing" to "oval"
   set the outerGlow["color"] of graphic "Glowing" to "0,0,255"
   set the innerShadow["color"] of graphic "Glowing" to "0,255,0"
   set the innerGlow["color"] of graphic "Glowing" to "1,2,3"
   set the colorOverlay["color"] of graphic "Glowing" to "10,20,30"
   create field "Styled"
   put "plain " & numToCodepoint(233) & " and " & numToCodepoint(26085) & numToCodepoint(26412) \
         & " and " & numToCodepoint(128512) & return & "second line" & return & return & "fourth" into tText
   set the text of field "Styled" to tText
   set the textStyle of word 1 of field "Styled" to "bold"
   set the textColor of word 3 of field "Styled" to "200,0,0"
   set the textStyle of line 2 of field "Styled" to "italic,underline"
   set the linkText of word 2 of line 2 of field "Styled" to "a link"
   set the backgroundColor of char 1 to 3 of line 4 of field "Styled" to "0,200,0"
   set the textSize of char 2 of line 4 of field "Styled" to 20
   set the textFont of word 4 of line 1 of field "Styled" to "Courier"
   create field "Second"
   set the htmlText of field "Second" to "<p>one <b>two</b> <i>three</i></p><p><font color=" & quote & "#0000FF" & quote & ">blue</font></p>"
   group field "Second" and button "Shadowed"
   set the layerMode of group 1 to "container"
   set the customProperties["g"] of group 1 to tArray
   create card "Two"
   set the customProperties["c"] of card "Two" to tArray
   create field "Empty"
   set the defaultStack to tDefault
   unlock messages
end _MakeStack

-- An array as text: its keys in order, each with its value or, for an
-- array, its own keys within braces. (The formats before 7.0 keep values
-- as text, so a number comes back as the same text, not as a number.)
private function _Canon pValue
   local tKeys, tKey, tOut
   if pValue is not an array then
      return pValue
   end if
   put the keys of pValue into tKeys
   sort lines of tKeys
   repeat for each line tKey in tKeys
      put tKey & "=" after tOut
      if pValue[tKey] is an array then
         put "{" & _Canon(pValue[tKey]) & "}" after tOut
      else
         put "<" & pValue[tKey] & ">" after tOut
      end if
      put ";" after tOut
   end repeat
   return tOut
end _Canon

-- What the stack holds that the readers read, by what it is
private function _Values pStack
   local tValues, tCard, tControl, tObject, tSet, tName, tProp
   put the customPropertySets of stack pStack into tValues["stack sets"]
   repeat for each line tSet in (return & the customPropertySets of stack pStack)
      put _Canon(the customProperties[tSet] of stack pStack) into tValues["stack set " & tSet]
   end repeat
   put the number of cards of stack pStack into tValues["cards"]
   repeat with tCard = 1 to the number of cards of stack pStack
      repeat for each line tSet in (return & the customPropertySets of card tCard of stack pStack)
         put _Canon(the customProperties[tSet] of card tCard of stack pStack) into tValues["card " & tCard & " set " & tSet]
      end repeat
      put the number of controls of card tCard of stack pStack into tValues["card " & tCard & " controls"]
      repeat with tControl = 1 to the number of controls of card tCard of stack pStack
         put the long id of control tControl of card tCard of stack pStack into tObject
         put "card" && tCard && word 1 of tObject && the short name of tObject into tName
         repeat for each line tSet in (return & the customPropertySets of tObject)
            put _Canon(the customProperties[tSet] of tObject) into tValues[tName & " set " & tSet]
         end repeat
         repeat for each item tProp in "dropShadow,outerGlow,innerShadow,innerGlow,colorOverlay"
            put _Canon(the tProp of tObject) into tValues[tName && tProp]
         end repeat
         put the layerMode of tObject into tValues[tName && "layerMode"]
         if word 1 of tObject is "field" then
            put the text of tObject into tValues[tName && "text"]
            put the htmlText of tObject into tValues[tName && "htmlText"]
            put _Canon(the styledText of tObject) into tValues[tName && "styledText"]
         end if
      end repeat
   end repeat
   return tValues
end _Values

-- The things that differ between two sets of values, one line each
private function _Differences pBefore, pAfter
   local tKey, tOut
   repeat for each key tKey in pBefore
      if pAfter[tKey] is not pBefore[tKey] then
         put tKey & ": [" & line 1 of pBefore[tKey] & "] is now [" & line 1 of pAfter[tKey] & "]" & return after tOut
      end if
   end repeat
   repeat for each key tKey in pAfter
      if tKey is not among the keys of pBefore then
         put tKey & ": not there before" & return after tOut
      end if
   end repeat
   return tOut
end _Differences

on TestAStackComesBackInEveryFormat
   TestSkipIfNot "write"

   local tBefore, tFiles, tFormat, tName, tDifferences
   _MakeStack "StackFormats"
   put _Values("StackFormats") into tBefore
   TestAssert "the stack has what it was given", the number of elements of tBefore > 50
   repeat for each item tFormat in kFormats & ",newest"
      put _TempFile() into tFiles[tFormat]
      if tFormat is "newest" then
         save stack "StackFormats" as tFiles[tFormat] with newest format
      else
         save stack "StackFormats" as tFiles[tFormat] with format tFormat
      end if
      TestAssert "format" && tFormat & ": saved", the result is empty
   end repeat
   delete stack "StackFormats"

   repeat for each item tFormat in kFormats & ",newest"
      lock messages
      try
         put the short name of stack tFiles[tFormat] into tName
      catch tError
         put empty into tName
      end try
      unlock messages
      TestAssert "format" && tFormat & ": the stack opens", tName is "StackFormats"
      if tName is not "StackFormats" then
         next repeat
      end if
      put _Differences(tBefore, _Values(tName)) into tDifferences
      TestDiagnostic "format" && tFormat & ":" && the number of elements of tBefore && "things" & return & tDifferences
      TestAssert "format" && tFormat & ": everything comes back as it was", tDifferences is empty
      delete stack tName
   end repeat
end TestAStackComesBackInEveryFormat

on TestAStackComesBackFromItsData
   -- From data, a stack is read from memory, whose size the readers know
   -- as they know a file's
   TestSkipIfNot "write"

   local tBefore, tFile, tFormat, tData, tDifferences, tDefault
   put the defaultStack into tDefault
   _MakeStack "StackFormatsData"
   put _Values("StackFormatsData") into tBefore
   repeat for each item tFormat in "2.7,newest"
      put _TempFile() into tFile
      if tFormat is "newest" then
         save stack "StackFormatsData" as tFile with newest format
      else
         save stack "StackFormatsData" as tFile with format tFormat
      end if
      delete stack "StackFormatsData"
      put url ("binfile:" & tFile) into tData
      lock messages
      go invisible stack tData
      unlock messages
      TestAssert "format" && tFormat & ": the stack opens from its data", there is a stack "StackFormatsData"
      if there is not a stack "StackFormatsData" then
         exit TestAStackComesBackFromItsData
      end if
      put _Differences(tBefore, _Values("StackFormatsData")) into tDifferences
      TestDiagnostic "format" && tFormat & ":" & return & tDifferences
      TestAssert "format" && tFormat & ": everything comes back as it was", tDifferences is empty
   end repeat
   delete stack "StackFormatsData"
   set the defaultStack to tDefault
end TestAStackComesBackFromItsData

-- The bytes of a number as the stack file has it (big-endian)
private function _U32 pNumber
   return binaryEncode("M", pNumber)
end _U32

-- A stack saved in the 2.7 format with the fields of pTexts (by name, in
-- that order) and a last field, "Last", whose text is "x", with the text
-- of each field of pTexts made compact text: its card id with the top bit
-- set and its lines in one string (numToByte(10) between them), as old
-- engines wrote it. Empty when the records are not where they are looked
-- for
private function _CompactTextStack pName, pFields, pTexts
   local tFile, tData, tCard, tIds, tField, tFieldAt, tAt, tNext, tNextField, tIndex, tRecord, tDefault
   put the defaultStack into tDefault
   lock messages
   create invisible stack pName
   set the defaultStack to pName
   repeat for each item tField in pFields & ",Last"
      create field tField
      put the id of field tField into tIds[tField]
   end repeat
   put "x" into field "Last"
   put the id of this card into tCard
   put _TempFile() into tFile
   save stack pName as tFile with format "2.7"
   set the defaultStack to tDefault
   delete stack pName
   unlock messages

   -- Each field is saved as its record (OT_FIELD, 10, and its id), then its
   -- text on the card (OT_FDATA, 11, the card's id, then its paragraphs,
   -- each OT_PARAGRAPH, 12, and its blocks), up to the next field's record
   put url ("binfile:" & tFile) into tData
   put 0 into tIndex
   repeat for each item tField in pFields
      add 1 to tIndex
      put item tIndex + 1 of (pFields & ",Last") into tNextField
      put byteOffset(numToByte(10) & _U32(tIds[tField]), tData) into tFieldAt
      if tFieldAt is 0 then
         return empty
      end if
      put byteOffset(numToByte(11) & _U32(tCard) & numToByte(12), tData, tFieldAt) into tAt
      if tAt is 0 then
         return empty
      end if
      add tFieldAt to tAt
      put byteOffset(numToByte(10) & _U32(tIds[tNextField]), tData, tAt) into tNext
      if tNext is 0 then
         return empty
      end if
      add tAt to tNext
      -- The compact text: its card id with the top bit, then a string of a
      -- byte's length that counts its nul, or 0 when it is empty
      put numToByte(11) & _U32(tCard + 2147483648) into tRecord
      if pTexts[tField] is empty then
         put numToByte(0) after tRecord
      else
         put numToByte(the number of bytes of pTexts[tField] + 1) & pTexts[tField] & numToByte(0) after tRecord
      end if
      put tRecord into byte tAt to tNext - 1 of tData
   end repeat
   put tData into url ("binfile:" & tFile)
   return tFile
end _CompactTextStack

private function _OpenStack pFile
   local tName
   lock messages
   try
      put the short name of stack pFile into tName
   catch tError
      put empty into tName
   end try
   unlock messages
   return tName
end _OpenStack

on TestCompactFieldTextKeepsItsLines
   -- Each line is a paragraph, which keeps the nul after it as a character,
   -- as before
   TestSkipIfNot "write"

   local tTexts, tFile, tName, tField
   put "one" & numToByte(10) & "two" & numToByte(10) & "three" into tTexts["Lines"]
   put _CompactTextStack("CompactLines", "Lines", tTexts) into tFile
   TestAssert "the field's text is found in the 2.7 file", tFile is not empty
   put _OpenStack(tFile) into tName
   TestAssert "the stack opens", tName is "CompactLines"
   if tName is not "CompactLines" then
      exit TestCompactFieldTextKeepsItsLines
   end if
   put the long id of field "Lines" of card 1 of stack tName into tField
   TestAssert "the field has the three lines", the text of tField is \
         "one" & numToChar(0) & return & "two" & numToChar(0) & return & "three" & numToChar(0)
   TestAssert "its htmlText", the htmlText of tField is \
         "<p>one&#0;</p>" & return & "<p>two&#0;</p>" & return & "<p>three&#0;</p>"
   TestAssert "the next field is read where it was", the text of field "Last" of card 1 of stack tName is "x"
   delete stack tName
end TestCompactFieldTextKeepsItsLines

on TestEmptyCompactFieldTextIsEmpty
   -- An empty one is no string, and strtok went on from the string it had
   -- read last (the field before it: its freed memory) or from none
   TestSkipIfNot "write"

   local tTexts, tFile, tName
   put "one" & numToByte(10) & "two" into tTexts["Before"]
   put empty into tTexts["Empty"]
   put _CompactTextStack("CompactEmpty", "Before,Empty", tTexts) into tFile
   TestAssert "the fields' text is found in the 2.7 file", tFile is not empty
   put _OpenStack(tFile) into tName
   TestAssert "the stack opens", tName is "CompactEmpty"
   if tName is not "CompactEmpty" then
      exit TestEmptyCompactFieldTextIsEmpty
   end if
   TestAssert "the field before it has its lines", \
         the text of field "Before" of card 1 of stack tName is "one" & numToChar(0) & return & "two" & numToChar(0)
   TestAssert "the empty field is empty", the text of field "Empty" of card 1 of stack tName is empty
   TestAssert "its htmlText", the htmlText of field "Empty" of card 1 of stack tName is "<p></p>"
   TestAssert "the next field is read where it was", the text of field "Last" of card 1 of stack tName is "x"
   delete stack tName
end TestEmptyCompactFieldTextIsEmpty

-- An array whose keys and text have characters that are not native
private function _UnicodeArray
   local tArray
   put "v" into tArray[numToCodepoint(26412)]
   put "w" into tArray["n"][numToCodepoint(26085)]
   put numToCodepoint(233) & numToCodepoint(26085) into tArray["n"]["text"]
   return tArray
end _UnicodeArray

on TestUnicodeCustomPropertiesComeBackFromTheNewerFormats
   TestSkipIfNot "write"

   local tArray, tFormat, tFile, tName
   put _UnicodeArray() into tArray
   repeat for each item tFormat in "7.0,8.0,8.1,newest"
      lock messages
      create invisible stack "UnicodeProps"
      set the customProperties["s"] of stack "UnicodeProps" to tArray
      put _TempFile() into tFile
      if tFormat is "newest" then
         save stack "UnicodeProps" as tFile with newest format
      else
         save stack "UnicodeProps" as tFile with format tFormat
      end if
      delete stack "UnicodeProps"
      unlock messages
      put _OpenStack(tFile) into tName
      TestAssert "format" && tFormat & ": the stack opens", tName is "UnicodeProps"
      if tName is not "UnicodeProps" then
         next repeat
      end if
      TestAssert "format" && tFormat & ": its keys and text come back", \
            the customProperties["s"] of stack tName is tArray
      delete stack tName
   end repeat
end TestUnicodeCustomPropertiesComeBackFromTheNewerFormats

on TestALegacySaveLeavesTheStackAsItWas
   -- The formats before 7.0 write "?" for such a character. The key itself
   -- was changed to "?", and a key is shared by every array with it: the
   -- stack in memory and the script's own array had "?" keys, and the key
   -- they had found nothing
   TestSkipIfNot "write"

   local tArray, tFormat, tFile, tName, tProps, tExpected
   put _UnicodeArray() into tArray
   put "v" into tExpected["?"]
   put "w" into tExpected["n"]["?"]
   put numToCodepoint(233) & "?" into tExpected["n"]["text"]
   repeat for each item tFormat in "2.7,5.5"
      lock messages
      create invisible stack "LegacyProps"
      set the customProperties["s"] of stack "LegacyProps" to tArray
      put _TempFile() into tFile
      save stack "LegacyProps" as tFile with format tFormat
      put the customProperties["s"] of stack "LegacyProps" into tProps
      TestAssert "format" && tFormat & ": the stack keeps its keys", \
            tProps[numToCodepoint(26412)] is "v" and tProps["n"][numToCodepoint(26085)] is "w"
      TestAssert "format" && tFormat & ": and the script's array", \
            tArray[numToCodepoint(26412)] is "v" and tArray["n"][numToCodepoint(26085)] is "w"
      delete stack "LegacyProps"
      unlock messages
      put _OpenStack(tFile) into tName
      TestAssert "format" && tFormat & ": the stack opens", tName is "LegacyProps"
      if tName is not "LegacyProps" then
         next repeat
      end if
      TestAssert "format" && tFormat & ": its file has ? for them, as before", \
            the customProperties["s"] of stack tName is tExpected
      delete stack tName
   end repeat
end TestALegacySaveLeavesTheStackAsItWas

on TestALegacySaveOfAnyTextOpens
   -- Text with a character outside the BMP, or one that NFC composes, and
   -- an empty array, in an array custom property, were measured as more
   -- than is written: a stack saved in these formats could not be opened
   TestSkipIfNot "write"

   local tArray, tFormat, tFile, tName, tProps, tDefault
   put numToCodepoint(128512) & "end" into tArray["n"]["emoji"]
   put "e" & numToCodepoint(769) into tArray["n"]["accent"]
   put 1 into tArray["n"]["empty"]["x"]
   delete variable tArray["n"]["empty"]["x"]
   put "after" into tArray["n"]["z"]
   repeat for each item tFormat in "2.7,5.5"
      put the defaultStack into tDefault
      lock messages
      create invisible stack "LegacyText"
      set the defaultStack to "LegacyText"
      set the customProperties["s"] of stack "LegacyText" to tArray
      create field "After"
      put "the field after" into field "After"
      set the defaultStack to tDefault
      put _TempFile() into tFile
      save stack "LegacyText" as tFile with format tFormat
      delete stack "LegacyText"
      unlock messages
      put _OpenStack(tFile) into tName
      TestAssert "format" && tFormat & ": the stack opens", tName is "LegacyText"
      if tName is not "LegacyText" then
         next repeat
      end if
      put the customProperties["s"] of stack tName into tProps
      -- (each character as these formats keep it: one native character)
      TestAssert "format" && tFormat & ": the emoji is ?", tProps["n"]["emoji"] is "?end"
      TestAssert "format" && tFormat & ": the accent is on its e", tProps["n"]["accent"] is numToCodepoint(233)
      TestAssert "format" && tFormat & ": the empty array is empty", \
            "empty" is among the keys of tProps["n"] and tProps["n"]["empty"] is empty
      TestAssert "format" && tFormat & ": what follows them is read", \
            tProps["n"]["z"] is "after" and the text of field "After" of card 1 of stack tName is "the field after"
      delete stack tName
   end repeat
end TestALegacySaveOfAnyTextOpens

on TestALegacySaveIsTheSameWhicheverCardIsOpen
   -- A legacy save gives the text blocks of a field a flag (F_HAS_TAB) from
   -- the layout of their paragraph. Once the card of the field had been
   -- left, it read that layout from memory that had been freed, and wrote
   -- whatever was there: the file differed with the card that was open
   -- (and an engine built with ASan stops on the read)
   TestSkipIfNot "write"

   local tDefault, tFormat, tFile, tOpen, tLeft
   put the defaultStack into tDefault
   lock messages
   create invisible stack "LegacyTabs"
   set the defaultStack to "LegacyTabs"
   create field "Tabbed"
   set the text of field "Tabbed" to "plain" & return & "a" & tab & "b" & tab & "c"
   create card "Other"
   go to card 1 of stack "LegacyTabs"
   repeat for each item tFormat in "2.7,5.5"
      -- (the formattedWidth lays the field out)
      get the formattedWidth of field "Tabbed" of card 1 of stack "LegacyTabs"
      put _TempFile() into tFile
      save stack "LegacyTabs" as tFile with format tFormat
      put url ("binfile:" & tFile) into tOpen
      go to card "Other" of stack "LegacyTabs"
      put _TempFile() into tFile
      save stack "LegacyTabs" as tFile with format tFormat
      put url ("binfile:" & tFile) into tLeft
      TestAssert "format" && tFormat & ": the file is the same once the field's card is left", \
            tOpen is not empty and tLeft is tOpen
      go to card 1 of stack "LegacyTabs"
   end repeat
   set the defaultStack to tDefault
   delete stack "LegacyTabs"
   unlock messages
end TestALegacySaveIsTheSameWhicheverCardIsOpen
