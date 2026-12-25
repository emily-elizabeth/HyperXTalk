script "com.hyperxtalk.library.hxtfield"
/*
hxtField: a one-line text field with the things an ordinary field
leaves to script: a hint shown while it is empty, a password format that
shows bullets in place of what is typed, and a check of what was typed
(a number, a whole number, an email address, a web address, a date, or a
pattern of your own). Script only: no widget, no external.

   hxtCreateField "Email", "20,20,220,48"
   put the result into tField
   set the hxtPlaceholder of tField to "name@example.com"
   set the hxtValidation of tField to "email"

   hxtCreateField "Password", "20,60,220,88"
   set the hxtPassword of the result to true
   set the hxtPlaceholder of the result to "Password"
   -- later
   put the hxtText of group "Password" into tPassword

The control is an ordinary group whose behaviour is this stack, so it is
saved with the stack it is on; this library only has to be loaded when
that stack opens ('start using' it, or just open it).

The user tabs or clicks into the control and types, as in any field.
Return, Enter, Tab or leaving the field sends hxtTextCommitted, or
hxtTextInvalid when the text does not pass the control's validation.

As a password field every letter is shown as a bullet; the hint, shown
while the field is empty, stays readable. With a reveal delay the letter
just typed stays readable for a moment, as on a phone. The eye button
shows the password as typed and hides it again. While the password is
hidden the field itself holds nothing but bullets, so copying it,
dragging it or reading the field's text gives bullets; Cut, Copy and Undo
do nothing. The password is read from hxtText. It is kept in memory only
and is never saved with the stack: a password field is empty again when
its stack is next opened.

Properties, set and read like built-in ones:

   hxtText               the text. In a password field the real text,
                         whatever the field shows. Setting it needs no
                         message sent afterwards
   hxtPlaceholder        the hint shown while the control is empty
   hxtPlaceholderStyle   the text style of the hint ("plain" by default)
   hxtPlaceholderColor   the colour of the hint (empty for the default)
   hxtAnimated           true to have the hint slide out to the right when
                         the user starts typing, and back in when the
                         control is emptied (false by default)
   hxtAnimationDuration  how long that takes, in milliseconds (250)
   hxtTextColor          the colour of the text (empty for the default)
   hxtFillColor          the colour of the inside (empty for the default)
   hxtBorderColor        the colour of the outline (empty for the default)
   hxtAccentColor        the colour of the outline while the control has
                         the focus (empty for the default)
   hxtErrorColor         the colour of the outline while the text is not
                         valid (empty for the default, a red)
   hxtAppearance         "auto" (the default: follows the system), "light"
                         or "dark"

for passwords:

   hxtPassword           true to make it a password field
   hxtObscured           true while the password is shown as bullets;
                         false shows it as typed. What the eye button
                         changes
   hxtShowButton         true to have the eye button (the default)
   hxtRevealDelay        how long the letter just typed stays readable, in
                         milliseconds; 0 for not at all (250 by default)

and for checking what is typed:

   hxtValidation         "none" (the default), "number" (12, -3.5, .5),
                         "integer" (a whole number), "email", "url", "date"
                         or "pattern". A url starts with http://, https://
                         or ftp:// and has a host name (example.com,
                         localhost) or address, with an optional port,
                         path, query and fragment and no spaces. A date is
                         the year first (2026-12-24)
                         or the day and month in the system's order
                         (24/12/2026), with -, / or . between the numbers,
                         or has the name of a month (24 Dec 2026)
   hxtDateOrder          for "date": "system" (the default), "dmy" or
                         "mdy", for which of the day and the month comes
                         first in a date written in numbers
   hxtPattern            for "pattern": a regular expression the whole
                         text has to match, such as "[A-Z]{2}[0-9]{4}"
   hxtRequired           true when an empty control is not valid (false by
                         default: empty is always valid)
   hxtValidateWhen       "leave" (the default) to check the text when the
                         user presses Return or Enter or leaves the field,
                         or "typing" to check it at every change as well
   hxtValid              whether the text passes now (read only)

The text is checked when the user presses Return or Enter or leaves the
field. Text that does not pass stays as typed, the control is outlined in
red until the user has changed it into text that does pass, and the
control is sent hxtTextInvalid in place of hxtTextCommitted. With
hxtValidateWhen "typing" the outline also appears as soon as what is
being typed does not pass; the messages are sent as before. A required control that the user tabs
through without typing is sent the message but is not outlined. Text set
by script is not checked: read hxtValid.

The text font, size and style are the control's own textFont, textSize and
textStyle. The text keeps its size when the control is resized, and is
centred in its height. After changing the font or size by script, send
hxtRefresh to the control to have it laid out again.

Messages sent to the control:

   hxtTextChanged pText             the user changed the text
   hxtTextCommitted pText, pHow     the user pressed Return ("return") or
                                    Enter ("enter"), or left the field
                                    ("leave"), and the text is valid
   hxtTextInvalid pText, pHow       the same, but the text is not valid

The field inside the control also sends what any field sends (openField,
closeField, exitField, textChanged, focusIn, focusOut), which pass through
the control to the card.

The properties are handled by getProp and setProp, so they do nothing while
messages are locked.
*/

# Loaded as a script library extension, the stack puts itself in the
# message path, as the other script libraries do.
on extensionInitialize
   if the target is not me then pass extensionInitialize
   joinMessagePath
   if the environment contains "development" then
      set the _ideoverride of me to true
   end if
end extensionInitialize

on extensionFinalize
   local tLibrary
   if the target is not me then pass extensionFinalize
   put the long id of this me into tLibrary
   if tLibrary is among the lines of the backScripts then
      remove the script of tLibrary from back
   end if
end extensionFinalize

