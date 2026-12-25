script "revIDEDockLibrary"
/*
Docked layout for the IDE (experimental).

When the "ideDockedLayout" preference is true:

- the toolbar under the menubar runs the full width of the screen and gains
  the Pointer and Browse tools plus one button per group of tools (Buttons,
  Fields, Controls, Widgets, Vectors, Paint). A group button opens a
  popover listing that group's tools;
- the Tools palette is closed, since the toolbar replaces it;
- the Project Browser, the property inspector and the Message Box are laid
  out as panes on the right and along the bottom of the screen, without
  title bars;
- the space left over is kept for the stacks being worked on (it is what a
  zoomed stack fills).

The palettes stay ordinary stacks, so nothing in them changes and turning the
preference off puts everything back where it was.

All pane placement goes through __dockPlace. That is the one handler to change
if the engine later lets a stack be attached to another stack's window.
*/

constant kDockPreference = "ideDockedLayout"
constant kDockPanesPreference = "ideDockPanesHidden"
constant kDockDetachedPreference = "ideDockDetached"
# The least the column is given. The inspector and the Project Browser
# each say how narrow they can go (see __layout) and the column widens to
# suit; the browser leaves its align icons out of its footer while docked
# so that it does not force the column wide.
constant kDockRightWidth = 300
constant kDockGap = 1
constant kDockStagingShift = 4000
constant kDockDividerHeight = 6
constant kDockDividerStack = "revIDEDockDivider"
constant kDockDividerPreference = "ideDockDivider"
# The dividers at the left of the column and above the Message Box.
constant kDockColumnDividerStack = "revIDEDockDividerColumn"
constant kDockColumnPreference = "ideDockColumnWidth"
constant kDockMessageDividerStack = "revIDEDockDividerMessage"
constant kDockMessagePreference = "ideDockMessageHeight"
constant kDockMinMessageHeight = 80
constant kDockMinWell = 300
constant kDockMinPaneHeight = 140
constant kDockTitleBarHeight = 30
constant kInspectorPrefix = "revPropertyInspector"

constant kToolbarGroup = "dockTools"
constant kToolbarButtonHeight = 43
constant kToolbarMinButtonWidth = 52
constant kToolbarPadding = 10
constant kToolbarDividerWidth = 2
constant kToolbarDividerHeight = 41
constant kToolbarToolGroups = "buttons,fields,controls,widgets,vectors,paint"

constant kPopoverStack = "revIDEDockToolsPopover"
constant kToolsScriptStack = "revIDEDockToolsScript"
constant kLineSizeMenu = "dockLineSizeMenu"
constant kDragStack = "revDragControl"
constant kDragThreshold = 8
constant kPopoverColumns = 3
constant kPopoverCellWidth = 96
constant kPopoverCellHeight = 62
constant kPopoverMargin = 8
constant kPopoverTopMargin = 16
constant kPopoverScrollStep = 30
constant kPopoverMaxHeight = 390
# How long after a popover closes its stack may still be closed again by
# the system: see __popoverStack.
constant kPopoverSettle = 1000

local sLayingOut
local sWellRect
local sDecorationsA

# What a docked pane or divider has for decorations: no title bar, and no
# window shadow either. Each pane is a window of its own, and with a shadow
# round every one they do not read as a single panel.
constant kDockDecorations = "noshadow"
local sColumnWidth
local sPopoverClosedAt
local sPopoverStack
local sHiddenForRun
local sDividerFraction
local sColumnWanted
local sMessageWanted
local sOptionColorsA
local sLineSizesA
local sDraggedOut
local sPopoverBuiltA
local sAboutToShow
local sStagingPanes
# True once the user has closed the docked Project Browser (Tools menu or
# its key), until it is opened again. It is not brought back meanwhile.
local sBrowserClosedByUser

on extensionInitialize
   if the target is me then
      insert the script of me into back
   end if
end extensionInitialize

on extensionFinalize
   if the target is me then
      remove the script of me from back
   end if
end extensionFinalize

################################################################################
# Locking messages without disturbing the caller
################################################################################

# "lock messages" is a single switch, not a count: an "unlock messages" here
# would switch messages back on for whoever called us, even if they had
# locked them. The inspector opens its window with messages locked and calls
# into this library while it does; having them switched back on under it
# made it fail. So this library locks and unlocks through these two, which
# put the switch back the way they found it.
local sLockDepth, sLockWasOn

private command __lockMessages
   if the lockMessages is false or sLockDepth is not a number then
      # Nothing of ours is in force (or it was cut short by an error).
      put 0 into sLockDepth
   end if
   if sLockDepth is 0 then
      put the lockMessages into sLockWasOn
   end if
   add 1 to sLockDepth
   lock messages
end __lockMessages

private command __unlockMessages
   if sLockDepth is not a number or sLockDepth < 1 then
      exit __unlockMessages
   end if
   subtract 1 from sLockDepth
   if sLockDepth is 0 then
      set the lockMessages to sLockWasOn
   end if
end __unlockMessages

################################################################################
# Escape returns to the pointer tool
################################################################################

# After drawing or painting, the drawing tool stays chosen, and the only way
# back to selecting and moving things was to click the pointer tool. Escape
# now does the same. It applies in either layout, and is passed on so that
# anything else that uses Escape still gets it.
on escapeKey
   if the tool is not "browse tool" and the tool is not "pointer tool" then
      revIDESetTool "pointer tool"
   end if
   
   # A way out of a modal stack. Setting a stack's style to modal in the
   # inspector makes its window modal there and then, and a modal window
   # blocks everything else in the IDE, including the inspector it would
   # have to be set back from. Escape puts the stack back in an ordinary
   # window for editing. Its style stays modal, so it still opens as a
   # modal dialog when it is used.
   local tStackName
   put revTargetStack(the long id of the target) into tStackName
   if tStackName is not empty and there is a stack tStackName then
      if the mode of stack tStackName is 5 and not revIDEStackNameIsIDEStack(tStackName) then
         toplevel stack tStackName
      end if
   end if
   pass escapeKey
end escapeKey

################################################################################
# Switching
################################################################################

/**
Returns true if the IDE is using the docked layout.
*/
function revIDEDockIsOn
   return revIDEGetPreference(kDockPreference) is true
end revIDEDockIsOn

/**
Returns the rect, in screen coordinates, left free for the user's stacks.
Empty when the docked layout is off or has not been laid out yet.
*/
function revIDEDockWellRect
   if not revIDEDockIsOn() then return empty
   return sWellRect
end revIDEDockWellRect

command revIDEDockToggle
   revIDEDockSet not revIDEDockIsOn()
end revIDEDockToggle

/**
Turns the docked layout on or off.

pOn (boolean): true for the docked layout, false for the floating palettes.
*/
command revIDEDockSet pOn
   local tStack, tTools
   put revIDEPaletteToStackName("tools") into tTools

   if pOn is true then
      if not revIDEDockIsOn() then
         # Remember where the floating palettes were. This has to happen
         # before the preference is set: once it is, rects are not stored.
         repeat for each line tStack in tTools & return & __dockedStacks()
            if __isShowing(tStack) and not (tStack begins with kInspectorPrefix) then
               revIDESetPaletteRectPreference tStack
            end if
         end repeat
      end if
      revIDESetPreference kDockPreference, true
      __hidePanesInBackground true
      __closeToolsPalette
      __relayoutMenubar
      revIDEDockEnsurePanes
      revIDEDockLayout
      __fitUserStacks
      __recolourBrowser
      __refreshPaneFrames
   else
      __closePopover
      __showPanesHiddenForRun
      revIDESetPreference kDockPreference, false
      __hidePanesInBackground false
      put empty into sWellRect
      put empty into sColumnWidth
      __closeDivider
      __closeDivider kDockColumnDividerStack
      __closeDivider kDockMessageDividerStack
      __relayoutMenubar
      repeat for each line tStack in __dockedStacks()
         if there is not a stack tStack then next repeat
         __restoreDecorations tStack
         __restorePaneMode tStack
         if tStack begins with kInspectorPrefix then next repeat
         if the mode of stack tStack is not 0 then
            revIDEPositionPalette tStack
         end if
      end repeat
      if not __isShowing(tTools) then
         revIDEOpenPalette "tools"
      end if
      ideSetWindowBoundingRect
      __recolourBrowser
      __refreshPaneFrames
   end if
end revIDEDockSet

# On Linux a palette is kept above every window on the screen, those of
# other applications included, so the panes covered the edges of whatever
# application was in front. The engine hides palettes while another
# application is in front if "the hidePalettes" is set (as it is on macOS
# by default), so it is set while the layout is on and put back after.
local sHidePalettesWas

private command __hidePanesInBackground pOn
   if the platform is not "Linux" then exit __hidePanesInBackground
   if pOn then
      if sHidePalettesWas is empty then
         put the hidePalettes into sHidePalettesWas
      end if
      set the hidePalettes to true
   else if sHidePalettesWas is not empty then
      set the hidePalettes to sHidePalettesWas
      put empty into sHidePalettesWas
   end if
end __hidePanesInBackground

# The panes' headers have a detach button only while the layout is on, so
# they are drawn again when it is switched.
private command __refreshPaneFrames
   local tStack
   repeat for each line tStack in __dockedStacks()
      if there is a stack tStack and the mode of stack tStack is not 0 then
         dispatch "generateFrame" to stack tStack
      end if
   end repeat
end __refreshPaneFrames

# The Project Browser's list colours depend on whether it is docked, so
# have it apply them again and redraw when the layout is switched.
private command __recolourBrowser
   local tBrowser
   put revIDEPaletteToStackName("project browser") into tBrowser
   if there is a stack tBrowser and the mode of stack tBrowser is not 0 then
      dispatch "hxtApplyAppearance" to stack tBrowser
      dispatch "refreshProjectView" to stack tBrowser
   end if
end __recolourBrowser

/**
Lays the open palettes out as panes. Does nothing when the docked layout is
off, so it is safe to call from anywhere a palette opens, closes or resizes.

pWhen (optional): "startup" when called as the IDE finishes launching. The
Tools palette the IDE has just restored is closed then.
*/
command revIDEDockLayout pWhen
   if not revIDEDockIsOn() then exit revIDEDockLayout
   if sLayingOut is true then exit revIDEDockLayout
   put true into sLayingOut

   local tError, tOldWell
   put sWellRect into tOldWell
   try
      if pWhen is "startup" then
         __hidePanesInBackground true
         __closeToolsPalette
         __relayoutMenubar
         send "revIDEDockEnsurePanes" to me in 500 milliseconds
      end if
      __layout
      # A pane that grew (the inspector, usually) may now cover a stack.
      if tOldWell is not empty and sWellRect is not tOldWell then
         __fitUserStacks
      end if
   catch tError
      put false into sLayingOut
      throw tError
   end try

   put false into sLayingOut
end revIDEDockLayout

/**
Returns true if the named stack is one the docked layout places as a pane.
*/
function revIDEDockManages pStackName
   if __paneKey(pStackName) is empty then return false
   return not revIDEDockIsDetached(pStackName)
end revIDEDockManages

################################################################################
# Detaching a pane
################################################################################

# A pane can be detached from the layout: it gets its title bar back and
# floats like an ordinary palette, where the user puts it, while the rest
# stay docked. Which panes are detached is remembered in a preference, as a
# list of "project browser", "inspector" and "message box".

# The kind of pane a stack is, or empty if it is not one the layout places.
private function __paneKey pStackName
   if pStackName begins with kInspectorPrefix then return "inspector"
   if pStackName is revIDEPaletteToStackName("project browser") then return "project browser"
   if pStackName is revIDEPaletteToStackName("message box") then return "message box"
   return empty
end __paneKey

/**
Returns true if the named stack is a pane the user can detach or dock:
the docked layout is on and the stack is one of its panes.
*/
function revIDEDockCanDetach pStackName
   # A further, locked inspector is always floating: see
   # __floatOtherInspectors.
   if __isFloatedInspector(pStackName) then return false
   return revIDEDockIsOn() and __paneKey(pStackName) is not empty
end revIDEDockCanDetach

/**
Returns true if the named stack is a pane the user has detached.
*/
function revIDEDockIsDetached pStackName
   local tKey
   put __paneKey(pStackName) into tKey
   if tKey is empty then return false
   if __isFloatedInspector(pStackName) then return true
   return tKey is among the items of revIDEGetPreference(kDockDetachedPreference)
end revIDEDockIsDetached

/**
Detaches a docked pane, or docks a detached one. Sent by the button in the
pane's header.
*/
command revIDEDockToggleDetached pStackName
   if not revIDEDockCanDetach(pStackName) then exit revIDEDockToggleDetached
   revIDEDockSetDetached pStackName, not revIDEDockIsDetached(pStackName)
end revIDEDockToggleDetached

/**
Detaches a pane from the layout or puts it back.

pStackName: the pane's stack (any inspector stands for the inspector).
pDetached (boolean): true to float it, false to dock it.
*/
command revIDEDockSetDetached pStackName, pDetached
   local tKey, tList, tNew, tItem
   put __paneKey(pStackName) into tKey
   if tKey is empty then exit revIDEDockSetDetached
   if (pDetached is true) is revIDEDockIsDetached(pStackName) then exit revIDEDockSetDetached
   
   put revIDEGetPreference(kDockDetachedPreference) into tList
   repeat for each item tItem in tList
      if tItem is tKey or tItem is empty then next repeat
      if tNew is empty then
         put tItem into tNew
      else
         put comma & tItem after tNew
      end if
   end repeat
   
   local tOpen, tOldRect
   put (there is a stack pStackName and the mode of stack pStackName is not 0) into tOpen
   
   if pDetached is true then
      if tNew is empty then
         put tKey into tNew
      else
         put comma & tKey after tNew
      end if
      if tOpen then put the rect of stack pStackName into tOldRect
      revIDESetPreference kDockDetachedPreference, tNew
      if tOpen then
         __restoreDecorations pStackName
         __restorePaneMode pStackName
         set the rect of stack pStackName to __floatingRect(tKey, tOldRect)
      end if
   else
      revIDESetPreference kDockDetachedPreference, tNew
   end if
   
   if tOpen then
      # The button in the header says what it will do next.
      dispatch "generateFrame" to stack pStackName
   end if
   __relayoutMenubar
   revIDEDockEnsurePanes
end revIDEDockSetDetached

# Where a pane goes when it is detached: just clear of where it was, so that
# it is plainly the same window come loose.
private function __floatingRect pKey, pOldRect
   local tLeft, tTop, tWidth, tHeight, tScreen
   put item 3 of pOldRect - item 1 of pOldRect into tWidth
   put item 4 of pOldRect - item 2 of pOldRect into tHeight
   put revIDEStackScreenRect(revIDEPaletteToStackName("menubar"), true) into tScreen
   if pKey is "message box" then
      put min(tWidth, 700) into tWidth
      put item 1 of pOldRect + 60 into tLeft
      put item 2 of pOldRect - 60 into tTop
   else
      put min(tHeight, 520) into tHeight
      put item 1 of pOldRect - tWidth - 40 into tLeft
      put item 2 of pOldRect + 60 into tTop
   end if
   put max(tLeft, item 1 of tScreen + 20) into tLeft
   put max(tTop, item 2 of tScreen + 60) into tTop
   return tLeft, tTop, tLeft + tWidth, tTop + tHeight
