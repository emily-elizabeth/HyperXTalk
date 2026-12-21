script "CoreGraphicsPointLists"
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

-- A graphic's points, marker points and dashes, and the global dashes,
-- through every way the engine makes or frees their lists: each property
-- set twice and read, a polygon closed and resized, a regular polygon
-- drawn and resized, a copy of the graphic, and a save and a load. The
-- engine made these lists with one function and freed them with another
-- (delete or delete[] for what malloc made, free for what new[] made).
-- That was harmless with the allocators the engine runs on, so these
-- results are the ones an older engine gives, but an engine built with
-- AddressSanitizer ended on each of them (.github/workflows/asan.yml runs
-- these tests on one every night).

local sFiles

on TestSetup
   create stack "PointLists"
   set the defaultStack to "PointLists"
end TestSetup

on TestTearDown
   local tFile
   if there is a stack "PointLists" then
      delete stack "PointLists"
   end if
   repeat for each element tFile in sFiles
      if there is a file tFile then
         delete file tFile
      end if
   end repeat
   put empty into sFiles
end TestTearDown

private function _Graphic pName, pStyle
   set the defaultStack to "PointLists"
   create graphic pName
   set the style of it to pStyle
   return the long id of it
end _Graphic

private function _Lines pText
   replace return with "|" in pText
   return pText
end _Lines

on TestAPolygonsPointsAreSetAgainAndCopied
   local tGraphic, tCopy
   put _Graphic("Shape", "polygon") into tGraphic
   -- an opaque polygon is closed, which makes a new list of its points
   set the opaque of tGraphic to true
   set the points of tGraphic to "10,10" & return & "50,10" & return & "50,50"
   TestAssert "the first points, closed", _Lines(the points of tGraphic) is "10,10|50,10|50,50|10,10"
   set the points of tGraphic to "0,0" & return & "40,0" & return & "40,40" & return & "0,40"
   TestAssert "the points set last, closed", _Lines(the points of tGraphic) is "0,0|40,0|40,40|0,40|0,0"
   set the relativePoints of tGraphic to "0,0" & return & "20,0" & return & "20,20"
   TestAssert "the relative points, closed", _Lines(the relativePoints of tGraphic) is "0,0|20,0|20,20|0,0"

   set the markerDrawn of tGraphic to true
   set the markerPoints of tGraphic to "0,0" & return & "4,0" & return & "4,4"
   set the markerPoints of tGraphic to "0,0" & return & "6,0" & return & "6,6" & return & "0,6"
   TestAssert "the marker points set last", _Lines(the markerPoints of tGraphic) is "0,0|6,0|6,6|0,6"

   clone tGraphic
   put it into tCopy
   TestAssert "a copy has the points", the relativePoints of tCopy is the relativePoints of tGraphic
   TestAssert "a copy has the marker points", the markerPoints of tCopy is the markerPoints of tGraphic
   delete tCopy

   set the markerPoints of tGraphic to empty
   TestAssert "the marker points can be emptied", the markerPoints of tGraphic is empty
   TestAssert "the original keeps its points", _Lines(the relativePoints of tGraphic) is "0,0|20,0|20,20|0,0"
end TestAPolygonsPointsAreSetAgainAndCopied

on TestAResizedPolygonKeepsItsShape
   local tGraphic
   put _Graphic("Shape", "polygon") into tGraphic
   set the opaque of tGraphic to true
   set the points of tGraphic to "0,0" & return & "40,0" & return & "40,40"
   -- a resize keeps the points as they were, to scale them from
   set the rect of tGraphic to "100,100,300,300"
   TestAssert "the points scaled", _Lines(the points of tGraphic) is "101,101|299,101|299,299|101,101"
   -- points set after a resize drop the points kept for it
   set the points of tGraphic to "0,0" & return & "40,0" & return & "40,40"
   set the rect of tGraphic to "10,10,90,90"
   TestAssert "the new points scaled", _Lines(the points of tGraphic) is "11,11|89,11|89,89|11,11"
   set the rect of tGraphic to "10,10,170,170"
   TestAssert "scaled again", _Lines(the points of tGraphic) is "11,11|169,11|169,169|11,11"
