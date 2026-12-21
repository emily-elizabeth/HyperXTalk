script "CoreFieldTabLists"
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

-- The tab stops and tab alignments of a field and of its lines, through
-- every way the engine makes or frees their lists: each property set
-- twice and read, a copy of the field, the htmlText and the styledText
-- that set them, and a save and a load. The engine made these lists with
-- one function and freed them with another (delete for what malloc made,
-- free for what new[] made). That was harmless with the allocators the
-- engine runs on, so these results are the ones an older engine gives,
-- but an engine built with AddressSanitizer ended on each of them
-- (.github/workflows/asan.yml runs these tests on one every night).

local sFiles

on TestSetup
   create stack "TabLists"
   set the defaultStack to "TabLists"
end TestSetup

on TestTearDown
   local tFile
   if there is a stack "TabLists" then
      delete stack "TabLists"
   end if
   repeat for each element tFile in sFiles
      if there is a file tFile then
         delete file tFile
      end if
   end repeat
   put empty into sFiles
end TestTearDown

private function _Field pName
   set the defaultStack to "TabLists"
   create field pName
   return the long id of it
end _Field

on TestAFieldsTabStopsAreSetAgainAndCopied
   local tField, tCopy
   put _Field("Tabbed") into tField
   set the tabStops of tField to "10,20"
   set the tabStops of tField to "30,60,90"
   set the tabAlign of tField to "left,center,right"
   set the tabAlign of tField to "right,left"
   TestAssert "the tab stops set last", the tabStops of tField is "30,60,90"
   TestAssert "the tab alignments set last", the tabAlign of tField is "right,left"

   clone tField
   put it into tCopy
   TestAssert "a copy has the tab stops", the tabStops of tCopy is "30,60,90"
   TestAssert "a copy has the tab alignments", the tabAlign of tCopy is "right,left"
   delete tCopy

   set the tabStops of tField to empty
   TestAssert "the tab stops can be emptied", the tabStops of tField is empty
   TestAssert "the original keeps its alignments", the tabAlign of tField is "right,left"
end TestAFieldsTabStopsAreSetAgainAndCopied

on TestALinesTabStopsAreSetAgainAndCopied
   local tField, tCopy
   put _Field("Lines") into tField
   set the tabStops of tField to "30,60,90"
   set the text of tField to "a" & tab & "b" & return & "c" & tab & "d"
   set the tabStops of line 1 of tField to "15,30"
   set the tabStops of line 1 of tField to "25,50,75"
   set the tabAlign of line 1 of tField to "center"
   set the tabAlign of line 1 of tField to "right,center"
   TestAssert "the line's tab stops set last", the tabStops of line 1 of tField is "25,50,75"
   TestAssert "the line's tab widths", the tabWidths of line 1 of tField is "25,25,25"
   TestAssert "the line's tab alignments set last", the tabAlign of line 1 of tField is "right,center"
   TestAssert "a line without its own has none", the tabStops of line 2 of tField is empty
   TestAssert "a line without its own has the field's in effect", \
         the effective tabStops of line 2 of tField is "30,60,90"

   clone tField
   put it into tCopy
   TestAssert "a copy's line has the tab stops", the tabStops of line 1 of tCopy is "25,50,75"
   TestAssert "a copy's line has the tab alignments", the tabAlign of line 1 of tCopy is "right,center"
   TestAssert "a copy's other line has none", the tabStops of line 2 of tCopy is empty
   delete tCopy

   set the tabStops of line 1 of tField to empty
   TestAssert "the line's tab stops can be emptied", the tabStops of line 1 of tField is empty
   TestAssert "the emptied line has the field's in effect", \
         the effective tabStops of line 1 of tField is "30,60,90"
end TestALinesTabStopsAreSetAgainAndCopied

on TestTheHtmlTextAndStyledTextSetALinesTabStops
   local tField, tOther, tStyled
   put _Field("Html") into tField
   set the htmlText of tField to "<p tabstops=" & quote & "10,20" & quote && \
         "tabalign=" & quote & "center" & quote & ">a" & tab & "b</p><p>c</p>"
   TestAssert "the htmlText's tab stops", the tabStops of line 1 of tField is "10,20"
   TestAssert "the htmlText's tab alignments", the tabAlign of line 1 of tField is "center"
   TestAssert "the htmlText gives them back", the htmlText of tField contains \
         "<p tabstops=" & quote & "10,20" & quote && "tabalign=" & quote & "center" & quote & ">"

   -- the second tabstops of a tag replaces the first
   set the htmlText of tField to "<p tabstops=" & quote & "10" & quote && \
         "tabstops=" & quote & "40,80" & quote & ">x</p>"
   TestAssert "the tag's last tab stops", the tabStops of line 1 of tField is "40,80"

   -- tab stops that are not numbers are left out, as before
   set the htmlText of tField to "<p tabstops=" & quote & "10,x" & quote & ">y</p>"
   TestAssert "tab stops that are not numbers", the tabStops of line 1 of tField is empty

   set the htmlText of tField to "<p tabstops=" & quote & "40,80" & quote & ">x</p>"
   put the styledText of tField into tStyled
   TestAssert "the styledText has them", tStyled[1]["style"]["tabStops"] is "40,80"
   put _Field("Styled") into tOther
   set the styledText of tOther to tStyled
   TestAssert "the styledText sets them", the tabStops of line 1 of tOther is "40,80"
end TestTheHtmlTextAndStyledTextSetALinesTabStops

private function _Tabs pField
   return the tabStops of pField & "/" & the tabAlign of pField & "/" & \
         the tabStops of line 1 of pField & "/" & the tabAlign of line 1 of pField & "/" & \
         the tabStops of line 2 of pField
end _Tabs

on TestTabStopsComeBackFromTheFile
   TestSkipIfNot "write"

   local tField, tBefore, tFormat, tFile, tAfter
   put _Field("Saved") into tField
   set the tabStops of tField to "30,60,90"
   set the tabAlign of tField to "right,left"
   set the text of tField to "a" & tab & "b" & return & "c" & tab & "d"
   set the tabStops of line 1 of tField to "25,50,75"
   set the tabAlign of line 1 of tField to "right,center"
   put _Tabs(tField) into tBefore

   -- a line's tab stops are kept from the 5.5 format on
   repeat for each item tFormat in "5.5,7.0,8.1,newest"
      put the tempName into tFile
      put tFile into sFiles[tFormat]
      if tFormat is "newest" then
         save stack "TabLists" as tFile with newest format
      else
         save stack "TabLists" as tFile with format tFormat
      end if
      TestAssert "format" && tFormat & ": saved", the result is empty
   end repeat
   delete stack "TabLists"

   repeat for each item tFormat in "5.5,7.0,8.1,newest"
      put _Tabs(the long id of field "Saved" of stack sFiles[tFormat]) into tAfter
      TestAssert "format" && tFormat & ": the tab stops come back", tAfter is tBefore
      delete stack "TabLists"
   end repeat
end TestTabStopsComeBackFromTheFile
