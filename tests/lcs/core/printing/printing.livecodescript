script "CorePrinting"
/*
Copyright (C) 2018 LiveCode Ltd.

This file is part of LiveCode.

LiveCode is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

LiveCode is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with LiveCode.  If not see <http://www.gnu.org/licenses/>.  */

on TestPDFPrinter
   TestSkipIfNot "external", "revpdfprinter"
   
   local tFile, tStack
   put TestGetTestBuildFolder() & slash & "test.pdf" into tFile
   create stack
   put it into tStack
   open printing to pdf tFile
   print card 1 of tStack
   close printing
   TestAssert "print stack to pdf", there is a file tFile
end TestPDFPrinter

-- OXT-Beyond: the PDF printer draws a line, a rectangle, a rounded
-- rectangle and an oval, filled (a segment) and not (an arc), each through
-- a path it keeps for the next (MCPath's caches, path.cpp). Those paths are
-- made with malloc, and the engine deleted the ones it kept when it quit:
-- under ASan, every engine that had printed a shape ended with a report.
on TestPDFPrinterDrawsEveryShape
   TestSkipIfNot "external", "revpdfprinter"

   local tBlank, tFile, tStack, tStyle, tFilled, tBlankSize, tSize
   put TestGetTestBuildFolder() & slash & "test-shapes-blank.pdf" into tBlank
   put TestGetTestBuildFolder() & slash & "test-shapes.pdf" into tFile
   create stack
   put it into tStack
   set the defaultStack to the short name of tStack
   open printing to pdf tBlank
   print card 1 of tStack
   close printing

   repeat for each item tStyle in "line,rectangle,roundrect,oval"
      repeat for each item tFilled in "false,true"
         create graphic (tStyle && tFilled)
         set the style of it to tStyle
         set the filled of it to tFilled
         set the backgroundColor of it to "blue"
         set the lineSize of it to 2
         set the rect of it to 10 + the number of graphics * 40, 20, 40 + the number of graphics * 40, 60
         if tStyle is "line" then
            set the points of it to 10 + the number of graphics * 40, 20 & cr & 40 + the number of graphics * 40, 60
         end if
      end repeat
   end repeat
   set the arcAngle of graphic "oval false" to 270
   set the arcAngle of graphic "oval true" to 270
   open printing to pdf tFile
   print card 1 of tStack
   close printing

   TestAssert "the shapes printed to pdf", there is a file tFile
   put the number of bytes of URL ("binfile:" & tBlank) into tBlankSize
   put the number of bytes of URL ("binfile:" & tFile) into tSize
   TestDiagnostic "pdf of a blank card:" && tBlankSize && "bytes; with the shapes:" && tSize
   TestAssert "the pdf of the shapes draws more than a blank card", tSize > tBlankSize + 100
   delete file tBlank
   delete file tFile
   delete stack tStack
end TestPDFPrinterDrawsEveryShape

command _TestOpenPrintingBadDest
   local tFile
   put TestGetTestBuildFolder() & slash & "test" into tFile
   open printing to baddest tFile
end _TestOpenPrintingBadDest

on TestOpenPrintingBadDest
   TestAssertThrow "open printing to bad dest throws", \
      _TestOpenPrintingBadDest, the long id of me, \
      EE_PRINT_UNKNOWNDST
end TestOpenPrintingBadDest

-- The printerOutput is read and then set to "device" again, as a script
-- does after printing to a file. Reading it ended the engine (a C string
-- formatted with %@ in exec-printing.cpp), and setting it to "device"
-- threw: the parser went on to look for "file:" after taking "device".
on TestThePrinterOutputCanBeReadAndSetToDevice
   TestSkipIfNot "desktop"

   local tOutput
   put the printerOutput into tOutput
   TestAssert "the printerOutput can be read", tOutput is not empty
   set the printerOutput to "device"
   TestAssert "the printerOutput can be set to device", \
         the printerOutput is "device"
   set the printerOutput to tOutput
end TestThePrinterOutputCanBeReadAndSetToDevice

-- OXT-Beyond: the printer's settings that are text (the printerOutput's
-- file, the printTitle, the printCommand and the printFontTable) and its
-- printRanges, each set again. The engine freed the text with delete when
-- malloc had made it, and the ranges with delete when new[] had: harmless
-- with the allocators the engine runs on, so these results are the ones an
-- older engine gives, but an engine built with AddressSanitizer ended on
-- each (.github/workflows/asan.yml runs these tests on one every night).
on TestThePrinterSettingsCanBeSetAgain
   TestSkipIfNot "desktop"

   local tOutput, tTitle, tCommand, tFontTable, tRanges, tFolder
   put the printerOutput into tOutput
   put the printTitle into tTitle
   put the printCommand into tCommand
   put the printFontTable into tFontTable
   put the printRanges into tRanges
   put TestGetTestBuildFolder() into tFolder

   set the printerOutput to "file:" & tFolder & "/first.ps"
   set the printerOutput to "file:" & tFolder & "/second.ps"
   TestAssert "the printerOutput set last", the printerOutput is "file:" & tFolder & "/second.ps"
   set the printTitle to "One"
   set the printTitle to "Two"
   TestAssert "the printTitle set last", the printTitle is "Two"
   set the printCommand to "lpr"
   set the printCommand to "lp -d office"
   TestAssert "the printCommand set last", the printCommand is "lp -d office"
   set the printCommand to empty
   TestAssert "the printCommand emptied", the printCommand is empty
   set the printFontTable to "Helvetica Helvetica"
   set the printFontTable to "Times Times-Roman"
   TestAssert "the printFontTable set last", the printFontTable is "Times Times-Roman"
   set the printRanges to "1-2"
   set the printRanges to "3,5-6"
   TestAssert "the printRanges set last", the printRanges is "3,5-6"
   set the printRanges to "all"
   TestAssert "the printRanges back to all", the printRanges is "all"

   set the printerOutput to tOutput
   set the printTitle to tTitle
   set the printCommand to tCommand
   set the printFontTable to tFontTable
   set the printRanges to tRanges
   TestAssert "the printerOutput as it was", the printerOutput is tOutput
end TestThePrinterSettingsCanBeSetAgain
