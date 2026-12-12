script "CoreGraphicsDamagedImages"
/*
Copyright (C) 2026 OXT-Beyond contributors.

This file is part of OXT-Beyond.

OXT-Beyond is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

OXT-Beyond is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
for more details.

You should have received a copy of the GNU General Public License
along with OXT-Beyond.  If not see <http://www.gnu.org/licenses/>.  */

-- Damaged pictures (lcs-input-files/damaged-images, made by
-- make-damaged.py there, whose README says what each did before): the
-- damage the file import fuzzer found (tools/ci/fuzz_import.py), mostly
-- pictures cut short. Most of them crashed or hung OXT-Beyond 0.2.8-dp.4,
-- so such a test failed by the engine ending or by the test runner's time
-- limit, before any assertion. The assertions hold what the engine gives
-- now, which for every file that did not crash is what it gave before. In
-- the Linux build, valgrind's memcheck runs some again
-- (tools/ci/memcheck_tests.py), where a read or write past a reader's
-- buffer fails the test even when nothing crashes.

-- What an image makes of one of the files: "not taken" when the image keeps
-- no data (as for any data the engine cannot read); "refused" and the size
-- when it keeps the data but its pixels cannot be had (as for any JPEG the
-- engine cannot decode: the imageData throws); else the size and the
-- colours of the first four pixels
private function _Outcome pFile
   local tName, tData, tOut, tPixel
   put "damaged-" & pFile into tName
   create image tName
   set the text of image tName to url ("binfile:" & TestGetInputFile("damaged-images/" & pFile))
   if the text of image tName is empty then
      delete image tName
      return "not taken"
   end if
   put the width of image tName & "x" & the height of image tName into tOut
   try
      put the imageData of image tName into tData
   catch tError
      delete image tName
      return "refused" && tOut
   end try
   delete image tName
   repeat with tPixel = 0 to min(3, (the number of bytes of tData div 4) - 1)
      put space & byteToNum(byte (tPixel * 4 + 2) of tData) & "," & byteToNum(byte (tPixel * 4 + 3) of tData) \
            & "," & byteToNum(byte (tPixel * 4 + 4) of tData) after tOut
   end repeat
   return tOut
end _Outcome

on TestJPEGEndingInATableIsRefused
   -- it crashed: the reader read on past the end of its buffer
   local tOutcome
   put _Outcome("ends-in-a-table.jpg") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "a JPEG that ends in its header is refused", word 1 of tOutcome is "refused"
end TestJPEGEndingInATableIsRefused

on TestJPEGEndingInItsProfileIsRefused
   -- it hung, for the same reason
   local tOutcome
   put _Outcome("ends-in-its-profile.jpg") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "a JPEG that ends in its colour profile is refused", word 1 of tOutcome is "refused"
end TestJPEGEndingInItsProfileIsRefused

on TestJPEGEndingInItsPixelsIsRefusedAsBefore
   local tOutcome
   put _Outcome("ends-in-its-pixels.jpg") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "a JPEG cut in its pixels: its size is read and its pixels are not, as before", \
         tOutcome is "refused 64x16"
end TestJPEGEndingInItsPixelsIsRefusedAsBefore

on TestLongJPEGEndingInItsPixelsIsRefused
   -- the reader decoded its buffer again and read past its end
   local tOutcome
   put _Outcome("long-ends-in-its-pixels.jpg") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "a long JPEG cut in its pixels is refused as a short one is", tOutcome is "refused 160x160"
end TestLongJPEGEndingInItsPixelsIsRefused

on TestBMPWithTooManyColoursIsNotTaken
   -- it hung: finding the depth for 4294902015 colours never ended
   local tOutcome
   put _Outcome("too-many-colours.bmp") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "a BMP that says it has more than 65536 colours is not taken", tOutcome is "not taken"
end TestBMPWithTooManyColoursIsNotTaken

on TestBMPWithMoreColoursThanItsPixelsUseStillLoads
   -- 300 colours, more than 8 bits a pixel can use, read as before
   local tOutcome
   put _Outcome("300-colours.bmp") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "a BMP with 300 colours loads, with its first four", \
         tOutcome is "2x2 200,10,20 30,180,40 50,60,170 250,250,5"
end TestBMPWithMoreColoursThanItsPixelsUseStillLoads

