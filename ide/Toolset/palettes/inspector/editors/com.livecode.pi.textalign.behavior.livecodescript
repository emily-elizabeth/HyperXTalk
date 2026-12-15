script "com.livecode.pi.textalign.behavior"
constant kEditorWidth = 120

on editorInitialize
   set the editorMinWidth of me to kEditorWidth
   set the editorMaxWidth of me to kEditorWidth
   
   // The editor stack has left, center and right: add full justification
   lock messages
   if "justify" is not among the items of the itemNames of widget 1 of me then
      set the itemCount of widget 1 of me to 4
      set the itemNames of widget 1 of me to "left,center,right,justify"
      set the itemLabels of widget 1 of me to "left,center,right,justify"
      set the itemIcons of widget 1 of me to "align left,align center,align right,align justify"
      set the hilitedItemIcons of widget 1 of me to "align left,align center,align right,align justify"
   end if
   unlock messages
end editorInitialize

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
   set the width of widget 1 of me to kEditorWidth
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
