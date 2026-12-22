script "revInspectorBehavior" with behavior "revPaletteBehavior"
constant kMaxLabelSize = 200

# The inspector data
local sDataA

# used by manualHeight
local sStackIsInFront

on setAsBehavior pTarget
   dispatch "setAsBehavior" to revIDEFrameBehavior() with the long id of this me
   set the behavior of pTarget to the long id of this me
end setAsBehavior

setProp inspectorData pDataA
   put pDataA into sDataA
   inspectorChanged
end inspectorData

getProp inspectorData
   return sDataA
end inspectorData

before openStack
   # Open all the editors
   local tEditorsFolder, tStackFiles
   set the itemdel to "/"
   put item 1 to -3 of the filename of this me & "/inspector/editors/" into tEditorsFolder	
   revIDEPushDefaultFolder tEditorsFolder
   set the itemdel to "."
   repeat for each line tFile in the files
      if char 1 of tFile is "." then next repeat
      
      if tStackfiles is empty then
         put item 1 to -2 of tFile &comma&tEditorsFolder&tFile into tStackFiles
      else
         put return & item 1 to -2 of tFile &comma& tEditorsFolder&tFile after tStackFiles
      end if
   end repeat
   set the stackfiles of me to tStackFiles
   revIDEPopDefaultFolder
   put true into sStackIsInFront
   
end openStack

on resizeInspector
   lock screen
   inspectorLayout
   unlock screen
end resizeInspector

constant kInspectorMinHeight = 200
constant kInspectorMinWidth = 220
on inspectorOpenEditor pEditor
   # Check if the stack is already open
   if there is a stack pEditor then exit inspectorOpenEditor
   
   # Find the file for the editor
   local tEditorStackPath, tEditorBehaviorPath
   put revIDEPaletteResourcePath("editors/" & pEditor & ".livecode", \
         the long id of stack "revInspector") into tEditorStackPath
   put revIDEPaletteResourcePath("editors/" & pEditor & ".behavior.livecodescript", \
         the long id of stack "revInspector") into tEditorBehaviorPath
   
   # open editor stack if it exists
   if there is not a file tEditorStackPath then 
      # check if an extension has provided its own editor
      # it is named <id>.editor.editorName
      local tId, tPath
      set the itemdelimiter to "."
      put item 1 to -3 of pEditor into tId
      put revIDEExtensionProperty(tId, "install_path") into tPath
      put tPath & "/editors/" & pEditor & ".livecode" into tEditorStackPath
      put tPath & "/editors/" & pEditor & ".behavior.livecodescript" into tEditorBehaviorPath
   end if
   
   if there is a file tEditorStackPath then 
      get the long id of stack tEditorStackPath
   end if
   if there is a file tEditorBehaviorPath then 
      get the long id of stack tEditorBehaviorPath
   end if
end inspectorOpenEditor

# Layout inspector
on inspectorLayout pForceHeight
   //put "layout inspector" & return after msg
   lock screen
   
   # Get the section of the PI we should be laying out
   local tSelectedGroup
   put inspectorSectionGet() into tSelectedGroup
   
   inspectorLayoutGroups sDataA[tSelectedGroup]["grouplist"], pForceHeight
   
   unlock screen
end inspectorLayout