/**

Title: hxtField

Author: Stam Kapetanakis

Type: library

Version: 1.0.0

Description:
A one-line text field, made by script as a group, with a hint that shows
while it is empty, a password format that shows bullets, and validation of
what is typed as a number, an email address, a web address, a date or a
pattern. The
control's hxtText property holds the text, the real text for a password.
The control is sent hxtTextChanged as the user types, and hxtTextCommitted
or hxtTextInvalid on Return, Enter or leaving the field.

*/

constant kMinWidth = 60
constant kMinHeight = 22

local sJoined
# These belong to one control each: the script locals of a behaviour are
# kept apart for every object that has it.
local sSecret      -- a password field's real text. Never in a property, so never saved
local sShown       -- what a password field was last left showing
local sRevealed    -- true while a password is shown as typed
local sFocused
local sInvalid     -- the text did not pass when the user last left it
local sTouched     -- the user has changed the text since the control got the focus
local sMaskMessage
local sSlideMessage
local sSlideWay
local sSlideStart
local sLaidSize
local sLaidFont

/**
Summary: Makes an hxtField: a one-line field with a hint, a password format and validation

Syntax: hxtCreateField [<pName> [, <pRect> [, <pOwner>]]]

Parameters:
pName: The name of the new control. "hxtField" when empty.
pRect: Its rectangle. 180 by 28 pixels at 20,20 when empty.
pOwner: The long id of a stack, a card or a group to make it in. The current card of the defaultStack when empty.

The result: The long id of the new group.

Example:
hxtCreateField "Email", "20,20,220,48"
put the result into tField
set the hxtPlaceholder of tField to "name@example.com"
set the hxtValidation of tField to "email"

Example:
hxtCreateField "Password", "20,60,220,88"
set the hxtPassword of the result to true

Description:
The new control is a group whose behaviour is this library. Read and set
its text with the hxtText property, and handle hxtTextChanged,
hxtTextCommitted and hxtTextInvalid in its script or anywhere above it in
the message path.

Set its hxtPassword property to true for a password field: the field then
shows bullets and holds nothing else, and the password is read from
hxtText. It is kept in memory only and is not saved with the stack.

Set its hxtValidation property to "number", "integer", "email", "url",
"date" or "pattern" to have what the user types checked when they press Return or
leave the field.
*/
command hxtCreateField pName, pRect, pOwner
   if pName is empty then put "hxtField" into pName
   return newControl(pName, pRect, pOwner)
end hxtCreateField

private function newControl pName, pRect, pOwner
   local tGroup
   if pRect is empty then put "20,20,200,48" into pRect
   lock screen
   lock messages
   put newGroup(pName, pOwner) into tGroup
   create graphic "frame" in tGroup
   set the style of it to "roundRect"
   set the roundRadius of it to 12
   set the opaque of it to true
   create field "hint" in tGroup
   plainField it
   set the lockText of it to true
   set the traversalOn of it to false
   create field "input" in tGroup
   plainField it
   # The eye button: the area that takes the click, the outline of an
   # eye, its pupil, and the stroke across it while the password shows.
   create graphic "btn" in tGroup
   set the style of it to "roundRect"
   set the roundRadius of it to 8
   set the lineSize of it to 0
   set the opaque of it to true
   create graphic "eye1" in tGroup
   set the style of it to "polygon"
   set the opaque of it to false
   create graphic "eye2" in tGroup
   set the style of it to "oval"
   set the lineSize of it to 0
   set the opaque of it to true
   create graphic "eye3" in tGroup
   set the style of it to "line"
   set the opaque of it to false
   set the textSize of tGroup to 13
   set the lockLoc of tGroup to false
   set the selectGroupedControls of tGroup to false
   set the cHxtField of tGroup to true
   set the cPassword of tGroup to false
   set the cPlaceholder of tGroup to "Placeholder text"
   set the cValidation of tGroup to "none"
   set the cRequired of tGroup to false
   set the cHintStyle of tGroup to "plain"
   set the cAppearance of tGroup to "auto"
   set the cShowButton of tGroup to true
   set the cRevealDelay of tGroup to 250
   set the cAnimated of tGroup to false
   set the cDuration of tGroup to 250
   set the behavior of tGroup to the long id of this me
   unlock messages
   dispatch "hxtafLayout" to tGroup with pRect
   unlock screen
   return tGroup
end newControl

--------------------------------------------------------------------------------
-- Which control this is
--------------------------------------------------------------------------------

# The library has to be in the message path to hear that the system has
# changed between light and dark: the engine tells the card, not the
# controls on it. A stack that was only loaded, to be a behaviour, is not,
# so it goes in the back the first time one of its controls is drawn.
private command joinMessagePath
   local tLibrary
   if sJoined is true then exit joinMessagePath
   put true into sJoined
   put the long id of this me into tLibrary
   if the short name of tLibrary is among the lines of the stacksInUse then exit joinMessagePath
   if tLibrary is among the lines of the backScripts then exit joinMessagePath
   insert the script of tLibrary into back
end joinMessagePath

# The script runs both as a library, where me is this stack, and as the
# behaviour of the groups it makes. Every handler of a message the engine
# sends starts by passing on what is not for one of its own groups.
private function isMine
   if word 1 of the name of me is not "group" then return false
   return the cHxtField of me is true
end isMine

private function newGroup pName, pOwner
   local tSaved, tGroup, tStart
   put the defaultStack into tSaved
   if word 1 of pOwner is "group" then
      create group pName in pOwner
      put it into tGroup
   else
      if pOwner is not empty then
         put offset("stack ", pOwner) into tStart
         put char tStart to -1 of pOwner into pOwner
         set the defaultStack to the short name of pOwner
      end if
      create group pName
      put it into tGroup
      set the defaultStack to tSaved
   end if
   set the margins of tGroup to 0
   return tGroup
end newGroup

private command plainField pField
   set the opaque of pField to false
   set the showBorder of pField to false
   set the borderWidth of pField to 0
   set the threeD of pField to false
   set the showFocusBorder of pField to false
   set the dontWrap of pField to true
   set the vScrollbar of pField to false
   set the autoTab of pField to false
   set the lockText of pField to false
   set the traversalOn of pField to true
   set the textAlign of pField to "left"
