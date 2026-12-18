script "revStandaloneSettingsWebBehavior"
/*
The Web pane of the Standalone Application Settings: a stack served as a web
app with hxtWeb. The stack is not built into a standalone; it is sent as it
is to a Linux server, where an engine runs it and visitors use it in a
browser.

The pane is the behavior of card "Web", which revStandaloneSettingsBehavior
makes when the window opens. Its controls are made here, the first time the
card opens.

The work is done by the hxtWeb deploy library (stack "hxtWebDeploy"), which
comes with the IDE, in Toolset/hxtweb, beside what is sent to the server.
Someone working on hxtWeb itself can name another copy's folder in the IDE
preference "hxtWebFolder"; that copy is then used instead.

How the app behaves on the web is kept in the stack, in
its cHxtWeb custom properties; where it goes (web address, server) is kept
on this computer, with the hxtWeb Deploy window's own settings.
*/

constant kLeft = 14
constant kFieldLeft = 160
constant kResizeLabels = "A corner to drag,Follow the browser window,Fixed size"
constant kResizeSettings = "grip,window,none"
constant kAppearanceLabels = "Visitor's device,Light,Dark"
constant kAppearanceSettings = "system,light,dark"

local sFilling   -- the controls are being filled in: their messages are not changes

on preOpenCard
   lock screen
   buildControls
   fillControls
   unlock screen
   pass preOpenCard
end preOpenCard

------------------------------------------------------------------------
-- The deploy library

-- The long id of stack "hxtWebDeploy", loaded if need be; empty when hxtWeb
-- is not on this computer.
private function deployLibrary
   local tFolder, tFile
   if there is a stack "hxtWebDeploy" then return the long id of stack "hxtWebDeploy"
   repeat for each line tFolder in libraryFolders()
      put tFolder & "/hxtWebDeploy.hyperxtalkscript" into tFile
      if there is a file tFile then
         try
            get the short name of stack tFile
         end try
         if there is a stack "hxtWebDeploy" then return the long id of stack "hxtWebDeploy"
      end if
   end repeat
   return empty
end deployLibrary

private function libraryFolders
   local tFolders, tToolset
   put revIDEGetPreference("hxtWebFolder") into tFolders
   set the itemDelimiter to slash
   -- .../Toolset/palettes/standalone settings/<this window's file>
   put item 1 to -4 of the effective filename of the owner of me into tToolset
   put return & tToolset & "/hxtweb" after tFolders
   filter lines of tFolders without empty
   return tFolders
end libraryFolders

private function askLibrary pName, pOne, pTwo
   local tLibrary
   put deployLibrary() into tLibrary
   if tLibrary is empty then return empty
   dispatch function pName to tLibrary with pOne, pTwo
   return the result
end askLibrary

private command tellLibrary pName, pOne, pTwo, pThree
   local tLibrary
   put deployLibrary() into tLibrary
   if tLibrary is empty then return "hxtWeb was not found."
   dispatch command pName to tLibrary with pOne, pTwo, pThree
   return the result
end tellLibrary

-- The file of the stack these settings are for; empty until it is saved.
private function targetFile
   local tFile
   try
      put the effective filename of getTargetStack() into tFile
   end try
   return tFile
end targetFile

------------------------------------------------------------------------
-- Making the controls

