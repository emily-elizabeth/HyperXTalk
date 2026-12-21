script "com.hyperxtalk.plugin.hxtguides"
/*
hxtGuides: alignment guides and snapping for the IDE.

While objects are dragged with the pointer tool, lines show where the selection
lines up with other objects or with the card, and the selection snaps to nearby
alignments. The guides are a small pool of graphics that is reused while
dragging and removed when the drag ends and before a stack is saved.

Based on DevGuides 1.0.7 by FerrusLogic (now DTByte-Ltd), whose repository,
https://github.com/DTByte-Ltd/DevGuides, is archived. That code was released
under the MIT licence, which asks for this notice to be kept:

   MIT License

   Copyright (c) 2021 FerrusLogic

   Permission is hereby granted, free of charge, to any person obtaining a copy
   of this software and associated documentation files (the "Software"), to deal
   in the Software without restriction, including without limitation the rights
   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
   copies of the Software, and to permit persons to whom the Software is
   furnished to do so, subject to the following conditions:

   The above copyright notice and this permission notice shall be included in all
   copies or substantial portions of the Software.

   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
   SOFTWARE.
*/

local sUpdateID      -- id of the pending hxtGuidesUpdate message
local sHideID        -- id of the pending hxtGuidesHide message
local sPool          -- sPool[n] is the long id of the n-th guide graphic
local sPoolCard      -- the long id of the card the pool was made on
local sPoolUsed      -- how many pool graphics the current update has used
local sDrag          -- state of the drag in progress: key, dx, dy, mode, targets
local sIdle          -- selection and its rect, as last seen with the mouse up

constant kGuideLineColor = "255,0,255"
constant kGuideLabelColor = "56,56,255"
constant kGuideLineCardColor = "255,128,0"
constant kGuideLabelCardColor = "0,128,0"

-- How close, in pixels, a dragged selection must be to an alignment to snap to it.
-- 0 turns snapping off.
constant kSnapDistance = 4

-- The margin to keep between controls and the edges of the card. The edges of
-- the selection line up with, and snap to, this distance from the card's edges.
-- 0 turns the edge guides off.
constant kEdgeMargin = 20

constant kLabelWidth = 50
constant kLabelHeight = 18

-- How long the guides stay after an arrow key is released
constant kNudgeLinger = 800

-- How often to check that the mouse button has been released
constant kReleaseCheck = 200


on extensionInitialize
   if the target is not me or the long id of me is among the lines of the backScripts then pass extensionInitialize

   -- the guides are an IDE feature: do nothing in a standalone
   if not (the environment contains "development") then exit extensionInitialize

   insert the script of me into back
   set the _ideoverride of me to true

   revIDESubscribe "ideToolChanged"
   revIDESubscribe "ideMouseMove"
   revIDESubscribe "ideSelectedObjectChanged"

   put empty into sUpdateID
end extensionInitialize


on extensionFinalize
   if the target is not me then pass extensionFinalize
   _removeGuides
   revIDEUnsubscribeAll the long id of me
   remove the script of me from back
end extensionFinalize


/**

Title: hxtGuides

Author: Stam Kapetanakis

Type: plugin

Version: 1.2.0

Description:
Alignment guides and snapping for the IDE.

While you drag objects with the pointer tool, guide lines appear where the
selection lines up with another object or with the card: left, centre and
right, top, middle and bottom. The first guide in each direction also shows
the distance to the nearest object, or to the card edge, on each side.

While being moved, the selection snaps to an alignment that is within 4
pixels. Snapping is off while resizing, for objects with lockLoc set, and
while the grid is on, because the grid already rounds positions.

Guides are also shown while you nudge the selection with the arrow keys, and
while the Ctrl key is held as the mouse moves over the stack.

Edge guides mark a margin of 20 pixels inside the card: an edge of the
selection lines up with, and snaps to, that distance from the same edge of the
card.

Turn the guides off and on with Guides in the View menu.

The guides are temporary graphics on the card. They are removed when the drag
ends and before the stack is saved.

*/

