script "com.hyperxtalk.library.datepicker"
/*
hxtDatePicker: a date field with a drop-down calendar, and a calendar that
can sit on a card by itself. Script only: no widget, no external.

   hxtCreateDateField "Due", "20,20,190,48"
   put the result into tField
   set the hxtDate of tField to "2026-12-03"

   hxtCreateCalendar "Month", "20,70"

Both are ordinary groups whose behaviour is this stack, so they are saved
with the stack they are on; this library only has to be loaded when that
stack opens ('start using' it, or just open it).

The user can type a date (in the system's day and month order, as
yyyy-mm-dd, with a month name, or "today", "tomorrow", "yesterday") or
choose one from the calendar. Return, Tab or leaving the field accepts what
was typed; the Down arrow or the calendar button opens the calendar.

In the calendar: arrow keys move by day and week, Page Up and Page Down by
month (with Shift, by year), Home and End go to the ends of the week,
Return or Space chooses, Escape closes. Clicking the title steps out to a
grid of months and then of years, for dates far away.

Properties of a date field or calendar, set and read like built-in ones:

   hxtDate            the chosen date as yyyy-mm-dd, or empty. Anything the
                      user could type can be set
   hxtMinDate         the earliest date that can be chosen (empty for none)
   hxtMaxDate         the latest date that can be chosen (empty for none)
   hxtFirstDayOfWeek  1 (Sunday) to 7 (Saturday), or "auto" (the default):
                      Sunday where the system writes the month first,
                      Monday elsewhere
   hxtAccentColor     the colour of the chosen day (empty for the default)
   hxtAppearance      "auto" (the default: follows the system), "light" or
                      "dark"
   hxtDateItems       the date in the engine's dateItems form
                      (2026,12,3,0,0,0,5), to read or set
   hxtSeconds         the date as seconds, at midnight local time, to read
                      or set
   hxtDateText        the date as shown to the user (read only)

and of a date field only:

   hxtDateFormat      how the date is shown: "medium" (3 Dec 2026, the
                      default), "long" (3 December 2026), "full" (with the
                      weekday), "short" (03/12/2026) or "iso" (2026-12-03).
                      Day and month follow the system's order
   hxtPlaceholder     the hint shown while the field is empty (empty for
                      the default, such as dd/mm/yyyy)
   hxtWidth           the width of the field. Move it with the loc or
                      topLeft like any control; setting its rect, width or
                      height lays it out again

Messages sent to the date field or calendar:

   hxtDateChanged pDate    the user chose or typed another date (yyyy-mm-dd,
                           or empty when the field was cleared)
   hxtDateInvalid pText    the user typed something that is not a date, or
                           one outside hxtMinDate and hxtMaxDate. The field
                           is outlined in red and keeps the text

The drop-down calendar is drawn on the card, over its other controls, so
it needs about 250 by 310 pixels of card around the field.

The properties are handled by getProp and setProp, so they do nothing while
messages are locked. Send hxtRefresh to a control to have it drawn again.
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

Title: Date Picker

Author: Stam Kapetanakis

Type: library

Version: 1.0.0

Description:
A date field with a drop-down calendar, and a calendar for a card, as
groups made by script. The user types a date or chooses one; the control's
hxtDate property holds it as yyyy-mm-dd and the control is sent
hxtDateChanged when the user changes it.

*/

constant kPad = 12
constant kCell = 32
constant kHeaderH = 32
constant kWeekTop = 48
constant kGridTop = 70
constant kFootTop = 268
constant kFootH = 28
constant kCalWidth = 248
constant kCalHeight = 308
constant kMinFieldWidth = 90
constant kMinFieldHeight = 22
constant kPopupGap = 4
constant kMinSerial = -719162
constant kMaxSerial = 2932896

local sNames
local sNamesFor   -- the webDateNames that sNames was loaded for (see loadNames)
local sHovering   -- a hover is being painted (see setHover)
local sOrder
local sLastMove
local sJoined

/**
Summary: Makes a date field: a text field with a calendar button

Syntax: hxtCreateDateField [<pName> [, <pRect> [, <pOwner>]]]

Parameters:
pName: The name of the new control. "Date" when empty.
pRect: Its rectangle. 160 by 28 pixels at 20,20 when empty.
pOwner: The long id of a stack, a card or a group to make it in. The current card of the defaultStack when empty.

The result: The long id of the new group.

Example:
hxtCreateDateField "Due", "20,20,190,48"
set the hxtDate of the result to "today"

Description:
The new control is a group whose behaviour is this library. Read the
chosen date from its hxtDate property and handle hxtDateChanged in its
script or anywhere above it in the message path.
*/
command hxtCreateDateField pName, pRect, pOwner
   local tGroup, tName
   if pName is empty then put "Date" into pName
   if pRect is empty then put "20,20,180,48" into pRect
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
   create graphic "btn" in tGroup
   set the style of it to "roundRect"
   set the roundRadius of it to 8
   set the lineSize of it to 0
   set the opaque of it to true
   set the tooltip of it to "Show calendar"
   repeat for each item tName in "ico1,ico2,ico3,ico4"
      create graphic tName in tGroup
      set the opaque of it to false
      set the lineSize of it to 1
      set the style of it to "line"
   end repeat
   set the style of graphic "ico1" of tGroup to "roundRect"
   set the roundRadius of graphic "ico1" of tGroup to 5
   set the textSize of tGroup to 13
   set the lockLoc of tGroup to false
   set the selectGroupedControls of tGroup to false
   set the cHxtKind of tGroup to "field"
   set the cFirstDay of tGroup to "auto"
   set the cAppearance of tGroup to "auto"
   set the cFormat of tGroup to "medium"
   set the behavior of tGroup to the long id of this me
   unlock messages
   dispatch "hxtdpLayout" to tGroup with pRect
   unlock screen
   return tGroup
end hxtCreateDateField

/**
Summary: Makes a calendar that stays on the card

Syntax: hxtCreateCalendar [<pName> [, <pTopLeft> [, <pOwner>]]]

Parameters:
pName: The name of the new control. "Calendar" when empty.
pTopLeft: Where its top left corner goes. 20,20 when empty.
pOwner: The long id of a stack, a card or a group to make it in. The current card of the defaultStack when empty.

The result: The long id of the new group.

Example:
hxtCreateCalendar "Month", "20,70"
set the hxtMinDate of the result to "today"

Description:
The calendar is 248 by 308 pixels. It is the one a date field drops down,
left open: a click chooses a date, and the group is sent hxtDateChanged.
*/
command hxtCreateCalendar pName, pTopLeft, pOwner
   local tGroup
   if pName is empty then put "Calendar" into pName
   if pTopLeft is empty then put "20,20" into pTopLeft
   lock screen
   lock messages
   put newGroup(pName, pOwner) into tGroup
   buildCalendar tGroup
   set the topLeft of tGroup to pTopLeft
   unlock messages
   dispatch "hxtdpShow" to tGroup
   unlock screen
   return tGroup
end hxtCreateCalendar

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
private function myKind
   if word 1 of the name of me is not "group" then return empty
   return the cHxtKind of me
end myKind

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

--------------------------------------------------------------------------------
-- Dates
--------------------------------------------------------------------------------

# A date as a count of days, 0 being 1 January 1970. The arithmetic is the
# proleptic Gregorian calendar's, so no time zone or clock comes into it.
private function serialOf pYear, pMonth, pDay
   local tEra, tYoe, tShifted, tDoy
   put pYear + 0 into pYear
   put pMonth + 0 into pMonth
   if pMonth <= 2 then subtract 1 from pYear
   put pYear div 400 into tEra
   put pYear - tEra * 400 into tYoe
   if pMonth > 2 then
      put pMonth - 3 into tShifted
   else
      put pMonth + 9 into tShifted
   end if
   put (153 * tShifted + 2) div 5 + pDay - 1 into tDoy
   return tEra * 146097 + tYoe * 365 + tYoe div 4 - tYoe div 100 + tDoy - 719468
end serialOf

# The year, month and day of a count of days, as three items.
private function civilOf pSerial
   local tEra, tDoe, tYoe, tYear, tDoy, tShifted, tDay, tMonth
   add 719468 to pSerial
   put pSerial div 146097 into tEra
   put pSerial - tEra * 146097 into tDoe
   put (tDoe - tDoe div 1460 + tDoe div 36524 - tDoe div 146096) div 365 into tYoe
   put tYoe + tEra * 400 into tYear
   put tDoe - (365 * tYoe + tYoe div 4 - tYoe div 100) into tDoy
   put (5 * tDoy + 2) div 153 into tShifted
   put tDoy - (153 * tShifted + 2) div 5 + 1 into tDay
   if tShifted < 10 then
      put tShifted + 3 into tMonth
   else
      put tShifted - 9 into tMonth
   end if
   if tMonth <= 2 then add 1 to tYear
   return tYear & comma & tMonth & comma & tDay
end civilOf

# 1 is Sunday, 7 is Saturday.
private function weekdayOf pSerial
   return ((pSerial mod 7) + 11) mod 7 + 1
end weekdayOf

private function daysInMonth pYear, pMonth
   if pMonth is 12 then return 31
   return serialOf(pYear, pMonth + 1, 1) - serialOf(pYear, pMonth, 1)
