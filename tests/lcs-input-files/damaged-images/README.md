# Damaged pictures

Input for `tests/lcs/core/graphics/damaged-images.livecodescript`. The file
import fuzzer (`tools/ci/fuzz_import.py`, December 2026) found the faults
these hold: its cases were mostly pictures cut short, and these are the
same damage made on purpose, by [`make-damaged.py`](make-damaged.py), so
that the tests say what each file is. The short JPEGs are the first bytes
of the test pictures in the folder above, and the GIFs are `../tiny.gif`
cut or changed; the long JPEG, the BMPs, the XBM and the XPM are written by
the script.

| File | What it is | What OXT-Beyond 0.2.8-dp.4 did with it |
| --- | --- | --- |
| `ends-in-a-table.jpg` | the first 93 bytes of `../tiny.jpg`: it ends in its first quantisation table | crashed (signal 11): given nothing more at the end of the file, the JPEG reader read its 4096-byte buffer again from the start and went on past its end |
| `ends-in-its-profile.jpg` | the first 101 bytes of `../colour/srgb.jpg`: it ends in its colour profile | hung, for the same reason |
| `ends-in-its-pixels.jpg` | the first 655 bytes of `../colour/untagged.jpg`: half of its compressed pixels | not read: the buffer, read again, started with the file's own start marker, and the reader stopped at a second one. The size was read, the pixels were not (`the imageData` failed) |
| `long-ends-in-its-pixels.jpg` | the first 8192 bytes of a 160 x 160 JPEG: it ends in its pixels after two full blocks of 4096 bytes | decoded the buffer again (the middle of its pixels) and read on past its end, which AddressSanitizer reports; what stray memory held decided the rest, mostly an error, as for the short one |
| `too-many-colours.bmp` | a 2 x 2 BMP of 8 bits a pixel whose header says it has 4294902015 colours | hung: finding the depth for that many colours never ended |
| `300-colours.bmp` | a 2 x 2 BMP of 8 bits a pixel with 300 colours in its table, more than its pixels can use, but readable | loaded |
| `pixels-past-its-colours.bmp` | a 2 x 2 BMP of 8 bits a pixel with two colours, and two pixels (5 and 200) that name neither | loaded, reading those two from past the end of its colour table of two (valgrind reports it; what lay there was 0) |
| `rle-without-colours.bmp` | a 2 x 2 RLE8 BMP whose header says 12 bits a pixel, so it has no colour table, and two colours | crashed: its pixels' colours were looked up in the table that was not there |
| `very-wide.bmp` | a whole RLE8 BMP of two colours, 524,292 pixels wide and 2 high: a run of 2 blue and one of 3 red | crashed: the engine keeps it RLE-compressed (the default `paintCompression`), and the compressor kept the length of each colour's rows of bits, 65,540 bytes, in 16 bits, so it copied them into a buffer made for rows of 4 |
| `very-tall.bmp` | a whole RLE8 BMP of eight colours, 1 pixel wide and 120,000,000 high: a pixel of each colour in its bottom 8 rows, and the rest not set | crashed (signal 11): the engine keeps it as a plane of bits for each colour and one for transparency, 9 of 480,000,000 bytes, and the compressor's 32-bit size for them wrapped round to 25 MB, so it wrote the planes far past the end of that |
| `last-block-too-long.gif` | `../tiny.gif` with the length of its pixels' last block (0, the end of them) made 16, though 1 byte follows | hung: at the end of the file the GIF reader was told it had what it asked for, and read the same 16 bytes of nothing for ever |
| `ends-in-an-extension.gif` | the first 20 bytes of `../tiny.gif`: it ends where its first extension starts | crashed or hung: what the reader's buffers held before was taken for the extension |
| `ends-after-its-pixels.gif` | `../tiny.gif` without its last 2 bytes: its pixels' blocks are whole, but the empty block after them and the GIF's end are missing | not read: the size was not known and `the imageData` failed |
| `ends-early.xbm` | an XBM that ends after the first of its pixel bytes | crashed: at the end of the file, the line reader of XBM and XPM wrote the end of its line 4 GiB past its buffer |
| `ends-early.xpm` | an XPM that ends after its first line of C | crashed (signal 7), for the same reason |

Since the fixes (`engine/src/ijpg.cpp`, `ibmp.cpp`, `mcio.cpp`, `irle.cpp`
and `igif.cpp`), a JPEG that
ends early is not read, as the short one cut in its pixels was not: the
reader stops with an error at the end of the file. Cut in its header, it is
then refused as a JPEG with a damaged header always was (the image keeps
the data, its size is not known, and `the imageData` fails); cut in its
pixels, it gives what the short one gave before. A BMP with more than 65536
colours is not read (the image does not take it, as with any data the
engine cannot read), and nor is an XBM or XPM that ends early. A BMP's
colour table is as long as its pixels can index, its colours past the ones
the file gives 0; an RLE BMP with no colour table has no colours, and the
pixels an RLE BMP does not set are 0 (they were whatever the new bitmap's
memory held). `300-colours.bmp` loads as before. `very-wide.bmp` loads; its
width is 4, as an image's width over 65,535 has always been the rest of it
over 65,536. `very-tall.bmp` is not taken: planes of more than 4 GB are
refused, as a bitmap of more than 4 GB always was. The GIF reader is told how much was read, so a GIF cut short
anywhere is refused as `ends-after-its-pixels.gif` was before.