# The docs parser takes the block above as the extension's description only
# when another doc block follows it, and this extension has no public handlers
# to document, so an empty one stands in.
/** */

on closeCard
   _removeGuides
   pass closeCard
end closeCard


on preOpenCard
   _removeGuides
   pass preOpenCard
end preOpenCard


-- The guides are real graphics on the user's card: never let them be saved
on saveStackRequest
   _removeGuides
   pass saveStackRequest
end saveStackRequest


on ideToolChanged
   _removeGuides
   put empty into sDrag
end ideToolChanged


on ideSelectedObjectChanged
   _removeGuides
   put empty into sDrag
   try
      _recordIdle the selectedObjects
   end try
end ideSelectedObjectChanged


on rawKeyDown pKeyCode
   if pKeyCode >= 65361 and pKeyCode <= 65364 then
      if _guidesAreOn() and _keyIsForUserStack() then _scheduleUpdate "nudge"
   end if
   pass rawKeyDown
end rawKeyDown


on rawKeyUp pKeyCode
   if pKeyCode >= 65361 and pKeyCode <= 65364 then
      if sPoolCard is not empty then
         _scheduleHide kNudgeLinger
      end if
   else if sPoolCard is not empty and the mouse is up then
      _removeGuides
   end if
   pass rawKeyUp
end rawKeyUp


on ideMouseMove pX, pY, pTarget
   if the tool is not "pointer tool" or the selectedObjects is empty or not _guidesAreOn() then
      if sPoolCard is not empty then _removeGuides
      exit ideMouseMove
   end if
   _scheduleUpdate "mouse"
end ideMouseMove


/*
Redraws the guides for the selected objects. pMode is "mouse" after a mouse
move and "nudge" after an arrow key.
*/
on hxtGuidesUpdate pMode
   local tDefaultStack, tError

   put empty into sUpdateID
   put the defaultStack into tDefaultStack

   lock screen
   lock messages
   try
      _update pMode
   catch tError
      -- kept for debugging: the cLastError of stack "com.hyperxtalk.plugin.hxtguides"
      set the cLastError of me to tError
      try
         _removeGuides
      end try
   end try
   try
      set the defaultStack to tDefaultStack
   end try
   unlock messages
   unlock screen

   if sPoolCard is not empty then
      if pMode is "nudge" then
         _scheduleHide kNudgeLinger
      else
         _scheduleHide kReleaseCheck
      end if
   end if
end hxtGuidesUpdate


-- Removes the guides once the mouse button and the Ctrl key are released,
-- which no message tells us about when the mouse does not move afterwards
on hxtGuidesHide
   put empty into sHideID
   if sPoolCard is empty then exit hxtGuidesHide
   if the mouse is up and the controlKey is up then
      _removeGuides
   else
      _scheduleHide kReleaseCheck
   end if
end hxtGuidesHide


private command _scheduleUpdate pMode
   if sUpdateID is not empty then cancel sUpdateID
   if sHideID is not empty then
      cancel sHideID
      put empty into sHideID
   end if
   send "hxtGuidesUpdate pMode" to me in 0 milliseconds
   put the result into sUpdateID
end _scheduleUpdate


private command _scheduleHide pDelay
   if sHideID is not empty then cancel sHideID
   send "hxtGuidesHide" to me in pDelay milliseconds
   put the result into sHideID
end _scheduleHide


-- The guides are switched with View > Guides, and are on until turned off
private function _guidesAreOn
   local tOn
   try
      put revIDEGetPreference("cGuides") is not false into tOn
   catch tOn
      put true into tOn
   end try
   return tOn
end _guidesAreOn


-- True when an arrow key went to a stack being edited with the pointer tool
private function _keyIsForUserStack
   local tSelected
   if the tool is not "pointer tool" then return false
   put the selectedObjects into tSelected
   if tSelected is empty then return false
   try
      return _stackOf(the long id of the target) is _stackOf(line 1 of tSelected)
   end try
   return false
end _keyIsForUserStack