end plainField

private function box pLeft, pTop, pRight, pBottom
   return pLeft & comma & pTop & comma & pRight & comma & pBottom
end box

private function stackOf pControl
   return char offset("stack ", pControl) to -1 of pControl
end stackOf

private function isPassword
   return the cPassword of me is true
end isPassword

# True while the control holds a password that is not to be read.
private function isHidden
   return (the cPassword of me is true) and (sRevealed is not true)
end isHidden

private function hasButton
   return (the cPassword of me is true) and (the cShowButton of me is not false)
end hasButton

private function inputFocused
   local tFocus, tError
   try
      put the focusedObject into tFocus
      if tFocus is empty then return false
      return the long id of tFocus is the long id of field "input" of me
   catch tError
   end try
   return false
end inputFocused

--------------------------------------------------------------------------------
-- Colours
--------------------------------------------------------------------------------

private function systemIsDark
   local tMode, tError
   # Asked for by name at run time, so that the script still compiles on an
   # engine that has no systemAppearance.
   try
      put value("the systemAppearance") into tMode
   catch tError
      put "light" into tMode
   end try
   return tMode is "dark"
end systemIsDark

private function themeOf pControl
   local tTheme, tDark
   switch the cAppearance of pControl
      case "dark"
         put true into tDark
         break
      case "light"
         put false into tDark
         break
      default
         put systemIsDark() into tDark
   end switch
   if tDark then
      put "242,242,247" into tTheme["text"]
      put "170,170,177" into tTheme["secondary"]
      put "135,135,141" into tTheme["hint"]
      put "30,30,32" into tTheme["fill"]
      put "98,98,104" into tTheme["border"]
      put "10,132,255" into tTheme["accent"]
      put "255,69,58" into tTheme["error"]
   else
      put "28,28,30" into tTheme["text"]
      put "100,100,105" into tTheme["secondary"]
      put "135,135,140" into tTheme["hint"]
      put "255,255,255" into tTheme["fill"]
      put "190,190,196" into tTheme["border"]
      put "0,122,255" into tTheme["accent"]
      put "215,0,21" into tTheme["error"]
   end if
   if the cTextColor of pControl is not empty then put the cTextColor of pControl into tTheme["text"]
   if the cHintColor of pControl is not empty then put the cHintColor of pControl into tTheme["hint"]
   if the cFill of pControl is not empty then put the cFill of pControl into tTheme["fill"]
   if the cBorder of pControl is not empty then put the cBorder of pControl into tTheme["border"]
   if the cAccent of pControl is not empty then put the cAccent of pControl into tTheme["accent"]
   if the cErrorColor of pControl is not empty then put the cErrorColor of pControl into tTheme["error"]
   return tTheme
end themeOf

--------------------------------------------------------------------------------
-- Laying out and drawing
--------------------------------------------------------------------------------

on hxtafLayout pRect
   local tLeft, tTop, tRight, tBottom, tHigh, tSize, tLine, tMargin
   local tScale, tHalf, tRise, tX, tY, tPoints, tIndex, tButton, tPupil, tInputRight
   if not isMine() then pass hxtafLayout
   put item 1 of pRect into tLeft
   put item 2 of pRect into tTop
   put item 3 of pRect into tRight
   put item 4 of pRect into tBottom
   put max(tRight, tLeft + kMinWidth) into tRight
   put max(tBottom, tTop + kMinHeight) into tBottom
   put box(tLeft, tTop, tRight, tBottom) into pRect
   put tBottom - tTop into tHigh
   lock screen
   lock messages
   set the rect of me to pRect
   unlock messages
   stopSlide
   set the rect of graphic "frame" of me to pRect
   # Asked of the field, not the group: with no text size of its own a
   # group does not always report the size its fields inherit.
   put the effective textSize of field "input" of me into tSize
   # The eye is drawn for text of size 13 and grows with the text, but
   # never past what the height of the control has room for.
   put min(tSize / 13, (tHigh - 6) / 16) into tScale
   put max(5, round(8 * tScale)) into tHalf
   put max(3, round(5 * tScale)) into tRise
   put max(2, round(2.5 * tScale)) into tPupil
   put tRight - 3 - (2 * tHalf + 10) into tButton
   put tButton + 5 + tHalf into tX
   put tTop + tHigh div 2 into tY
   set the rect of graphic "btn" of me to box(tButton, tTop + 3, tRight - 3, tBottom - 3)
   repeat with tIndex = 0 to 12
      put (tX - tHalf + round(2 * tHalf * tIndex / 12)) & comma & (tY - round(tRise * sin(pi * tIndex / 12))) & return after tPoints
   end repeat
   repeat with tIndex = 11 down to 0
      put (tX - tHalf + round(2 * tHalf * tIndex / 12)) & comma & (tY + round(tRise * sin(pi * tIndex / 12))) & return after tPoints
   end repeat
   delete the last char of tPoints
   set the points of graphic "eye1" of me to tPoints
   set the rect of graphic "eye2" of me to box(tX - tPupil, tY - tPupil, tX + tPupil, tY + tPupil)
   set the points of graphic "eye3" of me to (tX - tHalf + 2) & comma & (tY + tRise + 1) & return & (tX + tHalf - 2) & comma & (tY - tRise - 1)
   set the lineSize of graphic "eye1" of me to max(1, round(tScale))
   set the lineSize of graphic "eye3" of me to max(1, round(tScale))
   if hasButton() then
      put tButton - 3 into tInputRight
   else
      put tRight - 2 into tInputRight
   end if
   set the rect of field "input" of me to box(tLeft + 2, tTop + 2, tInputRight, tBottom - 2)
   # A line of text of a fixed height, centred in the control. The engine
   # draws the first line of a field about five pixels above its top
   # margin.
   put round(tSize * 1.3) into tLine
   set the fixedLineHeight of field "input" of me to true
   set the textHeight of field "input" of me to tLine
   set the fixedLineHeight of field "hint" of me to true
   set the textHeight of field "hint" of me to tLine
   put max(0, (tHigh - 4 - tLine) div 2) + 5 into tMargin
   set the margins of field "input" of me to box(8, tMargin, 4, 0)
   set the rect of field "hint" of me to the rect of field "input" of me
   set the margins of field "hint" of me to box(8, tMargin, 4, 0)
   put tSize into sLaidSize
   put the effective textFont of field "input" of me into sLaidFont
   styleControl
   unlock screen