private command buildControls
   local tTop, tSaved
   if there is a field "webAddress" of me then exit buildControls
   put the defaultStack into tSaved
   set the defaultStack to the short name of the owner of me
   lock messages

   makeLabel "webIntro", "Serve this stack as a web app with hxtWeb. It is not built into a standalone: the stack is sent as it is to a Linux server, where it runs for each visitor's browser.", kLeft & comma & 70 & comma & 600 & comma & 108
   set the dontWrap of field "webIntro" of me to false
   set the textAlign of field "webIntro" of me to "left"

   put 118 into tTop
   makeLabel "webAddressLabel", "Web address:", labelRect(tTop)
   makeEntry "webAddress", kFieldLeft & comma & tTop & comma & 440 & comma & tTop + 22

   add 30 to tTop
   makeLabel "webServerLabel", "Server:", labelRect(tTop)
   makeMenu "webServer", kFieldLeft & comma & tTop & comma & 440 & comma & tTop + 22
   makeButton "webServers", "Servers...", 450 & comma & tTop & comma & 560 & comma & tTop + 22

   add 30 to tTop
   makeLabel "webResizeLabel", "Resizing:", labelRect(tTop)
   makeMenu "webResize", kFieldLeft & comma & tTop & comma & 440 & comma & tTop + 22
   set the text of button "webResize" of me to replaceText(kResizeLabels, comma, return)

   add 30 to tTop
   makeLabel "webAppearanceLabel", "Appearance:", labelRect(tTop)
   makeMenu "webAppearance", kFieldLeft & comma & tTop & comma & 440 & comma & tTop + 22
   set the text of button "webAppearance" of me to replaceText(kAppearanceLabels, comma, return)

   add 30 to tTop
   makeLabel "webMaxLabel", "Visitors at once:", labelRect(tTop)
   makeEntry "webMax", kFieldLeft & comma & tTop & comma & 230 & comma & tTop + 22
   makeLabel "webMaxMBLabel", "Largest request (MB):", 250 & comma & tTop & comma & 400 & comma & tTop + 22
   makeEntry "webMaxMB", 405 & comma & tTop & comma & 475 & comma & tTop + 22

   add 32 to tTop
   makeLabel "webLibsLabel", "Sent with it:", labelRect(tTop)
   create field "webLibs"
   set the rect of field "webLibs" of me to kFieldLeft & comma & tTop & comma & 600 & comma & tTop + 64
   set the lockText of field "webLibs" of me to true
   set the traversalOn of field "webLibs" of me to false
   set the dontWrap of field "webLibs" of me to true
   set the vScrollbar of field "webLibs" of me to true
   set the textSize of field "webLibs" of me to 11

   add 76 to tTop
   makeButton "webDeploy", "Deploy", kFieldLeft & comma & tTop & comma & 280 & comma & tTop + 24
   makeButton "webSaveFolder", "Save as Folder...", 290 & comma & tTop & comma & 440 & comma & tTop + 24
   makeButton "webDashboard", "Dashboard...", 450 & comma & tTop & comma & 560 & comma & tTop + 24
   makeButton "webHelp", "?", 572 & comma & tTop & comma & 600 & comma & tTop + 24
   set the toolTip of button "webHelp" of me to "Open the hxtWeb guide"

   add 34 to tTop
   create field "webLog"
   set the rect of field "webLog" of me to kLeft & comma & tTop & comma & 600 & comma & 508
   set the lockText of field "webLog" of me to true
   set the traversalOn of field "webLog" of me to false
   set the vScrollbar of field "webLog" of me to true
   set the textSize of field "webLog" of me to 11

   -- shown in place of the rest where hxtWeb is not on this computer
   makeLabel "webMissing", "hxtWeb was not found on this computer. Choose the folder that holds hxtweb.hyperxtalkscript and hxtWebDeploy.hyperxtalkscript.", kLeft & comma & 118 & comma & 600 & comma & 158
   set the dontWrap of field "webMissing" of me to false
   set the textAlign of field "webMissing" of me to "left"
   makeButton "webLocate", "Locate hxtWeb...", kLeft & comma & 166 & comma & 170 & comma & 190

   unlock messages
   set the defaultStack to tSaved
end buildControls

private function labelRect pTop
   return kLeft & comma & pTop & comma & kFieldLeft - 6 & comma & pTop + 22
end labelRect

private command makeLabel pName, pText, pRect
   create field pName
   set the rect of field pName of me to pRect
   set the lockText of field pName of me to true
   set the traversalOn of field pName of me to false
   set the showBorder of field pName of me to false
   set the opaque of field pName of me to false
   set the dontWrap of field pName of me to true
   set the textAlign of field pName of me to "right"
   set the text of field pName of me to pText
end makeLabel

private command makeEntry pName, pRect
   create field pName
   set the rect of field pName of me to pRect
   set the dontWrap of field pName of me to true
   set the autoTab of field pName of me to true
end makeEntry

private command makeMenu pName, pRect
   create button pName
   set the style of button pName of me to "menu"
   set the menuMode of button pName of me to "option"
   set the rect of button pName of me to pRect
end makeMenu

private command makeButton pName, pLabel, pRect
   create button pName
   set the label of button pName of me to pLabel
   set the rect of button pName of me to pRect
end makeButton

------------------------------------------------------------------------
-- Showing a stack's settings