private function inspectorCalculateLayout pGroupList, pLeft, pTop, pRowWidth, pSubsections, pCurSection, pExpandableExtra, @rCanExpand
   local tLeft, tTop
   put pLeft into tLeft
   put pTop into tTop
   
   local tMaxRowWidth, tInspectorHeight, tColumnNumber, tColumnTop, 
   local tCanExpand, tRowGroup, tThisCanExpand
   put 1 into tColumnNumber
   put 0 into tCanExpand
   repeat for each element tElement in pGroupList
      if pSubsections and tElement["subsection"] is not empty then
         # If we have a new subsection, create the subsection header
         if tElement["subsection"] is not pCurSection then
            lock messages
            set the width of group ("Subsection_" & tElement["subsection"]) of me to the formattedwidth of field tElement["subsection"] of group ("Subsection_" & tElement["subsection"]) of me
            set the width of field tElement["subsection"] of group ("Subsection_" & tElement["subsection"]) of me to the formattedwidth of field tElement["subsection"] of group ("Subsection_" & tElement["subsection"]) of me
            set the topleft of group ("Subsection_" & tElement["subsection"]) of me to tLeft,tTop
            unlock messages
            add (the formattedheight of field tElement["subsection"] of group ("Subsection_" & tElement["subsection"]) of me) to tTop
            put tElement["subsection"] into pCurSection
         end if
      end if
      
      if there is not a group tElement["label"] of group "inspector" of me then next repeat
      put the long id of group tElement["label"] of group "inspector" of me into tRowGroup
      
      # set the width and topleft of the editor
      lock messages
      set the topleft of tRowGroup to tLeft,tTop
      set the lockloc of tRowGroup to true
      set the width of tRowGroup to pRowWidth
      unlock messages
      
      # Tell the row to resize
      dispatch "rowResize" to tRowGroup
      
      local tEditorHeight
      # If the editor does not report its own height, use the formatted height
      # This tends to report slightly strange values, otherwise we could just use it
      # all the time.
      put the editorHeight of tRowGroup into tEditorHeight
      if not tEditorHeight > 0 then
         put the formattedheight of tRowGroup into tEditorHeight
      end if
      
      dispatch function "canExpandVertically" to tRowGroup
      put the result into tThisCanExpand
      if tThisCanExpand then
         add 1 to tCanExpand
         if pExpandableExtra > 0 then
            lock messages
            set the height of tRowGroup to tEditorHeight + pExpandableExtra
            unlock messages
            dispatch "rowResize" to tRowGroup
         end if
      end if
      
      # Get the margin, padding
      local tPadding, tMargin
      put the palettePadding of me into tPadding
      put the paletteMargin of me into tMargin
      lock messages
      add tEditorHeight + tPadding to tTop
      
      if pRowWidth > tMaxRowWidth then
         put pRowWidth into tMaxRowWidth
      end if
      if tTop > tInspectorHeight then
         put tTop into tInspectorHeight
      end if
      unlock messages
   end repeat
   
   local tHeightDiff
   put the height of me - 2* tMargin - tInspectorHeight into tHeightDiff
   if pExpandableExtra is 0 and tCanExpand > 0 and tHeightDiff > 0 then
      local tExpandableExtra, tDummy
      put tHeightDiff / tCanExpand into tExpandableExtra
      get inspectorCalculateLayout(pGroupList, pLeft, pTop, pRowWidth, pSubsections, pCurSection, tExpandableExtra, tDummy)
   end if
   
   put tCanExpand > 0 into rCanExpand
   return tInspectorHeight
end inspectorCalculateLayout