end hxtafLayout

# The group was resized, with the pointer tool or by setting its rect.
on resizeControl
   if not isMine() then pass resizeControl
   dispatch "hxtafLayout" to me with the rect of me
end resizeControl

private command styleControl
   local tTheme, tHint, tButton, tTip, tName
   joinMessagePath
   checkSecret
   put themeOf(the long id of me) into tTheme
   lock screen
   set the backgroundColor of graphic "frame" of me to tTheme["fill"]
   if sInvalid is true then
      set the lineSize of graphic "frame" of me to 2
      set the foregroundColor of graphic "frame" of me to tTheme["error"]
   else if sFocused is true then
      set the lineSize of graphic "frame" of me to 2
      set the foregroundColor of graphic "frame" of me to tTheme["accent"]
   else
      set the lineSize of graphic "frame" of me to 1
      set the foregroundColor of graphic "frame" of me to tTheme["border"]
   end if
   set the foregroundColor of field "input" of me to tTheme["text"]
   set the foregroundColor of field "hint" of me to tTheme["hint"]
   put the cHintStyle of me into tHint
   if tHint is empty then put "plain" into tHint
   set the textStyle of field "hint" of me to tHint
   if the text of field "hint" of me is not the cPlaceholder of me then
      put the cPlaceholder of me into field "hint" of me
   end if
   if sSlideWay is empty then
      set the visible of field "hint" of me to (the text of field "input" of me is empty)
   end if
   put hasButton() into tButton
   if sRevealed is true then
      put "Hide password" into tTip
   else
      put "Show password" into tTip
   end if
   set the backgroundColor of graphic "btn" of me to tTheme["fill"]
   set the foregroundColor of graphic "eye1" of me to tTheme["secondary"]
   set the backgroundColor of graphic "eye2" of me to tTheme["secondary"]
   set the foregroundColor of graphic "eye3" of me to tTheme["secondary"]
   repeat for each item tName in "btn,eye1,eye2,eye3"
      set the visible of graphic tName of me to tButton
      set the tooltip of graphic tName of me to tTip
   end repeat
   if tButton then set the visible of graphic "eye3" of me to (sRevealed is true)
   unlock screen
end styleControl

# The text is laid out for one font and size. When either has been
# changed since, in the inspector or by script, it is laid out again.
private command checkMetrics
   if sLaidSize is empty then exit checkMetrics
   if the effective textSize of field "input" of me is sLaidSize and the effective textFont of field "input" of me is sLaidFont then exit checkMetrics
   dispatch "hxtafLayout" to me with the rect of me
end checkMetrics

--------------------------------------------------------------------------------
-- The hint
--------------------------------------------------------------------------------

private command stopSlide
   if sSlideMessage is not empty then cancel sSlideMessage
   put empty into sSlideMessage
   if sSlideWay is empty then exit stopSlide
   put empty into sSlideWay
   set the rect of field "hint" of me to the rect of field "input" of me
   set the visible of field "hint" of me to (the text of field "input" of me is empty)
end stopSlide

private command startSlide pWay
   if sSlideMessage is not empty then cancel sSlideMessage
   put empty into sSlideMessage
   put pWay into sSlideWay
   put the milliseconds into sSlideStart
   slideStep
end startSlide

# The hint slides by having its left edge moved: the text goes with the
# edge and is cut off at the right, so nothing is drawn outside the
# control.
private command slideStep
   local tDuration, tPart, tRect, tWide, tShift
   put the cDuration of me into tDuration
   if tDuration is not a number or tDuration < 1 then put 1 into tDuration
   put min(1, (the milliseconds - sSlideStart) / tDuration) into tPart
   if tPart >= 1 then
      stopSlide
      exit slideStep
   end if
   put 1 - (1 - tPart) * (1 - tPart) into tPart
   put the rect of field "input" of me into tRect
   put item 3 of tRect - item 1 of tRect into tWide
   if sSlideWay is "out" then
      put round(tWide * tPart) into tShift
   else
      put round(tWide * (1 - tPart)) into tShift
   end if
   put min(tShift, tWide - 2) into tShift
   lock screen
   set the rect of field "hint" of me to box(item 1 of tRect + tShift, item 2 of tRect, item 3 of tRect, item 4 of tRect)
   set the visible of field "hint" of me to true
   unlock screen
   send "hxtafSlide" to me in 16 milliseconds
   put the result into sSlideMessage
end slideStep

on hxtafSlide
   if not isMine() then pass hxtafSlide
   put empty into sSlideMessage
   if sSlideWay is not empty then slideStep
end hxtafSlide

# Shows the hint when the control is empty and hides it when it is not.
private command updateHint pAnimate
   local tEmpty
   put the text of field "input" of me is empty into tEmpty
   if pAnimate is true and the cAnimated of me is true then
      if tEmpty then
         if sSlideWay is "in" then exit updateHint
         if sSlideWay is empty and the visible of field "hint" of me then exit updateHint
         startSlide "in"
      else
         if sSlideWay is "out" then exit updateHint
         if sSlideWay is empty and not the visible of field "hint" of me then exit updateHint
         startSlide "out"
      end if
   else
      stopSlide
      set the visible of field "hint" of me to tEmpty
   end if
end updateHint

--------------------------------------------------------------------------------
-- The text
--------------------------------------------------------------------------------