private command fillControls
   local tFile, tApp, tPlace, tHave, tControl, tMenu, tLine, tChosen, tLibs
   put true into sFilling
   put deployLibrary() is not empty into tHave
   repeat with tControl = 1 to the number of controls of me
      -- (the tab in the row of panes is called Web too)
      if the short name of control tControl of me begins with "web" and the short name of control tControl of me is not "Web" then
         set the visible of control tControl of me to \
               (tHave is (the short name of control tControl of me is not among the items of "webMissing,webLocate"))
      end if
   end repeat
   -- the introduction and Help are shown either way
   set the visible of field "webIntro" of me to true
   set the visible of button "webHelp" of me to true
   if tHave then
      put targetFile() into tFile
      put askLibrary("hxtDeployAppSettings", tFile) into tApp
      put askLibrary("hxtDeployPlace", tFile) into tPlace

      put tPlace["domain"] into field "webAddress" of me
      put tApp["max"] into field "webMax" of me
      put tApp["maxmb"] into field "webMaxMB" of me
      set the label of button "webResize" of me to labelFor(tApp["resize"], kResizeSettings, kResizeLabels)
      set the label of button "webAppearance" of me to labelFor(tApp["appearance"], kAppearanceSettings, kAppearanceLabels)

      -- the saved servers, each as "name (address)"
      set the itemDelimiter to tab
      repeat for each line tLine in tPlace["servers"]
         if item 2 of tLine is empty then next repeat
         if item 1 of tLine is empty or item 1 of tLine is item 2 of tLine then
            put item 2 of tLine & return after tMenu
         else
            put item 1 of tLine && "(" & item 2 of tLine & ")" & return after tMenu
         end if
         if item 2 of tLine is tPlace["server"] then put line -1 of tMenu into tChosen
      end repeat
      delete the last char of tMenu
      if tMenu is empty then
         set the text of button "webServer" of me to "No servers yet"
         set the label of button "webServer" of me to "No servers yet"
         set the enabled of button "webServer" of me to false
      else
         set the enabled of button "webServer" of me to true
         set the text of button "webServer" of me to tMenu
         if tChosen is empty then put line 1 of tMenu into tChosen
         set the label of button "webServer" of me to tChosen
      end if

      if tFile is empty then
         put "Save the stack to see what would be sent with it." into field "webLibs" of me
      else
         put askLibrary("hxtDeployLibraries", tFile) into tLibs
         get askLibrary("hxtDeployExtensions", tFile)
         if it is not empty then put return & it after tLibs
         repeat for each line tLine in tApp["extra"]
            if tLine is not among the lines of tLibs and there is a file tLine then put return & tLine after tLibs
         end repeat
         filter lines of tLibs without empty
         if tLibs is empty then put "Nothing but the stack." into tLibs
         put tLibs into field "webLibs" of me
      end if
      set the enabled of button "webDeploy" of me to tFile is not empty
      set the enabled of button "webSaveFolder" of me to tFile is not empty
   end if
   put false into sFilling
end fillControls

private function labelFor pSetting, pSettings, pLabels
   local tIndex
   put itemOffset(pSetting, pSettings) into tIndex
   if tIndex is 0 then put 1 into tIndex
   return item tIndex of pLabels
end labelFor

private function settingFor pLabel, pSettings, pLabels
   local tIndex
   put itemOffset(pLabel, pLabels) into tIndex
   if tIndex is 0 then put 1 into tIndex
   return item tIndex of pSettings
end settingFor

-- The address of the server chosen in the menu: what is in the brackets,
-- or the whole label where a server has no name of its own.
private function chosenServer
   local tLabel, tAddress
   if not the enabled of button "webServer" of me then return empty
   put the label of button "webServer" of me into tLabel
   if matchText(tLabel, "\(([^()]+)\)$", tAddress) then return tAddress
   return tLabel
end chosenServer

------------------------------------------------------------------------
-- Keeping what is changed

private command keepSettings
   local tFile, tOld, tNew
   if sFilling then exit keepSettings
   put targetFile() into tFile
   if tFile is empty then exit keepSettings
   put askLibrary("hxtDeployAppSettings", tFile) into tOld
   put tOld into tNew
   put settingFor(the label of button "webResize" of me, kResizeSettings, kResizeLabels) into tNew["resize"]
   put settingFor(the label of button "webAppearance" of me, kAppearanceSettings, kAppearanceLabels) into tNew["appearance"]
   -- the first of each is what a stack with no setting gets: not kept
   if tNew["resize"] is item 1 of kResizeSettings and tOld["resize"] is empty then put empty into tNew["resize"]
   if tNew["appearance"] is item 1 of kAppearanceSettings then put empty into tNew["appearance"]
   put wholeNumber(field "webMax" of me) into tNew["max"]
   put wholeNumber(field "webMaxMB" of me) into tNew["maxmb"]
   tellLibrary "hxtDeploySetAppSettings", tFile, tNew
   -- kept in the stack itself, so the stack has changed
   if arrayEncode(askLibrary("hxtDeployAppSettings", tFile)) is not arrayEncode(tOld) then revSetEdit
   tellLibrary "hxtDeploySetPlace", tFile, word 1 of field "webAddress" of me, chosenServer()
end keepSettings

private function wholeNumber pText
   put word 1 of pText into pText
   if pText is an integer and pText > 0 then return pText
   return empty
end wholeNumber

on closeField
   keepSettings
end closeField

on exitField
   keepSettings
end exitField

on returnInField
   if the short name of the target begins with "web" then
      keepSettings
   else
      pass returnInField
   end if
end returnInField

on menuPick pItem
   if the short name of the target is among the items of "webServer,webResize,webAppearance" then
      set the label of the target to pItem
      keepSettings
   else
      pass menuPick
   end if
