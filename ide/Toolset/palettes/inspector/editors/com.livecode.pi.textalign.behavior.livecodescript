script "com.livecode.pi.textalign.behavior"
// This editor serves the textAlign (left, center, right, justify) and the
// verticalTextAlign (top, center, bottom). The editor stack has three
// segments, which are set up here for the property being edited.
local sEditorWidth

on editorInitialize
   local tExtent
   lock messages
   put item 1 of the itemMinExtents of widget 1 of me into tExtent
   if the short name of me is "verticalTextAlign" then
      ensureVerticalAlignIcons
      set the itemNames of widget 1 of me to "top,center,bottom"
      set the itemLabels of widget 1 of me to "top,center,bottom"
      set the itemIcons of widget 1 of me to "text valign top,text valign center,text valign bottom"
      set the hilitedItemIcons of widget 1 of me to "text valign top,text valign center,text valign bottom"
      put 3 * tExtent into sEditorWidth
   else
      if "justify" is not among the items of the itemNames of widget 1 of me then
         set the itemCount of widget 1 of me to 4
         // A new segment gets the widget's default minimum width, which is
         // wider than the others: make all four the same
         set the itemMinExtents of widget 1 of me to tExtent, tExtent, tExtent, tExtent
         set the itemNames of widget 1 of me to "left,center,right,justify"
         set the itemLabels of widget 1 of me to "left,center,right,justify"
         set the itemIcons of widget 1 of me to "align left,align center,align right,align justify"
         set the hilitedItemIcons of widget 1 of me to "align left,align center,align right,align justify"
      end if
      put 4 * tExtent into sEditorWidth
   end if
   unlock messages
   
   set the editorMinWidth of me to sEditorWidth
   set the editorMaxWidth of me to sEditorWidth
end editorInitialize

// The icon library has no icons for vertical text alignment, so add three in
// the style of its "align" icons: two lines of text at the top, middle or
// bottom of the icon.
private command ensureVerticalAlignIcons
   if "text valign top" is among the lines of iconNames() then exit ensureVerticalAlignIcons
   
   // An icon is scaled to fit the bounds of its path, so two empty corner
   // points keep the full height and leave the lines where they belong.
   local tCorners
   put "M0 0L0 0ZM1792 1408L1792 1408Z" into tCorners
   addIcon "text valign top", tCorners & textLinesPath(0), empty
   addIcon "text valign center", tCorners & textLinesPath(432), empty
   addIcon "text valign bottom", tCorners & textLinesPath(864), empty
end ensureVerticalAlignIcons

private function textLinesPath pTop
   return rectPath(192, pTop, 1600, pTop + 224) & rectPath(192, pTop + 320, 1216, pTop + 544)
end textLinesPath

private function rectPath pLeft, pTop, pRight, pBottom
   return "M" & pLeft && pTop & "L" & pRight && pTop & "L" & pRight && pBottom & "L" & pLeft && pBottom & "Z"
end rectPath

on editorUpdate
   lock screen
   local tValue, tEffective, tEnabled, tConflicted
   put the editorValue of me into tValue
   put the editorEnabled of me into tEnabled
   put the editorEffective of me into tEffective
   put the editorConflicted of me into tConflicted
   lock messages
   if tConflicted then
      set the hilitedItemNames of widget 1 of me to empty
   else
      set the hilitedItemNames of widget 1 of me to tValue
   end if
   unlock messages
   unlock screen
end editorUpdate

on editorResize
   lock screen
   lock messages
   set the height of widget 1 of me to 21
   set the width of widget 1 of me to sEditorWidth
   set the left of widget 1 of me to the left of me
   set the top of widget 1 of me to the top of me
   unlock messages
   unlock screen
end editorResize

on hiliteChanged
   valueChanged
end hiliteChanged

on valueChanged
   local tNames, tValue
   put the hilitedItemNames of widget 1 of me into tNames
   if the editorValue of me is not tNames then
      set the editorValue of me to tNames
   end if
   updateProperty
end valueChanged