end daysInMonth

private function todaySerial
   local tNow
   put the seconds into tNow
   convert tNow to dateItems
   return serialOf(item 1 of tNow, item 2 of tNow, item 3 of tNow)
end todaySerial

private function isoOfSerial pSerial
   local tCivil
   if pSerial is empty then return empty
   put civilOf(pSerial) into tCivil
   return format("%04d-%02d-%02d", item 1 of tCivil, item 2 of tCivil, item 3 of tCivil)
end isoOfSerial

private function serialOfIso pIso
   if pIso is empty then return empty
   set the itemDelimiter to "-"
   return serialOf(item 1 of pIso, item 2 of pIso, item 3 of pIso)
end serialOfIso

# The same day of the month, pCount months on; the last day of that month
# when it is shorter.
private function shiftMonths pSerial, pCount
   local tCivil, tTotal, tYear, tMonth, tDay
   put civilOf(pSerial) into tCivil
   put item 1 of tCivil * 12 + item 2 of tCivil - 1 + pCount into tTotal
   if tTotal < 12 then return kMinSerial
   put tTotal div 12 into tYear
   put tTotal mod 12 + 1 into tMonth
   if tYear > 9999 then return kMaxSerial
   put min(item 3 of tCivil, daysInMonth(tYear, tMonth)) into tDay
   return serialOf(tYear, tMonth, tDay)
end shiftMonths

private command loadNames
   local tList, tWeb, tError
   # Served as a web app (hxtWeb), the names are in the visitor's language,
   # which hxtWeb keeps in the webDateNames of the visitor's copy of the
   # stack: four lines (months, short months, weekdays from Sunday, short
   # weekdays), the names of each separated by tabs. The names here are
   # then loaded again whenever the one asking is another visitor.
   try
      put the webDateNames of stackOf(the long id of me) into tWeb
   catch tError
      put empty into tWeb
   end try
   if sNames is an array and tWeb is sNamesFor then exit loadNames
   put empty into sNames
   put tWeb into sNamesFor
   if the number of lines of tWeb is 4 then
      replace tab with return in tWeb
      put line 1 to 12 of tWeb into sNames["months"]
      put line 13 to 24 of tWeb into sNames["mon"]
      put line 25 to 31 of tWeb into sNames["weekdays"]
      put line 32 to 38 of tWeb into sNames["wd"]
   else
      try
         put the long system monthNames into sNames["months"]
         put the abbreviated system monthNames into sNames["mon"]
         put the long system weekdayNames into sNames["weekdays"]
         put the abbreviated system weekdayNames into sNames["wd"]
      catch tError
      end try
   end if
   put the long english monthNames into sNames["enMonths"]
   put the long english weekdayNames into sNames["enWeekdays"]
   if the number of lines of sNames["months"] is not 12 or line 1 of sNames["months"] is empty then
      put sNames["enMonths"] into sNames["months"]
   end if
   if the number of lines of sNames["mon"] is not 12 or line 1 of sNames["mon"] is empty then
      put the abbreviated english monthNames into sNames["mon"]
   end if
   if the number of lines of sNames["weekdays"] is not 7 or line 1 of sNames["weekdays"] is empty then
      put sNames["enWeekdays"] into sNames["weekdays"]
   end if
   if the number of lines of sNames["wd"] is not 7 or line 1 of sNames["wd"] is empty then
      put the abbreviated english weekdayNames into sNames["wd"]
   end if
   # Some systems end an abbreviation with a full stop.
   repeat for each item tList in "mon,wd"
      replace "." with empty in sNames[tList]
   end repeat
end loadNames

# "dmy", "mdy" or "ymd": the order the system writes a short date in.
private function dateOrder
   local tSample, tNumber, tPosition, tYearAt, tMonthAt, tDayAt, tWeb, tError
   # Served as a web app (hxtWeb), the order is the visitor's, which hxtWeb
   # keeps in the webDateOrder of the visitor's copy of the stack. It is
   # not remembered here: the next visitor's may differ.
   try
      put the webDateOrder of stackOf(the long id of me) into tWeb
   catch tError
      put empty into tWeb
   end try
   if tWeb is among the items of "dmy,mdy,ymd" then return tWeb
   if sOrder is not empty then return sOrder
   put "dmy" into sOrder
   try
      put "2/1/2003" into tSample
      convert tSample from short english date to short system date
      put replaceText(tSample, "[^0-9]+", comma) into tSample
      if char 1 of tSample is comma then delete char 1 of tSample
      put 0 into tPosition
      repeat for each item tNumber in tSample
         add 1 to tPosition
         if tNumber is 2 then
            put tPosition into tMonthAt
         else if tNumber is 1 then
            put tPosition into tDayAt
         else
            put tPosition into tYearAt
         end if
      end repeat
      if tMonthAt is not empty and tDayAt is not empty then
         if tYearAt is 1 then
            put "ymd" into sOrder
         else if tMonthAt < tDayAt then
            put "mdy" into sOrder
         end if
      end if
   catch tError
   end try
   return sOrder
end dateOrder

private function checkedIso pYear, pMonth, pDay
   if pYear is not an integer or pMonth is not an integer or pDay is not an integer then return empty
   if pYear < 1 or pYear > 9999 then return empty
   if pMonth < 1 or pMonth > 12 then return empty
   if pDay < 1 then return empty
   if pDay > daysInMonth(pYear, pMonth) then return empty
   return format("%04d-%02d-%02d", pYear, pMonth, pDay)
end checkedIso

# The number of the month a word names, in the system's language or in
# English, from its first three letters on; 0 when it names none.
private function monthNamed pWord
   local tList, tIndex, tName
   if the number of chars of pWord < 3 then return 0
   repeat for each item tList in "mon,months,enMonths"
      put 0 into tIndex
      repeat for each line tName in sNames[tList]
         add 1 to tIndex
         if tList is "mon" then
            if tName is pWord then
               return tIndex
            end if
         else if tName begins with pWord then
            return tIndex
         end if
      end repeat
   end repeat
   return 0
end monthNamed

private function isWeekdayName pWord
   local tList, tName
   if the number of chars of pWord < 2 then return false
   repeat for each item tList in "wd,weekdays,enWeekdays"
      repeat for each line tName in sNames[tList]
         if tName begins with pWord then return true
      end repeat
   end repeat
   return false
end isWeekdayName

# What the user typed, as yyyy-mm-dd; empty when it is not a date.
private function parseDate pText
   local tYear, tMonth, tDay, tWord, tNumbers, tCount, tNamed, tNow, tOrder
   loadNames
   put toLower(word 1 to -1 of pText) into pText
   if pText is empty then return empty
   switch pText
      case "today"
      case "now"
         return isoOfSerial(todaySerial())
      case "tomorrow"
         return isoOfSerial(todaySerial() + 1)
      case "yesterday"
         return isoOfSerial(todaySerial() - 1)
   end switch
   if matchText(pText, "^(\d{4})(\d{2})(\d{2})$", tYear, tMonth, tDay) then
      return checkedIso(tYear, tMonth, tDay)
   end if

   put replaceText(pText, "[\s/.,\-]+", space) into pText
   put 0 into tNamed
   repeat for each word tWord in pText
      if tWord is an integer then
         put tWord & comma after tNumbers
      else if monthNamed(tWord) > 0 and tNamed is 0 then
         put monthNamed(tWord) into tNamed
      else if not isWeekdayName(tWord) then
         return empty
      end if
   end repeat
   put the number of items of tNumbers into tCount
   put civilOf(todaySerial()) into tNow

   if tNamed > 0 then
      # A day and perhaps a year, either way round.
      put tNamed into tMonth
      if tCount is 1 then
         put item 1 of tNumbers into tDay
         put item 1 of tNow into tYear
      else if tCount is 2 then
         if the number of chars of item 1 of tNumbers > 2 or item 1 of tNumbers > 31 then
            put item 1 of tNumbers into tYear
            put item 2 of tNumbers into tDay
         else
            put item 1 of tNumbers into tDay
            put item 2 of tNumbers into tYear
         end if
      else
         return empty
      end if
   else
      put dateOrder() into tOrder
      if tCount is 3 then
         if the number of chars of item 1 of tNumbers is 4 or tOrder is "ymd" then
            put item 1 of tNumbers into tYear
            put item 2 of tNumbers into tMonth
            put item 3 of tNumbers into tDay
         else
            put item 3 of tNumbers into tYear
            if tOrder is "mdy" then
               put item 1 of tNumbers into tMonth
               put item 2 of tNumbers into tDay
            else
               put item 1 of tNumbers into tDay
               put item 2 of tNumbers into tMonth
            end if
         end if
      else if tCount is 2 then
         put item 1 of tNow into tYear
         if tOrder is "dmy" then
            put item 1 of tNumbers into tDay
            put item 2 of tNumbers into tMonth
         else
            put item 1 of tNumbers into tMonth
            put item 2 of tNumbers into tDay
         end if
      else
         return empty
      end if
   end if

   # A year of one or two digits is one of the last eighty or the next twenty.
   if the number of chars of tYear <= 2 then
      put (item 1 of tNow div 100) * 100 + tYear into tYear
      if tYear > item 1 of tNow + 20 then subtract 100 from tYear
   end if
   return checkedIso(tYear + 0, tMonth + 0, tDay + 0)
