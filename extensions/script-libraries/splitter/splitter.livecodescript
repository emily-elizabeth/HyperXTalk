script "com.hyperxtalk.library.splitter"
/*
hxtSplitter: a draggable divider between two controls on a card.

Use it as a behaviour, never as a library (do not 'start using' it):

   set the behavior of graphic "Bar" to the long id of stack "com.hyperxtalk.library.splitter"
   set the splitFirst of graphic "Bar" to the long id of group "Sidebar"
   set the splitSecond of graphic "Bar" to the long id of field "Content"

The control it is given to is the bar. A tall bar splits left and right,
a wide one splits top and bottom. Dragging the bar resizes the control on
either side of it. The outer edges of the two controls stay where they are.

Properties of the bar (all are set and read like built-in properties):

   splitFirst         the control to the left of (or above) the bar
   splitSecond        the control to the right of (or below) the bar
   splitOrientation   "vertical" (a vertical bar, the default for a tall
                      control) or "horizontal"
   splitPosition      the size of the first control in pixels. Setting a
                      value between 0 and 1 sets it as a fraction instead
   splitFraction      the same, as a fraction of the room there is (read only)
   splitMinFirst      the smallest size of the first control (default 40)
   splitMinSecond     the smallest size of the second control (default 40)
   splitGap           the space between the bar and each control (default 0)
   splitGapFirst      the same for the first control alone
   splitGapSecond     the same for the second control alone
   splitRect          the rectangle the two controls and the bar fill. Set it
                      in a resizeStack handler to lay all three out again
   splitKeep          what stays the same when the splitRect changes: "first"
                      (the default), "second" or "fraction"
   splitShrink        what happens to the second control when the bar moves
                      towards it: "resize" (the default) makes it smaller;
                      with "displace" it keeps its size and is pushed along
                      by the bar, past the edge of the splitRect. Either way
                      it grows when there is more room than it fills. The
                      first control is always resized: its outer edge
                      never moves
   splitCollapsible   "first", "second" or "none" (the default): the side a
                      double-click on the bar hides and shows again
   splitCollapsed     true while that side is hidden
   splitCursor        the cursor shown over the bar (empty for the bar's own
                      resize cursor)
   splitVisible       shows or hides the bar and both controls

Each control is sent resizeControl after the bar has resized it. A group
used as one of the controls has its lockLoc set to true, so that it keeps
the size it is given. A bar inside that group (two fields and a bar grouped
together, say) is laid out again to follow the group; anything else inside
it is not moved, which is for the group's own resizeControl handler to do.

Either control can be another bar that has this behaviour, which gives
three or more panes: the inner bar and its two controls are then laid out
as one.

Messages sent to the bar:

   splitterResized pPosition   after the bar or its controls have been
                               laid out again, whatever the cause
   splitterMoved pPosition     when the user lets go after a drag, or has
                               double-clicked to hide or show a side

and to each of the two controls:

   resizeControl               after the bar has changed its size

The properties are handled by getProp and setProp, so they do nothing
while messages are locked.
*/

# Loading the stack is all it takes to use it as a behaviour. These two let
# it also be loaded as a script library extension, which looks for them.
on extensionInitialize
   if the target is me and the environment contains "development" then
      set the _ideoverride of me to true
   end if
end extensionInitialize

on extensionFinalize
end extensionFinalize

/**

Title: Splitter

Author: Stam Kapetanakis

Type: library

Version: 1.0.0

Description:
A behaviour that turns a control into a draggable divider between two
other controls on the same card. Set it as the behavior of the control
that is to be the bar, then set the bar's splitFirst and splitSecond
properties to the two controls it sits between. Dragging the bar resizes
them; setting the bar's splitRect lays all three out again, for example
when the window is resized.

The bar's other properties are splitOrientation, splitPosition,
splitFraction, splitMinFirst, splitMinSecond, splitGap, splitGapFirst,
splitGapSecond, splitKeep, splitShrink, splitCollapsible, splitCollapsed,
splitCursor and splitVisible. It is sent
splitterResized after every layout and splitterMoved when the user has
finished moving it.

*/

# The docs parser takes the block above as the library's description only
# when another doc block follows it, and this library has no public handlers
# to document, so an empty one stands in.
/** */