end __floatingRect

/**
Sent by the IDE when the user closes a palette (Tools menu or its key). A
docked Project Browser closed this way stays closed until the user opens it
again, and the inspector takes the whole column meanwhile.
*/
command revIDEDockPaneClosedByUser pStackName
   if not revIDEDockIsOn() then exit revIDEDockPaneClosedByUser
   if pStackName is not revIDEPaletteToStackName("project browser") then exit revIDEDockPaneClosedByUser
   if revIDEDockIsDetached(pStackName) then exit revIDEDockPaneClosedByUser
   put true into sBrowserClosedByUser
end revIDEDockPaneClosedByUser

/**
Called just before a pane is opened or shown. Lays the panes out as if it
were on screen already, so that it first appears in its place, without a
title bar, instead of at its floating position and then jumping.
*/
command revIDEDockPlaceBeforeShowing pStackName
   if not revIDEDockIsOn() then exit revIDEDockPlaceBeforeShowing
   if pStackName is revIDEPaletteToStackName("project browser") then
      put false into sBrowserClosedByUser
   end if
   if not revIDEDockManages(pStackName) then exit revIDEDockPlaceBeforeShowing
   if there is not a stack pStackName then exit revIDEDockPlaceBeforeShowing
   if sLayingOut is true then exit revIDEDockPlaceBeforeShowing
   
   # A pane hidden for Run mode stays hidden: the inspector is refreshed
   # each time a stack of the user's comes to the front, but reopening a
   # hidden palette does not show it. Laid out as if it were about to
   # appear, the column's divider was opened and closed again each time;
   # on Windows a window takes the activation as it opens, so the stack
   # lost it and got it back, which refreshed the inspector again, and the
   # stack's title bar flashed for as long as it was in Run mode.
   if pStackName is among the lines of sHiddenForRun \
         and the mode of stack pStackName is not 0 \
         and not the visible of stack pStackName then
      exit revIDEDockPlaceBeforeShowing
   end if
   
   local tError
   put pStackName into sAboutToShow
   try
      revIDEDockLayout
   catch tError
   end try
   put empty into sAboutToShow
end revIDEDockPlaceBeforeShowing

/**
Sets the windowBoundingRect to the space left between the panes.
Called by ideSetWindowBoundingRect while the docked layout is on.
*/
command revIDEDockSetBoundingRect
   if sWellRect is empty then
      revIDEDockLayout
   end if
   if sWellRect is not empty then
      set the windowBoundingRect to sWellRect
   end if
end revIDEDockSetBoundingRect

################################################################################
# Which panes are open
################################################################################

/**
Shows or hides the Project Browser and the property inspector to suit the
moment. They are on screen together when there is a stack to work on, the
tool is not the browse tool (Run mode) and the user has not hidden them with
the toolbar's Inspectors button; otherwise both are out of the way and the stack
has the whole screen.
*/
command revIDEDockEnsurePanes
   if not revIDEDockIsOn() then exit revIDEDockEnsurePanes
   # Here as well as where the layout is switched on: at start-up the
   # property is set back to its default after the first layout is done.
   __hidePanesInBackground true
   
   local tStack
   if __panesWanted() then
      __showPanesHiddenForRun
      
      # An inspector that is open but hidden would otherwise be reused
      # as it is, and stay hidden.
      repeat for each line tStack in the openStacks
         if tStack begins with kInspectorPrefix and the mode of stack tStack is not 0 \
               and not the visible of stack tStack then
            show stack tStack
         end if
      end repeat
      
      # Each pane takes a fraction of a second to open, so opened in
      # place they arrive one after the other. To have them arrive as one,
      # they are opened off screen (the layout shifts them while
      # sStagingPanes is set) and then moved into place together, which
      # is instant.
      local tObjects, tNeedInspector, tNeedBrowser, tError
      put empty into tObjects
      put false into tNeedInspector
      if __inspectorStack() is empty and not revIDEDockIsDetached(kInspectorPrefix) then
         put __inspectTarget() into tObjects
         put tObjects is not empty into tNeedInspector
      end if
      put not __isShowing(revIDEPaletteToStackName("project browser")) into tNeedBrowser
      # A detached pane is the user's to open and close.
      if revIDEDockIsDetached(revIDEPaletteToStackName("project browser")) then
         put false into tNeedBrowser
      end if
      # So is one the user has closed.
      if sBrowserClosedByUser is true then
         put false into tNeedBrowser
      end if
      
      if tNeedInspector or tNeedBrowser then
         put true into sStagingPanes
         try
            if tNeedInspector then
               revIDEInspectObjects tObjects
            end if
            if tNeedBrowser then
               revIDEOpenPalette "project browser"
            end if
         catch tError
         end try
         put false into sStagingPanes
      end if
   else
      repeat for each line tStack in __dockedStacks()
         if tStack is revIDEPaletteToStackName("message box") then next repeat
         if revIDEDockIsDetached(tStack) then next repeat
         if __isShowing(tStack) then
            hide stack tStack
            put tStack & return after sHiddenForRun
         end if
      end repeat
   end if
   
   revIDEDockLayout
   revIDEDockToolbarRefresh
end revIDEDockEnsurePanes

# Whether the Project Browser and the inspector should be on screen.
private function __panesWanted
   if the tool is "browse tool" then return false
   if revIDEGetPreference(kDockPanesPreference) is true then return false
   # Not while a Script Editor is the window in front: the IDE hides the
   # palettes for it, and they must not be brought straight back.
   if __scriptEditorHasFocus() then return false
   return __hasUserStack()
end __panesWanted

# True if the keyboard is in a Script Editor. (The Script Editor is not "the
# top stack" even when it is in front, so that cannot be used to tell.)
private function __scriptEditorHasFocus
   local tObject
   put the focusedObject into tObject
   if tObject is empty then return false
   return revTargetStack(tObject) begins with revIDEScriptEditorPrefix()
end __scriptEditorHasFocus

# True if a stack of the user's is open in a window of its own.
private function __hasUserStack
   return __firstUserStack() is not empty
end __hasUserStack

# The name of the first of the user's stacks that is open and visible, in
# front-to-back order, or empty. Any kind of window counts, not only an
# editable one: a stack whose style has been set to modeless or palette in
# the inspector is still the stack being worked on, and the panes have to
# stay so that it can be set back.
private function __firstUserStack
   local tStack
   repeat for each line tStack in the openStacks
      if revIDEStackIsPartOfIDE(tStack) then next repeat
      if the mode of stack tStack is 0 then next repeat
      if not the visible of stack tStack then next repeat
      return tStack
   end repeat
   return empty
end __firstUserStack

/**
Sent by the toolbar's Inspectors button: hides the Project Browser and the
inspector, or brings them back. The choice is remembered.
*/
command revIDEDockTogglePanes
   revIDESetPreference kDockPanesPreference, (revIDEGetPreference(kDockPanesPreference) is not true)
   revIDEDockEnsurePanes
end revIDEDockTogglePanes

/**
Returns what the docked inspector should show when nothing is selected: the
stack being worked on. Empty if the user has no stack open.
*/
function revIDEDockInspectTarget
   return __inspectTarget()
end revIDEDockInspectTarget

# What the inspector should show when it is opened for the user: the
# selection, or failing that the stack being edited.
private function __inspectTarget
   local tObjects
   put the selectedObjects into tObjects
   if tObjects is not empty then return tObjects
   
   local tStack
   put the short name of the topStack into tStack
   if tStack is empty or revIDEStackNameIsIDEStack(tStack) or the mode of stack tStack is not 1 then
      # No editable stack in front: fall back to any stack of the user's.
      put __firstUserStack() into tStack
   end if
   if tStack is empty then return empty
   return the long id of stack tStack
end __inspectTarget

/**
Sent by the toolbar when the tool changes. Going to the browse tool hides
the Project Browser and the inspector, leaving the stack room to run;
any other tool lets them back.
*/
command revIDEDockToolChanged
   revIDEDockToolbarRefresh
   if not revIDEDockIsOn() then exit revIDEDockToolChanged
   
   # Painting does not mark a stack as edited, so a stack that had only
   # been painted on closed without the offer to save. There is no message
   # for a brush stroke, so count choosing a paint tool as an edit.
   if the tool is not among the items of "browse tool,pointer tool,graphic tool" then
      local tStackName
      put the short name of the topStack into tStackName
      if tStackName is not empty and not revIDEStackNameIsIDEStack(tStackName) then
         revIDESetEdited tStackName
      end if
   end if
   
   revIDEDockEnsurePanes
end revIDEDockToolChanged

private command __showPanesHiddenForRun
   local tStack, tHidden
   put sHiddenForRun into tHidden
   put empty into sHiddenForRun
   repeat for each line tStack in tHidden
      if there is a stack tStack and the mode of stack tStack is not 0 then
         show stack tStack
      end if
   end repeat
end __showPanesHiddenForRun

/**
Sent by the toolbar when a stack is created, opened, brought forward or
goes away, since the panes come and go with the user's stacks.
*/
command revIDEDockStackChanged
   if not revIDEDockIsOn() then exit revIDEDockStackChanged
   # The Script Editor builds its autocomplete popups as the user types;
   # the panes are hidden then anyway, so there is nothing to do.
   if __scriptEditorHasFocus() then exit revIDEDockStackChanged
   if "revIDEDockEnsurePanes" is not in the pendingMessages then
      send "revIDEDockEnsurePanes" to me in 200 milliseconds
   end if
end revIDEDockStackChanged

################################################################################
# Panes
################################################################################

private command __layout
   local tMenuBar, tBrowser, tMessageBox, tInspector
   put revIDEPaletteToStackName("menubar") into tMenuBar
   put revIDEPaletteToStackName("project browser") into tBrowser
   put revIDEPaletteToStackName("message box") into tMessageBox
   put __inspectorStack() into tInspector
   if not revIDEDockIsDetached(kInspectorPrefix) then
      __floatOtherInspectors tInspector
   end if

   # The screen the menubar is on, less the system menu bar and Dock.
   local tScreen, tLeft, tTop, tRight, tBottom
   put revIDEStackScreenRect(tMenuBar, true) into tScreen
   if tScreen is "0,0,0,0" then exit __layout
   put item 1 of tScreen into tLeft
   put item 2 of tScreen into tTop
   put item 3 of tScreen into tRight
   put item 4 of tScreen into tBottom

   # The toolbar stands in for the Tools palette, so it is never left open.
   __closeToolsPalette
   __keepToolsPaletteReachable tMenuBar
   
   if __isShowing(tMenuBar) then
      if the width of stack tMenuBar is not tRight - tLeft then
         __relayoutMenubar
      end if
      put the bottom of stack tMenuBar + kDockGap into tTop
   end if

   # Right: the Project Browser above the property inspector, with a
   # divider between them that can be dragged.
   local tHasBrowser, tHasInspector, tBrowserDocked, tInspectorDocked
   put not revIDEDockIsDetached(tBrowser) into tBrowserDocked
   put not revIDEDockIsDetached(kInspectorPrefix) into tInspectorDocked
   # A detached pane has no place in the column.
   if not tInspectorDocked then put empty into tInspector
   put (tBrowserDocked and __isShowing(tBrowser)) into tHasBrowser
   put tInspector is not empty into tHasInspector
   
   # One width for the whole column: what the user has dragged it to (or
   # the default), but never less than the panes need. The inspector says
   # how narrow it can go for what it is showing; that need is never let
   # shrink again once it has grown, so the middle does not keep shifting.
   if sColumnWidth is empty then put 0 into sColumnWidth
   if tHasInspector and there is not a field "noObjects" of stack tInspector then
      # Not while the inspector is showing its "nothing selected" label,
      # as it does for a moment when first opened: that label asks for
      # more width than any real inspector, and the column never narrows
      # again once it has widened.
      put max(sColumnWidth, the minWidth of stack tInspector) into sColumnWidth
   end if
   if tHasBrowser and the mode of stack tBrowser is not 0 then
      # The browser's own minimum follows its header and footer, which
      # grow with the bar size preference. It is only right once the
      # browser is open: just before that (when it is about to be shown)
      # it is whatever was last saved with the stack, and the column
      # never narrows again once it has widened.
      put max(sColumnWidth, the minWidth of stack tBrowser) into sColumnWidth
   end if
   
   local tColumnLeft, tColumnWidth
   put max(__columnWanted(), sColumnWidth) into tColumnWidth
   put min(tColumnWidth, max(kDockRightWidth, tRight - tLeft - kDockMinWell)) into tColumnWidth
   put tRight - tColumnWidth into tColumnLeft
   
   # The divider down the left of the column, which is dragged to change
   # its width. As with the other divider, whatever grows is moved first:
   # when the column narrows that is the space beside it, so the divider
   # goes before the panes; when it widens, after them.
   local tHasColumn, tColumnDividerLeft, tColumnDividerFirst
   put ((tHasBrowser or tHasInspector) and sStagingPanes is not true) into tHasColumn
   put tColumnLeft - kDockDividerHeight into tColumnDividerLeft
   put false into tColumnDividerFirst
   if tHasColumn then
      if there is a stack kDockColumnDividerStack and the mode of stack kDockColumnDividerStack is not 0 \
            and tColumnDividerLeft > the left of stack kDockColumnDividerStack then
         put true into tColumnDividerFirst
         __placeDivider tColumnDividerLeft, tTop, tColumnLeft, tBottom, kDockColumnDividerStack
      else if there is a stack kDockColumnDividerStack and the mode of stack kDockColumnDividerStack is not 0 \
            and tColumnDividerLeft < the left of stack kDockColumnDividerStack then
         # Widening. The divider must lead, or it is seen trailing
         # inside the panes; but moved on its own it would leave the
         # desktop showing between it and them. So it is stretched from
         # where it is going back to where it was, covering the ground
         # the panes are about to take, and narrowed again once they
         # have (below).
         __placeDivider tColumnDividerLeft, tTop, the right of stack kDockColumnDividerStack, tBottom, kDockColumnDividerStack
      end if
   else
      __closeDivider kDockColumnDividerStack
   end if
   
   # The Message Box runs along the bottom as far as the column. If the
   # column is about to widen, the box is drawn back first, so that the
   # panes are never on top of it for a moment.
   if tHasBrowser or tHasInspector then
      __drawBackMessageBox tMessageBox, tColumnDividerLeft - kDockGap
   end if
   
   # The two panes open one after the other, a fraction of a second apart.
   # If each were laid out by what is on screen at that moment, the first
   # to arrive would fill the whole column and then be cut back when the
   # second appeared, which looks like a pane opening, closing and opening
   # again. So when both are due, each takes its own share from the start.
   local tBothDue
   put (tHasBrowser and tHasInspector) into tBothDue
   if not tBothDue and (tHasBrowser or tHasInspector) and __panesWanted() then
      put (tHasInspector or __inspectTarget() is not empty) into tBothDue
   end if
   if not (tBrowserDocked and tInspectorDocked) then put false into tBothDue
   # A Project Browser the user has closed is not on its way: the
   # inspector has the whole column.
   if not tHasBrowser and sBrowserClosedByUser is true then put false into tBothDue
   
   if tBothDue then
      # The divider is where the user put it: the browser ends there and
      # the inspector has everything below, whether or not what it is
      # showing fills that.
      local tDividerTop
      put __dividerTop(tTop, tBottom) into tDividerTop
      
      # While the panes are being opened they are kept off screen, to be
      # brought on together: see revIDEDockEnsurePanes.
      local tShift
      put 0 into tShift
      if sStagingPanes is true then put kDockStagingShift into tShift
      
      # A Project Browser being opened beside an inspector that has the
      # whole column takes a moment to arrive. Were the inspector cut back
      # now, the desktop would show above it until then; so only the
      # browser is placed, it opens over the top of the inspector, and the
      # layout that follows its showing cuts the inspector back.
      local tBrowserOnItsWay
      put (tBrowser is sAboutToShow and tHasInspector and sStagingPanes is not true \
            and (the mode of stack tBrowser is 0 or not the visible of stack tBrowser)) into tBrowserOnItsWay
      
      # The three windows cannot be moved in one step, so the pane that
      # grows goes first: the panes then overlap for a moment rather than
      # showing the desktop between them. Going down that is the browser
      # (the order below); going up it is the inspector.
      local tGoingUp
      put false into tGoingUp
      if tHasBrowser and tHasInspector and sStagingPanes is not true and not tBrowserOnItsWay \
            and tDividerTop < the bottom of stack tBrowser then
         put true into tGoingUp
         __dockPlaceInspector tInspector, tColumnLeft, tDividerTop + kDockDividerHeight, tRight, tBottom
         __placeDivider tColumnLeft, tDividerTop, tRight, tDividerTop + kDockDividerHeight
      end if
      
      if tBrowserOnItsWay then put true into tGoingUp
      
      if tHasBrowser then
         __dockPlace tBrowser, tColumnLeft + tShift, tTop, tRight + tShift, tDividerTop
      end if
      if tHasBrowser and tHasInspector and sStagingPanes is not true and not tGoingUp then
         # Not while staging: the divider opens instantly, so it is left
         # until the panes come on screen.
         __placeDivider tColumnLeft, tDividerTop, tRight, tDividerTop + kDockDividerHeight
      end if
      if tHasInspector and not tGoingUp then
         __dockPlaceInspector tInspector, tColumnLeft + tShift, tDividerTop + kDockDividerHeight, tRight + tShift, tBottom
      end if
   else
      __closeDivider
      if tHasBrowser then
         __dockPlace tBrowser, tColumnLeft, tTop, tRight, tBottom
      else if tHasInspector then
         __dockPlaceInspector tInspector, tColumnLeft, tTop, tRight, tBottom
      end if
   end if
   
   if tHasColumn and not tColumnDividerFirst then
      __placeDivider tColumnDividerLeft, tTop, tColumnLeft, tBottom, kDockColumnDividerStack
   end if
   
   local tWellRight
   put tRight into tWellRight
   if tHasBrowser or tHasInspector then
      put tColumnDividerLeft - kDockGap into tWellRight
   end if

   # Bottom, left of the column: the Message Box, at the height the user
   # has dragged it to (or the height it has), under a divider of its own.
   local tWellBottom
   put tBottom into tWellBottom
   if __isShowing(tMessageBox) and not revIDEDockIsDetached(tMessageBox) then
      local tBoxHeight, tBoxTop, tBoxDividerTop
      put __messageHeight(the height of stack tMessageBox, tBottom - tTop) into tBoxHeight
      put tBottom - tBoxHeight into tBoxTop
      put tBoxTop - kDockDividerHeight into tBoxDividerTop
      if there is a stack kDockMessageDividerStack and the mode of stack kDockMessageDividerStack is not 0 \
            and tBoxDividerTop > the top of stack kDockMessageDividerStack then
         # Getting shorter: the divider first.
         __placeDivider tLeft, tBoxDividerTop, tWellRight, tBoxTop, kDockMessageDividerStack
         __dockPlace tMessageBox, tLeft, tBoxTop, tWellRight, tBottom
      else
         if there is a stack kDockMessageDividerStack and the mode of stack kDockMessageDividerStack is not 0 \
               and tBoxDividerTop < the top of stack kDockMessageDividerStack then
            # Getting taller: the divider leads, stretched back to where
            # it was, as the column's does.
            __placeDivider tLeft, tBoxDividerTop, tWellRight, the bottom of stack kDockMessageDividerStack, kDockMessageDividerStack
         end if
         __dockPlace tMessageBox, tLeft, tBoxTop, tWellRight, tBottom
         __placeDivider tLeft, tBoxDividerTop, tWellRight, tBoxTop, kDockMessageDividerStack
      end if
      put tBoxDividerTop - kDockGap into tWellBottom
   else
      __closeDivider kDockMessageDividerStack
   end if

   put tLeft, tTop, tWellRight, tWellBottom into sWellRect
   set the windowBoundingRect to sWellRect