local sManualHeightOfStack, sNewHeight, sOldHeight
on inspectorLayoutGroups pGroupList, pForceHeight
   
   # store height of stack when manually resizing
   if pForceHeight is not true and the mouse is "down"  \
         and sNewHeight is not sOldHeight and the mouseStack is empty and sStackIsInFront then
      put the height of this stack into sManualHeightOfStack
   end if
   
   # reset sManualHeightOfStack to empty if inspector was closed
   if not the visible of me then
      put empty into sManualHeightOfStack
   end if
   
   lock screen
   # Get the margin, padding
   local tMargin, tPadding
   put the paletteMargin of me into tMargin
   put the palettePadding of me into tPadding
   
   # Get layout key points
   local tTop, tLeft, tContentRect
   put the contentRect of me into tContentRect
   put item 1 of tContentRect + tMargin into tLeft
   put tLeft into item 1 of tContentRect
   put item 2 of tContentRect + tMargin into tTop
   put tTop into item 2 of tContentRect
   
   # Docked layout: the object header takes the top of the pane, above the
   # rows, which scroll beneath it.
   if there is a group "objectHeader" of me then
      local tShowHeader, tHeaderHeight
      put inspectorHeaderWanted() into tShowHeader
      lock messages
      set the visible of group "objectHeader" of me to tShowHeader
      if tShowHeader then
         put the height of field "objectHeader" of group "objectHeader" of me into tHeaderHeight
         set the rect of group "objectHeader" of me to \
               tLeft, tTop, the width of me - tMargin, tTop + tHeaderHeight
         set the rect of field "objectHeader" of group "objectHeader" of me to \
               tLeft, tTop, the width of me - tMargin, tTop + tHeaderHeight
         add tHeaderHeight + tPadding to tTop
         put tTop into item 2 of tContentRect
      end if
      unlock messages
   end if
   
   # Loop through the editors and get the minimum width of the labels and editors
   # To work out an initial row width
   local tMinRowWidth, tMinEditorsWidth, tRowWidth, tMinLabelWidth, tRowGroup
   repeat for each element tElement in pGroupList
      if there is not a group tElement["label"] of group "inspector" of me then next repeat
      put the long id of group tElement["label"] of group "inspector" of me into tRowGroup
      local tEditorsReportedWidth, tLabelReportedWidth
      put the rowMinWidth of tRowGroup into tEditorsReportedWidth
      put the rowLabelWidth of tRowGroup into tLabelReportedWidth
      
      if tEditorsReportedWidth > tMinEditorsWidth then
         put tEditorsReportedWidth into tMinEditorsWidth
      end if
      if tLabelReportedWidth > tMinLabelWidth then
         put tLabelReportedWidth into tMinLabelWidth
      end if
   end repeat
   put tMinEditorsWidth + tMinLabelWidth  into tMinRowWidth 
   put tMinRowWidth into tRowWidth
   
   # Next, check the width of the stack as it stands.
   if the width of me - (tMargin * 2) > tRowWidth then
      put the width of me - (tMargin * 2) into tRowWidth
   end if
   
   # Don't let the inspector get any smaller than kInspectorMinWidth
   if tMinRowWidth + (tMargin * 2) < kInspectorMinWidth then
      put kInspectorMinWidth - (tMargin * 2) into tMinRowWidth
   end if
   
   # Get the stored width for the inspector to update calculated width. If stored width is larger,
   # used stored width as width of editor
   
   local tInspectorWidthWithMargins
   put tRowWidth + (tMargin  * 2) into tInspectorWidthWithMargins
   
   if there is a group "inspector" of me and \ 
         the vscrollbar of group "inspector" of me then
      subtract the scrollbarwidth of group "inspector" of me from tRowWidth
   end if
   
   local tSubsections, tCurSection, tNewSubsection
   # Check if this inspector wants to show subsections
   put the showSubSections of me into tSubsections
   
   local tInspectorHeight, tCanExpand
   put inspectorCalculateLayout(pGroupList, tLeft, tTop, tRowWidth, \ 
         tSubsections, tCurSection, 0, tCanExpand) into tInspectorHeight
   
   local tStackTop, tStackLeft
   put the top of me into tStackTop
   put the left of me into tStackLeft
   
   if there is a field "noObjects" of me then
      set the width of field "noObjects" of me to 1000
      put the formattedWidth of field "noObjects" of me into tMinRowWidth
      set the height of field "noObjects" of me to the formattedHeight of field "noObjects" of me
      set the width of field "noObjects" of me to the formattedWidth of field "noObjects" of me
      set the loc of field "noObjects" of me to the loc of this card
   end if
   
   lock messages
   
   if the minWidth of me < tMinRowWidth + (tMargin*2) then
      set the minWidth of me to tMinRowWidth + (tMargin*2)
   end if
   
   if the width of me < max(tInspectorWidthWithMargins, the minWidth of me) then
      set the width of me to max(tInspectorWidthWithMargins, the minWidth of me)
      layoutFrame
   end if
   
   local tStackHeight
   if tInspectorHeight is empty then
      if sManualHeightOfStack is not empty then
         put sManualHeightOfStack into tStackHeight
      else
         put kInspectorMinHeight into tStackHeight
      end if
   else
      put tInspectorHeight + tMargin into tStackHeight
   end if
   
   local tScreenRect, tNewStackHeight
   if revIDEDockIsOn() and revIDEDockManages(the short name of me) then
      # Docked layout: the inspector fills the pane it has been given.
      # Sizing itself to what it shows here, only for the docked layout
      # to stretch it back to the pane a moment later, made it flicker
      # in place as it first appeared.
      set the maxheight of me to 65535
   else
      if tCanExpand then
         set the maxheight of me to 65535
      else
         set the maxheight of me to tStackHeight
      end if
      
      -- Make stack smaller rather than go offscreen
      put revIDEStackScreenRect(the long id of me, true) into tScreenRect
      
      if sManualHeightOfStack is not empty then
         put min(sManualHeightOfStack, tStackHeight) into tNewStackHeight
         set the height of this stack to min(tNewStackHeight, item 4 of tScreenRect - tStackTop)
      else
         set the height of this stack to min(tStackHeight, item 4 of tScreenRect - tStackTop)
      end if
   end if
   set the left of me to tStackLeft
   set the top of me to tStackTop
   
   local tvScrollIsOn, tvScrollChanged
   put false into tvScrollChanged
   
   if there is a group "inspector" of me then
      put the vScrollbar of group "inspector" of me into tvScrollIsOn
      if the height of me < tStackHeight - tMargin then
         set the vscrollbar of group "inspector" of me to true
         if not tvScrollIsOn then
            put true into tvScrollChanged
         end if
      else
         set the vscrollbar of group "inspector" of me to false
         if tvScrollIsOn then 
            put true into tvScrollChanged
         end if
      end if

      set the rect of group "inspector" of me to \
            item 1 of tContentRect, \ 
            item 2 of tContentRect, \ 
            the right of this card of me, \
            the bottom of this card of me - tMargin
   end if
   unlock messages
   
   # adapt right size of controls to vScrollbar on and off
   if tvScrollChanged then resizeInspector
   
   unlock screen