end parseDate

private function formatDate pIso, pFormat
   local tCivil, tYear, tMonth, tDay, tOrder, tName, tResult
   if pIso is empty then return empty
   loadNames
   put civilOf(serialOfIso(pIso)) into tCivil
   put item 1 of tCivil into tYear
   put item 2 of tCivil into tMonth
   put item 3 of tCivil into tDay
   put dateOrder() into tOrder
   switch pFormat
      case "iso"
         return pIso
      case "short"
         if tOrder is "ymd" then return pIso
         if tOrder is "mdy" then return format("%02d/%02d/%04d", tMonth, tDay, tYear)
         return format("%02d/%02d/%04d", tDay, tMonth, tYear)
      case "long"
      case "full"
         put line tMonth of sNames["months"] into tName
         break
      default
         put line tMonth of sNames["mon"] into tName
   end switch
   if tOrder is "mdy" then
      put tName && tDay & comma && tYear into tResult
   else if tOrder is "ymd" then
      put tYear && tName && tDay into tResult
   else
      put tDay && tName && tYear into tResult
   end if
   if pFormat is "full" then
      put line weekdayOf(serialOfIso(pIso)) of sNames["weekdays"] & comma & space before tResult
   end if
   return tResult
end formatDate

private function placeholderText
   switch dateOrder()
      case "mdy"
         return "mm/dd/yyyy"
      case "ymd"
         return "yyyy-mm-dd"
   end switch
   return "dd/mm/yyyy"
end placeholderText

# The first and last day that can be chosen, as two items.
private function rangeOf pControl
   local tLow, tHigh
   put serialOfIso(the cMin of pControl) into tLow
   put serialOfIso(the cMax of pControl) into tHigh
   if tLow is empty then put kMinSerial into tLow
   if tHigh is empty then put kMaxSerial into tHigh
   return tLow & comma & tHigh
end rangeOf

private function firstDayOf pControl
   local tDay, tError
   put the cFirstDay of pControl into tDay
   if tDay is an integer then return tDay
   # the visitor's, when served as a web app (see dateOrder)
   try
      put the webFirstWeekday of stackOf(pControl) into tDay
   catch tError
      put empty into tDay
   end try
   if tDay is among the items of "1,2,3,4,5,6,7" then return tDay
   if dateOrder() is "mdy" then return 1
   return 2
end firstDayOf

--------------------------------------------------------------------------------
-- Colours
--------------------------------------------------------------------------------

private function systemIsDark pControl
   local tMode, tError
   # Served as a web app (hxtWeb), the appearance to follow is that of the
   # visitor's browser, which hxtWeb keeps in the webAppearance of the
   # visitor's copy of the stack. The server's own is always light.
   try
      put the webAppearance of stackOf(pControl) into tMode
   catch tError
      put empty into tMode
   end try
   if tMode is among the items of "light,dark" then return tMode is "dark"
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
   local tTheme, tDark, tAccent
   switch the cAppearance of pControl
      case "dark"
         put true into tDark
         break
      case "light"
         put false into tDark
         break
      default
         put systemIsDark(pControl) into tDark
   end switch
   if tDark then
      put "44,44,46" into tTheme["panel"]
      put "80,80,84" into tTheme["border"]
      put "242,242,247" into tTheme["text"]
      put "170,170,177" into tTheme["secondary"]
      put "135,135,141" into tTheme["dim"]
      put "92,92,97" into tTheme["disabled"]
      put "68,68,72" into tTheme["hover"]
      put "30,30,32" into tTheme["field"]
      put "98,98,104" into tTheme["fieldBorder"]
      put "255,69,58" into tTheme["error"]
      put "10,132,255" into tTheme["accent"]
      put "64,156,255" into tTheme["accentText"]
   else
      put "255,255,255" into tTheme["panel"]
      put "210,210,215" into tTheme["border"]
      put "28,28,30" into tTheme["text"]
      put "100,100,105" into tTheme["secondary"]
      put "135,135,140" into tTheme["dim"]
      put "190,190,195" into tTheme["disabled"]
      put "235,235,240" into tTheme["hover"]
      put "255,255,255" into tTheme["field"]
      put "190,190,196" into tTheme["fieldBorder"]
      put "215,0,21" into tTheme["error"]
      put "0,122,255" into tTheme["accent"]
      put "0,98,214" into tTheme["accentText"]
   end if
   put the cAccent of pControl into tAccent
   if tAccent is not empty then
      put tAccent into tTheme["accent"]
      put tAccent into tTheme["accentText"]
   end if
   put "255,255,255" into tTheme["onAccent"]
   put tTheme["accent"] into tAccent
   if the number of items of tAccent is 3 and item 1 of tAccent is a number then
      if 0.299 * item 1 of tAccent + 0.587 * item 2 of tAccent + 0.114 * item 3 of tAccent > 165 then
         put "0,0,0" into tTheme["onAccent"]
      end if
   end if
   return tTheme
end themeOf

--------------------------------------------------------------------------------
-- The calendar: building it
--------------------------------------------------------------------------------

private command buildCalendar pGroup
   local tIndex, tRow, tColumn, tLeft, tTop, tWide, tHigh, tGraphic
   create graphic "bg" in pGroup
   set the style of it to "roundRect"
   set the roundRadius of it to 20
   set the opaque of it to true
   set the lineSize of it to 1
   set the rect of it to box(0, 0, kCalWidth, kCalHeight)

   # The one control that can have the keyboard focus. Its key messages
   # come up to the group.
   create field "keys" in pGroup
   plainField it
   set the lockText of it to true
   set the rect of it to box(2, 2, 4, 4)

   put labelGraphic(pGroup, "prev", "oval", box(kPad, kPad, kPad + kHeaderH, kPad + kHeaderH)) into tGraphic
   set the label of tGraphic to numToCodepoint(8249)
   set the textSize of tGraphic to 22
   put labelGraphic(pGroup, "next", "oval", box(kCalWidth - kPad - kHeaderH, kPad, kCalWidth - kPad, kPad + kHeaderH)) into tGraphic
   set the label of tGraphic to numToCodepoint(8250)
   set the textSize of tGraphic to 22
   put labelGraphic(pGroup, "title", "roundRect", box(kPad + kHeaderH + 4, kPad + 2, kCalWidth - kPad - kHeaderH - 4, kPad + kHeaderH - 2)) into tGraphic
   set the textStyle of tGraphic to "bold"
   set the tooltip of tGraphic to "Choose a month or year"

   repeat with tIndex = 1 to 7
      put kPad + (tIndex - 1) * kCell into tLeft
      put labelGraphic(pGroup, "wd" & tIndex, "rectangle", box(tLeft, kWeekTop, tLeft + kCell, kGridTop)) into tGraphic
      set the textSize of tGraphic to 11
   end repeat

   repeat with tIndex = 1 to 42
      put (tIndex - 1) div 7 into tRow
      put (tIndex - 1) mod 7 into tColumn
      put kPad + tColumn * kCell into tLeft
      put kGridTop + tRow * kCell into tTop
      put labelGraphic(pGroup, "d" & tIndex, "oval", box(tLeft + 1, tTop + 1, tLeft + kCell - 1, tTop + kCell - 1)) into tGraphic
   end repeat

   put (kCalWidth - 2 * kPad) / 3 into tWide
   put (kFootTop - 6 - kWeekTop) / 4 into tHigh
   repeat with tIndex = 1 to 12
      put (tIndex - 1) div 3 into tRow
      put (tIndex - 1) mod 3 into tColumn
      put round(kPad + tColumn * tWide) into tLeft
      put round(kWeekTop + tRow * tHigh) into tTop
      put labelGraphic(pGroup, "m" & tIndex, "roundRect", box(tLeft + 5, tTop + 9, round(tLeft + tWide) - 5, round(tTop + tHigh) - 9)) into tGraphic
      set the roundRadius of tGraphic to 34
      set the visible of tGraphic to false
   end repeat

   put labelGraphic(pGroup, "today", "roundRect", box(kPad, kFootTop, kPad + 64, kFootTop + kFootH)) into tGraphic
   set the roundRadius of tGraphic to 28
   set the label of tGraphic to "Today"

   create graphic "focus" in pGroup
   set the style of it to "oval"
   set the opaque of it to false
   set the lineSize of it to 2
   set the visible of it to false

   set the textSize of pGroup to 13
   set the selectGroupedControls of pGroup to false
   set the cHxtKind of pGroup to "calendar"
   set the cFirstDay of pGroup to "auto"
   set the cAppearance of pGroup to "auto"
   set the cView of pGroup to "days"
   set the behavior of pGroup to the long id of this me
end buildCalendar

# A graphic that shows its label and nothing else until it is styled.
private function labelGraphic pGroup, pName, pStyle, pRect
   local tGraphic
   create graphic pName in pGroup
   put it into tGraphic
   set the style of tGraphic to pStyle
   if pStyle is "roundRect" then set the roundRadius of tGraphic to 12
   set the rect of tGraphic to pRect
   set the opaque of tGraphic to false
   set the lineSize of tGraphic to 0
   set the showName of tGraphic to true
   set the label of tGraphic to space
   return tGraphic