end __layout

################################################################################
# Divider between the Project Browser and the inspector
################################################################################

private command __drawBackMessageBox pMessageBox, pRight
   local tRect
   if not __isShowing(pMessageBox) or revIDEDockIsDetached(pMessageBox) then
      exit __drawBackMessageBox
   end if
   if the right of stack pMessageBox > pRight then
      put the rect of stack pMessageBox into tRect
      put pRight into item 3 of tRect
      set the rect of stack pMessageBox to tRect
   end if
   if there is a stack kDockMessageDividerStack and the mode of stack kDockMessageDividerStack is not 0 \
         and the right of stack kDockMessageDividerStack > pRight then
      put the rect of stack kDockMessageDividerStack into tRect
      put pRight into item 3 of tRect
      set the rect of stack kDockMessageDividerStack to tRect
   end if
end __drawBackMessageBox

# The width the user has given the column by dragging its divider, or the
# default if they have not.
private function __columnWanted
   if sColumnWanted is empty then
      put revIDEGetPreference(kDockColumnPreference) into sColumnWanted
      if sColumnWanted is not a number or sColumnWanted < kDockRightWidth then
         put kDockRightWidth into sColumnWanted
      end if
   end if
   return sColumnWanted
end __columnWanted

# The height for the Message Box: what the user has dragged it to, or the
# height it has, within what the screen allows.
private function __messageHeight pCurrent, pAvailable
   if sMessageWanted is empty then
      put revIDEGetPreference(kDockMessagePreference) into sMessageWanted
      if sMessageWanted is not a number then put 0 into sMessageWanted
   end if
   local tHeight
   put pCurrent into tHeight
   if sMessageWanted > 0 then
      put sMessageWanted into tHeight
      put min(tHeight, round(pAvailable * 0.7)) into tHeight
   else
      put min(tHeight, round(pAvailable * 0.35)) into tHeight
   end if
   return max(tHeight, kDockMinMessageHeight)
end __messageHeight

# Where the user has put the divider, as a fraction of the column's height.
private function __dividerFraction
   if sDividerFraction is empty then
      put revIDEGetPreference(kDockDividerPreference) into sDividerFraction
      if sDividerFraction is not a number or sDividerFraction <= 0 or sDividerFraction >= 1 then
         put 0.4 into sDividerFraction
      end if
   end if
   return sDividerFraction
end __dividerFraction

# The top of the divider for a column running from pTop to pBottom, keeping
# a usable height for the pane on either side.
private function __dividerTop pTop, pBottom
   local tY
   put pTop + round((pBottom - pTop) * __dividerFraction()) into tY
   put max(tY, pTop + kDockMinPaneHeight) into tY
   put min(tY, pBottom - kDockMinPaneHeight - kDockDividerHeight) into tY
   return tY
end __dividerTop

# Puts the inspector in its pane and makes sure it fills it.
#
# The inspector limits its own height to what it is showing, and puts that
# limit back whenever it is resized, which would leave a hole below it in
# the column. So it is placed normally first, which lets it lay itself out
# (and scroll, if the pane is shorter than its contents). If it then comes
# up short, the limit is lifted and the pane's rect is set again without it
# being told, leaving its background to fill the rest.
private command __dockPlaceInspector pInspector, pLeft, pTop, pRight, pBottom
   __dockPlace pInspector, pLeft, pTop, pRight, pBottom
   
   local tRect
   put pLeft, pTop, pRight, pBottom into tRect
   if the rect of stack pInspector is not tRect then
      __lockMessages
      set the maxHeight of stack pInspector to 65535
      set the rect of stack pInspector to tRect
      __unlockMessages
   end if
end __dockPlaceInspector

private command __placeDivider pLeft, pTop, pRight, pBottom, pStack
   local tRect
   if pStack is empty then put kDockDividerStack into pStack
   if there is not a stack pStack then
      __lockMessages
      reset the templateStack
      create invisible stack pStack
      reset the templateStack
      set the mainStack of stack pStack to the short name of me
      set the decorations of stack pStack to kDockDecorations
      set the resizable of stack pStack to false
      # A divider is thinner than a stack's default minimum size (32).
      # On Linux the engine then asks the window manager, on every
      # geometry event, to make the window that big; under Mutter that
      # never settles, and the IDE could not quit.
      set the minWidth of stack pStack to 1
      set the minHeight of stack pStack to 1
      set the script of stack pStack to __dividerScript(pStack)
      __addDividerCursor pStack
      # Creating a stack opens it as an ordinary (toplevel) window. Close
      # it so that it can be opened as a palette below: in a toplevel
      # window the pointer tool would swallow the clicks.
      close stack pStack
      set the visible of stack pStack to true
      __unlockMessages
   end if
   # Only when it has changed: setting a stack's colour is slow (about 50
   # milliseconds), and this runs for every step of a drag.
   if the backgroundColor of stack pStack is not __dividerColor() then
      set the backgroundColor of stack pStack to __dividerColor()
   end if
   
   put pLeft, pTop, pRight, pBottom into tRect
   if the rect of stack pStack is not tRect then
      set the rect of stack pStack to tRect
   end if
   if the mode of stack pStack is not 4 then
      # A palette, like the panes on either side of it. (It must not be
      # an ordinary toplevel window, where the pointer tool would swallow
      # its clicks.)
      __lockMessages
      if the mode of stack pStack is not 0 then
         close stack pStack
      end if
      palette stack pStack
      __unlockMessages
   end if
   if not the visible of stack pStack then
      show stack pStack
   end if
end __placeDivider

private command __closeDivider pStack
   if pStack is empty then put kDockDividerStack into pStack
   if there is a stack pStack and the mode of stack pStack is not 0 then
      __lockMessages
      close stack pStack
      __unlockMessages
   end if
end __closeDivider

private function __dividerColor
   if the systemAppearance is "dark" then
      return "90,90,90"
   end if
   return "170,170,170"
end __dividerColor

# The resize cursors, as PNG images in base64: the engine has none of its
# own on every platform. A cursor has to be an image, so each divider stack
# carries the one it shows, hidden, as its only image.
constant kDividerCursorLeftRight = "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAYAAADgdz34AAAAZUlEQVR42mNgGAXUAP9xAKpagGwPjD04LcAWBIQsIDrY8BlAyAI0efyGk2sBTkvQDafEAgxLsBmOLWViswBdHqsl2CRxYVyG4VNPHwtoGkQ0j2S6JFO6ZDS6FBXDozQdkApnZAMABzCpc8RspeIAAAAASUVORK5CYII="
constant kDividerCursorUpDown = "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAYAAADgdz34AAAAaklEQVR42tWWwQoAIAhD/f+fXlcJKss5addgr1xpZkFhkjHlTOFZJeZUyMqcAjmZpyERcw95PsF0c7BYAiXs1I4lABy0K1GoXDfBPgUOknoBrSVKh/z/O5C2ClmzK2vX5QNHMjIlQz/7bRkHMKlz6sWSCQAAAABJRU5ErkJggg=="

private command __addDividerCursor pStack
   local tWasDefault, tData
   if pStack is kDockColumnDividerStack then
      put kDividerCursorLeftRight into tData
   else
      put kDividerCursorUpDown into tData
   end if
   put the defaultStack into tWasDefault
   set the defaultStack to pStack
   create invisible image "cursor"
   set the text of image "cursor" of stack pStack to base64Decode(tData)
   set the hotSpot of image "cursor" of stack pStack to 12,12
   set the defaultStack to tWasDefault
end __addDividerCursor

private function __dividerScript pStack
   local tWhich
   put "panes" into tWhich
   if pStack is kDockColumnDividerStack then put "column" into tWhich
   if pStack is kDockMessageDividerStack then put "message" into tWhich
   return "on mouseDown" & return & \
         "   revIDEDockDividerDrag" && quote & tWhich & quote & return & \
         "end mouseDown" & return & return & \
         "on mouseEnter" & return & \
         "   lock cursor" & return & \
         "   if there is an image 1 of me then" & return & \
         "      set the cursor to the id of image 1 of me" & return & \
         "   else" & return & \
         "      set the cursor to hand" & return & \
         "   end if" & return & \
         "end mouseEnter" & return & return & \
         "on mouseLeave" & return & \
         "   unlock cursor" & return & \
         "end mouseLeave" & return
end __dividerScript

/**
Sent by the divider when it is pressed. Follows the mouse until the button
is let go, moving the boundary between the Project Browser and the
inspector, then remembers where it was left.
*/
command revIDEDockDividerDrag pWhich
   if pWhich is "column" or pWhich is "message" then
      __dragEdge pWhich
      exit revIDEDockDividerDrag
   end if
   
   local tMenuBar, tScreen, tTop, tBottom, tY, tFraction
   put revIDEPaletteToStackName("menubar") into tMenuBar
   put revIDEStackScreenRect(tMenuBar, true) into tScreen
   put item 2 of tScreen into tTop
   put item 4 of tScreen into tBottom
   if __isShowing(tMenuBar) then
      put the bottom of stack tMenuBar + kDockGap into tTop
   end if
   if tBottom - tTop < kDockMinPaneHeight * 2 then exit revIDEDockDividerDrag
   
   repeat while the mouse is down
      put item 2 of the screenMouseLoc into tY
      put (tY - tTop) / (tBottom - tTop) into tFraction
      put max(0.05, min(0.95, tFraction)) into tFraction
      if tFraction is not sDividerFraction then
         put tFraction into sDividerFraction
         revIDEDockLayout
      end if
      # Each step already takes 25 milliseconds or so to move the three
      # windows, so wait no longer than it takes to hear from the mouse.
      wait 1 milliseconds with messages
   end repeat
   
   unlock cursor
   revIDESetPreference kDockDividerPreference, sDividerFraction
end revIDEDockDividerDrag

# Follows the mouse while the column's divider (pWhich is "column") or the
# Message Box's (pWhich is "message") is dragged, then remembers the size.
private command __dragEdge pWhich
   local tScreen, tSize
   put revIDEStackScreenRect(revIDEPaletteToStackName("menubar"), true) into tScreen
   
   # The panes are resized as the mouse moves. (Having only the divider
   # follow the mouse, with the panes catching up when it paused, was
   # tried: quicker, but the gap it left open looked worse.)
   repeat while the mouse is down
      if pWhich is "column" then
         put item 3 of tScreen - item 1 of the screenMouseLoc - (kDockDividerHeight div 2) into tSize
      else
         put item 4 of tScreen - item 2 of the screenMouseLoc - (kDockDividerHeight div 2) into tSize
      end if
      revIDEDockSetSize pWhich, tSize, false
      wait 1 milliseconds with messages
   end repeat
   
   unlock cursor
   if pWhich is "column" then
      revIDESetPreference kDockColumnPreference, sColumnWanted
   else
      revIDESetPreference kDockMessagePreference, sMessageWanted
   end if