end menuPick

-- Help: the hxtWeb guide among the IDE's guides, opened in the browser as
-- Help > All Guides is, but at that guide. An IDE from before the guide
-- was added gets hxtWeb's own description on the web.
private command openGuide
   local tGuide, tHave, tFolder, tError
   put "Web Apps with hxtWeb" into tGuide
   put false into tHave
   try
      repeat for each item tFolder in "ide guides,repo guides"
         if there is a file (revIDESpecialFolderPath(tFolder) & slash & tGuide & ".md") then put true into tHave
      end repeat
      if tHave then
         revIDEGenerateDictionaryHTML "guide", empty, tGuide
         launch url ("file:" & revIDEGetDictionaryUrl("guide"))
         -- the same page serves Help > All Guides and the Dictionary: put
         -- it back to opening on the list once the browser has read it
         send "webGuideReset" to me in 5 seconds
      end if
   catch tError
      put false into tHave
   end try
   if not tHave then launch url "https://github.com/stam66/hxtWeb/blob/main/docs/how-it-works.md"
end openGuide

on webGuideReset
   try
      revIDEGenerateDictionaryHTML "guide"
   end try
end webGuideReset

------------------------------------------------------------------------
-- The buttons

on mouseUp
   local tFolder
   switch the short name of the target
      case "webDeploy"
         deployNow empty
         break
      case "webSaveFolder"
         answer folder "Choose a folder to build the web app in:"
         if it is not empty then deployNow it
         break
      case "webServers"
         openDeployWindow "Servers"
         break
      case "webDashboard"
         openDeployWindow "Dashboard"
         break
      case "webHelp"
         openGuide
         break
      case "webLocate"
         answer folder "Choose the hxtWeb folder:"
         put it into tFolder
         if tFolder is empty then exit mouseUp
         if there is not a file (tFolder & "/hxtWebDeploy.hyperxtalkscript") then
            answer error "That folder has no hxtWebDeploy.hyperxtalkscript."
            exit mouseUp
         end if
         revIDESetPreference "hxtWebFolder", tFolder
         lock screen
         fillControls
         unlock screen
         break
      default
         pass mouseUp
   end switch
end mouseUp

-- Servers are added, named and checked in hxtWeb's own window, which also
-- has the dashboard: the apps running on a server. pCard is the one to show.
private command openDeployWindow pCard
   local tLibrary, tFile
   put deployLibrary() into tLibrary
   if tLibrary is empty then exit openDeployWindow
   set the itemDelimiter to slash
   put item 1 to -2 of the effective filename of tLibrary & "/hxtWeb Deploy.hyperxtalk" into tFile
   if there is a file tFile then
      go stack tFile
      if there is a card pCard of stack tFile then
         go card pCard of stack tFile
      end if
   else
      answer "The hxtWeb Deploy window was not found beside the library."
   end if
end openDeployWindow

-- Deploys the stack to the chosen server or, given a folder, builds the web
-- app there and sends nothing.
private command deployNow pFolder
   local tFile, tSettings, tProblem
   keepSettings
   put targetFile() into tFile
   put empty into field "webLog" of me
   if tFile is empty then
      showLine "Save the stack first."
      exit deployNow
   end if
   put tFile into tSettings["stack"]
   put word 1 of field "webAddress" of me into tSettings["domain"]
   put chosenServer() into tSettings["server"]
   if pFolder is empty and tSettings["server"] is empty then
      showLine "Add a server first, with Servers..."
      exit deployNow
   end if

   -- what is sent is the file, so it is saved as it now is
   showLine "Saving" && getTargetStackName() & "..."
   try
      save stack getTargetStackName()
   catch tProblem
      showLine "The stack could not be saved."
      exit deployNow
   end try

   set the enabled of button "webDeploy" of me to false
   set the enabled of button "webSaveFolder" of me to false
   tellLibrary "hxtDeployLogTo", the long id of me
   if pFolder is empty then
      tellLibrary "hxtDeploy", tSettings
   else
      tellLibrary "hxtDeployBuild", tSettings, pFolder
   end if
   put the result into tProblem
   tellLibrary "hxtDeployLogTo", empty
   set the enabled of button "webDeploy" of me to true
   set the enabled of button "webSaveFolder" of me to true

   if tProblem is not empty then
      showLine tProblem
   else if pFolder is empty then
      showLine "Done: https://" & tSettings["domain"]
   else
      showLine "Built in" && pFolder
   end if
end deployNow

on hxtDeployLogLine pText
   showLine pText
end hxtDeployLogLine

private command showLine pText
   if there is no field "webLog" of me then exit showLine
   if char -1 of pText is not return then put return after pText
   put pText after field "webLog" of me
   set the vScroll of field "webLog" of me to 100000
end showLine