constant kDefaultMinimum = 40
constant kPullOutDistance = 4
# The resize cursors, as PNG images in base64. The engine has none of its
# own on every platform, so the bar brings these with it.
constant kCursorSize = 24
constant kCursorLeftRight = "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAYAAADgdz34AAAAZUlEQVR42mNgGAXUAP9xAKpagGwPjD04LcAWBIQsIDrY8BlAyAI0efyGk2sBTkvQDafEAgxLsBmOLWViswBdHqsl2CRxYVyG4VNPHwtoGkQ0j2S6JFO6ZDS6FBXDozQdkApnZAMABzCpc8RspeIAAAAASUVORK5CYII="
constant kCursorUpDown = "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAYAAADgdz34AAAAaklEQVR42tWWwQoAIAhD/f+fXlcJKss5addgr1xpZkFhkjHlTOFZJeZUyMqcAjmZpyERcw95PsF0c7BYAiXs1I4lABy0K1GoXDfBPgUOknoBrSVKh/z/O5C2ClmzK2vX5QNHMjIlQz/7bRkHMKlz6sWSCQAAAABJRU5ErkJggg=="

local sDragging
local sDragOffset
local sDragMoved
local sCursorLocked

################################################################################
# Properties
################################################################################

getProp splitIsSplitter
   if __isLibrary() then pass splitIsSplitter
   return true
end splitIsSplitter

getProp splitOrientation
   if __isLibrary() then pass splitOrientation
   local tValue
   put __stored("orientation") into tValue
   if tValue is not empty then
      return tValue
   end if
   if the height of me >= the width of me then
      return "vertical"
   end if
   return "horizontal"
end splitOrientation

setProp splitOrientation pValue
   if __isLibrary() then pass splitOrientation
   if pValue is not among the items of "vertical,horizontal" then
      __fail "the splitOrientation is vertical or horizontal"
   end if
   __store "orientation", pValue
end splitOrientation

getProp splitFirst
   if __isLibrary() then pass splitFirst
   return __pane("first")
end splitFirst

setProp splitFirst pControl
   if __isLibrary() then pass splitFirst
   __setPane "first", pControl
end splitFirst

getProp splitSecond
   if __isLibrary() then pass splitSecond
   return __pane("second")
end splitSecond

setProp splitSecond pControl
   if __isLibrary() then pass splitSecond
   __setPane "second", pControl
end splitSecond

getProp splitMinFirst
   if __isLibrary() then pass splitMinFirst
   return __stored("minFirst", kDefaultMinimum)
end splitMinFirst

setProp splitMinFirst pValue
   if __isLibrary() then pass splitMinFirst
   __storeSize "minFirst", pValue, "splitMinFirst"
   __refresh
end splitMinFirst

getProp splitMinSecond
   if __isLibrary() then pass splitMinSecond
   return __stored("minSecond", kDefaultMinimum)
end splitMinSecond

setProp splitMinSecond pValue
   if __isLibrary() then pass splitMinSecond
   __storeSize "minSecond", pValue, "splitMinSecond"
   __refresh
end splitMinSecond

# One number when the two gaps are the same, otherwise first,second.
getProp splitGap
   if __isLibrary() then pass splitGap
   if __gap("first") is __gap("second") then
      return __gap("first")
   end if
   return __gap("first"), __gap("second")
end splitGap

setProp splitGap pValue
   if __isLibrary() then pass splitGap
   if the number of items in pValue is 2 then
      __setGaps item 1 of pValue, item 2 of pValue, "splitGap"
   else
      __setGaps pValue, pValue, "splitGap"
   end if
end splitGap

getProp splitGapFirst
   if __isLibrary() then pass splitGapFirst
   return __gap("first")
end splitGapFirst

setProp splitGapFirst pValue
   if __isLibrary() then pass splitGapFirst
   __setGaps pValue, __gap("second"), "splitGapFirst"
end splitGapFirst

getProp splitGapSecond
   if __isLibrary() then pass splitGapSecond
   return __gap("second")
end splitGapSecond

setProp splitGapSecond pValue
   if __isLibrary() then pass splitGapSecond
   __setGaps __gap("first"), pValue, "splitGapSecond"
end splitGapSecond

getProp splitKeep
   if __isLibrary() then pass splitKeep
   return __stored("keep", "first")
end splitKeep

setProp splitKeep pValue
   if __isLibrary() then pass splitKeep
   if pValue is not among the items of "first,second,fraction" then
      __fail "the splitKeep is first, second or fraction"
   end if
   __store "keep", pValue