end labelGraphic

private function box pLeft, pTop, pRight, pBottom
   return pLeft & comma & pTop & comma & pRight & comma & pBottom
end box

--------------------------------------------------------------------------------
-- The calendar: drawing it
--------------------------------------------------------------------------------

# Everything the drawing handlers need to know, worked out once.
private function contextOf
   local tContext, tCivil, tRange, tFirst, tOffset
   loadNames
   put themeOf(the long id of me) into tContext["theme"]
   put the cView of me into tContext["view"]
   put the cFocus of me into tContext["focus"]
   put civilOf(tContext["focus"]) into tCivil
   put item 1 of tCivil into tContext["year"]
   put item 2 of tCivil into tContext["month"]
   put serialOfIso(the cDate of me) into tContext["chosen"]
   put todaySerial() into tContext["today"]
   put rangeOf(the long id of me) into tRange
   put item 1 of tRange into tContext["low"]
   put item 2 of tRange into tContext["high"]
   put the cHover of me into tContext["hover"]
   put the cKeys of me is true into tContext["keys"]
   put firstDayOf(the long id of me) into tContext["firstDay"]
   put serialOf(tContext["year"], tContext["month"], 1) into tFirst
   put (weekdayOf(tFirst) - tContext["firstDay"] + 7) mod 7 into tOffset
   put tFirst - tOffset into tContext["gridStart"]
   put tContext["year"] - ((tContext["year"] - 1) mod 12) into tContext["yearStart"]
   return tContext
end contextOf

private command render
   local tContext, tTheme, tIndex, tDays, tName
   joinMessagePath
   if the cFocus of me is empty then resetView
   put contextOf() into tContext
   put tContext["theme"] into tTheme
   put tContext["view"] is "days" into tDays
   lock screen
   set the backgroundColor of graphic "bg" of me to tTheme["panel"]
   set the foregroundColor of graphic "bg" of me to tTheme["border"]
   repeat with tIndex = 1 to 7
      set the visible of graphic ("wd" & tIndex) of me to tDays
      if tDays then
         put line ((tContext["firstDay"] + tIndex - 2) mod 7 + 1) of sNames["wd"] into tName
         set the label of graphic ("wd" & tIndex) of me to char 1 to 3 of tName
         set the foregroundColor of graphic ("wd" & tIndex) of me to tTheme["secondary"]
      end if
   end repeat
   repeat with tIndex = 1 to 42
      set the visible of graphic ("d" & tIndex) of me to tDays
      if tDays then styleDay tIndex, tContext
   end repeat
   repeat with tIndex = 1 to 12
      set the visible of graphic ("m" & tIndex) of me to not tDays
      if not tDays then styleBig tIndex, tContext
   end repeat
   styleChrome "prev", tContext
   styleChrome "next", tContext
   styleChrome "title", tContext
   styleChrome "today", tContext
   placeFocus tContext
   unlock screen
end render

private command styleDay pIndex, pContext
   local tGraphic, tSerial, tCivil, tTheme, tHover
   put the long id of graphic ("d" & pIndex) of me into tGraphic
   put pContext["theme"] into tTheme
   put pContext["gridStart"] + pIndex - 1 into tSerial
   put civilOf(tSerial) into tCivil
   put pContext["hover"] is ("day," & pIndex) into tHover
   set the label of tGraphic to item 3 of tCivil
   set the textStyle of tGraphic to "plain"
   set the lineSize of tGraphic to 0
   if tSerial < pContext["low"] or tSerial > pContext["high"] then
      set the opaque of tGraphic to false
      set the foregroundColor of tGraphic to tTheme["disabled"]
   else if tSerial is pContext["chosen"] then
      set the opaque of tGraphic to true
      set the backgroundColor of tGraphic to tTheme["accent"]
      set the foregroundColor of tGraphic to tTheme["onAccent"]
      set the textStyle of tGraphic to "bold"
   else
      set the opaque of tGraphic to tHover
      set the backgroundColor of tGraphic to tTheme["hover"]
      if tSerial is pContext["today"] then
         # Today has a ring in the accent colour, and its number too.
         set the lineSize of tGraphic to 1
         set the foregroundColor of tGraphic to tTheme["accentText"]
         set the textStyle of tGraphic to "bold"
      else if item 2 of tCivil is pContext["month"] then
         set the foregroundColor of tGraphic to tTheme["text"]
      else
         set the foregroundColor of tGraphic to tTheme["dim"]
      end if
   end if
end styleDay

# The first and last day of what a cell of the month or year grid stands
# for, as two items.
private function bigRange pIndex, pContext
   local tYear
   if pContext["view"] is "months" then
      return serialOf(pContext["year"], pIndex, 1) & comma & \
            serialOf(pContext["year"], pIndex, daysInMonth(pContext["year"], pIndex))
   end if
   put pContext["yearStart"] + pIndex - 1 into tYear
   if tYear > 9999 then return (kMaxSerial + 1) & comma & (kMaxSerial + 1)
   return serialOf(tYear, 1, 1) & comma & serialOf(tYear, 12, 31)
end bigRange

private command styleBig pIndex, pContext
   local tGraphic, tTheme, tRange, tFrom, tTo, tHover
   put the long id of graphic ("m" & pIndex) of me into tGraphic
   put pContext["theme"] into tTheme
   put bigRange(pIndex, pContext) into tRange
   put item 1 of tRange into tFrom
   put item 2 of tRange into tTo
   put pContext["hover"] is ("big," & pIndex) into tHover
   if pContext["view"] is "months" then
      loadNames
      set the label of tGraphic to line pIndex of sNames["mon"]
   else
      set the label of tGraphic to pContext["yearStart"] + pIndex - 1
   end if
   set the visible of tGraphic to tFrom <= kMaxSerial
   set the textStyle of tGraphic to "plain"
   set the lineSize of tGraphic to 0
   if tTo < pContext["low"] or tFrom > pContext["high"] then
      set the opaque of tGraphic to false
      set the foregroundColor of tGraphic to tTheme["disabled"]
   else if pContext["chosen"] is not empty and pContext["chosen"] >= tFrom and pContext["chosen"] <= tTo then
      set the opaque of tGraphic to true
      set the backgroundColor of tGraphic to tTheme["accent"]
      set the foregroundColor of tGraphic to tTheme["onAccent"]
      set the textStyle of tGraphic to "bold"
   else
      set the opaque of tGraphic to tHover
      set the backgroundColor of tGraphic to tTheme["hover"]
      if pContext["today"] >= tFrom and pContext["today"] <= tTo then
         set the lineSize of tGraphic to 1
         set the foregroundColor of tGraphic to tTheme["accentText"]
         set the textStyle of tGraphic to "bold"
      else
         set the foregroundColor of tGraphic to tTheme["text"]
      end if
   end if
end styleBig

# How many months an arrow of the header moves the view by.
private function pageMonths pView
   if pView is "months" then return 12
   if pView is "years" then return 144
   return 1
end pageMonths

# Whether the view an arrow leads to has a day that can be chosen.
private function canPage pDirection, pContext
   local tFrom, tTo, tYear
   switch pContext["view"]
      case "days"
         if pDirection < 0 then
            put serialOf(pContext["year"], pContext["month"], 1) - 1 into tTo
            put tTo into tFrom
         else
            put serialOf(pContext["year"], pContext["month"], daysInMonth(pContext["year"], pContext["month"])) + 1 into tFrom
            put tFrom into tTo
         end if
         break
      case "months"
         if pDirection < 0 then
            put serialOf(pContext["year"], 1, 1) - 1 into tTo
            put tTo into tFrom
         else
            put serialOf(pContext["year"], 12, 31) + 1 into tFrom
            put tFrom into tTo
         end if
         break
      default
         if pDirection < 0 then
            put serialOf(pContext["yearStart"], 1, 1) - 1 into tTo
            put tTo into tFrom
         else
            put pContext["yearStart"] + 12 into tYear
            if tYear > 9999 then return false
            put serialOf(tYear, 1, 1) into tFrom
            put tFrom into tTo
         end if
   end switch
   # Only the nearer edge matters: the range is one stretch of days.
   if pDirection < 0 then return tTo >= pContext["low"]
   return tFrom <= pContext["high"]
end canPage