end __dragEdge

/**
Sets the width of the column of panes or the height of the Message Box,
as dragging their dividers does.

pWhich: "column" or "message".
pSize: the width or height in pixels. The layout keeps it within what the
panes need and the screen allows.
pRemember (optional): false to leave the preference as it is.
*/
command revIDEDockSetSize pWhich, pSize, pRemember
   if pSize is not a number then exit revIDEDockSetSize
   put round(pSize) into pSize
   if pWhich is "column" then
      put max(kDockRightWidth, pSize) into pSize
      if pSize is not sColumnWanted then
         put pSize into sColumnWanted
         revIDEDockLayout
      end if
      if pRemember is not false then
         revIDESetPreference kDockColumnPreference, sColumnWanted
      end if
   else if pWhich is "message" then
      put max(kDockMinMessageHeight, pSize) into pSize
      if pSize is not sMessageWanted then
         put pSize into sMessageWanted
         revIDEDockLayout
      end if
      if pRemember is not false then
         revIDESetPreference kDockMessagePreference, sMessageWanted
      end if
   end if
end revIDEDockSetSize

# Moves the divider to a fraction of the column's height (for scripts and
# tests; dragging does the same).
command revIDEDockSetDivider pFraction
   put max(0.05, min(0.95, pFraction)) into sDividerFraction
   revIDEDockLayout
end revIDEDockSetDivider

# Puts a palette in its pane. The palette loses its title bar the first
# time, and what it had is remembered so that undocking can give it back.
private command __dockPlace pStack, pLeft, pTop, pRight, pBottom
   if sDecorationsA[pStack] is empty then
      put the decorations of stack pStack into sDecorationsA[pStack]
      if sDecorationsA[pStack] is empty then
         put "none" into sDecorationsA[pStack]
      else if sDecorationsA[pStack] is kDockDecorations then
         # Already docked, by this library before it was last loaded.
         put "default" into sDecorationsA[pStack]
      end if
   end if
   if the decorations of stack pStack is not kDockDecorations then
      set the decorations of stack pStack to kDockDecorations
   end if
   
   # Every pane is a palette: see __restorePaneMode. The Project Browser
   # is a modeless stack by nature, so if it is already open that way (the
   # layout was switched on with it showing) it is reopened as a palette.
   if the mode of stack pStack is 3 then
      __lockMessages
      palette stack pStack
      __unlockMessages
   end if

   local tRect, tOldWidth, tOldHeight
   put pLeft, pTop, pRight, pBottom into tRect
   if the rect of stack pStack is not tRect then
      put the width of stack pStack into tOldWidth
      put the height of stack pStack into tOldHeight
      set the rect of stack pStack to tRect
      # With messages locked the pane is not told that it has a new size,
      # and lays nothing out again. The inspector opens with messages
      # locked and the layout runs while it does: a Project Browser that
      # was the height of the screen got its new, shorter window then and
      # kept its list at the old height, with the end of it out of sight.
      #
      # Not the pane that is about to be shown, though: it lays itself
      # out as it opens. A new inspector is placed before it has opened,
      # when it has no behavior yet, and its resizeStack calls a handler
      # of the behavior: that failed with "can't find handler". And a
      # pane that fails to lay itself out must not stop the others being
      # placed.
      if the lockMessages and pStack is not sAboutToShow \
            and (the width of stack pStack is not tOldWidth \
            or the height of stack pStack is not tOldHeight) then
         local tError
         try
            dispatch "resizeStack" to stack pStack with the width of stack pStack, \
                  the height of stack pStack, tOldWidth, tOldHeight
         catch tError
         end try
      end if
   end if
end __dockPlace

# Why every pane is a palette, the Project Browser included.
#
# A palette never takes the keyboard from the window being typed in, and the
# IDE already hides palettes while a Script Editor is in front and brings
# them back afterwards. For a while the panes were modeless stacks instead:
# the inspector then took the keyboard from the Script Editor each time the
# IDE refreshed it, which made typing a script impossible, and the panes sat
# on top of the Script Editor because that machinery ignores modeless stacks.
#
# They must all be the same kind, though. macOS hides an application's
# palettes while it is not the active one and the engine puts them back on
# activation, ahead of its ordinary windows; with the inspector a palette
# and the Project Browser modeless, switching back to the IDE showed the
# panes arriving at different moments.
#
# Undocking puts the Project Browser back as a modeless stack.
private command __restorePaneMode pStack
   if pStack is not revIDEPaletteToStackName("project browser") then exit __restorePaneMode
   if the mode of stack pStack is 4 then
      __lockMessages
      modeless stack pStack
      __unlockMessages
   end if
end __restorePaneMode

# True if a stack has no title bar: it is docked, or was made that way.
private function __isUndecorated pStack
   return the decorations of stack pStack is empty or the decorations of stack pStack is kDockDecorations
end __isUndecorated

private command __restoreDecorations pStack
   local tDecorations
   put sDecorationsA[pStack] into tDecorations
   delete variable sDecorationsA[pStack]
   if tDecorations is "none" then
      exit __restoreDecorations
   end if
   if tDecorations is empty then
      # Not docked by this library since it loaded. Leave a stack that
      # still has a title bar alone.
      if not __isUndecorated(pStack) then
         exit __restoreDecorations
      end if
      put "default" into tDecorations
   end if
   if the decorations of stack pStack is not tDecorations then
      set the decorations of stack pStack to tDecorations
   end if
end __restoreDecorations

# Moves any of the user's stacks that sit under a pane into the free space.
# Stacks are moved, never resized.
private command __fitUserStacks
   if sWellRect is empty then exit __fitUserStacks

   local tStack, tRect, tLeft, tTop
   repeat for each line tStack in the openStacks
      if revIDEStackNameIsIDEStack(tStack) then next repeat
      if the mode of stack tStack is not 1 then next repeat
      if not the visible of stack tStack then next repeat

      put the rect of stack tStack into tRect
      put item 1 of tRect into tLeft
      put item 2 of tRect into tTop
      if item 3 of tRect > item 3 of sWellRect then
         put item 3 of sWellRect - (item 3 of tRect - item 1 of tRect) into tLeft
      end if
      if item 4 of tRect > item 4 of sWellRect then
         put item 4 of sWellRect - (item 4 of tRect - item 2 of tRect) into tTop
      end if
      put max(tLeft, item 1 of sWellRect) into tLeft
      put max(tTop, item 2 of sWellRect + kDockTitleBarHeight) into tTop
      if tLeft is not item 1 of tRect or tTop is not item 2 of tRect then
         set the topLeft of stack tStack to tLeft, tTop
      end if
   end repeat
end __fitUserStacks

private function __isShowing pStack
   if there is not a stack pStack then return false
   if pStack is sAboutToShow then return true
   return the mode of stack pStack is not 0 and the visible of stack pStack
end __isShowing

# The stacks this library places: the fixed palettes and any inspector.
private function __dockedStacks
   local tStacks, tStack
   put revIDEPaletteToStackName("project browser") into tStacks
   put return & revIDEPaletteToStackName("message box") after tStacks
   repeat for each line tStack in the openStacks
      if tStack begins with kInspectorPrefix then
         put return & tStack after tStacks
      end if
   end repeat
   return tStacks
end __dockedStacks

# The inspector to dock. Only one ever is: the unlocked one, which follows
# the selection, or failing that the first locked one that has not been set
# floating (an inspector locked while it was the only one stays where it is).
# One that is just about to be shown counts too.
private function __inspectorStack
   local tStack, tFirst
   repeat for each line tStack in the openStacks & return & sAboutToShow
      if not (tStack begins with kInspectorPrefix) then next repeat
      if there is not a stack tStack then next repeat
      if not __isShowing(tStack) then next repeat
      if __isFloatedInspector(tStack) then next repeat
      if the cLocked of stack tStack is not true then return tStack
      if tFirst is empty then put tStack into tFirst
   end repeat
   return tFirst
end __inspectorStack

# True for a locked inspector that has been set floating to make way for the
# docked one. It stays an ordinary palette for as long as it is locked.
private function __isFloatedInspector pStack
   if not (pStack begins with kInspectorPrefix) then return false
   if there is not a stack pStack then return false
   return the cDockFloated of stack pStack is true and the cLocked of stack pStack is true
end __isFloatedInspector

# There is room for one inspector in the column. When a locked inspector is
# joined by another (the IDE opens a new one for the next selection), the
# locked one is given its title bar back and set floating, like a detached
# pane. Left where it was, the two sat exactly on top of each other, and
# detaching one left the other stranded over the Project Browser.
private command __floatOtherInspectors pDocked
   if pDocked is empty or there is not a stack pDocked then exit __floatOtherInspectors
   
   # The lock is a getProp of the inspector, so it has to be read with
   # messages on; the flag is a plain property, set with them off.
   local tStack, tCount, tRect, tShift
   if the cDockFloated of stack pDocked is true then
      __lockMessages
      set the cDockFloated of stack pDocked to false
      __unlockMessages
   end if
   put 0 into tCount
   repeat for each line tStack in the openStacks
      if not (tStack begins with kInspectorPrefix) then next repeat
      if tStack is pDocked then next repeat
      if the cLocked of stack tStack is not true then next repeat
      add 1 to tCount
      if the cDockFloated of stack tStack is true then next repeat
      __lockMessages
      set the cDockFloated of stack tStack to true
      if __isUndecorated(tStack) then
         put the rect of stack tStack into tRect
         __restoreDecorations tStack
         put __floatingRect("inspector", tRect) into tRect
         put (tCount - 1) * 24 into tShift
         set the rect of stack tStack to item 1 of tRect - tShift, item 2 of tRect + tShift, \
               item 3 of tRect - tShift, item 4 of tRect + tShift
      end if
      __unlockMessages
      # It has no detach button of its own any more.
      dispatch "generateFrame" to stack tStack
   end repeat
end __floatOtherInspectors

# The toolbar stands in for the IDE's own Tools palette, so that one is
# closed. A plugin that replaces the Tools palette has to take its name
# ("revTools" is assumed all over the IDE), and so used to be closed here
# too, every time the panes were laid out. A stack like that is one the
# user chose to open: it is left alone.
private command __closeToolsPalette
   local tTools
   put revIDEPaletteToStackName("tools") into tTools
   if there is not a stack tTools then exit __closeToolsPalette
   if the mode of stack tTools is 0 then exit __closeToolsPalette
   if not __isOwnToolsPalette(tTools) then exit __closeToolsPalette
   close stack tTools
end __closeToolsPalette

# A plugin standing in for the Tools palette opens where the IDE's palette
# was. With the layout on that can be the top of the screen, where the
# toolbar now is: its title bar is then under the toolbar or the system
# menu bar and it cannot be dragged anywhere else. Such a palette is moved
# to just below the toolbar. One the user has put somewhere is left there.
private command __keepToolsPaletteReachable pMenuBar
   local tTools, tMinTop, tLeft, tRight, tWidth
   put revIDEPaletteToStackName("tools") into tTools
   if there is not a stack tTools then exit __keepToolsPaletteReachable
   if not __isShowing(tTools) or not __isShowing(pMenuBar) then exit __keepToolsPaletteReachable
   if __isOwnToolsPalette(tTools) then exit __keepToolsPaletteReachable

   put the left of stack pMenuBar into tLeft
   put the right of stack pMenuBar into tRight
   put the width of stack tTools into tWidth
   # On another screen it is out of the toolbar's way.
   if the right of stack tTools < tLeft or the left of stack tTools > tRight then
      exit __keepToolsPaletteReachable
   end if

   put the bottom of stack pMenuBar + kDockTitleBarHeight into tMinTop
   __lockMessages
   if the top of stack tTools < tMinTop then
      set the top of stack tTools to tMinTop
   end if
   if the left of stack tTools < tLeft then
      set the left of stack tTools to tLeft
   else if the left of stack tTools > tRight - tWidth then
      set the left of stack tTools to tRight - tWidth
   end if
   __unlockMessages
end __keepToolsPaletteReachable

# True if the stack is the Tools palette that comes with the IDE, going by
# where its file is, and not a stack that has taken its name.
private function __isOwnToolsPalette pStack
   local tFile
   put the effective filename of stack pStack into tFile
   return tFile is empty or tFile begins with (revIDESpecialFolderPath("Toolset") & "/")
end __isOwnToolsPalette

# The stack whose script holds the drawing and paint settings (colours, line
# size, brush shape) and sets up the template graphic. That is the IDE's
# Tools palette, open or not. If a plugin has replaced it, the palette's
# script is no longer in memory under that name, so it is loaded into a
# stack of the toolbar's own, which is never shown.
private function __toolsScriptStack
   local tTools, tScript
   put revIDEPaletteToStackName("tools") into tTools
   if there is a stack tTools and __isOwnToolsPalette(tTools) then return tTools

   if there is not a stack kToolsScriptStack then
      put URL ("binfile:" & revIDESpecialFolderPath("Toolset") & "/palettes/tools/revtools.livecodescript") into tScript
      put textDecode(tScript, "utf-8") into tScript
      # A script-only stack's file starts with a line naming the stack.
      if word 1 of line 1 of tScript is "script" then delete line 1 of tScript
      __lockMessages
      create invisible stack kToolsScriptStack
      set the script of stack kToolsScriptStack to tScript
      # Only its script is wanted. Closed, it stays in memory.
      close stack kToolsScriptStack
      __unlockMessages
   end if
   return kToolsScriptStack
end __toolsScriptStack

################################################################################
# Toolbar
################################################################################

private command __relayoutMenubar
   local tMenuBar
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is a stack tMenuBar and the mode of stack tMenuBar is not 0 then
      dispatch "layoutMenu" to stack tMenuBar
   end if
end __relayoutMenubar

# name, label and the tool whose icon stands for the group
private function __toolbarItems
   # Run before Edit, the order they have in the Tools palette.
   return "dockBrowse,Run,com.livecode.tool.Browse" & return & \
         "dockPointer,Edit,com.livecode.tool.Pointer" & return & \
         "buttons,Buttons,com.livecode.interface.classic.Button" & return & \
         "fields,Fields,com.livecode.interface.classic.Field" & return & \
         "controls,Controls,com.livecode.interface.classic.Slider" & return & \
         "widgets,Widgets,svg:puzzle piece" & return & \
         "vectors,Vectors,com.livecode.interface.classic.RectangleGraphic" & return & \
         "paint,Paint,com.livecode.tool.Pencil" & return & \
         "invisibles,Invisibles,svg:eye open" & return & \
         "standaloneSettings,Standalone,svg:cogs" & return & \
         "buildStandalone,Build,svg:cube" & return & \
         "panels,Inspectors,menubar:Inspector"
end __toolbarItems