end splitKeep

getProp splitShrink
   if __isLibrary() then pass splitShrink
   return __stored("shrink", "resize")
end splitShrink

setProp splitShrink pValue
   if __isLibrary() then pass splitShrink
   local tGeometry, tHave
   if pValue is not among the items of "resize,displace" then
      __fail "the splitShrink is resize or displace"
   end if
   # Measured first: where the outer edges are is worked out differently
   # in the two modes.
   put __geometry(tGeometry) into tHave
   __store "shrink", pValue
   if tHave then
      __layout tGeometry["lo"], tGeometry["hi"], tGeometry["position"]
   end if
end splitShrink

getProp splitCursor
   if __isLibrary() then pass splitCursor
   return __stored("cursor")
end splitCursor

setProp splitCursor pValue
   if __isLibrary() then pass splitCursor
   __store "cursor", pValue
end splitCursor

getProp splitPosition
   if __isLibrary() then pass splitPosition
   local tGeometry
   if not __geometry(tGeometry) then
      return empty
   end if
   switch tGeometry["collapsed"]
      case "first"
         return 0
      case "second"
         return tGeometry["hi"] - tGeometry["lo"] - tGeometry["thickness"] - tGeometry["gapFirst"]
   end switch
   return tGeometry["position"]
end splitPosition

setProp splitPosition pValue
   if __isLibrary() then pass splitPosition
   local tGeometry, tFraction
   if pValue is not a number or pValue < 0 then
      __fail "the splitPosition is a number of pixels, or a fraction between 0 and 1"
   end if
   if not __geometry(tGeometry) then
      exit splitPosition
   end if
   if pValue > 0 and pValue < 1 then
      put pValue into tFraction
      put pValue * tGeometry["available"] into pValue
   end if
   lock screen
   if tGeometry["collapsed"] is not empty then
      __showCollapsedSide tGeometry["collapsed"]
   end if
   __layout tGeometry["lo"], tGeometry["hi"], pValue
   unlock screen
   if tFraction is empty then
      __rememberFraction
   else
      # Kept exactly, so that it does not drift as the window is resized.
      __store "fraction", tFraction
   end if
end splitPosition

getProp splitFraction
   if __isLibrary() then pass splitFraction
   local tGeometry
   if not __geometry(tGeometry) or tGeometry["available"] <= 0 then
      return empty
   end if
   return tGeometry["position"] / tGeometry["available"]
end splitFraction

getProp splitRect
   if __isLibrary() then pass splitRect
   local tFirst, tSecond, tRect
   put the rect of me into tRect
   put __pane("first") into tFirst
   put __pane("second") into tSecond
   if tFirst is empty or tSecond is empty then
      return tRect
   end if
   if __displaces() then
      # The controls may reach past it, so it is the one remembered.
      local tAxis
      put __axis() into tAxis
      put __stored("lo") into item tAxis of tRect
      put __stored("hi") into item (tAxis + 2) of tRect
      return tRect
   end if
   put __union(tRect, __paneRect(tFirst)) into tRect
   put __union(tRect, __paneRect(tSecond)) into tRect
   return tRect
end splitRect

setProp splitRect pRect
   if __isLibrary() then pass splitRect
   local tGeometry, tAxis, tAvailable, tPosition, tFraction, tEdge
   if the number of items in pRect is not 4 then
      __fail "the splitRect is left,top,right,bottom"
   end if
   repeat for each item tEdge in pRect
      if tEdge is not a number then
         __fail "the splitRect is left,top,right,bottom"
      end if
   end repeat
   if not __geometry(tGeometry) then
      set the rect of me to pRect
      exit splitRect
   end if

   put __axis() into tAxis
   put item (tAxis + 2) of pRect - item tAxis of pRect \
         - tGeometry["thickness"] - tGeometry["gapFirst"] - tGeometry["gapSecond"] into tAvailable
   put tGeometry["position"] into tPosition
   switch the splitKeep of me
      case "first"
         # The fraction is no longer what it was.
         __store "fraction", empty
         break
      case "second"
         put tAvailable - (tGeometry["available"] - tGeometry["position"]) into tPosition
         __store "fraction", empty
         break
      case "fraction"
         put __stored("fraction") into tFraction
         if tFraction is empty and tGeometry["available"] > 0 then
            put tGeometry["position"] / tGeometry["available"] into tFraction
            __store "fraction", tFraction
         end if
         if tFraction is not empty then
            put tFraction * tAvailable into tPosition
         end if
         break
   end switch
   __layout item tAxis of pRect, item (tAxis + 2) of pRect, tPosition, \
         item (3 - tAxis) of pRect, item (5 - tAxis) of pRect