end TestAResizedPolygonKeepsItsShape

on TestARegularPolygonIsDrawnAndResized
   local tGraphic, tPicture
   put _Graphic("Regular", "regular") into tGraphic
   set the polySides of tGraphic to 5
   set the rect of tGraphic to "0,0,100,100"
   -- drawing a regular polygon makes its points, and a resize or a new
   -- line size drops them
   export snapshot from tGraphic to tPicture as PNG
   TestAssert "drawn", tPicture begins with numToByte(137) & "PNG"
   set the rect of tGraphic to "0,0,120,120"
   export snapshot from tGraphic to tPicture as PNG
   TestAssert "drawn again", tPicture begins with numToByte(137) & "PNG"
   set the lineSize of tGraphic to 3
   export snapshot from tGraphic to tPicture as PNG
   TestAssert "drawn with its new line size", tPicture begins with numToByte(137) & "PNG"
   TestAssert "five sides, closed", the number of lines of the effective points of tGraphic is 6
end TestARegularPolygonIsDrawnAndResized

on TestAGraphicsDashesAreSetAgainAndCopied
   local tGraphic, tCopy
   put _Graphic("Dashed", "line") into tGraphic
   set the points of tGraphic to "0,0" & return & "100,100"
   set the dashes of tGraphic to "4,2"
   set the dashes of tGraphic to "8,4,2,4"
   TestAssert "the dashes set last", the dashes of tGraphic is "8,4,2,4"
   -- dashes that are all 0 are none
   set the dashes of tGraphic to "0,0"
   TestAssert "dashes that are all 0", the dashes of tGraphic is empty
   set the dashes of tGraphic to "3,3"

   clone tGraphic
   put it into tCopy
   TestAssert "a copy has the dashes", the dashes of tCopy is "3,3"
   delete tCopy

   set the dashes of tGraphic to empty
   TestAssert "the dashes can be emptied", the dashes of tGraphic is empty
end TestAGraphicsDashesAreSetAgainAndCopied

on TestTheGlobalDashesAreSetAgain
   local tOld
   put the dashes into tOld
   set the dashes to "5,5"
   set the dashes to "6,2"
   TestAssert "the dashes set last", the dashes is "6,2"
   set the dashes to "0,0"
   TestAssert "dashes that are all 0", the dashes is empty
   set the dashes to tOld
   TestAssert "the dashes as they were", the dashes is tOld
end TestTheGlobalDashesAreSetAgain

private function _Shape pGraphic
   return _Lines(the relativePoints of pGraphic) & "/" & _Lines(the markerPoints of pGraphic) & \
         "/" & the dashes of pGraphic
end _Shape

on TestPointsAndDashesComeBackFromTheFile
   TestSkipIfNot "write"

   local tGraphic, tBefore, tFormat, tFile, tAfter
   put _Graphic("Saved", "polygon") into tGraphic
   set the points of tGraphic to "0,0" & return & "40,0" & return & "40,40" & return & "0,40"
   set the markerDrawn of tGraphic to true
   set the markerPoints of tGraphic to "0,0" & return & "6,0" & return & "6,6"
   set the dashes of tGraphic to "8,4,2,4"
   put _Shape(tGraphic) into tBefore

   repeat for each item tFormat in "2.7,5.5,7.0,8.1,newest"
      put the tempName into tFile
      put tFile into sFiles[tFormat]
      if tFormat is "newest" then
         save stack "PointLists" as tFile with newest format
      else
         save stack "PointLists" as tFile with format tFormat
      end if
      TestAssert "format" && tFormat & ": saved", the result is empty
   end repeat
   delete stack "PointLists"

   repeat for each item tFormat in "2.7,5.5,7.0,8.1,newest"
      put _Shape(the long id of graphic "Saved" of stack sFiles[tFormat]) into tAfter
      TestAssert "format" && tFormat & ": the points and dashes come back", tAfter is tBefore
      delete stack "PointLists"
   end repeat
end TestPointsAndDashesComeBackFromTheFile