end inspectorLayoutGroups

before resizeStack pNewWidth, pNewHeight, pOldWidth, pOldHeight
   put pNewHeight into sNewHeight
   put pOldHeight into sOldHeight
   pass resizeStack
end resizeStack

on resumeStack
   put true into sStackIsInFront
   pass resumeStack
end resumeStack

on suspendStack
   put false into sStackIsInFront
   pass suspendStack
end suspendStack

function getManualHeight
   return sManualHeightOfStack
end getManualHeight


local sSelectedSection, sSelectedSectionIndex
private on inspectorSectionSet pSection
   if sDataA is empty then
      put empty into sSelectedSection
      put 0 into sSelectedSectionIndex
      exit inspectorSectionSet
   end if
   
   local tIndex
   put inspectorSectionIndex(pSection) into tIndex
   
   if tIndex is 0 then
      # AL-2015-06-23: [[ Bug ]] If the selected section doesn't exist for the 
      # newly inspected object then use the default (first) section
      put sDataA[1]["label"] into pSection
      put 1 into tIndex
   end if
   
   if tIndex is not sSelectedSectionIndex or pSection is not sSelectedSection then
      put pSection into sSelectedSection
      put tIndex into sSelectedSectionIndex
      dispatch "hiliteFrameItem" to me with sSelectedSection
      dispatch "navSelected" to me with sSelectedSection
   end if
end inspectorSectionSet

private function inspectorSectionGet
   return sSelectedSectionIndex
end inspectorSectionGet

private function inspectorSectionIndex pSection
   repeat for each key tIndex in sDataA
      if sDataA[tIndex]["label"] is pSection then
         return tIndex
      end if
   end repeat
   
   return 0
end inspectorSectionIndex