private command _update pMode
   local tSelected, tObject, tStack, tCard, tMouseDown, tKey, tTargets
   local tLeft, tTop, tRight, tBottom, tRect, tLocked, tCanSnap, tShiftX, tShiftY
   local tCardWidth, tCardHeight

   put the selectedObjects into tSelected
   if the tool is not "pointer tool" or tSelected is empty or not _guidesAreOn() then
      _removeGuides
      exit _update
   end if

   put (the mouse is down) into tMouseDown
   if not tMouseDown and the controlKey is up and pMode is not "nudge" then
      _removeGuides
      put empty into sDrag
      _recordIdle tSelected
      exit _update
   end if

   repeat for each line tObject in tSelected
      if word 1 of tObject is among the words of "stack card" or there is not a tObject then
         _removeGuides
         exit _update
      end if
   end repeat

   put _stackOf(line 1 of tSelected) into tStack
   if _isIDEStack(tStack) or the cantModify of tStack then
      _removeGuides
      exit _update
   end if

   set the defaultStack to tStack
   put the long id of this card into tCard
   if _cardOf(line 1 of tSelected) is not tCard then
      _removeGuides
      exit _update
   end if

   -- the rect of the whole selection
   put false into tLocked
   repeat for each line tObject in tSelected
      put the rect of tObject into tRect
      if tLeft is empty then
         put item 1 of tRect into tLeft
         put item 2 of tRect into tTop
         put item 3 of tRect into tRight
         put item 4 of tRect into tBottom
      else
         put min(tLeft, item 1 of tRect) into tLeft
         put min(tTop, item 2 of tRect) into tTop
         put max(tRight, item 3 of tRect) into tRight
         put max(tBottom, item 4 of tRect) into tBottom
      end if
      if the lockLoc of tObject then put true into tLocked
   end repeat

   -- one drag lasts from a mouse down to the mouse up
   if tMouseDown then
      put the clickLoc & return & tSelected into tKey
      if sDrag["key"] is not tKey then
         put empty into sDrag
         put tKey into sDrag["key"]
         put 0 into sDrag["dx"]
         put 0 into sDrag["dy"]
      end if
   else
      put empty into sDrag
      put 0 into sDrag["dx"]
      put 0 into sDrag["dy"]
   end if

   -- what the selection can line up with; it cannot change during a drag
   if sDrag["targets"] is empty then
      put _targets(tCard, tSelected) into sDrag["targets"]
   end if
   put sDrag["targets"] into tTargets

   -- where the selection would be had it not been snapped
   subtract sDrag["dx"] from tLeft
   subtract sDrag["dx"] from tRight
   subtract sDrag["dy"] from tTop
   subtract sDrag["dy"] from tBottom

   -- Snap only while the selection is being moved: not while it is resized,
   -- and not when the engine's own grid is rounding its position.
   put false into tCanSnap
   if tMouseDown and kSnapDistance > 0 and not tLocked and not (the grid and the gridSize > 1) then
      if sDrag["mode"] is empty and sIdle["selection"] is tSelected then
         put sIdle["rect"] into tRect
         if (item 3 of tRect - item 1 of tRect) is not (tRight - tLeft) \
               or (item 4 of tRect - item 2 of tRect) is not (tBottom - tTop) then
            put "size" into sDrag["mode"]
         else if item 1 of tRect is not tLeft or item 2 of tRect is not tTop then
            put "move" into sDrag["mode"]
         end if
      end if
      put (sDrag["mode"] is "move") into tCanSnap
   end if

   if tCanSnap then
      put _snapOffset(tLeft, tRight, tTargets, 1, 3) into tShiftX
      put _snapOffset(tTop, tBottom, tTargets, 2, 4) into tShiftY
   else
      put sDrag["dx"] into tShiftX
      put sDrag["dy"] into tShiftY
   end if

   if tShiftX is not sDrag["dx"] or tShiftY is not sDrag["dy"] then
      local tDeltaX, tDeltaY, tTopLeft
      put tShiftX - sDrag["dx"] into tDeltaX
      put tShiftY - sDrag["dy"] into tDeltaY
      repeat for each line tObject in tSelected
         put the topLeft of tObject into tTopLeft
         add tDeltaX to item 1 of tTopLeft
         add tDeltaY to item 2 of tTopLeft
         set the topLeft of tObject to tTopLeft
      end repeat
      put tShiftX into sDrag["dx"]
      put tShiftY into sDrag["dy"]
   end if

   add tShiftX to tLeft
   add tShiftX to tRight
   add tShiftY to tTop
   add tShiftY to tBottom

   -- draw
   if sPoolCard is not tCard then _removeGuides
   put tCard into sPoolCard
   put 0 into sPoolUsed
   put the width of tCard into tCardWidth
   put the height of tCard into tCardHeight

   _drawAxis "x", tLeft, tTop, tRight, tBottom, tTargets, tCardWidth, tCardHeight
   _drawAxis "y", tLeft, tTop, tRight, tBottom, tTargets, tCardWidth, tCardHeight

   -- hide the pool graphics this update did not need
   local tIndex
   repeat with tIndex = sPoolUsed + 1 to the number of elements of sPool
      if the visible of sPool[tIndex] then set the visible of sPool[tIndex] to false
   end repeat

   if not tMouseDown then
      put empty into sDrag
      if the controlKey is up then _recordIdle tSelected
   end if