/**
Called by the menubar's layoutMenu once its own buttons are placed.

Adds the tool buttons to the right of them while the docked layout is on,
and removes them when it is off. The result is the width the menubar stack
should have.

pMenuBar: the long id of the menubar stack
pLeft: where the menubar's own buttons end
pTop: the top of the toolbar's buttons
pPanelsLeft: where the menubar has left room for the Inspectors button,
at the start of the toolbar
*/
command revIDEDockLayoutToolbar pMenuBar, pLeft, pTop, pPanelsLeft
   # The menubar stack can be locked against changes (cantModify), which
   # stops controls being created in it or deleted from it.
   local tCantModify
   put the cantModify of pMenuBar into tCantModify
   
   if not revIDEDockIsOn() then
      if there is a group kToolbarGroup of pMenuBar then
         set the cantModify of pMenuBar to false
         delete group kToolbarGroup of pMenuBar
         set the cantModify of pMenuBar to tCantModify
      end if
      return pLeft
   end if

   if there is not a group kToolbarGroup of pMenuBar then
      set the cantModify of pMenuBar to false
      __buildToolbar pMenuBar
      set the cantModify of pMenuBar to tCantModify
   end if

   local tLeft, tLine, tName, tButton, tWidth
   set the lockLoc of group kToolbarGroup of pMenuBar to false
   
   # The buttons follow the View menu's Toolbar Text and Toolbar Icons, as
   # the menubar's own buttons do: name, icon, or both, and the height to
   # suit.
   local tShowIcons, tShowText, tHeight, tMinWidth
   __applyToolbarMode pMenuBar
   put __toolbarShowIcons() into tShowIcons
   put __toolbarShowText() into tShowText
   put __toolbarButtonHeight() into tHeight
   put __toolbarMinWidth() into tMinWidth
   
   # On a narrow screen (1280 points across, say) the toolbar does not
   # have room for everything. The buttons at the end, which have menu
   # items too, are left out one at a time until the rest fit: Build
   # first, then Standalone, then Invisibles.
   local tScreenRect, tAvailable, tNeeded, tLeftOut, tOptional
   put revIDEStackScreenRect(the short name of pMenuBar, true) into tScreenRect
   put item 3 of tScreenRect - item 1 of tScreenRect into tAvailable
   put pLeft + kToolbarPadding * 4 into tNeeded
   repeat for each line tLine in __toolbarItems()
      put item 1 of tLine into tName
      if tName is "panels" then next repeat
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      add max(the formattedWidth of button tName of group kToolbarGroup of pMenuBar, tMinWidth) to tNeeded
   end repeat
   repeat for each item tOptional in "buildStandalone,standaloneSettings,invisibles"
      if tNeeded <= tAvailable then exit repeat
      if there is not a button tOptional of group kToolbarGroup of pMenuBar then next repeat
      subtract max(the formattedWidth of button tOptional of group kToolbarGroup of pMenuBar, tMinWidth) from tNeeded
      put tOptional & comma after tLeftOut
   end repeat
   
   put pLeft into tLeft
   __placeSeparator pMenuBar, 1, tLeft, pTop
   add kToolbarPadding to tLeft
   repeat for each line tLine in __toolbarItems()
      put item 1 of tLine into tName
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      put the long id of button tName of group kToolbarGroup of pMenuBar into tButton
      put max(the formattedWidth of tButton, tMinWidth) into tWidth
      if tName is "panels" then
         # This one has a place of its own: see below.
         next repeat
      end if
      if tName is among the items of tLeftOut then
         hide tButton
         if there is a widget (tName & "_icon") of group kToolbarGroup of pMenuBar then
            hide widget (tName & "_icon") of group kToolbarGroup of pMenuBar
         end if
         next repeat
      end if
      show tButton
      if there is a widget (tName & "_icon") of group kToolbarGroup of pMenuBar then
         # An icon drawn by a widget: the button is only the label.
         set the visible of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to tShowIcons
         if tShowIcons and tShowText then
            # The label goes below the icon. (One pixel up, which puts
            # it level with those of the buttons that have an image for
            # an icon.)
            set the rect of tButton to tLeft, pTop + tHeight - 18, tLeft + tWidth, pTop + tHeight - 1
            set the rect of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to \
                  tLeft + tWidth div 2 - 12, pTop + 4, tLeft + tWidth div 2 + 12, pTop + 24
         else
            # Icon alone (the button, showing nothing, stays behind it
            # to be clicked and to anchor a popover) or name alone.
            set the rect of tButton to tLeft, pTop, tLeft + tWidth, pTop + tHeight
            if tShowIcons then
               set the rect of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to \
                     tLeft + tWidth div 2 - 12, pTop + 3, tLeft + tWidth div 2 + 12, pTop + 23
            end if
         end if
      else
         set the rect of tButton to tLeft, pTop, tLeft + tWidth, pTop + tHeight
      end if
      add tWidth to tLeft
      if tName is "dockPointer" then
         __placeSeparator pMenuBar, 2, tLeft, pTop
         add kToolbarPadding to tLeft
      else if tName is "paint" then
         if the number of items of tLeftOut is 3 then
            # Nothing follows, so no divider either.
            if there is an image "dockDivide3" of group kToolbarGroup of pMenuBar then
               hide image "dockDivide3" of group kToolbarGroup of pMenuBar
            end if
         else
            __placeSeparator pMenuBar, 3, tLeft, pTop
            add kToolbarPadding to tLeft
         end if
      end if
   end repeat
   __refreshToolbar pMenuBar

   local tScreen, tBarWidth
   put revIDEStackScreenRect(the short name of pMenuBar, true) into tScreen
   put item 3 of tScreen - item 1 of tScreen into tBarWidth
   
   # The Inspectors button (which shows and hides the Project Browser and
   # the inspector) goes first in the toolbar, where the menubar has left
   # room for it, next to the Message Box button: the two that show and
   # hide things together.
   if there is a button "panels" of group kToolbarGroup of pMenuBar then
      put the long id of button "panels" of group kToolbarGroup of pMenuBar into tButton
      put revIDEDockPanelsButtonWidth(pMenuBar) into tWidth
      if pPanelsLeft is a number then
         set the rect of tButton to pPanelsLeft, pTop, pPanelsLeft + tWidth, pTop + tHeight
      else
         add kToolbarPadding to tLeft
         set the rect of tButton to tLeft, pTop, tLeft + tWidth, pTop + tHeight
         add tWidth to tLeft
      end if
   end if
   __refreshToolbar pMenuBar
   
   return max(tLeft + kToolbarPadding, tBarWidth)
end revIDEDockLayoutToolbar

/**
Returns the width the Inspectors button needs, for the menubar to leave
room for it. Builds the toolbar's buttons if they are not there yet.
*/
function revIDEDockPanelsButtonWidth pMenuBar
   local tCantModify
   if there is not a group kToolbarGroup of pMenuBar then
      put the cantModify of pMenuBar into tCantModify
      set the cantModify of pMenuBar to false
      __buildToolbar pMenuBar
      set the cantModify of pMenuBar to tCantModify
   end if
   if there is not a button "panels" of group kToolbarGroup of pMenuBar then return 0
   __applyToolbarMode pMenuBar
   return max(the formattedWidth of button "panels" of group kToolbarGroup of pMenuBar, __toolbarMinWidth())
end revIDEDockPanelsButtonWidth

# Whether the toolbar shows icons and names: the View menu's Toolbar Icons
# and Toolbar Text. With both off the menubar hides the toolbar altogether.
private function __toolbarShowIcons
   return revIDEGetPreference("cToolbarIcons") is not false
end __toolbarShowIcons

private function __toolbarShowText
   return revIDEGetPreference("cToolbarText") is not false
end __toolbarShowText

# The heights the menubar gives its own buttons in each case.
private function __toolbarButtonHeight
   if __toolbarShowIcons() and __toolbarShowText() then return kToolbarButtonHeight
   if __toolbarShowIcons() then return 26
   return 14
end __toolbarButtonHeight

private function __toolbarMinWidth
   if __toolbarShowIcons() and not __toolbarShowText() then return 40
   return kToolbarMinButtonWidth
end __toolbarMinWidth

# Has each button show its name, its icon or both, so that the widths the
# buttons then ask for are right for the layout.
private command __applyToolbarMode pMenuBar
   local tLine, tName, tButton, tShowIcons, tShowText
   put __toolbarShowIcons() into tShowIcons
   put __toolbarShowText() into tShowText
   repeat for each line tLine in __toolbarItems()
      put item 1 of tLine into tName
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      put the long id of button tName of group kToolbarGroup of pMenuBar into tButton
      if the showName of tButton is not tShowText then set the showName of tButton to tShowText
      if the showIcon of tButton is not tShowIcons then set the showIcon of tButton to tShowIcons
   end repeat
end __applyToolbarMode

# Puts one of the dividers at the left edge of a gap in the toolbar. It
# borrows the image the menubar uses for its own dividers, so it matches
# them in light and dark mode.
private command __placeSeparator pMenuBar, pIndex, pLeft, pTop
   local tName, tSource, tImage
   put "dockDivide" & pIndex into tName
   if there is not an image tName of group kToolbarGroup of pMenuBar then
      exit __placeSeparator
   end if
   put the long id of image tName of group kToolbarGroup of pMenuBar into tImage
   
   if the systemAppearance is "dark" then
      put "Divide1-DM" into tSource
   else
      put "Divide1" into tSource
   end if
   if there is an image tSource of group "toolbar" of pMenuBar then
      if the filename of tImage is not the filename of image tSource of group "toolbar" of pMenuBar then
         set the filename of tImage to the filename of image tSource of group "toolbar" of pMenuBar
      end if
   end if
   set the rect of tImage to 0, 0, kToolbarDividerWidth, kToolbarDividerHeight
   set the topLeft of tImage to pLeft + kToolbarPadding div 2 - kToolbarDividerWidth div 2, pTop
   set the visible of tImage to true
end __placeSeparator

private command __buildToolbar pMenuBar
   local tOldDefault, tLine, tName, tLabel, tIconFile, tImage
   put the defaultStack into tOldDefault
   set the defaultStack to the short name of pMenuBar

   reset the templateGroup
   reset the templateButton
   reset the templateImage
   create group kToolbarGroup
   create group "dockIcons" in group kToolbarGroup

   set the showName of the templateButton to true
   set the style of the templateButton to "transparent"
   set the threeD of the templateButton to false
   set the borderWidth of the templateButton to 0
   set the margins of the templateButton to "4,0,4,1"
   set the traversalOn of the templateButton to false
   set the autoHilite of the templateButton to false
   set the resizeQuality of the templateImage to "best"
   set the visible of the templateImage to false

   repeat for each line tLine in __toolbarItems()
      put item 1 of tLine into tName
      put item 2 of tLine into tLabel
      if item 3 of tLine begins with "svg:" or item 3 of tLine begins with "menubar:" then
         # Drawn by a widget, or borrowed from one of the menubar's own
         # buttons in __refreshToolbar.
         put empty into tIconFile
      else
         put __toolbarIconFile(tName, item 3 of tLine) into tIconFile
      end if

      create button tName in group kToolbarGroup
      set the label of it to tLabel
      set the toolTip of it to __toolbarToolTip(tName)
      if item 3 of tLine begins with "svg:" then
         # No image for this one: draw the icon with an SVG icon widget.
         create widget (tName & "_icon") as "com.livecode.widget.svgpath" in group kToolbarGroup
         set the iconPresetName of widget (tName & "_icon") of group kToolbarGroup to char 5 to -1 of item 3 of tLine
         set the toolTip of widget (tName & "_icon") of group kToolbarGroup to __toolbarToolTip(tName)
      end if
      if tIconFile is not empty then
         create image tName in group "dockIcons" of group kToolbarGroup
         put the long id of it into tImage
         set the id of tImage to revIDENewIconID()
         put the long id of image tName of group "dockIcons" of group kToolbarGroup into tImage
         set the filename of tImage to tIconFile
         revIDEResizeImageInBounds tImage, 40, 20
         set the icon of button tName of group kToolbarGroup to the id of tImage
      end if
   end repeat

   reset the templateButton
   reset the templateImage

   create image "dockDivide1" in group kToolbarGroup
   create image "dockDivide2" in group kToolbarGroup
   create image "dockDivide3" in group kToolbarGroup
   
   set the script of group kToolbarGroup to __toolbarScript()
   send "dockSubscribe" to group kToolbarGroup
   set the defaultStack to tOldDefault
end __buildToolbar

private function __toolbarToolTip pName
   switch pName
      case "dockPointer"
         return "Pointer Tool - Select and edit objects"
      case "dockBrowse"
         return "Browse Tool - Your stack is running and can be interacted with"
      case "buttons"
         return "Add a button"
      case "fields"
         return "Add a field"
      case "controls"
         return "Add a menu, scrollbar, image, player or data grid"
      case "widgets"
         return "Add a widget"
      case "vectors"
         return "Add or draw a graphic"
      case "paint"
         return "Paint on an image"
      case "invisibles"
         return "Show Invisible Objects"
      case "standaloneSettings"
         return "Standalone Application Settings"
      case "buildStandalone"
         return "Save As Standalone Application"
      case "panels"
         return "Show or hide the Project Browser and the inspector"
   end switch
   return empty
end __toolbarToolTip

# The icon for a toolbar button: the named tool's, or failing that the icon
# of the first tool in the group.
private function __toolbarIconFile pName, pTypeID
   local tFile, tItemsA, tOrder
   if pTypeID is not empty then
      put revIDEThemePath() & slash & pTypeID & ".icon.png" into tFile
      if there is a file tFile then return tFile
   end if
   if pName begins with "dock" then return empty

   put __groupItems(pName) into tItemsA
   put __orderedKeys(pName, tItemsA) into tOrder
   if tOrder is empty then return empty
   return __iconFile(line 1 of tOrder, tItemsA[line 1 of tOrder])
end __toolbarIconFile

private function __toolbarScript
   return "on mouseUp" & return & \
         "   local tName" & return & \
         "   put the short name of the target into tName" & return & \
         "   if word 1 of the target is" && quote & "widget" & quote && "and tName ends with" && quote & "_icon" & quote && "then" & return & \
         "      delete char -5 to -1 of tName" & return & \
         "   else if word 1 of the target is not" && quote & "button" & quote && "then" & return & \
         "      exit mouseUp" & return & \
         "   end if" & return & \
         "   if there is a button tName of me then" & return & \
         "      revIDEDockToolbarClicked tName, the long id of button tName of me" & return & \
         "   end if" & return & \
         "end mouseUp" & return & return & \
         "on ideToggleChanged" & return & \
         "   revIDEDockToolbarRefresh" & return & \
         "end ideToggleChanged" & return & return & \
         "on ideToolChanged" & return & \
         "   revIDEDockToolChanged" & return & \
         "end ideToolChanged" & return & return & \
         "on ideNewStack" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideNewStack" & return & return & \
         "on ideOpenStack" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideOpenStack" & return & return & \
         "on ideResumeStack" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideResumeStack" & return & return & \
         "on ideExtensionsChanged" & return & \
         "   revIDEDockPopoverInvalidate" && quote & "widgets" & quote & return & \
         "end ideExtensionsChanged" & return & return & \
         "on idePreferenceOfSetChanged pSet, pPreference" & return & \
         "   if pPreference is" && quote & "uservisible" & quote && "then" & return & \
         "      revIDEDockPopoverInvalidate" && quote & "widgets" & quote & return & \
         "   end if" & return & \
         "end idePreferenceOfSetChanged" & return & return & \
         "on ideStackDeleted" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideStackDeleted" & return & return & \
         "on ideDestroyStack" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideDestroyStack" & return & return & \
         "on dockSubscribe" & return & \
         "   revIDESubscribe" && quote & "ideToolChanged" & quote & return & \
         "   revIDESubscribe" && quote & "ideNewStack" & quote & return & \
         "   revIDESubscribe" && quote & "ideOpenStack" & quote & return & \
         "   revIDESubscribe" && quote & "ideResumeStack" & quote & return & \
         "   revIDESubscribe" && quote & "ideExtensionsChanged" & quote & return & \
         "   revIDESubscribe" && quote & "idePreferenceOfSetChanged" & quote & return & \
         "   revIDESubscribe" && quote & "ideStackDeleted" & quote & return & \
         "   revIDESubscribe" && quote & "ideDestroyStack" & quote & return & \
         "   revIDESubscribe" && quote & "ideToggleChanged:showInvisibles" & quote & return & \
         "end dockSubscribe" & return