function inspectorSectionGetName
   if sSelectedSection is not empty then 
      return sSelectedSection
   else
      return sDataA[1]["label"]
   end if
end inspectorSectionGetName

private function inspectorDontShowGroup pGroup
   repeat for each element tProperty in pGroup["proplist"]
      if tProperty["user_visible"] is true then
         return false
      end if
   end repeat
   return true
end inspectorDontShowGroup

# Generate inspector
private on inspectorGenerate
   if sSelectedSection is empty then
      inspectorSectionSet sDataA[1]["label"]
   else
      inspectorSectionSet sSelectedSection
   end if
   
   local tPropertyData
   put sDataA[sSelectedSectionIndex] into tPropertyData
   
   if tPropertyData is empty then
      inspectorNoObject
   else
      inspectorGenerateGroups tPropertyData["grouplist"]
      if sSelectedSectionIndex is 1 then
         inspectorHeaderGenerate
      end if
   end if
end inspectorGenerate

# Docked layout: a docked inspector has no title bar, which is where a
# floating one says what it is showing (the kind of object, its name and its
# id). So the first section (Basic) starts with a line that says the same.
# It is made with the rows and shown by the layout only while the inspector
# is docked, so docking and detaching the pane need no rebuild.
private command inspectorHeaderGenerate
   lock messages
   set the visible of the templateGroup to false
   create group "objectHeader"
   set the lockLoc of it to true
   set the margins of it to 0
   create field "objectHeader" in group "objectHeader"
   set the opaque of it to false
   set the showBorder of it to false
   set the showFocusBorder of it to false
   set the threeD of it to false
   set the lockText of it to true
   set the traversalOn of it to false
   set the dontWrap of it to true
   set the themeClass of it to "label"
   set the textAlign of it to "left"
   set the textStyle of it to "bold"
   set the textSize of it to 11
   set the height of it to 20
   reset the templateGroup
   unlock messages
   inspectorHeaderUpdate
end inspectorHeaderGenerate

private function inspectorHeaderWanted
   if not revIDEDockIsOn() then return false
   if not revIDEDockManages(the short name of me) then return false
   # A further, locked inspector floats with its title bar
   return "title" is not among the items of the decorations of me \
         and the decorations of me is not "default"
end inspectorHeaderWanted

# Sent by the inspector when it has set its title
on inspectorHeaderUpdate
   if there is not a field "objectHeader" of me then exit inspectorHeaderUpdate
   lock messages
   set the text of field "objectHeader" of me to the title of me
   # The pane may be too narrow for a long name
   set the toolTip of field "objectHeader" of me to the title of me
   unlock messages
end inspectorHeaderUpdate

on tabKey
   if the controlKey is down then
      if sDataA[sSelectedSectionIndex+1] is an array then
         inspectorSectionChanged sDataA[sSelectedSectionIndex+1]["label"]
      else
         inspectorSectionChanged sDataA[1]["label"]
      end if
   else
      pass tabKey
   end if
end tabKey

private command inspectorNoObject
   create group "noObjects"
   create field "noObjects" in group "noObjects"
   set the text of it to "No object selected"
   set the opaque of it to false
   set the showborder of it to false 
   set the textSize of it to 24
   set the textAlign of it to "center"
   set the themeClass of it to "label"
   set the lockText of it to true
   set the traversalOn of it to false
end inspectorNoObject