end _update


-- Remembers where the selection is while nothing is dragging it
private command _recordIdle pSelected
   local tObject, tRect, tLeft, tTop, tRight, tBottom

   put empty into sIdle
   repeat for each line tObject in pSelected
      if word 1 of tObject is among the words of "stack card" or there is not a tObject then exit _recordIdle
      put the rect of tObject into tRect
      if tLeft is empty then
         put item 1 of tRect into tLeft
         put item 2 of tRect into tTop
         put item 3 of tRect into tRight
         put item 4 of tRect into tBottom
      else
         put min(tLeft, item 1 of tRect) into tLeft
         put min(tTop, item 2 of tRect) into tTop
         put max(tRight, item 3 of tRect) into tRight
         put max(tBottom, item 4 of tRect) into tBottom
      end if
   end repeat
   if tLeft is empty then exit _recordIdle
   put pSelected into sIdle["selection"]
   put tLeft, tTop, tRight, tBottom into sIdle["rect"]
end _recordIdle


/*
Returns what the selection can be aligned with, one per line, as
left,top,right,bottom,kind. The first line is the card, the second the card
less its edge margin. The rest are the
visible controls beside the selection: the card's own controls and, when the
selection is inside a group, the other controls of that group.
*/
private function _targets pCard, pSelected
   local tList, tSkip, tObject, tWord, tIDs, tID, tControl, tOwnerGroup, tPoolIDs, tIndex

   put "0,0," & the width of pCard & comma & the height of pCard & ",card" into tList
   if kEdgeMargin > 0 and the width of pCard > 4 * kEdgeMargin and the height of pCard > 4 * kEdgeMargin then
      put return & kEdgeMargin, kEdgeMargin, the width of pCard - kEdgeMargin, \
            the height of pCard - kEdgeMargin, "margin" after tList
   end if

   -- leave out the selected objects and the groups they are in
   repeat for each line tObject in pSelected
      put true into tSkip[word 3 of tObject]
      repeat with tWord = 5 to the number of words of tObject - 2
         if word tWord of tObject is "card" then exit repeat
         if word tWord of tObject is "group" then put true into tSkip[word tWord + 2 of tObject]
      end repeat
   end repeat

   repeat for each element tControl in sPool
      put true into tPoolIDs[word 3 of tControl]
   end repeat

   put the childControlIDs of pCard into tIDs

   put line 1 of pSelected into tObject
   if word 5 of tObject is "group" then
      put "group id" && word 7 of tObject && "of" && pCard into tOwnerGroup
      if there is a tOwnerGroup then
         put return & the childControlIDs of tOwnerGroup after tIDs
      end if
   end if

   repeat for each line tID in tIDs
      if tID is empty or tSkip[tID] or tPoolIDs[tID] then next repeat
      put "control id" && tID && "of" && pCard into tControl
      if there is not a tControl then next repeat

      -- a guide left behind by an earlier session, or by the original DevGuides
      if word 1 of the name of tControl is "graphic" then
         if the cHxtGuide of tControl is true or \
               (the cTemporaryGraphic of tControl is true and the cDevDesigns of tControl is true) then
            try
               delete tControl
            end try
            next repeat
         end if
      end if

      if not the visible of tControl then next repeat
      put return & the rect of tControl & ",control" after tList
   end repeat

   return tList