private command styleChrome pPart, pContext
   local tGraphic, tTheme, tHover, tEnabled, tLabel
   put the long id of graphic pPart of me into tGraphic
   put pContext["theme"] into tTheme
   put pContext["hover"] is pPart into tHover
   switch pPart
      case "prev"
      case "next"
         if pPart is "prev" then
            put canPage(-1, pContext) into tEnabled
         else
            put canPage(1, pContext) into tEnabled
         end if
         set the opaque of tGraphic to (tHover and tEnabled)
         set the backgroundColor of tGraphic to tTheme["hover"]
         if tEnabled then
            set the foregroundColor of tGraphic to tTheme["text"]
         else
            set the foregroundColor of tGraphic to tTheme["disabled"]
         end if
         switch pContext["view"]
            case "days"
               put "month" into tLabel
               break
            case "months"
               put "year" into tLabel
               break
            default
               put "12 years" into tLabel
         end switch
         if pPart is "prev" then
            set the tooltip of tGraphic to "Previous" && tLabel
         else
            set the tooltip of tGraphic to "Next" && tLabel
         end if
         break
      case "title"
         switch pContext["view"]
            case "days"
               loadNames
               put line pContext["month"] of sNames["months"] && pContext["year"] into tLabel
               break
            case "months"
               put pContext["year"] into tLabel
               break
            default
               put pContext["yearStart"] && numToCodepoint(8211) && min(9999, pContext["yearStart"] + 11) into tLabel
         end switch
         set the label of tGraphic to tLabel
         set the opaque of tGraphic to tHover
         set the backgroundColor of tGraphic to tTheme["hover"]
         set the foregroundColor of tGraphic to tTheme["text"]
         break
      case "today"
         put pContext["today"] >= pContext["low"] and pContext["today"] <= pContext["high"] into tEnabled
         set the opaque of tGraphic to (tHover and tEnabled)
         set the backgroundColor of tGraphic to tTheme["hover"]
         if tEnabled then
            set the foregroundColor of tGraphic to tTheme["accentText"]
         else
            set the foregroundColor of tGraphic to tTheme["disabled"]
         end if
         break
   end switch
end styleChrome

# The ring that shows where the keyboard is. It appears with the first key
# press and goes when the mouse takes over.
private command placeFocus pContext
   local tGraphic, tTarget, tRect
   put the long id of graphic "focus" of me into tGraphic
   if not pContext["keys"] then
      set the visible of tGraphic to false
      exit placeFocus
   end if
   switch pContext["view"]
      case "days"
         put the long id of graphic ("d" & (pContext["focus"] - pContext["gridStart"] + 1)) of me into tTarget
         set the style of tGraphic to "oval"
         break
      case "months"
         put the long id of graphic ("m" & pContext["month"]) of me into tTarget
         set the style of tGraphic to "roundRect"
         break
      default
         put the long id of graphic ("m" & (pContext["year"] - pContext["yearStart"] + 1)) of me into tTarget
         set the style of tGraphic to "roundRect"
   end switch
   put the rect of tTarget into tRect
   if pContext["view"] is not "days" then set the roundRadius of tGraphic to 38
   set the rect of tGraphic to box(item 1 of tRect - 2, item 2 of tRect - 2, item 3 of tRect + 2, item 4 of tRect + 2)
   set the foregroundColor of tGraphic to pContext["theme"]["accent"]
   set the visible of tGraphic to true
end placeFocus

--------------------------------------------------------------------------------
-- The calendar: what the user does
--------------------------------------------------------------------------------

# Opens the view on the chosen date, or on today when there is none.
private command resetView
   local tStart, tRange
   put serialOfIso(the cDate of me) into tStart
   if tStart is empty then put todaySerial() into tStart
   put rangeOf(the long id of me) into tRange
   put max(item 1 of tRange, min(item 2 of tRange, tStart)) into tStart
   set the cFocus of me to tStart
   set the cView of me to "days"
   set the cKeys of me to false
   set the cHover of me to empty
end resetView

# What is at a point of the calendar: "prev", "next", "title", "today",
# "day,<n>", "big,<n>" or empty.
private function partAt pX, pY
   local tLeft, tTop, tColumn, tRow, tWide, tHigh
   put pX - the left of graphic "bg" of me into tLeft
   put pY - the top of graphic "bg" of me into tTop
   if tLeft < kPad or tLeft >= kCalWidth - kPad then return empty
   if tTop >= kPad and tTop < kPad + kHeaderH then
      if tLeft < kPad + kHeaderH then return "prev"
      if tLeft >= kCalWidth - kPad - kHeaderH then return "next"
      if tLeft >= kPad + kHeaderH + 4 and tLeft < kCalWidth - kPad - kHeaderH - 4 then return "title"
      return empty
   end if
   if tTop >= kFootTop and tTop < kFootTop + kFootH then
      if tLeft < kPad + 64 then return "today"
      return empty
   end if
   if the cView of me is "days" then
      if tTop < kGridTop or tTop >= kGridTop + 6 * kCell then return empty
      put (tLeft - kPad) div kCell into tColumn
      put (tTop - kGridTop) div kCell into tRow
      return "day," & (tRow * 7 + tColumn + 1)
   end if
   if tTop < kWeekTop or tTop >= kFootTop - 6 then return empty
   put (kCalWidth - 2 * kPad) / 3 into tWide
   put (kFootTop - 6 - kWeekTop) / 4 into tHigh
   put trunc((tLeft - kPad) / tWide) into tColumn
   put trunc((tTop - kWeekTop) / tHigh) into tRow
   return "big," & (tRow * 3 + tColumn + 1)
end partAt

# Painting a hover changes controls under the mouse, and for each change the
# engine looks again at what is under it and sends mouseMove or mouseLeave
# from inside the change. Those give the place of the last mouse event, the
# mouseLoc gives where the pointer is now, and while the mouse is moving the
# two can be in different cells. Each message then undid the other's hover,
# one inside the other, until the recursion limit was reached. So a hover
# asked for while one is being painted is left for the next mouse event.
private command setHover pPart
   local tOld, tContext, tBoth, tEach
   if sHovering then exit setHover
   put the cHover of me into tOld
   if pPart is tOld then exit setHover
   put true into sHovering
   try
      paintHover pPart, tOld
   finally
      put false into sHovering
   end try
end setHover

private command paintHover pPart, tOld
   local tContext, tBoth, tEach
   set the cHover of me to pPart
   if the cKeys of me is true then
      # The mouse has taken over from the keyboard.
      set the cKeys of me to false
      render
      exit paintHover
   end if
   put contextOf() into tContext
   lock screen
   put tOld & return & pPart into tBoth
   repeat for each line tEach in tBoth
      switch item 1 of tEach
         case "day"
            styleDay item 2 of tEach, tContext
            break
         case "big"
            styleBig item 2 of tEach, tContext
            break
         case "prev"
         case "next"
         case "title"
         case "today"
            styleChrome tEach, tContext
            break
      end switch
   end repeat
   unlock screen
end paintHover

# Does what a click on a part of the calendar does. Also how a test, or a
# script, can work the calendar: dispatch "hxtdpActivate" with "next".
on hxtdpActivate pPart
   local tContext, tSerial, tRange
   if myKind() is not "calendar" then pass hxtdpActivate
   put contextOf() into tContext
   switch item 1 of pPart
      case "prev"
         if canPage(-1, tContext) then moveFocus shiftMonths(tContext["focus"], - pageMonths(tContext["view"]))
         break
      case "next"
         if canPage(1, tContext) then moveFocus shiftMonths(tContext["focus"], pageMonths(tContext["view"]))
         break
      case "title"
         switch tContext["view"]
            case "days"
               set the cView of me to "months"
               break
            case "months"
               set the cView of me to "years"
               break
            default
               set the cView of me to "days"
         end switch
         render
         break
      case "today"
         chooseDay tContext["today"]
         break
      case "day"
         chooseDay tContext["gridStart"] + item 2 of pPart - 1
         break
      case "big"
         put bigRange(item 2 of pPart, tContext) into tRange
         if item 2 of tRange < tContext["low"] or item 1 of tRange > tContext["high"] then exit hxtdpActivate
         if tContext["view"] is "months" then
            put shiftMonths(tContext["focus"], item 2 of pPart - tContext["month"]) into tSerial
            set the cView of me to "days"
         else
            put shiftMonths(tContext["focus"], 12 * (tContext["yearStart"] + item 2 of pPart - 1 - tContext["year"])) into tSerial
            set the cView of me to "months"
         end if
         moveFocus tSerial
         break
   end switch
end hxtdpActivate

# Moves the keyboard's place, kept inside the dates that can be chosen,
# and the view with it.
private command moveFocus pSerial
   local tRange
   put rangeOf(the long id of me) into tRange
   set the cFocus of me to max(item 1 of tRange, min(item 2 of tRange, pSerial))
   render
end moveFocus

private command chooseDay pSerial
   local tRange, tClient
   put rangeOf(the long id of me) into tRange
   if pSerial < item 1 of tRange or pSerial > item 2 of tRange then exit chooseDay
   put the cClient of me into tClient
   if tClient is not empty then
      dispatch "hxtdpPicked" to tClient with isoOfSerial(pSerial)
   else
      applyDate isoOfSerial(pSerial), true
   end if
end chooseDay