private function bullets pCount
   local tText
   repeat pCount times
      put numToCodepoint(0x25CF) after tText
   end repeat
   return tText
end bullets

private function commonPrefix pOne, pTwo
   local tCount, tMost
   put min(the number of chars of pOne, the number of chars of pTwo) into tMost
   put 0 into tCount
   repeat while tCount < tMost
      if char (tCount + 1) of pOne is not char (tCount + 1) of pTwo then exit repeat
      add 1 to tCount
   end repeat
   return tCount
end commonPrefix

private function commonSuffix pOne, pTwo
   local tCount, tMost
   put min(the number of chars of pOne, the number of chars of pTwo) into tMost
   put 0 into tCount
   repeat while tCount < tMost
      if char -(tCount + 1) of pOne is not char -(tCount + 1) of pTwo then exit repeat
      add 1 to tCount
   end repeat
   return tCount
end commonSuffix

# Puts text in the field, leaving the caret or selection where it was.
private command writeInput pText
   local tFocused, tChunk, tFrom, tTo, tCount
   if the text of field "input" of me is pText then exit writeInput
   put inputFocused() into tFocused
   if tFocused then put the selectedChunk into tChunk
   lock screen
   put pText into field "input" of me
   if tFocused and tChunk is not empty then
      put the number of chars of pText into tCount
      put min(word 2 of tChunk, tCount + 1) into tFrom
      put min(word 4 of tChunk, tCount) into tTo
      if tTo >= tFrom then
         select char tFrom to tTo of field "input" of me
      else if tTo < 1 then
         select before text of field "input" of me
      else
         select after char tTo of field "input" of me
      end if
   end if
   unlock screen
end writeInput

# Has a password field show its text as it should: bullets, or the text
# as typed while it is revealed.
private command showSecret
   local tText
   if sRevealed is true then
      put sSecret into tText
   else
      put bullets(the number of chars of sSecret) into tText
   end if
   writeInput tText
   put tText into sShown
end showSecret

# A password is not saved with its stack, but the bullets in the field
# are. A password field that has text and no password was left that way
# by a stack that was saved and opened again, and is emptied.
private command checkSecret
   if the cPassword of me is not true then exit checkSecret
   if sSecret is empty and the text of field "input" of me is not empty then
      put empty into field "input" of me
      put empty into sShown
   end if
end checkSecret

private command cancelMask
   if sMaskMessage is not empty then cancel sMaskMessage
   put empty into sMaskMessage
end cancelMask

on hxtafMask
   if not isMine() then pass hxtafMask
   put empty into sMaskMessage
   if isHidden() then showSecret
end hxtafMask

private function currentText
   if the cPassword of me is true then return sSecret
   return line 1 of the text of field "input" of me
end currentText

# The user changed what is in the field: typed, deleted, pasted, cut or
# dropped something.
#
# A hidden password is worked out from what the field now shows. What was
# in the field before was all bullets, so the change is whatever lies
# between the part that is still as it was at the start and the part
# after the caret, which an edit leaves alone. Nothing has to be known
# about which key or command made the change.
private command fieldEdited
   local tShown, tCount, tWas, tCaret, tSuffix, tPrefix, tTyped, tMask, tDelay
   put the text of field "input" of me into tShown
   if tShown contains return then
      # One line only: text pasted with line breaks goes on that line.
      replace return with space in tShown
      writeInput tShown
   end if
   if the cPassword of me is true then
      if sRevealed is true then
         put tShown into sSecret
         put tShown into sShown
      else
         put the number of chars of tShown into tCount
         put the number of chars of sSecret into tWas
         if inputFocused() then
            put word 4 of the selectedChunk into tCaret
         end if
         if tCaret is an integer then
            # What follows the caret is as it was.
            put max(0, min(tCaret, tCount)) into tCaret
            put min(tCount - tCaret, tWas) into tSuffix
            put min(commonPrefix(tShown, sShown), tCaret, tWas - tSuffix) into tPrefix
         else
            # No caret to go by (the field was changed without the focus):
            # the change is what the start and the end do not account for.
            put min(commonPrefix(tShown, sShown), tWas) into tPrefix
            put min(commonSuffix(tShown, sShown), tCount - tPrefix, tWas - tPrefix) into tSuffix
            put tCount - tSuffix into tCaret
         end if
         put char (tPrefix + 1) to tCaret of tShown into tTyped
         if tSuffix > 0 then
            put char 1 to tPrefix of sSecret & tTyped & char -tSuffix to -1 of sSecret into sSecret
         else
            put char 1 to tPrefix of sSecret & tTyped into sSecret
         end if
         put bullets(the number of chars of sSecret) into tMask
         cancelMask
         put the cRevealDelay of me into tDelay
         if tDelay is not a number then put 0 into tDelay
         if the number of chars of tTyped is 1 and tDelay > 0 then
            # The letter just typed stays readable for a moment.
            put tTyped into char tCaret of tMask
            send "hxtafMask" to me in tDelay milliseconds
            put the result into sMaskMessage
         end if
         writeInput tMask
         put tMask into sShown
      end if
   end if
   updateHint true
   put true into sTouched
   recheck true
   dispatch "hxtTextChanged" to me with currentText()
end fieldEdited

# Whether a year, month and day are a day in the calendar.
private function realDate pYear, pMonth, pDay
   local tDays
   if pMonth < 1 or pMonth > 12 or pDay < 1 then return false
   put item pMonth of "31,28,31,30,31,30,31,31,30,31,30,31" into tDays
   if pMonth is 2 and (pYear mod 4 is 0) and ((pYear mod 100 is not 0) or (pYear mod 400 is 0)) then put 29 into tDays
   return pDay <= tDays
end realDate

# Whether the day comes before the month in a date written in numbers:
# "dmy" or "mdy", as the control says or as the system writes a date.
private function dateOrder
   local tFormat
   if the cDateOrder of me is among the items of "dmy,mdy" then return the cDateOrder of me
   put the system dateFormat into tFormat
   if offset("m", tFormat) > 0 and offset("m", tFormat) < offset("d", tFormat) then return "mdy"
   return "dmy"