on TestXBMEndingEarlyIsNotTaken
   -- it crashed: at the end of the file the line reader wrote its end
   -- 4 GiB past its buffer
   local tOutcome
   put _Outcome("ends-early.xbm") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "an XBM that ends before its pixels is not taken", tOutcome is "not taken"
end TestXBMEndingEarlyIsNotTaken

on TestXPMEndingEarlyIsNotTaken
   -- it crashed, for the same reason
   local tOutcome
   put _Outcome("ends-early.xpm") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "an XPM that ends before its colours is not taken", tOutcome is "not taken"
end TestXPMEndingEarlyIsNotTaken

on TestRLEBMPWithoutColourTableHasNoColours
   -- it crashed: its colours were looked up in a table that was not there
   local tOutcome
   put _Outcome("rle-without-colours.bmp") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "an RLE BMP with no colour table loads with no colours", \
         tOutcome is "2x2 0,0,0 0,0,0 0,0,0 0,0,0"
end TestRLEBMPWithoutColourTableHasNoColours

on TestBMPPixelsPastItsColoursAreNone
   -- two colours, and pixels of 5 and 200: they were read from past the
   -- end of a table of two (what lay there was 0 in the runs tried, which
   -- is what they are now)
   local tOutcome
   put _Outcome("pixels-past-its-colours.bmp") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "pixels that name no colour of a BMP are 0", tOutcome is "2x2 255,0,0 0,0,255 0,0,0 0,0,0"
end TestBMPPixelsPastItsColoursAreNone

on TestVeryWideBMPLoads
   -- it crashed: the engine keeps such a picture RLE-compressed (the
   -- paintCompression, "rle" unless a script sets it), and the compressor
   -- took each colour's rows of 65,540 bytes for rows of 4, copying them
   -- past the end of its buffer. Its width is what a width over 65,535 has
   -- always been in an image, the remainder of it over 65,536 (the
   -- engine's rectangles are 16 bits), and its few coloured pixels are
   -- lost in that
   local tCompression, tOutcome
   put the paintCompression into tCompression
   set the paintCompression to "rle"
   put _Outcome("very-wide.bmp") into tOutcome
   set the paintCompression to tCompression
   TestDiagnostic tOutcome
   TestAssert "a BMP 524,292 pixels wide loads", tOutcome is "4x2 0,0,0 0,0,0 0,0,0 0,0,0"
end TestVeryWideBMPLoads

on TestVeryTallBMPIsNotTaken
   -- it crashed: the compressor keeps a picture of 8 colours or fewer as a
   -- plane of bits for each colour (and one for transparency), and this
   -- one's 9 planes, 1 pixel wide and 120 million high, are more than 4 GB
   -- between them. The size of the planes wrapped round to 25 MB, which the
   -- planes were then written far past. Planes of more than 4 GB are refused
   -- now, as a bitmap of more than 4 GB always was, and the image does not
   -- take the picture, as with any data the engine cannot keep
   local tCompression, tOutcome
   put the paintCompression into tCompression
   set the paintCompression to "rle"
   put _Outcome("very-tall.bmp") into tOutcome
   set the paintCompression to tCompression
   TestDiagnostic tOutcome
   TestAssert "a BMP 120 million pixels high is not taken", tOutcome is "not taken"
end TestVeryTallBMPIsNotTaken

on TestGIFWithItsLastBlockTooLongIsRefused
   -- it hung: at the end of the file the GIF reader was told it had read
   -- what it asked for, so it read the same 16 bytes of nothing for ever
   local tOutcome
   put _Outcome("last-block-too-long.gif") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "a GIF whose last block runs past its end is refused", word 1 of tOutcome is "refused"
end TestGIFWithItsLastBlockTooLongIsRefused

on TestGIFEndingInAnExtensionIsRefused
   -- it crashed or hung: what the reader's buffers held before was taken
   -- for the extension
   local tOutcome
   put _Outcome("ends-in-an-extension.gif") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "a GIF that ends at an extension is refused", word 1 of tOutcome is "refused"
end TestGIFEndingInAnExtensionIsRefused

on TestGIFEndingAfterItsPixelsIsRefusedAsBefore
   local tOutcome
   put _Outcome("ends-after-its-pixels.gif") into tOutcome
   TestDiagnostic tOutcome
   TestAssert "a GIF cut after its pixels is refused, as before", word 1 of tOutcome is "refused"
end TestGIFEndingAfterItsPixelsIsRefusedAsBefore