# True when the key was one of the calendar's.
private function calendarKey pCode
   local tContext, tFocus, tView, tClient, tWeekday
   put contextOf() into tContext
   put tContext["focus"] into tFocus
   put tContext["view"] into tView
   put the cClient of me into tClient
   switch pCode
      case 65307
         # Escape closes a drop-down, and steps back in to the days.
         if tClient is not empty then
            dispatch "hxtdpClose" to tClient
         else if tView is not "days" then
            set the cView of me to "days"
            render
         else
            return false
         end if
         return true
      case 65289
         if tClient is empty then return false
         dispatch "hxtdpClose" to tClient
         return true
      case 65293
      case 65421
      case 32
         set the cKeys of me to true
         if tView is "days" then
            chooseDay tFocus
         else if tView is "months" then
            dispatch "hxtdpActivate" to me with "big," & tContext["month"]
         else
            dispatch "hxtdpActivate" to me with "big," & (tContext["year"] - tContext["yearStart"] + 1)
         end if
         return true
   end switch

   switch pCode
      case 65361
         if tView is "days" then
            subtract 1 from tFocus
         else if tView is "months" then
            put shiftMonths(tFocus, -1) into tFocus
         else
            put shiftMonths(tFocus, -12) into tFocus
         end if
         break
      case 65363
         if tView is "days" then
            add 1 to tFocus
         else if tView is "months" then
            put shiftMonths(tFocus, 1) into tFocus
         else
            put shiftMonths(tFocus, 12) into tFocus
         end if
         break
      case 65362
         if tView is "days" then
            subtract 7 from tFocus
         else if tView is "months" then
            put shiftMonths(tFocus, -3) into tFocus
         else
            put shiftMonths(tFocus, -36) into tFocus
         end if
         break
      case 65364
         if tView is "days" then
            add 7 to tFocus
         else if tView is "months" then
            put shiftMonths(tFocus, 3) into tFocus
         else
            put shiftMonths(tFocus, 36) into tFocus
         end if
         break
      case 65365
         if tView is "days" and the shiftKey is down then
            put shiftMonths(tFocus, -12) into tFocus
         else
            put shiftMonths(tFocus, - pageMonths(tView)) into tFocus
         end if
         break
      case 65366
         if tView is "days" and the shiftKey is down then
            put shiftMonths(tFocus, 12) into tFocus
         else
            put shiftMonths(tFocus, pageMonths(tView)) into tFocus
         end if
         break
      case 65360
         if tView is not "days" then return false
         put (weekdayOf(tFocus) - tContext["firstDay"] + 7) mod 7 into tWeekday
         subtract tWeekday from tFocus
         break
      case 65367
         if tView is not "days" then return false
         put (weekdayOf(tFocus) - tContext["firstDay"] + 7) mod 7 into tWeekday
         add 6 - tWeekday to tFocus
         break
      default
         return false
   end switch
   set the cKeys of me to true
   set the cHover of me to empty
   moveFocus tFocus
   return true
end calendarKey

on hxtdpShow
   if myKind() is not "calendar" then pass hxtdpShow
   resetView
   render
end hxtdpShow

--------------------------------------------------------------------------------
-- The date field
--------------------------------------------------------------------------------

on hxtdpLayout pRect
   local tLeft, tTop, tRight, tBottom, tHigh, tMargin, tX, tY, tLine
   if myKind() is not "field" then pass hxtdpLayout
   put item 1 of pRect into tLeft
   put item 2 of pRect into tTop
   put item 3 of pRect into tRight
   put item 4 of pRect into tBottom
   # Never smaller than a short date and the button need.
   put max(tRight, tLeft + kMinFieldWidth) into tRight
   put max(tBottom, tTop + kMinFieldHeight) into tBottom
   put box(tLeft, tTop, tRight, tBottom) into pRect
   put tBottom - tTop into tHigh
   lock screen
   lock messages
   set the rect of me to pRect
   unlock messages
   set the rect of graphic "frame" of me to pRect
   # The button holds the calendar glyph, which grows with the height of
   # the field; the space to the right of the glyph stays the same.
   local tScale, tName, tButton
   put tHigh / 28 into tScale
   put tRight - 11 - 2 * round(7 * tScale) into tButton
   set the rect of field "input" of me to box(tLeft + 2, tTop + 2, tButton - 3, tBottom - 2)
   # The text grows and shrinks with the height of the field, keeping the
   # proportion it had. A size set since the last layout, in the inspector
   # or by script, is the new proportion.
   local tSize
   put the effective textSize of me into tSize
   if the cTextRatio of me is empty or the cLaidHigh of me is empty then
      set the cTextRatio of me to tSize / tHigh
   else if tSize is not the cTextSize of me then
      set the cTextRatio of me to tSize / the cLaidHigh of me
   end if
   put max(8, round(the cTextRatio of me * tHigh)) into tSize
   set the textSize of me to tSize
   set the cTextSize of me to tSize
   set the cLaidHigh of me to tHigh
   # A line of text of a fixed height, centred in the field.
   put round(the effective textSize of field "input" of me * 1.3) into tLine
   set the fixedLineHeight of field "input" of me to true
   set the textHeight of field "input" of me to tLine
   set the fixedLineHeight of field "hint" of me to true
   set the textHeight of field "hint" of me to tLine
   # The engine draws the first line of a field about five pixels above
   # its top margin.
   put max(0, (tHigh - 4 - tLine) div 2) + 5 into tMargin
   set the margins of field "input" of me to box(8, tMargin, 4, 0)
   set the rect of field "hint" of me to the rect of field "input" of me
   set the margins of field "hint" of me to box(8, tMargin, 4, 0)
   set the rect of graphic "btn" of me to box(tButton, tTop + 3, tRight - 3, tBottom - 3)
   # The calendar glyph: a rounded square, a line under its top edge and
   # two rings above it, drawn for a field 28 high.
   put tRight - 7 - round(7 * tScale) into tX
   put tTop + tHigh div 2 into tY
   set the rect of graphic "ico1" of me to box(tX - round(7 * tScale), tY - round(6 * tScale), tX + round(7 * tScale), tY + round(7 * tScale))
   set the roundRadius of graphic "ico1" of me to round(5 * tScale)
   set the points of graphic "ico2" of me to (tX - round(7 * tScale)) & comma & (tY - round(2 * tScale)) & return & (tX + round(7 * tScale) - 1) & comma & (tY - round(2 * tScale))
   set the points of graphic "ico3" of me to (tX - round(3 * tScale)) & comma & (tY - round(8 * tScale)) & return & (tX - round(3 * tScale)) & comma & (tY - round(5 * tScale))
   set the points of graphic "ico4" of me to (tX + round(3 * tScale)) & comma & (tY - round(8 * tScale)) & return & (tX + round(3 * tScale)) & comma & (tY - round(5 * tScale))
   repeat for each item tName in "ico1,ico2,ico3,ico4"
      set the lineSize of graphic tName of me to max(1, round(tScale))
   end repeat
   styleField
   unlock screen
end hxtdpLayout

# The group was resized, with the pointer tool or by setting its rect.
# A date field takes any size. A calendar has one size, so it is put back
# to it, from its top left corner, and is never cut off.
on resizeControl
   local tLeft, tTop
   switch myKind()
      case "field"
         dispatch "hxtdpLayout" to me with the rect of me
         break
      case "calendar"
         put the left of graphic "bg" of me into tLeft
         put the top of graphic "bg" of me into tTop
         if the left of me > tLeft then put the left of me into tLeft
         if the top of me > tTop then put the top of me into tTop
         lock messages
         set the rect of me to box(tLeft, tTop, tLeft + kCalWidth, tTop + kCalHeight)
         unlock messages
         break
      default
         pass resizeControl
   end switch
end resizeControl

private command styleField
   local tTheme, tIcon, tName, tHint
   joinMessagePath
   put themeOf(the long id of me) into tTheme
   lock screen
   set the backgroundColor of graphic "frame" of me to tTheme["field"]
   if the cError of me is true then
      set the lineSize of graphic "frame" of me to 2
      set the foregroundColor of graphic "frame" of me to tTheme["error"]
   else if the cFocused of me is true then
      set the lineSize of graphic "frame" of me to 2
      set the foregroundColor of graphic "frame" of me to tTheme["accent"]
   else
      set the lineSize of graphic "frame" of me to 1
      set the foregroundColor of graphic "frame" of me to tTheme["fieldBorder"]
   end if
   set the foregroundColor of field "input" of me to tTheme["text"]
   set the foregroundColor of field "hint" of me to tTheme["dim"]
   put the cPlaceholder of me into tHint
   if tHint is empty then put placeholderText() into tHint
   if field "hint" of me is not tHint then put tHint into field "hint" of me
   set the visible of field "hint" of me to (the text of field "input" of me is empty)
   if the cHover of me is "btn" or the cPopup of me is not empty then
      set the backgroundColor of graphic "btn" of me to tTheme["hover"]
      put tTheme["text"] into tIcon
   else
      set the backgroundColor of graphic "btn" of me to tTheme["field"]
      put tTheme["secondary"] into tIcon
   end if
   repeat for each item tName in "ico1,ico2,ico3,ico4"
      set the foregroundColor of graphic tName of me to tIcon
   end repeat
   unlock screen
end styleField

# Takes what is typed in the field as the date. True when it was one.
private function commitText
   local tTyped, tIso, tSerial, tRange
   put word 1 to -1 of the text of field "input" of me into tTyped
   if tTyped is not empty then
      put parseDate(tTyped) into tIso
      if tIso is not empty then
         put serialOfIso(tIso) into tSerial
         put rangeOf(the long id of me) into tRange
         if tSerial < item 1 of tRange or tSerial > item 2 of tRange then put empty into tIso
      end if
      if tIso is empty then
         set the cError of me to true
         styleField
         dispatch "hxtDateInvalid" to me with tTyped
         return false
      end if
   end if
   applyDate tIso, true
   return true
end commitText