end __toolbarScript

/**
Sent by the toolbar's tool buttons.
*/
command revIDEDockToolbarClicked pName, pButton
   switch pName
      case "dockPointer"
         __closePopover
         revIDESetTool "pointer tool"
         break
      case "dockBrowse"
         __closePopover
         revIDESetTool "browse tool"
         break
      case "invisibles"
         __closePopover
         revIDEToggle "Show Invisible Objects"
         break
      case "standaloneSettings"
         __closePopover
         if __userStack() is empty then
            beep
         else
            revIDEStandaloneSettingsForStack __userStack()
         end if
         break
      case "buildStandalone"
         __closePopover
         if __userStack() is empty then
            beep
         else
            revIDESaveAsStandalone __userStack()
         end if
         break
      case "panels"
         __closePopover
         revIDEDockTogglePanes
         break
      default
         # A disabled button takes no click, but the icon of the Widgets
         # button is a widget of its own and still does.
         if __hasUserStack() then
            __togglePopover pName, pButton
         end if
         break
   end switch
   revIDEDockToolbarRefresh
end revIDEDockToolbarClicked

# The long id of the stack being worked on, or empty if the front stack is
# one of the IDE's own.
private function __userStack
   local tStack
   put the short name of the topStack into tStack
   if tStack is empty or revIDEStackNameIsIDEStack(tStack) then return empty
   return the long id of stack tStack
end __userStack

/**
Sent by the toolbar when it has been moved. Where the toolbar has a title
bar and can be dragged (Windows and Linux), the panes follow it: to another
screen, or down if it is moved down. The layout is done once the dragging
has paused, not for every step of it.
*/
local sToolbarDragLaidOut

command revIDEDockToolbarMoved
   if not revIDEDockIsOn() or sLayingOut is true then exit revIDEDockToolbarMoved
   put false into sToolbarDragLaidOut
   if "revIDEDockToolbarSettled" is not in the pendingMessages then
      send "revIDEDockToolbarSettled" to me in 250 milliseconds
   end if
end revIDEDockToolbarMoved

/**
The toolbar has stopped moving. While the mouse button is still held, the
panes are laid out where the toolbar has paused. Once it is let go, the
toolbar is put at the left edge of the screen it was dropped on, so that it
never lies across two screens, and takes that screen's width.
*/
command revIDEDockToolbarSettled
   if not revIDEDockIsOn() then exit revIDEDockToolbarSettled
   if the mouse is down then
      if sToolbarDragLaidOut is not true then
         put true into sToolbarDragLaidOut
         revIDEDockLayout
      end if
      if "revIDEDockToolbarSettled" is not in the pendingMessages then
         send "revIDEDockToolbarSettled" to me in 250 milliseconds
      end if
      exit revIDEDockToolbarSettled
   end if
   __snapToolbarToScreen
   revIDEDockLayout
end revIDEDockToolbarSettled

# The screen is the one under the pointer when the toolbar was dropped by
# its title bar. A toolbar wider than the screen it is being brought back
# to would otherwise count as still on the wider one, having most of its
# width there. Moved some other way, it is the screen most of it is on.
private command __snapToolbarToScreen
   local tMenuBar, tScreen, tMouse, tIndex, tRect
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if not __isShowing(tMenuBar) then exit __snapToolbarToScreen
   put the screen of stack tMenuBar into tScreen
   put the screenMouseLoc into tMouse
   if item 1 of tMouse >= the left of stack tMenuBar \
         and item 1 of tMouse <= the right of stack tMenuBar \
         and item 2 of tMouse >= the top of stack tMenuBar - 60 \
         and item 2 of tMouse <= the bottom of stack tMenuBar then
      repeat with tIndex = 1 to the number of lines of the screenRects
         if tMouse is within line tIndex of the screenRects then
            put tIndex into tScreen
            exit repeat
         end if
      end repeat
   end if
   put line tScreen of the working screenRects into tRect
   if tRect is empty then exit __snapToolbarToScreen
   if the left of stack tMenuBar is not item 1 of tRect then
      set the left of stack tMenuBar to item 1 of tRect
   end if
end __snapToolbarToScreen

/**
Shows which of the Edit and Run tools is chosen, and disables the groups of
tools while there is no stack to add a control to.
*/
command revIDEDockToolbarRefresh
   local tMenuBar
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is a stack tMenuBar then
      __refreshToolbar the long id of stack tMenuBar
   end if
end revIDEDockToolbarRefresh

private command __refreshToolbar pMenuBar
   if there is not a group kToolbarGroup of pMenuBar then exit __refreshToolbar

   # Without the lock every property set below redraws the toolbar, which
   # is as wide as the screen: over a tenth of a second on each click of a
   # tool button, before its popover showed.
   lock screen
   local tName, tChosen
   repeat for each item tName in "dockPointer,dockBrowse"
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      if tName is "dockPointer" then
         put the tool is "pointer tool" into tChosen
      else
         put the tool is "browse tool" into tChosen
      end if
      if tChosen then
         set the textStyle of button tName of group kToolbarGroup of pMenuBar to "bold"
      else
         set the textStyle of button tName of group kToolbarGroup of pMenuBar to empty
      end if
      __tintForDarkMode the long id of button tName of group kToolbarGroup of pMenuBar
   end repeat
   
   
   # Icons drawn by widgets take the toolbar's icon colour. Invisibles is a
   # switch: while invisible objects are showing, its icon is in the
   # edition colour and its label is bold.
   local tColor
   # The Inspectors button takes over the icon of the menubar's Inspector
   # button, which is hidden while docked, in its light or dark version.
   # It is dimmed while the panes are switched off.
   if there is a button "panels" of group kToolbarGroup of pMenuBar then
      local tIconName
      put "Inspector" into tIconName
      if the systemAppearance is "dark" then put "Inspector-DM" into tIconName
      if there is an image tIconName of group "icons" of pMenuBar then
         set the icon of button "panels" of group kToolbarGroup of pMenuBar to the id of image tIconName of group "icons" of pMenuBar
      end if
      if revIDEGetPreference(kDockPanesPreference) is true then
         set the blendLevel of button "panels" of group kToolbarGroup of pMenuBar to 55
      else
         set the blendLevel of button "panels" of group kToolbarGroup of pMenuBar to 0
      end if
      
      # The panes only show when there is a stack to work on and the tool
      # is not the browse tool. At other times the button would change
      # nothing on screen, so it is disabled, not left looking clickable.
      if __hasUserStack() and the tool is not "browse tool" then
         enable button "panels" of group kToolbarGroup of pMenuBar
      else
         disable button "panels" of group kToolbarGroup of pMenuBar
         set the blendLevel of button "panels" of group kToolbarGroup of pMenuBar to 70
      end if
      __tintDisabledForDarkMode the long id of button "panels" of group kToolbarGroup of pMenuBar
   end if
   
   # The groups of tools add a control to the stack being worked on, so
   # with no stack open they are disabled.
   local tHasStack
   put __hasUserStack() into tHasStack
   repeat for each item tName in kToolbarToolGroups
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      set the enabled of button tName of group kToolbarGroup of pMenuBar to tHasStack
      if tHasStack then
         set the blendLevel of button tName of group kToolbarGroup of pMenuBar to 0
      else
         set the blendLevel of button tName of group kToolbarGroup of pMenuBar to 60
      end if
      if there is a widget (tName & "_icon") of group kToolbarGroup of pMenuBar then
         if tHasStack then
            set the blendLevel of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to 0
         else
            set the blendLevel of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to 60
         end if
         __tintDisabledForDarkMode the long id of widget (tName & "_icon") of group kToolbarGroup of pMenuBar, not tHasStack
      end if
      __tintDisabledForDarkMode the long id of button tName of group kToolbarGroup of pMenuBar
   end repeat
   
   repeat for each item tName in "invisibles,standaloneSettings,buildStandalone"
      if there is not a widget (tName & "_icon") of group kToolbarGroup of pMenuBar then next repeat
      put __toolbarIconColor() into tColor
      if tName is "invisibles" then
         if the showInvisibles then
            put revIDEColor("edition_color") into tColor
            set the textStyle of button tName of group kToolbarGroup of pMenuBar to "bold"
         else
            set the textStyle of button tName of group kToolbarGroup of pMenuBar to empty
         end if
      end if
      set the foregroundColor of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to tColor
   end repeat
   unlock screen
end __refreshToolbar

private function __toolbarIconColor
   if the systemAppearance is "dark" then
      return "215,215,215"
   end if
   return "60,60,60"
end __toolbarIconColor

# The pointer, browse and drawing tools have small black icons, which cannot
# be seen on a dark background. In dark mode they are drawn in the light icon
# colour by a colour overlay, as the Tools palette does for its own.
private command __tintForDarkMode pObject
   if the systemAppearance is "dark" then
      set the colorOverlay["color"] of pObject to __iconColor()
      set the colorOverlay["blendMode"] of pObject to "normal"
      set the colorOverlay["opacity"] of pObject to 255
   else
      set the colorOverlay of pObject to empty
   end if
end __tintForDarkMode

# A disabled button's name is drawn in the engine's mid grey, and a blend
# level on top of that fades name and icon almost into a dark toolbar. In
# dark mode a disabled item is instead drawn whole, name and icon, in one
# lighter grey by a colour overlay, with no blend level. pDisabled is given
# for a widget icon, which is not itself disabled; a button's own state is
# used otherwise.
private command __tintDisabledForDarkMode pObject, pDisabled
   if pDisabled is empty then put the disabled of pObject into pDisabled
   if pDisabled and the systemAppearance is "dark" then
      set the blendLevel of pObject to 0
      set the colorOverlay["color"] of pObject to "150,150,150"
      set the colorOverlay["blendMode"] of pObject to "normal"
      set the colorOverlay["opacity"] of pObject to 255
   else
      set the colorOverlay of pObject to empty
   end if
end __tintDisabledForDarkMode

private function __iconColor
   if the systemAppearance is "dark" then
      return "200,200,200"
   end if
   return "100,100,100"
end __iconColor

################################################################################
# Tool groups
################################################################################

# The tools in a group, as the same arrays the Tools palette is built from.
private function __groupItems pGroup
   local tAllA, tItemsA, tKey
   switch pGroup
      case "buttons"
      case "fields"
      case "controls"
         put revIDEClassicControls() into tAllA
         repeat for each key tKey in tAllA
            if __classicGroup(tAllA[tKey]["type"]) is pGroup then
               put tAllA[tKey] into tItemsA[tKey]
            end if
         end repeat
         break
      case "widgets"
         put revIDEWidgets() into tItemsA
         break
      case "vectors"
         # Ready-made shapes first, then the tools for drawing a graphic
         # by hand on a row of their own, then what they draw with: the
         # fill colour, the line colour and the line size, as in the Tools
         # palette. (A graphic that exists is changed in the inspector.)
         put revIDEGraphics() into tItemsA
         put revIDEGraphicTools() into tAllA
         repeat for each key tKey in tAllA
            put tAllA[tKey] into tItemsA[tKey]
            add 100 to tItemsA[tKey]["order"]
            put true into tItemsA[tKey]["dockNewRow"]
         end repeat
         put revIDEGraphicToolControllers() into tAllA
         repeat for each key tKey in tAllA
            put tAllA[tKey] into tItemsA[tKey]
            add 200 to tItemsA[tKey]["order"]
            put true into tItemsA[tKey]["dockSetting"]
         end repeat
         break
      case "paint"
         # Only the tools that paint freehand. Painting shapes and curves
         # onto an image is left to the Vectors group's graphics.
         put revIDEPaintTools() into tItemsA
         delete variable tItemsA["com.livecode.tool.Polygon"]
         repeat for each key tKey in tItemsA
            if tItemsA[tKey]["tool"] is "curve tool" then
               delete variable tItemsA[tKey]
            end if
         end repeat
         __addPaintSettings tItemsA
         break
   end switch

   # Leave out anything the Tools palette would not show or cannot make.
   local tKeys
   put the keys of tItemsA into tKeys
   repeat for each line tKey in tKeys
      if tItemsA[tKey]["userVisible"] is false \
            or tItemsA[tKey]["status"] is "error" then
         delete variable tItemsA[tKey]
      end if
   end repeat
   return tItemsA
end __groupItems

# The settings that go with the paint tools, after the tools themselves and
# on a row of their own: the two colours, the line size (the width the pencil
# draws with) and the brush shape, using the Tools palette's own dialogs. Paint has no object for the inspector to show, so
# these can only be set here.
private command __addPaintSettings @xItemsA
   local tOptionsA, tKey
   put revIDEPaintToolControllers() into tOptionsA
   repeat for each key tKey in tOptionsA
      if tOptionsA[tKey]["tool"] is not among the items of \
            "paint fill color tool,paint line color tool,paint line size tool,paint brush pattern tool" then
         next repeat
      end if
      put tOptionsA[tKey] into xItemsA[tKey]
      add 100 to xItemsA[tKey]["order"]
      put true into xItemsA[tKey]["dockSetting"]
   end repeat
end __addPaintSettings

private function __classicGroup pType
   switch pType
      case "button"
         return "buttons"
      case "field"
         return "fields"
   end switch
   return "controls"
end __classicGroup

private function __orderedKeys pGroup, pItemsA
   local tOrder
   put the keys of pItemsA into tOrder
   if pGroup is "widgets" then
      sort lines of tOrder by pItemsA[each]["title"]
   else
      sort lines of tOrder numeric ascending by pItemsA[each]["order"]
   end if
   return tOrder
end __orderedKeys

private function __iconFile pTypeID, pItemA
   local tTypeID, tFile
   put item 1 of pTypeID into tTypeID
   if pItemA["icon"] is not empty then return pItemA["icon"]
   put revIDEThemePath() & slash & tTypeID & ".icon.png" into tFile
   if there is a file tFile then return tFile
   return revIDEDefaultExtensionIcon("widget")
end __iconFile

private function __itemTitle pTypeID, pItemA
   local tTitle
   put pItemA["title"] into tTitle
   if tTitle is empty and pItemA["dockSetting"] is true then
      # "Set graphic fill color" -> "Fill Color"
      local tWord
      put pItemA["tooltip"] into tTitle
      repeat for each item tWord in "Set ,number of ,graphic ,paint "
         replace tWord with empty in tTitle
      end repeat
      repeat with tWord = 1 to the number of words of tTitle
         put toUpper(char 1 of word tWord of tTitle) into char 1 of word tWord of tTitle
      end repeat
      return tTitle
   end if
   if tTitle is empty then
      put pItemA["tooltip"] into tTitle
      set the itemDelimiter to " - "
      put item 1 of tTitle into tTitle
      set the itemDelimiter to comma
   end if
   if tTitle is empty then
      put item 1 of pTypeID into tTitle
      set the itemDelimiter to "."
      put the last item of tTitle into tTitle
      set the itemDelimiter to comma
   end if
   return tTitle