end splitRect

getProp splitCollapsible
   if __isLibrary() then pass splitCollapsible
   return __stored("collapsible", "none")
end splitCollapsible

setProp splitCollapsible pValue
   if __isLibrary() then pass splitCollapsible
   if pValue is empty then
      put "none" into pValue
   end if
   if pValue is not among the items of "none,first,second" then
      __fail "the splitCollapsible is first, second or none"
   end if
   if __stored("collapsed") is not empty and __stored("collapsed") is not pValue then
      set the splitCollapsed of me to false
   end if
   __store "collapsible", pValue
end splitCollapsible

getProp splitCollapsed
   if __isLibrary() then pass splitCollapsed
   return __stored("collapsed") is not empty
end splitCollapsed

setProp splitCollapsed pValue
   if __isLibrary() then pass splitCollapsed
   local tSide, tGeometry
   if pValue is not a boolean then
      __fail "the splitCollapsed is true or false"
   end if
   if pValue is (__stored("collapsed") is not empty) then
      exit splitCollapsed
   end if
   put the splitCollapsible of me into tSide
   if pValue and tSide is "none" then
      __fail "set the splitCollapsible to first or second before collapsing"
   end if
   if not __geometry(tGeometry) then
      exit splitCollapsed
   end if

   lock screen
   if pValue then
      __store "collapsed", tSide
      if the visible of me then
         __setPaneVisible __pane(tSide), false
      end if
   else
      __showCollapsedSide tGeometry["collapsed"]
   end if
   __layout tGeometry["lo"], tGeometry["hi"], tGeometry["position"]
   unlock screen
end splitCollapsed

getProp splitVisible
   if __isLibrary() then pass splitVisible
   return the visible of me
end splitVisible

setProp splitVisible pValue
   if __isLibrary() then pass splitVisible
   local tCollapsed
   if pValue is not a boolean then
      __fail "the splitVisible is true or false"
   end if
   put __stored("collapsed") into tCollapsed
   lock screen
   set the visible of me to pValue
   if __pane("first") is not empty then
      __setPaneVisible __pane("first"), pValue and tCollapsed is not "first"
   end if
   if __pane("second") is not empty then
      __setPaneVisible __pane("second"), pValue and tCollapsed is not "second"
   end if
   unlock screen
end splitVisible

################################################################################
# Mouse
################################################################################

on mouseEnter
   if __isLibrary() then
      pass mouseEnter
   end if
   local tCursor
   if sCursorLocked is not true then
      put the splitCursor of me into tCursor
      if tCursor is empty then
         put __cursorImage(__axis()) into tCursor
      end if
      if tCursor is empty then
         put "hand" into tCursor
      end if
      lock cursor
      set the cursor to tCursor
      put true into sCursorLocked
   end if
   pass mouseEnter
end mouseEnter

on mouseLeave
   if __isLibrary() then
      pass mouseLeave
   end if
   # While the bar is being dragged the cursor stays as it is.
   if sDragging is not true then
      __unlockCursor
   end if
   pass mouseLeave
end mouseLeave

on mouseDown pButton
   local tGeometry
   if __isLibrary() or pButton is not 1 then
      pass mouseDown
   end if
   if not __geometry(tGeometry) then
      pass mouseDown
   end if
   put true into sDragging
   put false into sDragMoved
   put item __axis() of __mouseLoc() - item __axis() of the rect of me into sDragOffset
end mouseDown

on mouseMove pX, pY
   local tGeometry, tAxis, tBarStart, tPosition
   if __isLibrary() or sDragging is not true then
      pass mouseMove
   end if
   if not __geometry(tGeometry) then
      exit mouseMove
   end if

   put __axis() into tAxis
   if tAxis is 1 then
      put pX - sDragOffset into tBarStart
   else
      put pY - sDragOffset into tBarStart
   end if

   lock screen
   if tGeometry["collapsed"] is not empty then
      # A hidden side comes back once the bar has been pulled a little way.
      if abs(tBarStart - item tAxis of the rect of me) < kPullOutDistance then
         unlock screen
         exit mouseMove
      end if
      __showCollapsedSide tGeometry["collapsed"]
      put empty into tGeometry["collapsed"]
      put -1 into tGeometry["position"]
   end if
   put __clamped(tBarStart - tGeometry["gapFirst"] - tGeometry["lo"], tGeometry["available"]) into tPosition
   if tPosition is not tGeometry["position"] then
      __layout tGeometry["lo"], tGeometry["hi"], tPosition
      put true into sDragMoved
   end if
   unlock screen