# Sets the date of a field or a calendar, shows it, and says so when the
# user was the one to change it.
private command applyDate pIso, pNotify
   local tChanged, tShown
   put pIso is not the cDate of me into tChanged
   set the cDate of me to pIso
   if the cHxtKind of me is "field" then
      set the cError of me to false
      put formatDate(pIso, the cFormat of me) into tShown
      if the text of field "input" of me is not tShown then
         put tShown into field "input" of me
      end if
      styleField
   else
      resetView
      render
   end if
   if tChanged and pNotify then dispatch "hxtDateChanged" to me with pIso
end applyDate

private function stackOf pControl
   return char offset("stack ", pControl) to -1 of pControl
end stackOf

private command openPopup
   local tPopup, tCalendar, tSaved, tRect, tLeft, tTop, tWide, tHigh
   if the cPopup of me is not empty then exit openPopup
   get commitText()
   put the defaultStack into tSaved
   set the defaultStack to the short name of stackOf(the long id of me)
   put the width of this card into tWide
   put the height of this card into tHigh
   lock screen
   lock messages
   create group "hxtDatePickerPopup"
   put it into tPopup
   # Anything clicked outside the calendar is this, which closes it.
   create graphic "scrim" in tPopup
   set the style of it to "rectangle"
   set the opaque of it to true
   set the lineSize of it to 0
   set the blendLevel of it to 100
   set the rect of it to box(0, 0, tWide, tHigh)
   set the margins of tPopup to 0
   create group "calendar" in tPopup
   put it into tCalendar
   set the margins of tCalendar to 0
   buildCalendar tCalendar
   set the dropShadow of tCalendar to shadowArray()

   # Below the field when there is room, else above it, else beside it,
   # and always inside the card.
   put the rect of graphic "frame" of me into tRect
   put item 1 of tRect into tLeft
   put item 4 of tRect + kPopupGap into tTop
   if tTop + kCalHeight > tHigh - 4 then
      if item 2 of tRect - kPopupGap - kCalHeight >= 4 then
         put item 2 of tRect - kPopupGap - kCalHeight into tTop
      else if item 3 of tRect + kPopupGap + kCalWidth <= tWide - 4 then
         put item 3 of tRect + kPopupGap into tLeft
      else if item 1 of tRect - kPopupGap - kCalWidth >= 4 then
         put item 1 of tRect - kPopupGap - kCalWidth into tLeft
      end if
   end if
   put max(4, min(tLeft, tWide - kCalWidth - 4)) into tLeft
   put max(4, min(tTop, tHigh - kCalHeight - 4)) into tTop
   set the topLeft of tCalendar to tLeft & comma & tTop

   set the cDate of tCalendar to the cDate of me
   set the cMin of tCalendar to the cMin of me
   set the cMax of tCalendar to the cMax of me
   set the cFirstDay of tCalendar to the cFirstDay of me
   set the cAccent of tCalendar to the cAccent of me
   set the cAppearance of tCalendar to the cAppearance of me
   set the textFont of tCalendar to the effective textFont of me
   set the cClient of tCalendar to the long id of me
   set the cHxtKind of tPopup to "popup"
   set the cClient of tPopup to the long id of me
   set the behavior of tPopup to the long id of this me
   set the cPopup of me to tPopup
   unlock messages
   dispatch "hxtdpShow" to tCalendar
   styleField
   unlock screen
   focus on field "keys" of tCalendar
   set the defaultStack to tSaved
end openPopup

private function shadowArray
   local tShadow
   put "0,0,0" into tShadow["color"]
   put "normal" into tShadow["blendMode"]
   put 70 into tShadow["opacity"]
   put "gaussian" into tShadow["filter"]
   put 18 into tShadow["size"]
   put 0 into tShadow["spread"]
   put 5 into tShadow["distance"]
   put 90 into tShadow["angle"]
   return tShadow
end shadowArray

# The drop-down is hidden at once and deleted a moment later: it cannot be
# deleted while one of its own handlers is still running.
private command closePopup pKeepFocus
   local tPopup
   put the cPopup of me into tPopup
   if tPopup is empty then exit closePopup
   set the cPopup of me to empty
   if exists(tPopup) then
      set the cTrash of me to the cTrash of me & tPopup & return
      hide tPopup
      send "hxtdpDispose" to me in 0 milliseconds
   end if
   styleField
   if pKeepFocus is not false then focus on field "input" of me
end closePopup

on hxtdpDispose
   local tTrash, tLine
   if myKind() is not "field" then pass hxtdpDispose
   put the cTrash of me into tTrash
   set the cTrash of me to empty
   lock messages
   repeat for each line tLine in tTrash
      if exists(tLine) then delete tLine
   end repeat
   unlock messages
end hxtdpDispose

on hxtdpClose
   if myKind() is not "field" then pass hxtdpClose
   closePopup
end hxtdpClose

on hxtdpPicked pIso
   if myKind() is not "field" then pass hxtdpPicked
   closePopup
   applyDate pIso, true
   select text of field "input" of me
end hxtdpPicked

# True when the key was one of the field's.
private function fieldKey pCode
   switch pCode
      case 65364
         openPopup
         return true
      case 65307
         # Escape puts back the date the field had.
         set the cError of me to false
         put formatDate(the cDate of me, the cFormat of me) into field "input" of me
         styleField
         select text of field "input" of me
         return true
   end switch
   return false
end fieldKey

--------------------------------------------------------------------------------
-- Messages from the engine
--------------------------------------------------------------------------------

on rawKeyDown pCode
   switch myKind()
      case "calendar"
         if calendarKey(pCode) then exit rawKeyDown
         break
      case "field"
         if fieldKey(pCode) then exit rawKeyDown
         break
   end switch
   pass rawKeyDown
end rawKeyDown

on returnInField
   if myKind() is not "field" then pass returnInField
   if commitText() then select text of field "input" of me
end returnInField

on enterInField
   if myKind() is not "field" then pass enterInField
   if commitText() then select text of field "input" of me
end enterInField

on closeField
   if myKind() is not "field" then pass closeField
   get commitText()
end closeField

on textChanged
   if myKind() is not "field" then pass textChanged
   if the cError of me is true then
      set the cError of me to false
      styleField
   else
      set the visible of field "hint" of me to (the text of field "input" of me is empty)
   end if
end textChanged

on focusIn
   if myKind() is not "field" then pass focusIn
   set the cFocused of me to true
   styleField
end focusIn

on focusOut
   if myKind() is not "field" then pass focusOut
   set the cFocused of me to false
   styleField
end focusOut

on openField
   if myKind() is not "field" then pass openField
   set the cFocused of me to true
   styleField
end openField

on exitField
   if myKind() is not "field" then pass exitField
   set the cFocused of me to false
   styleField
end exitField

on mouseMove pX, pY
   if myKind() is not empty then put pX & comma & pY into sLastMove
   switch myKind()
      case "calendar"
         # A press that slides off the part it began on does nothing.
         if the cDown of me is not empty and partAt(pX, pY) is not the cDown of me then
            set the cDown of me to empty
         end if
         setHover partAt(pX, pY)
         break
      case "field"
         if the cDown of me is not empty and not ((pX & comma & pY) is within the rect of graphic "btn" of me) then
            set the cDown of me to empty
         end if
         fieldHover pX, pY
         break
      case "popup"
         break
      default
         pass mouseMove
   end switch
end mouseMove

on mouseLeave
   local tPoint
   switch myKind()
      case "calendar"
         # Also sent on the way from one cell to the next.
         put myMouseLoc() into tPoint
         setHover partAt(item 1 of tPoint, item 2 of tPoint)
         break
      case "field"
         put myMouseLoc() into tPoint
         fieldHover item 1 of tPoint, item 2 of tPoint
         break
      case "popup"
         break
      default
         pass mouseLeave
   end switch
end mouseLeave

# Where the mouse is in this control's own stack. 'the mouseLoc' is measured
# in the default stack, which is another one whenever another window is the
# active one. The hover then read a different cell on mouseLeave than on
# mouseMove; each change of hover has the engine look again at what is under
# the mouse, which sent the other message, and the two went round until the
# recursion limit was reached.
private function myMouseLoc
   local tSaved, tPoint
   put the defaultStack into tSaved
   set the defaultStack to the short name of stackOf(the long id of me)
   put the mouseLoc into tPoint
   set the defaultStack to tSaved
   return tPoint
end myMouseLoc

private command fieldHover pX, pY
   local tHover
   if (pX & comma & pY) is within the rect of graphic "btn" of me then put "btn" into tHover
   # not from inside its own painting: see setHover
   if sHovering then exit fieldHover
   if tHover is not the cHover of me then
      put true into sHovering
      try
         set the cHover of me to tHover
         styleField
      finally
         put false into sHovering
      end try
   end if
end fieldHover

# Where a press landed. While the button is held that is where the mouse
# is; a click made by script ('click at') leaves the real mouse where it
# was, but is always preceded by a mouseMove to the place.
private function pressPoint
   if the mouse is down or sLastMove is empty then return myMouseLoc()
   return sLastMove
end pressPoint

private command pressed
   local tPoint
   put pressPoint() into tPoint
   switch myKind()
      case "calendar"
         set the cDown of me to partAt(item 1 of tPoint, item 2 of tPoint)
         if the cClient of me is empty then focus on field "keys" of me
         break
      case "field"
         if tPoint is within the rect of graphic "btn" of me then
            set the cDown of me to "btn"
         else
            set the cDown of me to empty
         end if
         break
      case "popup"
         # The scrim: a click anywhere but on the calendar.
         dispatch "hxtdpClose" to the cClient of me
         break
   end switch