end dateOrder

# Whether text is a date. Written in numbers it is checked against the
# calendar: the year first (2026-12-24), or the day and the month in the
# control's order (24/12/2026), with -, / or . between them. Written with
# the name of a month it is left to the engine. A bare number is not a
# date, though the engine would take it for one.
private function passesDate pText
   local tA, tB, tSeparator, tYear, tMonth, tDay
   if matchText(pText, "^([0-9]{4})([-/.])([0-9]{1,2})\2([0-9]{1,2})$", tYear, tSeparator, tMonth, tDay) then
      return realDate(tYear, tMonth, tDay)
   end if
   if matchText(pText, "^([0-9]{1,2})([-/.])([0-9]{1,2})\2([0-9]{4}|[0-9]{2})$", tA, tSeparator, tB, tYear) then
      if the number of chars of tYear is 2 then add 2000 to tYear
      if dateOrder() is "mdy" then
         return realDate(tYear, tA, tB)
      end if
      return realDate(tYear, tB, tA)
   end if
   if not matchText(pText, "[A-Za-z]") then return false
   if pText is a date then return true
   set the useSystemDate to true
   return pText is a date
end passesDate

# Whether text passes the control's validation.
private function passes pText
   local tPattern, tError
   if pText is empty then return the cRequired of me is not true
   switch the cValidation of me
      case "number"
         return matchText(pText, "^[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)$")
      case "integer"
         return matchText(pText, "^[-+]?[0-9]+$")
      case "email"
         return matchText(pText, "^[A-Za-z0-9._%+'-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$")
      case "url"
         # A scheme, an optional user, a host (a dotted name or address,
         # localhost, or an IPv6 address in brackets), an optional port,
         # and whatever follows a /, ? or #. No spaces anywhere.
         return matchText(pText, "(?i)^(https?|ftp)://([^\s/?#@]+@)?([a-z0-9-]+(\.[a-z0-9-]+)+|localhost|\[[0-9a-f:.]+\])(:[0-9]{1,5})?([/?#]\S*)?$")
      case "date"
         return passesDate(pText)
      case "pattern"
         put the cPattern of me into tPattern
         if tPattern is empty then return true
         try
            return matchText(pText, "^(?:" & tPattern & ")$")
         catch tError
         end try
         return false
   end switch
   return true
end passes

# The user pressed Return or Enter, or left the field.
private command committed pHow
   local tText
   put currentText() into tText
   if passes(tText) then
      if sInvalid is true then
         put false into sInvalid
         styleControl
      end if
      dispatch "hxtTextCommitted" to me with tText, pHow
   else
      # A required control that the user only passed through, as the first
      # control of a stack that opens is, is reported but not outlined.
      if sInvalid is not true and not (pHow is "leave" and tText is empty and sTouched is not true) then
         put true into sInvalid
         styleControl
      end if
      dispatch "hxtTextInvalid" to me with tText, pHow
   end if
end committed

# The text or the rules have changed. A control that is outlined is
# checked again and keeps its outline until its text passes. A control
# that checks while the user types (pTyped) can gain the outline too.
private command recheck pTyped
   local tInvalid
   if sInvalid is not true and not (pTyped is true and the cValidateWhen of me is "typing") then exit recheck
   put not passes(currentText()) into tInvalid
   if tInvalid is (sInvalid is true) then exit recheck
   put tInvalid into sInvalid
   styleControl
end recheck

private command gotFocus
   if sFocused is true then exit gotFocus
   put true into sFocused
   put false into sTouched
   checkMetrics
   styleControl
end gotFocus

private command lostFocus
   if sFocused is not true then exit lostFocus
   put false into sFocused
   # A letter still readable is hidden at once.
   if sMaskMessage is not empty then
      cancelMask
      if isHidden() then showSecret
   end if
   styleControl
end lostFocus

--------------------------------------------------------------------------------
-- Messages from the engine
--------------------------------------------------------------------------------

on textChanged
   if not isMine() then pass textChanged
   fieldEdited
   pass textChanged
end textChanged

# Return and Enter do not start a new line: they say the text is ready.
on returnInField
   if not isMine() then pass returnInField
   committed "return"
end returnInField

on enterInField
   if not isMine() then pass enterInField
   committed "enter"
end enterInField

on openField
   if not isMine() then pass openField
   gotFocus
   pass openField
end openField

on focusIn
   if not isMine() then pass focusIn
   gotFocus
   pass focusIn
end focusIn

on closeField
   if not isMine() then pass closeField
   lostFocus
   committed "leave"
   pass closeField
end closeField

on exitField
   if not isMine() then pass exitField
   lostFocus
   committed "leave"
   pass exitField
end exitField

on focusOut
   if not isMine() then pass focusOut
   lostFocus
   pass focusOut
end focusOut

# A hidden password cannot be cut or copied, and Undo would bring back
# bullets, not the letters they stood for.
on copyKey
   if not isMine() then pass copyKey
   if isHidden() then exit copyKey
   pass copyKey
end copyKey

on cutKey
   if not isMine() then pass cutKey
   if isHidden() then exit cutKey
   pass cutKey
end cutKey

on undoKey
   if not isMine() then pass undoKey
   if isPassword() then exit undoKey
   pass undoKey
end undoKey

# Nor can it be dragged out of the field or have anything dropped on it.
on dragStart
   if not isMine() then pass dragStart
   if isHidden() then
      set the dragData["text"] to empty
      exit dragStart
   end if
   pass dragStart
end dragStart

on dragEnter
   if not isMine() then pass dragEnter
   if isHidden() then
      set the dragAction to "none"
      exit dragEnter
   end if
   pass dragEnter
end dragEnter