end mouseMove

on mouseUp
   if __isLibrary() then
      pass mouseUp
   end if
   __endDrag
   pass mouseUp
end mouseUp

on mouseRelease
   if __isLibrary() then
      pass mouseRelease
   end if
   __endDrag
   pass mouseRelease
end mouseRelease

on mouseDoubleUp pButton
   if __isLibrary() or pButton is not 1 then
      pass mouseDoubleUp
   end if
   if the splitCollapsible of me is "none" then
      pass mouseDoubleUp
   end if
   set the splitCollapsed of me to not the splitCollapsed of me
   dispatch "splitterMoved" to me with the splitPosition of me
end mouseDoubleUp

private command __endDrag
   if sDragging is not true then
      exit __endDrag
   end if
   put false into sDragging
   if __mouseLoc() is not within the rect of me then
      __unlockCursor
   end if
   if sDragMoved then
      put false into sDragMoved
      __rememberFraction
      dispatch "splitterMoved" to me with the splitPosition of me
   end if
end __endDrag

# The id of the image used as the cursor for a bar that moves along pAxis.
# A cursor has to be an image, so the two are kept, hidden, in the stack
# that holds this script, and are made the first time they are wanted.
private function __cursorImage pAxis
   local tStack, tName, tData, tWasDefault, tWasLocked, tID
   put the long id of this me into tStack
   if pAxis is 1 then
      put "hxtSplitterCursorLeftRight" into tName
      put kCursorLeftRight into tData
   else
      put "hxtSplitterCursorUpDown" into tName
      put kCursorUpDown into tData
   end if
   if there is an image tName of tStack then
      return the id of image tName of tStack
   end if
   
   put the defaultStack into tWasDefault
   put the lockMessages into tWasLocked
   lock messages
   try
      set the defaultStack to tStack
      create invisible image tName
      set the text of image tName of tStack to base64Decode(tData)
      set the hotSpot of image tName of tStack to kCursorSize div 2, kCursorSize div 2
      put the id of image tName of tStack into tID
   catch tID
      put empty into tID
   end try
   set the defaultStack to tWasDefault
   set the lockMessages to tWasLocked
   return tID
end __cursorImage

# Where the mouse is on the bar's own card. The mouseLoc is measured on the
# default stack, which is another stack when the bar is in a palette.
private function __mouseLoc
   local tWas, tCard, tLoc
   put the defaultStack into tWas
   put __card() into tCard
   set the defaultStack to word 5 to -1 of tCard
   put the mouseLoc into tLoc
   set the defaultStack to tWas
   return tLoc
end __mouseLoc

private command __unlockCursor
   if sCursorLocked is true then
      unlock cursor
      put false into sCursorLocked
   end if
end __unlockCursor

################################################################################
# Layout
################################################################################

# 1 when the bar is vertical and moves along x, 2 when it moves along y.
private function __axis
   if the splitOrientation of me is "vertical" then
      return 1
   end if
   return 2
end __axis

# Measures the bar and its two controls. False when either control is not
# set (or no longer exists), in which case there is nothing to lay out.
#   lo, hi      the outer edges, along the axis the bar moves on
#   thickness   of the bar
#   available   the room the two controls share
#   position    the size of the first control (the one it goes back to,
#               while a side is hidden)
private function __geometry @rGeometry
   local tFirst, tSecond, tAxis, tRect
   put __pane("first") into tFirst
   put __pane("second") into tSecond
   if tFirst is empty or tSecond is empty then
      return false
   end if
   put __axis() into tAxis
   put the rect of me into tRect
   if __displaces() then
      # A displaced control reaches past the outer edge, so the edges are
      # the ones the last layout was given.
      put __stored("lo") into rGeometry["lo"]
      put __stored("hi") into rGeometry["hi"]
   else
      put item tAxis of __paneRect(tFirst) into rGeometry["lo"]
      put item (tAxis + 2) of __paneRect(tSecond) into rGeometry["hi"]
   end if
   put item (tAxis + 2) of tRect - item tAxis of tRect into rGeometry["thickness"]
   put __gap("first") into rGeometry["gapFirst"]
   put __gap("second") into rGeometry["gapSecond"]
   put rGeometry["hi"] - rGeometry["lo"] - rGeometry["thickness"] \
         - rGeometry["gapFirst"] - rGeometry["gapSecond"] into rGeometry["available"]
   put __stored("collapsed") into rGeometry["collapsed"]
   if rGeometry["collapsed"] is empty then
      put item tAxis of tRect - rGeometry["gapFirst"] - rGeometry["lo"] into rGeometry["position"]
   else
      put __stored("position", rGeometry["available"] div 2) into rGeometry["position"]
   end if
   return true