end pressed

private command released
   local tPart
   switch myKind()
      case "calendar"
         put the cDown of me into tPart
         set the cDown of me to empty
         if tPart is not empty then dispatch "hxtdpActivate" to me with tPart
         break
      case "field"
         put the cDown of me into tPart
         set the cDown of me to empty
         if tPart is "btn" then openPopup
         break
   end switch
end released

on mouseDown pButton
   if myKind() is empty then pass mouseDown
   if pButton is 1 then pressed
   if myKind() is "field" then pass mouseDown
end mouseDown

# Quick clicks on an arrow arrive as double clicks.
on mouseDoubleDown pButton
   if myKind() is empty then pass mouseDoubleDown
   if pButton is 1 then pressed
   if myKind() is "field" then pass mouseDoubleDown
end mouseDoubleDown

on mouseUp pButton
   if myKind() is empty then pass mouseUp
   if pButton is 1 then released
   if myKind() is "field" then pass mouseUp
end mouseUp

on mouseDoubleUp pButton
   if myKind() is empty then pass mouseDoubleUp
   if pButton is 1 then released
   if myKind() is "field" then pass mouseDoubleUp
end mouseDoubleUp

on mouseRelease
   if myKind() is empty then pass mouseRelease
   set the cDown of me to empty
end mouseRelease

/**
Summary: Draws a date field or calendar again

Syntax: dispatch "hxtRefresh" to <control>

Description:
Send it after something the control cannot see for itself has changed,
such as the date, when a calendar should show a new today. A change of
the system's appearance needs nothing: the library sees to it.
*/
on hxtRefresh
   local tPopup
   switch myKind()
      case "calendar"
         render
         break
      case "field"
         styleField
         put the cPopup of me into tPopup
         if tPopup is not empty then
            if exists(tPopup) then dispatch "hxtRefresh" to group "calendar" of tPopup
         end if
         break
      default
         pass hxtRefresh
   end switch
end hxtRefresh

# In the message path this hears, after the card has, that the system
# changed between light and dark or that the stack was given another
# theme, and has every date field and calendar of that stack drawn again.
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
               if the cHxtKind of tControl is among the items of "field,calendar" then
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

getProp hxtDate
   if myKind() is empty then pass hxtDate
   return the cDate of me
end hxtDate

setProp hxtDate pValue
   local tIso
   if myKind() is empty then pass hxtDate
   if word 1 to -1 of pValue is not empty then
      put parseDate(pValue) into tIso
      if tIso is empty then throw "hxtDatePicker: not a date:" && pValue
      put isoOfSerial(inRange(serialOfIso(tIso))) into tIso
   end if
   applyDate tIso, false
end hxtDate

# The engine's own date forms. The dateItems are year, month, day, three
# zeros for the time and the day of the week; items past the end of a
# month or year carry over, as they do in convert.
getProp hxtDateItems
   local tCivil
   if myKind() is empty then pass hxtDateItems
   if the cDate of me is empty then return empty
   put civilOf(serialOfIso(the cDate of me)) into tCivil
   return tCivil & ",0,0,0," & weekdayOf(serialOfIso(the cDate of me))
end hxtDateItems

setProp hxtDateItems pValue
   local tSerial, tItem
   if myKind() is empty then pass hxtDateItems
   if word 1 to -1 of pValue is empty then
      applyDate empty, false
      exit hxtDateItems
   end if
   repeat for each item tItem in item 1 to 3 of pValue
      if tItem is not an integer then throw "hxtDatePicker: not dateItems:" && pValue
   end repeat
   if the number of items of pValue < 3 or item 1 of pValue < 1 or item 1 of pValue > 9999 then
      throw "hxtDatePicker: not dateItems:" && pValue
   end if
   put shiftMonths(serialOf(item 1 of pValue, 1, 1), item 2 of pValue - 1) + item 3 of pValue - 1 into tSerial
   applyDate isoOfSerial(inRange(tSerial)), false
end hxtDateItems

# Midnight, local time, at the start of the date.
getProp hxtSeconds
   local tWhen
   if myKind() is empty then pass hxtSeconds
   if the cDate of me is empty then return empty
   put civilOf(serialOfIso(the cDate of me)) & ",0,0,0,0" into tWhen
   convert tWhen from dateItems to seconds
   return tWhen
end hxtSeconds

setProp hxtSeconds pValue
   local tWhen
   if myKind() is empty then pass hxtSeconds
   if word 1 to -1 of pValue is empty then
      applyDate empty, false
      exit hxtSeconds
   end if
   if pValue is not a number then throw "hxtDatePicker: not seconds:" && pValue
   put pValue into tWhen
   convert tWhen from seconds to dateItems
   applyDate isoOfSerial(inRange(serialOf(item 1 of tWhen, item 2 of tWhen, item 3 of tWhen))), false
end hxtSeconds

# A date set by script is brought inside the range.
private function inRange pSerial
   local tRange
   put rangeOf(the long id of me) into tRange
   return max(item 1 of tRange, min(item 2 of tRange, pSerial))
end inRange

getProp hxtDateText
   if myKind() is empty then pass hxtDateText
   if myKind() is "field" then return formatDate(the cDate of me, the cFormat of me)
   return formatDate(the cDate of me, "long")
end hxtDateText

getProp hxtMinDate
   if myKind() is empty then pass hxtMinDate
   return the cMin of me
end hxtMinDate

setProp hxtMinDate pValue
   if myKind() is empty then pass hxtMinDate
   setBound "cMin", pValue
end hxtMinDate

getProp hxtMaxDate
   if myKind() is empty then pass hxtMaxDate
   return the cMax of me
end hxtMaxDate

setProp hxtMaxDate pValue
   if myKind() is empty then pass hxtMaxDate
   setBound "cMax", pValue
end hxtMaxDate

private command setBound pProperty, pValue
   local tIso
   if word 1 to -1 of pValue is not empty then
      put parseDate(pValue) into tIso
      if tIso is empty then throw "hxtDatePicker: not a date:" && pValue
   end if
   if pProperty is "cMin" then
      set the cMin of me to tIso
   else
      set the cMax of me to tIso
   end if
   if the cHxtKind of me is "calendar" then
      # Keep the keyboard's place inside the new range.
      set the cFocus of me to empty
   end if
   dispatch "hxtRefresh" to me
end setBound

getProp hxtFirstDayOfWeek
   if myKind() is empty then pass hxtFirstDayOfWeek
   return the cFirstDay of me
end hxtFirstDayOfWeek

setProp hxtFirstDayOfWeek pValue
   if myKind() is empty then pass hxtFirstDayOfWeek
   if pValue is not "auto" then
      if pValue is not an integer then throw "hxtDatePicker: hxtFirstDayOfWeek is 1 to 7 or auto"
      if pValue < 1 or pValue > 7 then throw "hxtDatePicker: hxtFirstDayOfWeek is 1 to 7 or auto"
   end if
   set the cFirstDay of me to pValue
   dispatch "hxtRefresh" to me
end hxtFirstDayOfWeek

getProp hxtAccentColor
   if myKind() is empty then pass hxtAccentColor
   return the cAccent of me
end hxtAccentColor

setProp hxtAccentColor pValue
   if myKind() is empty then pass hxtAccentColor
   set the cAccent of me to pValue
   dispatch "hxtRefresh" to me
end hxtAccentColor

getProp hxtAppearance
   if myKind() is empty then pass hxtAppearance
   return the cAppearance of me
end hxtAppearance

setProp hxtAppearance pValue
   if myKind() is empty then pass hxtAppearance
   if pValue is not among the items of "auto,light,dark" then throw "hxtDatePicker: hxtAppearance is auto, light or dark"
   set the cAppearance of me to pValue
   dispatch "hxtRefresh" to me
end hxtAppearance

getProp hxtDateFormat
   if myKind() is not "field" then pass hxtDateFormat
   return the cFormat of me
end hxtDateFormat

setProp hxtDateFormat pValue
   if myKind() is not "field" then pass hxtDateFormat
   if pValue is not among the items of "medium,long,full,short,iso" then throw "hxtDatePicker: hxtDateFormat is medium, long, full, short or iso"
   set the cFormat of me to pValue
   applyDate the cDate of me, false
end hxtDateFormat

getProp hxtPlaceholder
   if myKind() is not "field" then pass hxtPlaceholder
   return the cPlaceholder of me
end hxtPlaceholder

setProp hxtPlaceholder pValue
   if myKind() is not "field" then pass hxtPlaceholder
   set the cPlaceholder of me to pValue
   styleField
end hxtPlaceholder

getProp hxtWidth
   if myKind() is not "field" then pass hxtWidth
   return the width of graphic "frame" of me
end hxtWidth

setProp hxtWidth pValue
   local tRect
   if myKind() is not "field" then pass hxtWidth
   put the rect of graphic "frame" of me into tRect
   put item 1 of tRect + max(80, pValue) into item 3 of tRect
   dispatch "hxtdpLayout" to me with tRect
end hxtWidth