on inspectorGenerateGroups pGroupList
   lock screen
   set the margins of the templategroup to 0
   set the visible of the templategroup to false
   
   set the traversalon of the templatefield to false
   set the threed of the templatefield to false
   set the showborder of the templatefield to false
   set the showfocusborder of the templatefield to false
   set the textalign of the templatefield to right
   set the opaque of the templatefield to false
   set the height of the templatefield to 22
   set the locktext of the templatefield to true
   set the width of the templatefield to kMaxLabelSize
   
   lock messages
   if there is not a group "template" then
      local tBehavior
      put the long ID of stack revIDEPaletteResourcePath( \
            "behaviors/revinspectorgroupbehavior.livecodescript", \ 
            the long ID of stack "revInspector") into tBehavior
      create group "template"
      set the behavior of it to tBehavior
      create field "rowlabel" in group "template"
      set the topleft of field "rowlabel" of group "template" to the topleft of group "template"
   end if
   
   if there is not a group "inspector" then
      create group "inspector"
      set the rect of it to the rect of this card of me
   end if
   unlock messages
   
   local tSubsections
   put the showSubSections of me into tSubsections
   
   local tElement
   repeat with x = 1 to the number of elements in pGroupList
      put pGroupList[x] into tElement
      if tElement["label"] is empty then next repeat
      
      # If none of the properties is user visible then skip the group
      if inspectorDontShowGroup(tElement) then
         next repeat
      end if
      
      if tSubsections and tElement["subsection"] is not empty then
         if there is not a group ("Subsection_" & tElement["subsection"]) of me then
            create group "Subsection_" & tElement["subsection"]
            show it
            create field tElement["subsection"] in it
            set the text of it to tElement["subsection"]
            set the textstyle["bold"] of it to true
            set the textstyle["underline"] of it to true
         end if
      end if
      
      lock messages
      local tRowGroup
      copy group "template" to group "inspector" of me
      set the name of it to tElement["label"]
      put the long id of group tElement["label"] of group "inspector" of me into tRowGroup
      show tRowGroup
      unlock messages
      set the rowShowLabel of tRowGroup to true
      
      local tName
      put the short name of tRowGroup into tName
      if exists(tRowGroup) then
         local tPropList, tProperty
         repeat with y = 1 to the number of elements in tElement["proplist"]
            put tElement["proplist"][y] into tProperty
            if tProperty["user_visible"] is false then next repeat
            dispatch "propertyRegister" to tRowGroup with tProperty
            
            # Build the list of properties to display in the tooltip for the row
            if tPropList is empty then
               put tProperty["property_name"] into tPropList
            else
               put return & tProperty["property_name"] after tPropList
            end if
         end repeat
         
         # Set the tooltip and label for the row according to 'language names' pref
         global gRevLanguageNames
         local tTooltip, tLabel
         if gRevLanguageNames then
            put tPropList into tLabel
            put tElement["label"] into tTooltip
         else
            put tPropList into tTooltip
            put tElement["label"] into tLabel
         end if
         
         set the rowTooltip of tRowGroup to tTooltip
         if tElement["label"] is not tElement["subsection"] then
            set the rowLabel of tRowGroup to tLabel
         end if
      end if
      put empty into tPropList
   end repeat
   reset the templatefield
   reset the templategroup
   show group "inspector"
   unlock screen
end inspectorGenerateGroups

private on inspectorNavigationGenerate
   lock screen
   # Clear the current frame data
   clearFrameData
   
   # Add all the navigation elements
   repeat with x = 1 to the number of elements in sDataA
      local tSection
      put sDataA[x] into tSection
      
      local tIcon
      dispatch function "inspectorSectionIcon" to me with tSection["label"]
      put the result into tIcon
      addFrameItem tSection["label"],"header", "navigation", tSection["label"], tIcon, tIcon, "inspectorSectionChanged", the long id of me, tSection["label"]
   end repeat
   
   dispatch "inspectorAddActions" to me
   unlock screen
end inspectorNavigationGenerate

on inspectorChanged
   lock screen
   # Clear any transient text field
   revIDEDismissTransient
   
   # Clear the current inspector
   inspectorClear
   
   # Generate the frame
   inspectorNavigationGenerate
   generateFrame
   
   # Generate the controls for group
   inspectorGenerate
   
   # Set values for all editors
   inspectorFill
   
   # Layout
   inspectorLayout true
   
   # Deal with any popup the editors just deleted left open
   inspectorPopupsReconcile
   
   unlock screen
end inspectorChanged