end __geometry

# True when a control is pushed along by the bar instead of made smaller,
# and the outer edges to work from have been remembered.
private function __displaces
   return __stored("shrink") is "displace" and __stored("lo") is a number \
         and __stored("hi") is a number
end __displaces

# The space between the bar and its first or second control. "gap" is
# where a bar saved before the two could differ kept the one it had.
private function __gap pWhich
   if pWhich is "first" then
      return __stored("gapFirst", __stored("gap", 0))
   end if
   return __stored("gapSecond", __stored("gap", 0))
end __gap

private command __setGaps pFirst, pSecond, pName
   local tGeometry, tHave
   if pFirst is not a number or pFirst < 0 or pSecond is not a number or pSecond < 0 then
      __fail "the" && pName && "is a number of pixels"
   end if
   # Measured before the gaps change, so that the outer edges stay put.
   put __geometry(tGeometry) into tHave
   __store "gapFirst", round(pFirst)
   __store "gapSecond", round(pSecond)
   if tHave then
      __layout tGeometry["lo"], tGeometry["hi"], tGeometry["position"]
   end if
end __setGaps

private function __clamped pPosition, pAvailable
   put min(pPosition, pAvailable - the splitMinSecond of me) into pPosition
   put max(pPosition, the splitMinFirst of me) into pPosition
   # When there is not room for both minimums the first control has its own.
   put max(0, min(pPosition, pAvailable)) into pPosition
   return round(pPosition)
end __clamped

# Puts the first control, the bar and the second control between pLo and
# pHi, with the first control pPosition pixels long. The other two edges of
# each are only changed when pCrossLo and pCrossHi are given.
private command __layout pLo, pHi, pPosition, pCrossLo, pCrossHi
   local tAxis, tRect, tThickness, tGapFirst, tGapSecond, tAvailable
   local tFirstEnd, tBarStart, tSecondStart
   put __axis() into tAxis
   put the rect of me into tRect
   put item (tAxis + 2) of tRect - item tAxis of tRect into tThickness
   put __gap("first") into tGapFirst
   put __gap("second") into tGapSecond
   put pHi - pLo - tThickness - tGapFirst - tGapSecond into tAvailable
   put __clamped(pPosition, tAvailable) into pPosition
   __store "position", pPosition
   __store "lo", pLo
   __store "hi", pHi

   # A hidden control keeps a rectangle, so that the outer edges can still
   # be read from it.
   switch __stored("collapsed")
      case "first"
         put pLo into tBarStart
         put pLo + max(1, pPosition) into tFirstEnd
         put tBarStart + tThickness + tGapSecond into tSecondStart
         break
      case "second"
         put pHi - tThickness into tBarStart
         put tBarStart - tGapFirst into tFirstEnd
         put pHi - max(1, tAvailable - pPosition) into tSecondStart
         break
      default
         put pLo + pPosition into tFirstEnd
         put tFirstEnd + tGapFirst into tBarStart
         put tBarStart + tThickness + tGapSecond into tSecondStart
   end switch

   # The first control always runs from the outer edge to the bar: it is
   # resized, never moved. (Pushing it along as well would only slide the
   # two controls about together.) The second ends at its outer edge, or
   # further out when it is being displaced and is longer than the room
   # it has.
   local tFirstStart, tSecondEnd, tRect2
   put pLo into tFirstStart
   put pHi into tSecondEnd
   if __stored("shrink") is "displace" then
      put __paneRect(__pane("second")) into tRect2
      put max(pHi, tSecondStart + (item (tAxis + 2) of tRect2 - item tAxis of tRect2)) into tSecondEnd
   end if
   
   lock screen
   __setSpan __pane("first"), false, tAxis, tFirstStart, tFirstEnd, pCrossLo, pCrossHi
   __setSpan the long id of me, true, tAxis, tBarStart, tBarStart + tThickness, pCrossLo, pCrossHi
   __setSpan __pane("second"), false, tAxis, tSecondStart, tSecondEnd, pCrossLo, pCrossHi
   unlock screen
   dispatch "splitterResized" to me with the splitPosition of me