end _targets


/*
Returns how far to move the selection along one axis so that its start,
centre or end meets the start, centre or end of the nearest target, or 0 when
nothing is within kSnapDistance. pStartItem and pEndItem say which items of a
target line hold that axis.
*/
private function _snapOffset pStart, pEnd, pTargets, pStartItem, pEndItem
   local tBest, tBestDistance, tTarget, tAnchors, tTargetAnchors, tAnchor, tTargetAnchor, tDelta

   put 0 into tBest
   put kSnapDistance + 1 into tBestDistance
   put pStart, (pStart + pEnd) div 2, pEnd into tAnchors

   repeat for each line tTarget in pTargets
      -- the edge margin is met only by the same edge of the selection
      if item 5 of tTarget is "margin" then
         repeat for each item tDelta in (item pStartItem of tTarget - pStart), (item pEndItem of tTarget - pEnd)
            if abs(tDelta) < tBestDistance then
               put abs(tDelta) into tBestDistance
               put tDelta into tBest
               if tDelta is 0 then return 0
            end if
         end repeat
         next repeat
      end if

      put item pStartItem of tTarget into tDelta
      put tDelta, (tDelta + item pEndItem of tTarget) div 2, item pEndItem of tTarget into tTargetAnchors
      repeat for each item tAnchor in tAnchors
         repeat for each item tTargetAnchor in tTargetAnchors
            put tTargetAnchor - tAnchor into tDelta
            if abs(tDelta) < tBestDistance then
               put abs(tDelta) into tBestDistance
               put tDelta into tBest
               if tDelta is 0 then return 0
            end if
         end repeat
      end repeat
   end repeat

   return tBest
end _snapOffset