# An editor's popup (the settings of a graphic effect, say) can outlive its
# editor when the inspector is rebuilt for another object. Hand each such
# popup of this inspector to the new editor of the same property, so that it
# goes on to show and change the newly inspected object, or close it if the
# rebuilt inspector has no such editor.
private command inspectorPopupsReconcile
   local tStack, tTarget, tProperty, tAdopted, tRow, tRowID
   repeat for each line tStack in the openStacks
      if not (tStack begins with "revPropertyPopup ") then next repeat
      put the editorTarget of stack tStack into tTarget
      if tTarget is empty or exists(tTarget) then next repeat
      if not (tTarget ends with ("of" && the name of me)) then next repeat
      
      put word 2 to -1 of tStack into tProperty
      put false into tAdopted
      if there is a group "inspector" of me then
         repeat with tRow = 1 to the number of groups of group "inspector" of me
            put the long id of group tRow of group "inspector" of me into tRowID
            if there is a group tProperty of tRowID then
               dispatch "editorAdoptPopup" to group tProperty of tRowID
               if it is "handled" then
                  put true into tAdopted
                  exit repeat
               end if
            end if
         end repeat
      end if
      if not tAdopted then
         delete stack tStack
      end if
   end repeat
end inspectorPopupsReconcile

# Sent when the user changes the section
on inspectorSectionChanged pSection
   # Check if the section is different
   if inspectorSectionGetName() is pSection then exit inspectorSectionChanged
   
   # Update an editor in case it has changed
   updateFocusedEditor
   
   # Set the section
   inspectorSectionSet pSection
   
   inspectorChanged
end inspectorSectionChanged

on updateFocusedEditor
   if revIDEStackOfObject(the focusedObject) is the long name of me then
      # Ensure that if the text of a field was changed, the value is set when changing sections
      # Using focus on nothing makes sure the correct message is sent (closeField / exitField)
      focus on nothing
   end if
end updateFocusedEditor

# The values the editors were last filled with
local sFilledDataA

# With pOnlyIfChanged the editors are left alone when none of the values on
# show has changed. The inspector is told of every change to the object it
# shows, including ones it does not display, such as the scroll of a field
# while it is being scrolled: refilling for those stalls the IDE.
on inspectorFill pOnlyIfChanged
   local tProperties
   put the displayData of me into tProperties
   if pOnlyIfChanged is true and tProperties is sFilledDataA then
      exit inspectorFill
   end if
   put tProperties into sFilledDataA
   
   lock screen
   
   # Store the selected chunk if:
   # 1) There is a focused object
   # 2) The focused object is on the inspector stack
   
   local tSelectedChunk
   if the focusedobject is not empty then
      if revIDEStackOfObject(the focusedobject) is the long name of me then
         if the selectedfield is not empty and not the listBehavior of the selectedField then
            put the selectedfield && "of stack" && quote & the short name of me & quote into tSelectedChunk
         end if
      end if
   end if
   
   inspectorFillGroups tProperties
   
   # Restore the selected chunk if it exists
   if tSelectedChunk is not empty and exists(tSelectedChunk) then
      lock messages
      select char 1 to -1 of tSelectedChunk
      unlock messages
   end if
   
   unlock screen
end inspectorFill

on inspectorFillGroups pGroupData
   local tRow
   repeat for each key tRow in pGroupData
      if there is a group tRow of group "inspector" of me then
         set the rowData of group tRow of group "inspector" of me to pGroupData[tRow]
      end if
   end repeat
end inspectorFillGroups