end __layout

private command __setSpan pControl, pIsBar, pAxis, pStart, pEnd, pCrossLo, pCrossHi
   local tOld, tRect
   if pIsBar then
      put the rect of pControl into tOld
   else
      put __paneRect(pControl) into tOld
   end if
   put tOld into tRect
   put pStart into item pAxis of tRect
   put max(pStart, pEnd) into item (pAxis + 2) of tRect
   if pCrossLo is not empty then
      put pCrossLo into item (3 - pAxis) of tRect
      put pCrossHi into item (5 - pAxis) of tRect
   end if
   if tRect is tOld then
      exit __setSpan
   end if
   if pIsBar then
      set the rect of pControl to tRect
   else
      __setPaneRect pControl, tRect
   end if
end __setSpan

private function __union pRect, pOther
   return min(item 1 of pRect, item 1 of pOther), min(item 2 of pRect, item 2 of pOther), \
         max(item 3 of pRect, item 3 of pOther), max(item 4 of pRect, item 4 of pOther)
end __union

# Lays everything out again where it is: used when a limit has changed.
private command __refresh
   local tGeometry
   if __geometry(tGeometry) then
      __layout tGeometry["lo"], tGeometry["hi"], tGeometry["position"]
   end if
end __refresh

private command __rememberFraction
   local tGeometry
   if __geometry(tGeometry) and tGeometry["available"] > 0 then
      __store "fraction", tGeometry["position"] / tGeometry["available"]
   end if
end __rememberFraction

private command __showCollapsedSide pSide
   __store "collapsed", empty
   if the visible of me then
      __setPaneVisible __pane(pSide), true
   end if
end __showCollapsedSide

################################################################################
# The two controls
################################################################################

private command __setPane pWhich, pControl
   local tID, tError
   if pControl is not empty then
      # The error is raised after the try: one thrown inside its catch
      # is lost.
      try
         put the id of pControl into tID
      catch tError
         put empty into tID
      end try
      if tID is not an integer then
         __fail "there is no such control:" && pControl
      end if
      if tID is the id of me then
         __fail "a bar cannot be one of its own controls"
      end if
      if pWhich is "first" and tID is __stored("second") \
            or pWhich is "second" and tID is __stored("first") then
         __fail "the first and second controls cannot be the same control"
      end if
   end if
   __store pWhich, tID
   if tID is not empty and word 1 of the name of pControl is "group" \
         and the splitIsSplitter of pControl is not true then
      set the lockLoc of pControl to true
   end if
   __refresh
end __setPane

# The long id of the first or second control, or empty. Only its id is
# kept, so the control can be renamed or moved into a group.
private function __pane pWhich
   local tID, tCard
   put __stored(pWhich) into tID
   if tID is empty then
      return empty
   end if
   put __card() into tCard
   if tCard is empty then
      return empty
   end if
   if there is a control id tID of tCard then
      return the long id of control id tID of tCard
   end if
   return empty
end __pane

# The long id of the card the bar is on.
private function __card
   local tCard, tOffset
   put the long id of me into tCard
   put offset(" of card id ", tCard) into tOffset
   if tOffset is 0 then
      return empty
   end if
   delete char 1 to tOffset + 3 of tCard
   return tCard
end __card

# A control that is itself a bar stands for the whole of what it splits.
private function __paneRect pControl
   if the splitIsSplitter of pControl is true then
      return the splitRect of pControl
   end if
   return the rect of pControl
end __paneRect

