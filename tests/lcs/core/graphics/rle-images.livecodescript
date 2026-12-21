script "CoreGraphicsRLEImages"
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

-- Images the engine keeps RLE-compressed (engine/src/irle.cpp): with the
-- paintCompression "rle", its default, an image of no partial
-- transparency is kept so when a script sets its pixels. In the Linux
-- build, valgrind's memcheck runs these again (tools/ci/memcheck_tests.py),
-- where a read past one of the compressor's buffers fails the test.

-- 4 bytes a pixel, as the imageData has it: 255, then red, green and blue
private function _Pixels pCount, pRed, pGreen, pBlue
   local tPixel, tPixels
   put numToByte(255) & numToByte(pRed) & numToByte(pGreen) & numToByte(pBlue) into tPixel
   repeat pCount times
      put tPixel after tPixels
   end repeat
   return tPixels
end _Pixels

on TestRLEImageEndingInALoneByteKeepsItsPixels
   -- A row of 24 red pixels and 8 blue: the compressor keeps a row of bits
   -- for each colour, and blue's ends in a byte that stands alone. The
   -- compressor compared that byte with the one after it, which for the
   -- last colour was past the end of its buffer (OXT-Beyond 0.2.8-dp.4:
   -- memcheck reports a read of 1 byte there); the buffers have a byte
   -- more for it now. The pixels were and are kept as set.
   local tCompression, tPixels
   put the paintCompression into tCompression
   set the paintCompression to "rle"
   create image "rle"
   set the width of image "rle" to 32
   set the height of image "rle" to 1
   put _Pixels(24, 255, 0, 0) & _Pixels(8, 0, 0, 255) into tPixels
   set the imageData of image "rle" to tPixels
   TestAssert "the pixels are kept as set", the imageData of image "rle" is tPixels
   delete image "rle"
   set the paintCompression to tCompression
end TestRLEImageEndingInALoneByteKeepsItsPixels