on inspectorClear
   if the number of groups of card 1 of me is 0 then
      exit inspectorClear
   end if
   
   lock screen
   lock messages
   repeat while the number of groups of card 1 of me is not 1
      if the short name of group 2 of me is "background" then
         delete group 1 of card 1 of me
      else
         dispatch "rowFinalize" to group 2 of card 1 of me
         # The rows are inside the scrolling "inspector" group, so they
         # have to be finalized too: that is what closes an editor's popup
         # (the graphic effect panel, say) before its editor is deleted.
         local tRow
         repeat with tRow = 1 to the number of groups of group 2 of card 1 of me
            dispatch "rowFinalize" to group tRow of group 2 of card 1 of me
         end repeat
         delete group 2 of card 1 of me
      end if
   end repeat
   
   rowLabelWidthSet 0
   unlock messages
   unlock screen
end inspectorClear

#####################
#### PROPERTIES #####
#####################

# Whether or not we display labels or 
on inspectorLabelTypeSet pType
   # Check if the value has changed
   
   # Repeat through the rows and set the label to the right value
   
   # Layout to adjust the width of the labels
end inspectorLabelTypeSet

function inspectorLabelTypeGet 
   # Return the label type
end inspectorLabelTypeGet

local sRowLabelWidth
function rowlabelWidth
   if sRowLabelWidth <= 0 then
      put rowLabelWidthCalculate() into sRowLabelWidth
   end if
   return sRowLabelWidth
end rowlabelWidth

on rowLabelWidthSet pValue
   put pValue into sRowLabelWidth
end rowLabelWidthSet

private function rowLabelWidthCalculate
   local tMaxWidth, tLabelWidth, tChildren
   put 0 into tMaxWidth
   
   put the childControlNames of group "inspector" of me into tChildren
   repeat for each line tControl in tChildren
      if there is a field "rowlabel" of group tControl of group "inspector" of me then
         put the rowLabelWidth of group tControl of group "inspector" of me into tLabelWidth
      end if
      if tLabelWidth > tMaxWidth then
         put tLabelWidth into tMaxWidth
      end if
   end repeat
   return tMaxWidth
end rowLabelWidthCalculate

# Allow text to be styled from the menubar if the editor allows it
on ideStyleTextRequest pWhich, pValue, pSelectedChunk, pSelectedObject
   if word 1 of pSelectedObject is "field" and the owner of pSelectedObject is not empty then
      local tOwner
      put the long id of the owner of pSelectedObject into tOwner
      if the short name of tOwner is "styledText" then
         ideStyleText pSelectedChunk, pSelectedObject, true, pWhich, pValue
         dispatch "valueChanged" to tOwner
      end if
   end if
end ideStyleTextRequest

// HXT dark mode: recolour the property inspector when the OS appearance
// changes. The engine sends this to the current card of every open stack.
on systemAppearanceChanged pMode, pWindowColor, pTextColor
   local tBgColor, tFgColor
   -- Prefer the colours the engine passed with the message; fall back to the
   -- appearance-aware IDE colours (pWindowColor/pTextColor are empty on
   -- platforms without a native implementation).
   put revIDEColor("palette_background") into tBgColor
   if pWindowColor is a color then put pWindowColor into tBgColor
   put pTextColor into tFgColor
   if tFgColor is not a color then put the systemTextColor into tFgColor
   if tFgColor is not a color then put revIDEColor("text_1") into tFgColor

   -- An IDE theme for the current appearance wins over the system's colours
   -- (revIDEWindowColor gives the theme's colour, or the system's if none).
   -- The engine sends this message with the system's window colour, so
   -- without this a live light/dark switch put the inspector back in the
   -- plain system colour while the other palettes kept the theme.
   local tThemeColor
   try
      put revIDEWindowColor("background") into tThemeColor
      if tThemeColor is a color then put tThemeColor into tBgColor
      put revIDEWindowColor("text") into tThemeColor
      if tThemeColor is a color then put tThemeColor into tFgColor
   end try

   revIDESetPreference "cInspectorBackgroundColor", tBgColor
   set the backgroundColor of this stack to tBgColor
   set the backgroundColor of this card to tBgColor
   set the foregroundColor of this stack to tFgColor
   
   -- Let revPaletteBehavior recolour the frame widgets (icons) as well.
   pass systemAppearanceChanged
end systemAppearanceChanged