# Resizes one of the two controls, then tells it so with resizeControl,
# the message the engine sends a control the user has resized: a group's
# own script can lay out what is inside it there, and a Data Grid redraws.
private command __setPaneRect pControl, pRect
   if the splitIsSplitter of pControl is true then
      set the splitRect of pControl to pRect
      exit __setPaneRect
   end if
   # A group only keeps the size it is given while its lockLoc is true:
   # otherwise it goes back to the size of what is in it.
   if word 1 of the name of pControl is "group" and not the lockLoc of pControl then
      set the lockLoc of pControl to true
   end if
   local tOld, tInner
   put the rect of pControl into tOld
   if word 1 of the name of pControl is "group" then
      put __innerBars(pControl) into tInner
   end if
   set the rect of pControl to pRect
   __layoutInnerBars tInner, pRect
   if item 3 of pRect - item 1 of pRect is not item 3 of tOld - item 1 of tOld \
         or item 4 of pRect - item 2 of pRect is not item 4 of tOld - item 2 of tOld then
      dispatch "resizeControl" to pControl
   end if
end __setPaneRect

# A group used as one of the controls can have bars of its own inside it
# (two fields and a bar grouped, to be one side of another bar). Nothing
# tells them when the group is resized, so it is done here: each keeps its
# distance from the group's four edges.
#
# Returns a line for each bar that is directly in the group and is not one
# side of another bar in it: its long id, a tab, and how far its splitRect
# is from the group's left, top, right and bottom.
private function __innerBars pGroup
   local tGroupRect, tGroupID, tIndex, tControl, tBars, tSides, tSide, tRect, tList
   put the rect of pGroup into tGroupRect
   put the id of pGroup into tGroupID
   repeat with tIndex = 1 to the number of controls of pGroup
      put the long id of control tIndex of pGroup into tControl
      if the splitIsSplitter of tControl is not true then next repeat
      if the id of the owner of tControl is not tGroupID then next repeat
      put tControl & return after tBars
      put the splitFirst of tControl into tSide
      if tSide is not empty then put the id of tSide & comma after tSides
      put the splitSecond of tControl into tSide
      if tSide is not empty then put the id of tSide & comma after tSides
   end repeat
   repeat for each line tControl in tBars
      if the id of tControl is among the items of tSides then next repeat
      put the splitRect of tControl into tRect
      put tControl & tab & (item 1 of tRect - item 1 of tGroupRect) & comma & \
            (item 2 of tRect - item 2 of tGroupRect) & comma & \
            (item 3 of tGroupRect - item 3 of tRect) & comma & \
            (item 4 of tGroupRect - item 4 of tRect) & return after tList
   end repeat
   return tList
end __innerBars

private command __layoutInnerBars pList, pGroupRect
   local tLine, tBar, tInsets, tRect
   set the itemDelimiter to tab
   repeat for each line tLine in pList
      put item 1 of tLine into tBar
      put item 2 of tLine into tInsets
      set the itemDelimiter to comma
      put (item 1 of pGroupRect + item 1 of tInsets), (item 2 of pGroupRect + item 2 of tInsets), \
            (item 3 of pGroupRect - item 3 of tInsets), (item 4 of pGroupRect - item 4 of tInsets) into tRect
      if item 3 of tRect > item 1 of tRect and item 4 of tRect > item 2 of tRect \
            and the splitRect of tBar is not tRect then
         set the splitRect of tBar to tRect
      end if
      set the itemDelimiter to tab
   end repeat
   set the itemDelimiter to comma
end __layoutInnerBars

private command __setPaneVisible pControl, pVisible
   if pControl is empty then
      exit __setPaneVisible
   end if
   if the splitIsSplitter of pControl is true then
      set the splitVisible of pControl to pVisible
   else
      set the visible of pControl to pVisible
   end if
end __setPaneVisible

################################################################################
# Storage
################################################################################

# What the bar remembers is kept in its custom property set "hxtSplitter",
# so it is saved with the stack and does not meet the handlers above.
private function __stored pKey, pDefault
   local tValue
   put the hxtSplitter[pKey] of me into tValue
   if tValue is empty then
      return pDefault
   end if
   return tValue
end __stored

private command __store pKey, pValue
   set the hxtSplitter[pKey] of me to pValue
end __store

private command __storeSize pKey, pValue, pName
   if pValue is not a number or pValue < 0 then
      __fail "the" && pName && "is a number of pixels"
   end if
   __store pKey, round(pValue)
end __storeSize

private command __fail pMessage
   throw "hxtSplitter:" && pMessage
end __fail

# True when this script is running as a library or a front or back script
# instead of as the behaviour of a bar: it then leaves every message alone.
private function __isLibrary
   return word 1 of the name of me is "stack"
end __isLibrary