end __itemTitle

################################################################################
# Popover
################################################################################

# There are two popover stacks, used in turn. On macOS a popover that has
# been closed is closed again about half a second later, when the system
# reports that it has gone, and that second close also takes down the stack
# if it has been shown again in the meantime: clicking one group's button
# while another group's popover was open showed the new popover and then
# lost it. So a popover that has only just closed is left alone, and the
# next one is shown with the other stack.
private function __popoverStack
   if sPopoverStack is empty then put kPopoverStack into sPopoverStack
   return sPopoverStack
end __popoverStack

private function __popoverStacks
   return kPopoverStack & return & kPopoverStack & "2"
end __popoverStacks

private command __usePopoverStackNotJustClosed
   local tOther
   if there is not a stack __popoverStack() then exit __usePopoverStackNotJustClosed
   if the mode of stack __popoverStack() is 0 \
         and (sPopoverClosedAt is empty or the milliseconds - sPopoverClosedAt >= kPopoverSettle) then
      exit __usePopoverStackNotJustClosed
   end if
   repeat for each line tOther in __popoverStacks()
      if tOther is not sPopoverStack then
         put tOther into sPopoverStack
         exit repeat
      end if
   end repeat
end __usePopoverStackNotJustClosed

private command __closePopover
   local tStack
   repeat for each line tStack in __popoverStacks()
      if there is a stack tStack and the mode of stack tStack is not 0 then
         close stack tStack
      end if
   end repeat
end __closePopover

/**
Sent by the popover as it closes, however it was closed.
*/
command revIDEDockPopoverClosed
   put the milliseconds into sPopoverClosedAt
end revIDEDockPopoverClosed

private command __togglePopover pGroup, pAnchor
   local tWasOpen, tWasGroup
   put false into tWasOpen
   if there is a stack __popoverStack() then
      put the cDockGroup of stack __popoverStack() into tWasGroup
      if the mode of stack __popoverStack() is not 0 then
         put true into tWasOpen
         close stack __popoverStack()
      else if sPopoverClosedAt is not empty and the milliseconds - sPopoverClosedAt < 400 then
         # The click on the button is what just dismissed it.
         put true into tWasOpen
      end if
   end if
   if tWasOpen and tWasGroup is pGroup then
      exit __togglePopover
   end if

   __usePopoverStackNotJustClosed
   __fillPopover pGroup
   if the result is 0 then
      beep
      exit __togglePopover
   end if
   # The engine attaches a popover to whichever window has the keyboard
   # focus, so give the toolbar the focus first. Without this the popover
   # is positioned against the stack being edited and does not appear.
   go stack revIDEPaletteToStackName("menubar")
   popover stack __popoverStack() anchored to pAnchor edge "bottom"
end __togglePopover

# Gets the popover ready to show a group of tools. The result is the number
# of tools in it.
#
# The popover stack has one card, with a scrolling group of cells for each
# group of tools ("items_buttons", "items_widgets" and so on). A group's
# cells are built the first time it is asked for and kept; after that,
# showing it is only a matter of making its group the visible one. They are
# built again when what they show may have changed: see __popoverSignature
# and revIDEDockPopoverInvalidate.
#
# (Groups on one card, not a card each: a closed stack's card can only be
# changed by going to it, which opens the stack as an ordinary window.)
private command __fillPopover pGroup
   local tOldDefault, tItemsA, tOrder, tItems, tStack
   put "items_" & pGroup into tItems
   put __popoverStack() into tStack
   
   if sPopoverBuiltA[tStack][pGroup]["signature"] is __popoverSignature() \
         and there is a stack tStack then
      if there is a group tItems of stack tStack then
         __showPopoverGroup pGroup
         return sPopoverBuiltA[tStack][pGroup]["count"]
      end if
   end if
   
   put __groupItems(pGroup) into tItemsA
   put __orderedKeys(pGroup, tItemsA) into tOrder
   if tOrder is empty then return 0

   put the defaultStack into tOldDefault
   lock screen
   __lockMessages
   if there is not a stack tStack then
      reset the templateStack
      create invisible stack tStack
      reset the templateStack
      set the mainStack of stack tStack to the short name of me
      set the script of stack tStack to __popoverStackScript()
      # Creating a stack opens it as an ordinary window, which is why it
      # is created invisible. It has to be visible to show as a popover,
      # but making it visible while it is still open puts that ordinary
      # window on screen for a moment: the first popover of a session
      # appeared, vanished and appeared again. So close it first.
      close stack tStack
      set the visible of stack tStack to true
   end if
   set the defaultStack to tStack

   if there is a group tItems then
      delete group tItems
   end if
   reset the templateGroup
   reset the templateField
   reset the templateImage
   create group tItems
   set the showBorder of group tItems to false
   # A scrolling group starts its contents at its margins, wherever they
   # were placed, so the space round the cells has to be given as margins.
   set the margins of group tItems to (kPopoverMargin + 2) & comma & kPopoverTopMargin & comma & 0 & comma & kPopoverMargin
   # Fix the group in place before filling it. An unlocked group takes its
   # rect from its contents, and moving it afterwards drags them with it.
   set the lockLoc of group tItems to true
   set the rect of group tItems to 0, 0, kPopoverColumns * kPopoverCellWidth + kPopoverMargin * 2, kPopoverMaxHeight

   set the traversalOn of the templateField to false
   set the threeD of the templateField to false
   set the showBorder of the templateField to false
   set the showFocusBorder of the templateField to false
   set the opaque of the templateField to false
   set the lockText of the templateField to true
   set the textAlign of the templateField to "center"
   set the textSize of the templateField to 10
   set the dontWrap of the templateField to false
   set the resizeQuality of the templateImage to "best"

   local tIconColor
   put __iconColor() into tIconColor

   local tCount, tKey, tCell, tLeft, tTop, tTitle, tIcon, tToolType
   put 0 into tCount
   local tSection, tLastSection
   repeat for each line tKey in tOrder
      # The drawing tools of a group start on a row of their own, and so
      # do its settings.
      if tItemsA[tKey]["dockSetting"] is true then
         put "settings" into tSection
      else if tItemsA[tKey]["dockNewRow"] is true then
         put "row" into tSection
      else
         put empty into tSection
      end if
      if tSection is not tLastSection then
         put tSection into tLastSection
         put ((tCount + kPopoverColumns - 1) div kPopoverColumns) * kPopoverColumns into tCount
      end if
      put kPopoverMargin + (tCount mod kPopoverColumns) * kPopoverCellWidth into tLeft
      put kPopoverTopMargin + (tCount div kPopoverColumns) * kPopoverCellHeight into tTop
      add 1 to tCount

      put __itemTitle(tKey, tItemsA[tKey]) into tTitle
      if tTitle ends with "Graphic" and the length of tTitle > 7 then
         # "RectangleGraphic", "Curve Graphic": they are all graphics here.
         delete char -7 to -1 of tTitle
         if the last char of tTitle is space then delete the last char of tTitle
      end if
      create group ("cell" && tCount) in group tItems
      put the long id of it into tCell
      set the margins of tCell to 0

      # What to do when the cell is clicked
      put tItemsA[tKey]["type"] into tToolType
      if tToolType is not among the items of "tool,paint tool,graphic tool,option" then
         put "create" into tToolType
      end if
      set the cDockKind of tCell to tToolType
      set the cDockTypeID of tCell to item 1 of tKey
      set the cDockToolName of tCell to tItemsA[tKey]["tool"]
      set the cDockStyle of tCell to tItemsA[tKey]["properties"]["style"]["default"]
      set the cDockName of tCell to tItemsA[tKey]["properties"]["name"]["default"]

      if tItemsA[tKey]["svgicon"] is not empty then
         create widget "icon" as "com.livecode.widget.svgpath" in tCell
         put the long id of it into tIcon
         set the foregroundColor of tIcon to tIconColor
         set the iconPath of tIcon to tItemsA[tKey]["svgicon"]
         set the rect of tIcon to tLeft + 28, tTop + 6, tLeft + kPopoverCellWidth - 28, tTop + 30
      else
         create image "icon" in tCell
         put the long id of it into tIcon
         set the filename of tIcon to __iconFile(tKey, tItemsA[tKey])
         revIDEResizeImageInBounds tIcon, 44, 24
         set the loc of tIcon to tLeft + kPopoverCellWidth div 2, tTop + 18
         if tToolType is "graphic tool" then
            __tintForDarkMode tIcon
         end if
         if sOptionColorsA[pGroup][tItemsA[tKey]["tool"]] is not empty then
            # A colour setting shows the colour chosen, as in the Tools palette.
            set the colorOverlay["color"] of tIcon to sOptionColorsA[pGroup][tItemsA[tKey]["tool"]]
            set the colorOverlay["blendMode"] of tIcon to "multiply"
         end if
      end if
      set the toolTip of tIcon to tItemsA[tKey]["tooltip"]

      create field "title" in tCell
      set the text of it to tTitle
      set the toolTip of it to tItemsA[tKey]["tooltip"]
      set the rect of it to tLeft + 2, tTop + 32, tLeft + kPopoverCellWidth - 2, tTop + kPopoverCellHeight

      __createPopoverCatcher tCell, tLeft, tTop, tItemsA[tKey]["tooltip"]
   end repeat

   # Fill the rest of the last row, so that it scrolls the list too.
   local tSpare
   put tCount into tSpare
   repeat while tSpare mod kPopoverColumns is not 0
      __createPopoverCatcher the long id of group tItems, \
            kPopoverMargin + (tSpare mod kPopoverColumns) * kPopoverCellWidth, \
            kPopoverTopMargin + (tSpare div kPopoverColumns) * kPopoverCellHeight
      add 1 to tSpare
   end repeat

   reset the templateField
   reset the templateImage

   # Size the popover to its contents, and scroll what does not fit.
   local tRows, tContentHeight, tWidth, tHeight
   put (tCount + kPopoverColumns - 1) div kPopoverColumns into tRows
   put tRows * kPopoverCellHeight + kPopoverTopMargin + kPopoverMargin into tContentHeight
   put kPopoverColumns * kPopoverCellWidth + kPopoverMargin * 2 into tWidth
   put min(tContentHeight, kPopoverMaxHeight) into tHeight
   if tContentHeight > tHeight then
      add 16 to tWidth
   end if
   set the rect of group tItems to 0, 0, tWidth, tHeight
   set the vScrollbar of group tItems to (tContentHeight > tHeight)
   set the vScroll of group tItems to 0
   set the script of group tItems to __popoverItemsScript()
   
   put __popoverSignature() into sPopoverBuiltA[tStack][pGroup]["signature"]
   put tCount into sPopoverBuiltA[tStack][pGroup]["count"]
   put tWidth into sPopoverBuiltA[tStack][pGroup]["width"]
   put tHeight into sPopoverBuiltA[tStack][pGroup]["height"]
   __showPopoverGroup pGroup

   __unlockMessages
   unlock screen
   set the defaultStack to tOldDefault
   return tCount
end __fillPopover

# An unseen widget the size of a cell, on top of what is in it. The engine
# only reports the scroll wheel when the mouse is over a widget: not over a
# field, and not over the space between controls. With one of these over
# every cell the wheel scrolls the list wherever the mouse is in the grid,
# and a click anywhere in a cell picks its tool.
private command __createPopoverCatcher pOwner, pLeft, pTop, pToolTip
   create widget "catcher" as "com.livecode.widget.svgpath" in pOwner
   set the iconPath of it to "M0,0"
   set the blendLevel of it to 100
   set the toolTip of it to pToolTip
   set the rect of it to pLeft, pTop, pLeft + kPopoverCellWidth, pTop + kPopoverCellHeight
end __createPopoverCatcher

# Makes one group of tools the one the popover shows, and sizes the popover
# to it. Works on the closed stack, so nothing appears on screen.
private command __showPopoverGroup pGroup
   local tOther, tStack
   put __popoverStack() into tStack
   lock screen
   repeat for each key tOther in sPopoverBuiltA[tStack]
      if there is a group ("items_" & tOther) of stack tStack then
         set the visible of group ("items_" & tOther) of stack tStack to (tOther is pGroup)
      end if
   end repeat
   set the cDockGroup of stack tStack to pGroup
   set the width of stack tStack to sPopoverBuiltA[tStack][pGroup]["width"]
   set the height of stack tStack to sPopoverBuiltA[tStack][pGroup]["height"]
   unlock screen
end __showPopoverGroup

# What a built group of tools depends on, apart from its list of tools: the
# icons are tinted for light or dark mode.
private function __popoverSignature
   return the systemAppearance
end __popoverSignature

/**
Marks a group of tools in the popover as out of date, so that it is built
again the next time it is opened. With no parameter, all of them.

Sent by the toolbar when extensions are installed, removed, or shown or
hidden in the tools, so that the Widgets group always matches.
*/
command revIDEDockPopoverInvalidate pGroup
   local tStack
   if pGroup is empty then
      put empty into sPopoverBuiltA
   else
      repeat for each line tStack in __popoverStacks()
         delete variable sPopoverBuiltA[tStack][pGroup]
      end repeat
   end if
end revIDEDockPopoverInvalidate

# The popover's stack script. Scrolling is handled here and not in the cells
# or the list, so that it works wherever the mouse is in the popover: the
# controls under the mouse just let the messages through. scrollWheel is
# sent on macOS and Windows; where it is not, the wheel arrives as a raw key.
private function __popoverStackScript
   return "on closeStack" & return & \
         "   revIDEDockPopoverClosed" & return & \
         "end closeStack" & return & return & \
         "on scrollWheel pDeltaX, pDeltaY" & return & \
         "   if pDeltaY is 0 then pass scrollWheel" & return & \
         "   if pDeltaY < 0 then" & return & \
         "      revIDEDockPopoverScroll the long id of me, 65308" & return & \
         "   else" & return & \
         "      revIDEDockPopoverScroll the long id of me, 65309" & return & \
         "   end if" & return & \
         "end scrollWheel" & return & return & \
         "on rawKeyDown pKey" & return & \
         "   revIDEDockPopoverScroll the long id of me, pKey" & return & \
         "   if the result is not true then pass rawKeyDown" & return & \
         "end rawKeyDown" & return
end __popoverStackScript

private function __popoverItemsScript
   return "on mouseUp" & return & \
         "   local tCell" & return & \
         "   put the long id of the target into tCell" & return & \
         "   repeat while word 1 of tCell is not among the items of" && quote & "card,stack" & quote & return & \
         "      if the cDockKind of tCell is not empty then" & return & \
         "         revIDEDockToolPicked tCell" & return & \
         "         exit mouseUp" & return & \
         "      end if" & return & \
         "      put the long owner of tCell into tCell" & return & \
         "   end repeat" & return & \
         "end mouseUp" & return & return & \
         "on mouseDown" & return & \
         "   local tCell" & return & \
         "   put the long id of the target into tCell" & return & \
         "   repeat while word 1 of tCell is not among the items of" && quote & "card,stack" & quote & return & \
         "      if the cDockKind of tCell is not empty then" & return & \
         "         revIDEDockToolPressed tCell" & return & \
         "         exit mouseDown" & return & \
         "      end if" & return & \
         "      put the long owner of tCell into tCell" & return & \
         "   end repeat" & return & \
         "end mouseDown" & return