on dragDrop
   if not isMine() then pass dragDrop
   if isHidden() then exit dragDrop
   pass dragDrop
end dragDrop

private function onButton
   return the short name of the target is among the items of "btn,eye1,eye2,eye3"
end onButton

on mouseDown pButton
   if not isMine() then pass mouseDown
   if onButton() then exit mouseDown
   # A click on the edge of the control, outside the field, goes to it.
   if the short name of the target is "frame" and pButton is 1 then
      select after text of field "input" of me
      exit mouseDown
   end if
   pass mouseDown
end mouseDown

on mouseUp pButton
   if not isMine() then pass mouseUp
   if onButton() then
      if pButton is 1 then set the hxtObscured of me to (sRevealed is true)
      exit mouseUp
   end if
   pass mouseUp
end mouseUp

on mouseDoubleUp pButton
   if not isMine() then pass mouseDoubleUp
   if onButton() then
      if pButton is 1 then set the hxtObscured of me to (sRevealed is true)
      exit mouseDoubleUp
   end if
   pass mouseDoubleUp
end mouseDoubleUp

# The card is opening. A password is hidden again, and the control is
# drawn for the appearance the system has now.
on preOpenControl
   if not isMine() then pass preOpenControl
   if the cPassword of me is true and sRevealed is true then
      put empty into sRevealed
      showSecret
   end if
   checkMetrics
   styleControl
   pass preOpenControl
end preOpenControl

on hxtRefresh
   if not isMine() then pass hxtRefresh
   dispatch "hxtafLayout" to me with the rect of me
end hxtRefresh

# In the message path this hears, after the card has, that the system
# changed between light and dark or that the stack was given another
# theme, and has every one of its controls on that stack drawn again.
on systemAppearanceChanged
   if word 1 of the name of me is "stack" then refreshStackOf the long id of the target
   pass systemAppearanceChanged
end systemAppearanceChanged

on themeChanged
   if word 1 of the name of me is "stack" then refreshStackOf the long id of the target
   pass themeChanged
end themeChanged

private command refreshStackOf pCard
   local tStack, tCard, tIndex, tControl, tError
   if word 1 of pCard is not "card" then exit refreshStackOf
   put stackOf(pCard) into tStack
   try
      repeat with tCard = 1 to the number of cards of tStack
         repeat with tIndex = 1 to the number of controls of card tCard of tStack
            put the long id of control tIndex of card tCard of tStack into tControl
            if word 1 of tControl is "group" then
               if the cHxtField of tControl is true then
                  dispatch "hxtRefresh" to tControl
               end if
            end if
         end repeat
      end repeat
   catch tError
   end try
end refreshStackOf

--------------------------------------------------------------------------------
-- Properties
--------------------------------------------------------------------------------

getProp hxtText
   if not isMine() then pass hxtText
   checkSecret
   return currentText()
end hxtText

setProp hxtText pValue
   if not isMine() then pass hxtText
   put line 1 of pValue into pValue
   cancelMask
   if the cPassword of me is true then
      put pValue into sSecret
      showSecret
   else
      writeInput pValue
   end if
   updateHint false
   recheck false
end hxtText

getProp hxtPlaceholder
   if not isMine() then pass hxtPlaceholder
   return the cPlaceholder of me
end hxtPlaceholder

setProp hxtPlaceholder pValue
   if not isMine() then pass hxtPlaceholder
   set the cPlaceholder of me to line 1 of pValue
   styleControl
end hxtPlaceholder

getProp hxtPlaceholderStyle
   if not isMine() then pass hxtPlaceholderStyle
   if the cHintStyle of me is empty then return "plain"
   return the cHintStyle of me
end hxtPlaceholderStyle

setProp hxtPlaceholderStyle pValue
   local tWas, tError
   if not isMine() then pass hxtPlaceholderStyle
   if pValue is empty then put "plain" into pValue
   # The field says whether it is a text style.
   put the textStyle of field "hint" of me into tWas
   try
      set the textStyle of field "hint" of me to pValue
   catch tError
      set the textStyle of field "hint" of me to tWas
      throw "hxtField: not a text style:" && pValue
   end try
   set the cHintStyle of me to pValue
   styleControl
end hxtPlaceholderStyle

getProp hxtPlaceholderColor
   if not isMine() then pass hxtPlaceholderColor
   return the cHintColor of me
end hxtPlaceholderColor

setProp hxtPlaceholderColor pValue
   if not isMine() then pass hxtPlaceholderColor
   set the cHintColor of me to pValue
   styleControl
end hxtPlaceholderColor

getProp hxtAnimated
   if not isMine() then pass hxtAnimated
   return the cAnimated of me is true
end hxtAnimated

setProp hxtAnimated pValue
   if not isMine() then pass hxtAnimated
   if pValue is not a boolean then throw "hxtField: hxtAnimated is true or false"
   set the cAnimated of me to pValue
   stopSlide
end hxtAnimated

getProp hxtAnimationDuration
   if not isMine() then pass hxtAnimationDuration
   if the cDuration of me is not a number then return 250
   return the cDuration of me
end hxtAnimationDuration

setProp hxtAnimationDuration pValue
   if not isMine() then pass hxtAnimationDuration
   if pValue is not a number or pValue < 0 then throw "hxtField: hxtAnimationDuration is a number of milliseconds"
   set the cDuration of me to round(pValue)
end hxtAnimationDuration

getProp hxtTextColor
   if not isMine() then pass hxtTextColor
   return the cTextColor of me
end hxtTextColor

setProp hxtTextColor pValue
   if not isMine() then pass hxtTextColor
   set the cTextColor of me to pValue
   styleControl
end hxtTextColor

getProp hxtFillColor
   if not isMine() then pass hxtFillColor
   return the cFill of me
end hxtFillColor

setProp hxtFillColor pValue
   if not isMine() then pass hxtFillColor
   set the cFill of me to pValue
   styleControl
end hxtFillColor