/*
Draws the guides of one axis. For "x" these are the vertical lines through
the left, centre and right of the selection; for "y" the horizontal lines
through its top, centre and bottom. A line is drawn where the selection lines
up with a target, and spans the selection and the targets it lines up with.
The first line of the axis also shows the distance to the nearest of those
targets on each side.
*/
private command _drawAxis pAxis, pLeft, pTop, pRight, pBottom, pTargets, pCardWidth, pCardHeight
   local tStart, tEnd, tCrossStart, tCrossEnd, tStartItem, tEndItem, tCrossStartItem, tCrossEndItem
   local tAnchors, tAnchor, tAnchorNumber, tTarget, tTargetStart, tTargetEnd, tTargetCrossStart, tTargetCrossEnd
   local tEdge, tCardLength
   local tMatched, tWithCard, tMin, tMax, tBefore, tAfter, tPixel, tGapsDrawn, tLineColor, tLabelColor

   if pAxis is "x" then
      put pLeft into tStart
      put pRight into tEnd
      put pTop into tCrossStart
      put pBottom into tCrossEnd
      put 1 into tStartItem
      put 3 into tEndItem
      put 2 into tCrossStartItem
      put 4 into tCrossEndItem
      put pCardHeight into tCardLength
   else
      put pTop into tStart
      put pBottom into tEnd
      put pLeft into tCrossStart
      put pRight into tCrossEnd
      put 2 into tStartItem
      put 4 into tEndItem
      put 1 into tCrossStartItem
      put 3 into tCrossEndItem
      put pCardWidth into tCardLength
   end if

   put tStart, (tStart + tEnd) div 2, tEnd into tAnchors
   put false into tGapsDrawn
   put 0 into tAnchorNumber

   repeat for each item tAnchor in tAnchors
      add 1 to tAnchorNumber
      put false into tMatched
      put false into tWithCard
      put tCrossStart into tMin
      put tCrossEnd into tMax
      put empty into tBefore
      put empty into tAfter

      repeat for each line tTarget in pTargets
         put item tStartItem of tTarget into tTargetStart
         put item tEndItem of tTarget into tTargetEnd

         -- the edge margin is met only by the same edge of the selection,
         -- and its guide runs the length of the card
         if item 5 of tTarget is "margin" then
            if (tAnchorNumber is 1 and tAnchor is tTargetStart) \
                  or (tAnchorNumber is 3 and tAnchor is tTargetEnd) then
               put true into tMatched
               put true into tWithCard
               put 0 into tMin
               put tCardLength into tMax
            end if
            next repeat
         end if

         if tAnchor is not tTargetStart and tAnchor is not tTargetEnd \
               and tAnchor is not (tTargetStart + tTargetEnd) div 2 then next repeat

         put true into tMatched
         if item 5 of tTarget is "card" then put true into tWithCard
         put item tCrossStartItem of tTarget into tTargetCrossStart
         put item tCrossEndItem of tTarget into tTargetCrossEnd
         put min(tMin, tTargetCrossStart) into tMin
         put max(tMax, tTargetCrossEnd) into tMax

         -- the nearest edge of a target before and after the selection
         put empty into tEdge
         if tTargetCrossEnd <= tCrossStart then
            put tTargetCrossEnd into tEdge
         else if tTargetCrossStart <= tCrossStart then
            put tTargetCrossStart into tEdge
         end if
         if tEdge is not empty then
            if tBefore is empty or tEdge > tBefore then put tEdge into tBefore
         end if

         put empty into tEdge
         if tTargetCrossStart >= tCrossEnd then
            put tTargetCrossStart into tEdge
         else if tTargetCrossEnd >= tCrossEnd then
            put tTargetCrossEnd into tEdge
         end if
         if tEdge is not empty then
            if tAfter is empty or tEdge < tAfter then put tEdge into tAfter
         end if
      end repeat

      if not tMatched then next repeat

      if tWithCard then
         put kGuideLineCardColor into tLineColor
         put kGuideLabelCardColor into tLabelColor
      else
         put kGuideLineColor into tLineColor
         put kGuideLabelColor into tLabelColor
      end if

      -- The end of a rect is the pixel after its last one: draw on the last
      -- pixel, so the line is on the object and inside the card.
      put tAnchor into tPixel
      if tAnchorNumber is 3 then subtract 1 from tPixel
      if pAxis is "x" then
         put max(0, min(tPixel, pCardWidth - 1)) into tPixel
         _drawLine tPixel, tMin, tPixel + 1, tMax, tLineColor
      else
         put max(0, min(tPixel, pCardHeight - 1)) into tPixel
         _drawLine tMin, tPixel, tMax, tPixel + 1, tLineColor
      end if

      if tGapsDrawn then next repeat
      put true into tGapsDrawn

      if tBefore is not empty and tCrossStart - tBefore > 0 then
         if pAxis is "x" then
            _drawLine tPixel, tBefore, tPixel + 1, tCrossStart, tLabelColor
         else
            _drawLine tBefore, tPixel, tCrossStart, tPixel + 1, tLabelColor
         end if
         _drawLabel pAxis, tCrossStart - tBefore, tPixel, (tBefore + tCrossStart) div 2, tLabelColor, pCardWidth, pCardHeight
      end if

      if tAfter is not empty and tAfter - tCrossEnd > 0 then
         if pAxis is "x" then
            _drawLine tPixel, tCrossEnd, tPixel + 1, tAfter, tLabelColor
         else
            _drawLine tCrossEnd, tPixel, tAfter, tPixel + 1, tLabelColor
         end if
         _drawLabel pAxis, tAfter - tCrossEnd, tPixel, (tCrossEnd + tAfter) div 2, tLabelColor, pCardWidth, pCardHeight
      end if
   end repeat
end _drawAxis