end __popoverItemsScript

/**
Sent by the popover to scroll the list of tools it is showing.

pStack: the long id of the popover stack
pKey: the raw key of the scroll wheel, 65308 or 65309

The result is true if the key was a scroll.
*/
command revIDEDockPopoverScroll pStack, pKey
   local tStep, tList
   switch pKey
      case 65309
         put - kPopoverScrollStep into tStep
         break
      case 65308
         put kPopoverScrollStep into tStep
         break
      default
         return false
   end switch
   put "items_" & the cDockGroup of pStack into tList
   if there is a group tList of pStack and the vScrollbar of group tList of pStack then
      set the vScroll of group tList of pStack to \
            max(0, the vScroll of group tList of pStack + tStep)
   end if
   return true
end revIDEDockPopoverScroll

/**
Sent when a tool is clicked in the popover.

pCell: the long id of the cell that was clicked
*/
command revIDEDockToolPicked pCell
   local tKind, tTypeID, tToolName, tStyle, tName, tTools
   put the cDockKind of pCell into tKind
   put the cDockTypeID of pCell into tTypeID
   put the cDockToolName of pCell into tToolName
   put the cDockStyle of pCell into tStyle
   put the cDockName of pCell into tName
   put __toolsScriptStack() into tTools

   if sDraggedOut is true then
      # The end of a drag out of the popover, not a click.
      put false into sDraggedOut
      exit revIDEDockToolPicked
   end if

   if tKind is "option" and tToolName ends with "line size tool" then
      # A menu, popped up over the popover, which goes when a size is
      # chosen: the engine pops a menu up only with the mouse over one
      # of its windows, and with the popover gone it might be over none.
      __popupLineSizeMenu tToolName
      exit revIDEDockToolPicked
   end if

   __closePopover

   switch tKind
      case "tool"
         revIDESetTool tToolName
         break
      case "option"
         __runToolOption tToolName, pCell
         break
      case "graphic tool"
         # The Tools palette holds the line and fill settings for drawing.
         dispatch "revToolsConfigureTemplateGraphic" to stack tTools with tStyle, tName
         revIDESetTool "graphic tool"
         break
      case "paint tool"
         dispatch "revToolsConfigurePaint" to stack tTools
         revIDESetTool tToolName
         # Painting needs colours. The Tools palette clears them when
         # none has been chosen in it, so fall back to black: a brush
         # that paints white on a new image looks as if it does nothing.
         if the penColor is empty then set the penColor to "0,0,0"
         if the brushColor is empty then set the brushColor to "0,0,0"
         # The tool only works once its cursor has been set like this.
         switch tToolName
            case "spray tool"
               set the spray to the spray
               break
            case "eraser tool"
               set the eraser to the eraser
               break
            case "brush tool"
               set the brush to the brush
               break
         end switch
         break
      default
         __createObject tTypeID
         break
   end switch

   # Opening the popover gave the toolbar the keyboard focus. Hand it back
   # to the stack being edited.
   if the mode of the topStack is 1 then
      go stack (the short name of the topStack)
   end if
   revIDEDockToolbarRefresh
end revIDEDockToolPicked

# Runs one of the Tools palette's paint settings (a colour or the brush
# shape) for a cell in the popover.
#
# The Tools palette keeps these settings in its own script and offers them
# through revToolsOptionClicked, which reads the setting's name from the
# object the message was sent to. So the palette stack itself is given the
# name for the moment, and the message is sent to it. That works with the
# palette closed.
private command __runToolOption pToolName, pCell
   local tTools, tOldDefault, tIcon, tGroup
   put __toolsScriptStack() into tTools
   if there is an image "icon" of pCell then
      put the long id of image "icon" of pCell into tIcon
   else
      put pCell into tIcon
   end if
   
   put the defaultStack into tOldDefault
   set the defaultStack to tTools
   set the cToolName of stack tTools to pToolName
   dispatch "revToolsOptionClicked" to stack tTools with 1, tIcon
   set the cToolName of stack tTools to empty
   set the defaultStack to tOldDefault
   __refreshPaintTool
   
   # Remember a colour so that the popover can show it next time.
   if pToolName ends with "color tool" and the colorOverlay["color"] of tIcon is not empty then
      put the cDockGroup of stack __popoverStack() into tGroup
      put the colorOverlay["color"] of tIcon into sOptionColorsA[tGroup][pToolName]
   end if
end __runToolOption


# The line size is chosen from a menu. The Tools palette pops that menu up
# from a button of its own, which it cannot do while it is closed, as it is
# here. So the menu is popped up from a hidden button in the toolbar's
# stack, and the choice is handed to the palette's script (see
# revIDEDockLineSizePicked), which is where the setting is kept.
private command __popupLineSizeMenu pToolName
   local tMenuBar, tButton, tText, tCurrent, tLine, tOldDefault, tCantModify
   put revIDEPaletteToStackName("menubar") into tMenuBar
   put "None,1,2,3,4,6,8,10,-,Other..." into tText
   replace comma with return in tText

   # Tick the size in force.
   put sLineSizesA[pToolName] into tCurrent
   if tCurrent is empty then put 1 into tCurrent
   if tCurrent is 0 then put "None" into tCurrent
   set the wholeMatches to true
   put lineOffset(tCurrent, tText) into tLine
   set the wholeMatches to false
   if tLine is 0 then put the number of lines of tText into tLine
   put "!c" before line tLine of tText

   __lockMessages
   if there is not a button kLineSizeMenu of stack tMenuBar then
      # The toolbar's stack cannot be modified, as a rule.
      put the cantModify of stack tMenuBar into tCantModify
      set the cantModify of stack tMenuBar to false
      put the defaultStack into tOldDefault
      set the defaultStack to tMenuBar
      reset the templateButton
      set the style of the templateButton to "menu"
      set the menuMode of the templateButton to "popup"
      set the visible of the templateButton to false
      create button kLineSizeMenu
      reset the templateButton
      set the defaultStack to tOldDefault
      set the cantModify of stack tMenuBar to tCantModify
      set the rect of button kLineSizeMenu of stack tMenuBar to -10,-10,-5,-5
      set the script of button kLineSizeMenu of stack tMenuBar to \
            "on menuPick pWhich" & return & \
            "   revIDEDockLineSizePicked the cDockToolName of me, pWhich" & return & \
            "end menuPick"
   end if
   put the long id of button kLineSizeMenu of stack tMenuBar into tButton
   set the cDockToolName of tButton to pToolName
   set the text of tButton to tText
   __unlockMessages

   popup tButton
end __popupLineSizeMenu

/**
Sent by the line size menu of the Vectors and Paint groups.

pToolName: "graphic line size tool" or "paint line size tool"
pWhich: the menu item chosen
*/
command revIDEDockLineSizePicked pToolName, pWhich
   local tTools, tOldDefault, tCurrent
   __closePopover
   if pWhich is "Other..." then
      put sLineSizesA[pToolName] into tCurrent
      if tCurrent is empty then put 1 into tCurrent
      ask "Please enter a line size:" with tCurrent titled "Line Size"
      if it is empty or the result is "Cancel" then exit revIDEDockLineSizePicked
      put it into pWhich
   end if
   if pWhich is "None" then put 0 into pWhich
   if pWhich is not a number or pWhich < 0 then exit revIDEDockLineSizePicked
   put pWhich into sLineSizesA[pToolName]

   # The palette's script takes the choice from a menu button of its own.
   put __toolsScriptStack() into tTools
   __lockMessages
   if there is not a button "lineSizeMenu" of stack tTools then
      put the defaultStack into tOldDefault
      set the defaultStack to tTools
      reset the templateButton
      set the visible of the templateButton to false
      create button "lineSizeMenu"
      reset the templateButton
      set the defaultStack to tOldDefault
   end if
   set the cName of button "lineSizeMenu" of stack tTools to pToolName
   __unlockMessages
   dispatch "menuPick" to button "lineSizeMenu" of stack tTools with pWhich

   if pToolName begins with "graphic" then
      dispatch "revToolsConfigureTemplateGraphicProperties" to stack tTools
   else
      dispatch "revToolsConfigurePaint" to stack tTools
      __refreshPaintTool
   end if
end revIDEDockLineSizePicked

# The brush, spray can and eraser paint with a shape that the engine builds
# when the shape is set, in the colour current at that moment. A colour
# chosen afterwards is not picked up until the shape is set again, so set it
# to itself. (This is why choosing a brush pattern made a new colour appear.)
private command __refreshPaintTool
   switch the tool
      case "brush tool"
         set the brush to the brush
         break
      case "spray tool"
         set the spray to the spray
         break
      case "eraser tool"
         set the eraser to the eraser
         break
   end switch
end __refreshPaintTool

# Where on a card to put a new object: the middle, unless an object is
# already centred there, in which case a step down and to the right of it,
# and so on. Without this a second object of the same kind lands exactly on
# top of the first and looks as if it was never made.
constant kNewObjectStep = 16

private function __newObjectLoc pCard
   local tCentre, tLoc, tTaken, tControl, tControlLoc
   put the loc of pCard into tCentre
   put tCentre into tLoc
   repeat forever
      put false into tTaken
      repeat with tControl = 1 to the number of controls of pCard
         put the loc of control tControl of pCard into tControlLoc
         if abs(item 1 of tControlLoc - item 1 of tLoc) <= 1 \
               and abs(item 2 of tControlLoc - item 2 of tLoc) <= 1 then
            put true into tTaken
            exit repeat
         end if
      end repeat
      if not tTaken then return tLoc
      add kNewObjectStep to item 1 of tLoc
      add kNewObjectStep to item 2 of tLoc
      # Run out of card: the middle will have to do.
      if item 1 of tLoc > the width of pCard - kNewObjectStep \
            or item 2 of tLoc > the height of pCard - kNewObjectStep then
         return tCentre
      end if
   end repeat
end __newObjectLoc

/**
Sent when the mouse goes down on a tool in the popover. A control or widget
can be dragged out of the popover and dropped where it is wanted, as it can
be out of the Tools palette; a click (see revIDEDockToolPicked) puts it in
the middle of the card.

pCell: the long id of the cell the mouse went down on
*/
command revIDEDockToolPressed pCell
   local tStart, tNow, tTypeID
   put false into sDraggedOut
   if the cDockKind of pCell is not "create" then exit revIDEDockToolPressed

   # A drag starts once the mouse has moved a little with the button down.
   put the screenMouseLoc into tStart
   repeat
      if the mouse is up then exit revIDEDockToolPressed
      put the screenMouseLoc into tNow
      if abs(item 1 of tNow - item 1 of tStart) >= kDragThreshold \
            or abs(item 2 of tNow - item 2 of tStart) >= kDragThreshold then
         exit repeat
      end if
      wait for 10 milliseconds
   end repeat

   put the cDockTypeID of pCell into tTypeID
   put true into sDraggedOut
   __closePopover
   __dragOut tTypeID
end revIDEDockToolPressed

# Follows the mouse with a picture of the control until the button is let
# go, then makes the control there if that is over a stack that can be
# edited. This is how the Tools palette does it (its mouseDown handler), and
# the stack that carries the picture has the same name as the palette's.
private command __dragOut pTypeID
   local tOldDefault, tControl, tError, tStack, tStacks, tLoc, tRect, tObject

   put the defaultStack into tOldDefault
   reset the templateGraphic
   if the tool is not "browse tool" and the tool is not "pointer tool" then
      choose pointer tool
   end if

   try
      # The picture: a stack the shape of the control.
      lock screen
      __lockMessages
      if there is a stack kDragStack then delete stack kDragStack
      reset the templateStack
      set the name of the templateStack to kDragStack
      set the visible of the templateStack to false
      if the systemAppearance is "dark" then
         set the backgroundColor of the templateStack to "45,45,45"
      else
         set the backgroundColor of the templateStack to the hiliteColor
      end if
      set the decorations of the templateStack to "noShadow"
      set the blendLevel of the templateStack to 25
      set the loc of the templateStack to -500,-500
      create invisible stack
      reset the templateStack
      set the defaultStack to kDragStack

      revIDECreateObject pTypeID, the long id of card 1 of stack kDragStack, "0,0"
      put the result into tControl
      if tControl is false or tControl is empty then
         throw "no control"
      end if
      set the width of stack kDragStack to the width of tControl
      set the height of stack kDragStack to the height of tControl
      set the topLeft of tControl to 0,0
      if word 1 of tControl is "widget" then
         set the foregroundColor of tControl to __iconColor()
      end if
      # A data grid is shown as it is: a snapshot of one comes out empty.
      if pTypeID is not "com.livecode.interface.classic.datagrid" then
         set the visible of the templateImage to false
         import snapshot from rect (the rect of tControl) of tControl
         reset the templateImage
         set the windowShape of stack kDragStack to the id of image 1 of stack kDragStack
         set the rect of stack kDragStack to the rect of image 1 of stack kDragStack
      end if
      __unlockMessages
      unlock screen

      set the loc of stack kDragStack to the screenMouseLoc
      show stack kDragStack
      revIDESetCursor "com.livecode.cursor.grabclose"

      repeat while the mouse is down
         # Lets the engine see the mouse move.
         wait for 0
         set the loc of stack kDragStack to the screenMouseLoc
      end repeat
      put the screenMouseLoc into tLoc
   catch tError
      __unlockMessages
      unlock screen
   end try

   revIDEResetCursor
   __lockMessages
   if there is a stack kDragStack then delete stack kDragStack
   __unlockMessages
   set the defaultStack to tOldDefault
   if tLoc is empty then exit __dragOut

   # The stack it was dropped on: the frontmost one under the mouse that
   # can be edited.
   put revIDEEditableStacks() into tStacks
   repeat for each line tStack in tStacks
      if tStack is kDragStack or tStack begins with "revDataViewControl" then next repeat
      if revIDEStackNameIsIDEStack(tStack) or the cantModify of stack tStack then next repeat
      put the rect of stack tStack into tRect
      if tLoc is not within tRect then next repeat

      set the defaultStack to tStack
      revIDECreateObject pTypeID, the long id of stack tStack, \
            (item 1 of tLoc - item 1 of tRect) & comma & (item 2 of tLoc - item 2 of tRect)
      put the result into tObject
      set the defaultStack to tOldDefault
      choose pointer tool
      if tObject is not false and tObject is not empty then
         select tObject
      end if
      exit repeat
   end repeat
   revIDEDockToolbarRefresh
end __dragOut

# Adds a new object of the given type to the middle of the stack being
# edited and selects it, as a double-click in the Tools palette does.
private command __createObject pTypeID
   if the mode of the topStack is not 1 or the cantModify of the topStack then
      beep
      exit __createObject
   end if

   local tObject
   lock screen
   revIDECreateObject pTypeID, the long id of the topStack, __newObjectLoc(the long id of this card of the topStack)
   put the result into tObject
   choose pointer tool
   if tObject is not false and tObject is not empty then
      select tObject
   end if
   unlock screen
end __createObject