getProp hxtBorderColor
   if not isMine() then pass hxtBorderColor
   return the cBorder of me
end hxtBorderColor

setProp hxtBorderColor pValue
   if not isMine() then pass hxtBorderColor
   set the cBorder of me to pValue
   styleControl
end hxtBorderColor

getProp hxtAccentColor
   if not isMine() then pass hxtAccentColor
   return the cAccent of me
end hxtAccentColor

setProp hxtAccentColor pValue
   if not isMine() then pass hxtAccentColor
   set the cAccent of me to pValue
   styleControl
end hxtAccentColor

getProp hxtAppearance
   if not isMine() then pass hxtAppearance
   if the cAppearance of me is empty then return "auto"
   return the cAppearance of me
end hxtAppearance

setProp hxtAppearance pValue
   if not isMine() then pass hxtAppearance
   if pValue is not among the items of "auto,light,dark" then throw "hxtField: hxtAppearance is auto, light or dark"
   set the cAppearance of me to pValue
   styleControl
end hxtAppearance

getProp hxtPassword
   if not isMine() then pass hxtPassword
   return the cPassword of me is true
end hxtPassword

setProp hxtPassword pValue
   local tText
   if not isMine() then pass hxtPassword
   if pValue is not a boolean then throw "hxtField: hxtPassword is true or false"
   if pValue is (the cPassword of me is true) then exit hxtPassword
   checkSecret
   put currentText() into tText
   cancelMask
   set the cPassword of me to pValue
   put empty into sRevealed
   if pValue then
      put tText into sSecret
      showSecret
   else
      put empty into sSecret
      put empty into sShown
      writeInput tText
   end if
   dispatch "hxtafLayout" to me with the rect of me
end hxtPassword

getProp hxtObscured
   if not isMine() then pass hxtObscured
   return sRevealed is not true
end hxtObscured

setProp hxtObscured pValue
   if not isMine() then pass hxtObscured
   if pValue is not a boolean then throw "hxtField: hxtObscured is true or false"
   cancelMask
   put (not pValue) into sRevealed
   if the cPassword of me is true then
      checkSecret
      showSecret
   end if
   styleControl
end hxtObscured

getProp hxtShowButton
   if not isMine() then pass hxtShowButton
   return the cShowButton of me is not false
end hxtShowButton

setProp hxtShowButton pValue
   if not isMine() then pass hxtShowButton
   if pValue is not a boolean then throw "hxtField: hxtShowButton is true or false"
   set the cShowButton of me to pValue
   dispatch "hxtafLayout" to me with the rect of me
end hxtShowButton

getProp hxtRevealDelay
   if not isMine() then pass hxtRevealDelay
   if the cRevealDelay of me is not a number then return 0
   return the cRevealDelay of me
end hxtRevealDelay

setProp hxtRevealDelay pValue
   if not isMine() then pass hxtRevealDelay
   if pValue is not a number or pValue < 0 then throw "hxtField: hxtRevealDelay is a number of milliseconds"
   set the cRevealDelay of me to round(pValue)
end hxtRevealDelay

getProp hxtValidation
   if not isMine() then pass hxtValidation
   if the cValidation of me is empty then return "none"
   return the cValidation of me
end hxtValidation

setProp hxtValidation pValue
   if not isMine() then pass hxtValidation
   if pValue is empty then put "none" into pValue
   if pValue is not among the items of "none,number,integer,email,url,date,pattern" then throw "hxtField: hxtValidation is none, number, integer, email, url, date or pattern"
   set the cValidation of me to pValue
   recheck false
end hxtValidation

getProp hxtPattern
   if not isMine() then pass hxtPattern
   return the cPattern of me
end hxtPattern

setProp hxtPattern pValue
   local tError
   if not isMine() then pass hxtPattern
   # A pattern that is a regular expression matches nothing-or-itself;
   # the engine matches nothing at all with one that is not.
   try
      if not matchText(empty, "(?:" & pValue & ")|") then put "bad" into tError
   catch tError
   end try
   if tError is not empty then throw "hxtField: not a regular expression:" && pValue
   set the cPattern of me to pValue
   recheck false
end hxtPattern

getProp hxtRequired
   if not isMine() then pass hxtRequired
   return the cRequired of me is true
end hxtRequired

setProp hxtRequired pValue
   if not isMine() then pass hxtRequired
   if pValue is not a boolean then throw "hxtField: hxtRequired is true or false"
   set the cRequired of me to pValue
   recheck false
end hxtRequired

getProp hxtValid
   if not isMine() then pass hxtValid
   checkSecret
   return passes(currentText())
end hxtValid

getProp hxtErrorColor
   if not isMine() then pass hxtErrorColor
   return the cErrorColor of me
end hxtErrorColor

setProp hxtErrorColor pValue
   if not isMine() then pass hxtErrorColor
   set the cErrorColor of me to pValue
   styleControl
end hxtErrorColor

getProp hxtValidateWhen
   if not isMine() then pass hxtValidateWhen
   if the cValidateWhen of me is "typing" then return "typing"
   return "leave"
end hxtValidateWhen

setProp hxtValidateWhen pValue
   if not isMine() then pass hxtValidateWhen
   if pValue is empty then put "leave" into pValue
   if pValue is not among the items of "leave,typing" then throw "hxtField: hxtValidateWhen is leave or typing"
   set the cValidateWhen of me to pValue
   recheck false
end hxtValidateWhen

getProp hxtDateOrder
   if not isMine() then pass hxtDateOrder
   if the cDateOrder of me is among the items of "dmy,mdy" then return the cDateOrder of me
   return "system"
end hxtDateOrder

setProp hxtDateOrder pValue
   if not isMine() then pass hxtDateOrder
   if pValue is empty then put "system" into pValue
   if pValue is not among the items of "system,dmy,mdy" then throw "hxtField: hxtDateOrder is system, dmy or mdy"
   set the cDateOrder of me to pValue
   recheck false
end hxtDateOrder