private command _drawLine pLeft, pTop, pRight, pBottom, pColor
   local tGraphic

   put _poolGraphic() into tGraphic
   set the showName of tGraphic to false
   set the opaque of tGraphic to true
   set the backgroundColor of tGraphic to pColor
   set the foregroundColor of tGraphic to pColor
   set the rect of tGraphic to pLeft, pTop, pRight, pBottom
   set the visible of tGraphic to true
end _drawLine


/*
Draws a distance beside a guide, kept inside the card. pPixel is where the
guide is on its axis and pMiddle the middle of the gap being measured.
*/
private command _drawLabel pAxis, pDistance, pPixel, pMiddle, pColor, pCardWidth, pCardHeight
   local tGraphic, tLeft, tTop, tAlign

   if pAxis is "x" then
      -- a vertical guide: the label goes to its right when there is room
      if pPixel + 4 + kLabelWidth <= pCardWidth then
         put pPixel + 4 into tLeft
         put "left" into tAlign
      else
         put pPixel - 3 - kLabelWidth into tLeft
         put "right" into tAlign
      end if
      put pMiddle - kLabelHeight div 2 into tTop
   else
      -- a horizontal guide: the label goes above it when there is room
      put pMiddle - kLabelWidth div 2 into tLeft
      put "center" into tAlign
      if pPixel - kLabelHeight - 1 >= 0 then
         put pPixel - kLabelHeight - 1 into tTop
      else
         put pPixel + 2 into tTop
      end if
   end if

   put max(0, min(tLeft, pCardWidth - kLabelWidth)) into tLeft
   put max(0, min(tTop, pCardHeight - kLabelHeight)) into tTop

   put _poolGraphic() into tGraphic
   set the opaque of tGraphic to false
   set the foregroundColor of tGraphic to pColor
   set the textAlign of tGraphic to tAlign
   set the label of tGraphic to pDistance
   set the showName of tGraphic to true
   set the rect of tGraphic to tLeft, tTop, tLeft + kLabelWidth, tTop + kLabelHeight
   set the visible of tGraphic to true
end _drawLabel


-- Returns the next unused guide graphic, making one when the pool is used up
private function _poolGraphic
   local tGraphic

   add 1 to sPoolUsed
   if sPool[sPoolUsed] is not empty then
      if there is a sPool[sPoolUsed] then return sPool[sPoolUsed]
   end if

   reset the templateGraphic
   create invisible graphic "hxtGuide" in sPoolCard
   put it into tGraphic

   set the cHxtGuide of tGraphic to true
   set the lineSize of tGraphic to 0
   set the margins of tGraphic to 0
   set the blendLevel of tGraphic to 0
   set the cantSelect of tGraphic to true

   put tGraphic into sPool[sPoolUsed]
   return tGraphic
end _poolGraphic


private command _removeGuides
   local tGraphic, tLockMessages

   if sHideID is not empty then
      cancel sHideID
      put empty into sHideID
   end if

   if sPool is an array then
      put the lockMessages into tLockMessages
      lock messages
      repeat for each element tGraphic in sPool
         try
            if there is a tGraphic then delete tGraphic
         end try
      end repeat
      set the lockMessages to tLockMessages
   end if

   put empty into sPool
   put empty into sPoolCard
   put 0 into sPoolUsed
end _removeGuides


private function _cardOf pLongId
   return word (wordOffset("card", pLongId)) to -1 of pLongId
end _cardOf


private function _stackOf pLongId
   return word (wordOffset("stack", pLongId)) to -1 of pLongId
end _stackOf


-- pStack is a reference to a stack, as _stackOf returns it
private function _isIDEStack pStack
   local tName, tMainStack

   if there is not a pStack then return true

   put the mainStack of pStack into tMainStack
   if the _ideoverride of pStack is true or the _ideoverride of stack tMainStack is true then return true

   repeat for each item tName in (the short name of pStack) & comma & tMainStack
      if tName begins with "rev" or tName begins with "com.livecode." \
            or tName is among the items of "message box,answer dialog,ask dialog,home" then
         return true
      end if
   end repeat

   return false
end _isIDEStack
