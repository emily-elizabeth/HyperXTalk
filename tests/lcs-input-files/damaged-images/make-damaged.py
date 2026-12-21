#!/usr/bin/env python3
"""Write the damaged pictures that tests/lcs/core/graphics/damaged-images.livecodescript
imports (README.md says what each did to the engine before it was fixed).

Most are pictures cut short, as a download that stopped or a copy that ran
out of room leaves them; one is whole but very wide. The short JPEGs and
the GIFs come from the pictures in the folder above; the long JPEG, the
BMPs, the XBM and the XPM are written here. Run it
with Pillow installed (for the long JPEG only):

    python3 tests/lcs-input-files/damaged-images/make-damaged.py [folder]

The folder defaults to this one.
"""

import io
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
INPUTS = os.path.dirname(HERE)


def first_bytes(name, count):
    with open(os.path.join(INPUTS, name), 'rb') as f:
        data = f.read()
    assert len(data) > count, name
    return data[:count]


def long_jpeg():
    """A 160 x 160 JPEG of fine detail, over 8 KiB, so that a cut at 8192
    bytes falls in its pixels after the engine has read two full blocks of
    4096 bytes (what it held in memory then is the second block)."""
    from PIL import Image
    image = Image.new('RGB', (160, 160))
    image.putdata([((x * 7 + y * 3) % 256, (x * y) % 256, (x ^ y) % 256)
                   for y in range(160) for x in range(160)])
    out = io.BytesIO()
    image.save(out, 'JPEG', quality=95, subsampling=0)
    data = out.getvalue()
    assert len(data) > 3 * 4096, len(data)
    return data


def bmp(width, height, colours, rows, colour_count=None, bits=8, rle=None):
    """A BMP (BITMAPINFOHEADER) of 8 bits a pixel, uncompressed. colours is
    the table written; colour_count is what the header says it holds (by
    default, how many are written). Each row is padded to four bytes. With
    rle (RLE8 data), the pixels are those bytes instead of rows, and bits
    is what the header says."""
    table = b''.join(bytes((blue, green, red, 0)) for red, green, blue in colours)
    pixels = b''
    for row in reversed(rows):  # bottom-up
        line = bytes(row)
        pixels += line + b'\0' * (-len(line) % 4)
    if rle is not None:
        pixels = rle
    offset = 14 + 40 + len(table)
    header = struct.pack('<2sIHHI', b'BM', offset + len(pixels), 0, 0, offset)
    info = struct.pack('<IiiHHIIiiII', 40, width, height, 1, bits, 0 if rle is None else 1, len(pixels),
                       2835, 2835, len(colours) if colour_count is None else colour_count, 0)
    return header + info + table + pixels


# Eight colours, told apart
EIGHT = [(255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 0), (255, 0, 255), (0, 255, 255), (128, 0, 0),
         (0, 128, 0)]


def files():
    # 300 colours, the first four of them told apart; pixels 0 1 / 2 3
    many = [(200, 10, 20), (30, 180, 40), (50, 60, 170), (250, 250, 5)]
    many += [(index % 256, 0, 0) for index in range(4, 300)]
    # ../tiny.gif, a 1 x 1 GIF of 43 bytes: its pixels are one block of two
    # bytes, then the empty block that ends them (0) and the GIF's end (;)
    gif = first_bytes('tiny.gif', 42) + b';'
    assert gif[-4:] == b'\x4c\x01\x00;', gif
    return {
        'ends-in-a-table.jpg': first_bytes('tiny.jpg', 93),
        'ends-in-its-profile.jpg': first_bytes('colour/srgb.jpg', 101),
        'ends-in-its-pixels.jpg': first_bytes('colour/untagged.jpg', 655),
        'long-ends-in-its-pixels.jpg': long_jpeg()[:8192],
        'too-many-colours.bmp': bmp(2, 2, [(255, 0, 0), (0, 0, 255)], [[0, 1], [1, 0]],
                                    colour_count=0xFFFF00FF),
        '300-colours.bmp': bmp(2, 2, many, [[0, 1], [2, 3]]),
        # two colours, and pixels of 5 and 200, which name none of them
        'pixels-past-its-colours.bmp': bmp(2, 2, [(255, 0, 0), (0, 0, 255)], [[0, 1], [5, 200]]),
        # RLE8 at 12 bits a pixel, so with no colour table, though its header
        # says two colours: runs of 0 and 1, the end of a line, the end
        'rle-without-colours.bmp': bmp(2, 2, [], [], colour_count=2, bits=12,
                                       rle=b'\x02\x00\x00\x00\x02\x01\x00\x01'),
        # 524,292 pixels wide (a row of more than 65,535 bytes in each
        # colour's plane when the engine keeps it), two high: runs of 2 blue
        # and 3 red, each followed by the end of its line, then the end
        'very-wide.bmp': bmp(524292, 2, [(255, 0, 0), (0, 0, 255)], [], bits=8,
                             rle=b'\x02\x01\x00\x00\x03\x00\x00\x01'),
        # 1 pixel wide and 120 million high, of 8 colours: its bottom 8 rows
        # a pixel of each colour, each followed by the end of its line, then
        # the end (the rest of its pixels are not set). The engine keeps it
        # as a plane of bits for each colour and one for transparency, 9 of
        # 480,000,000 bytes, more than 4 GB between them
        'very-tall.bmp': bmp(1, 120000000, EIGHT, [], bits=8,
                             rle=b''.join(bytes((1, colour, 0, 0)) for colour in range(8)) + b'\x00\x01'),
        # its pixels' last block says 16 bytes follow, and 1 does
        'last-block-too-long.gif': gif[:-2] + b'\x10;',
        # it ends at the start of its first extension
        'ends-in-an-extension.gif': gif[:20],
        # it ends after its pixels' blocks, before the empty one
        'ends-after-its-pixels.gif': gif[:-2],
        # an XBM and an XPM that end before their pixels
        'ends-early.xbm': (b'#define cut_width 8\n#define cut_height 2\n'
                           b'static unsigned char cut_bits[] = {\n   0x81, \n'),
        'ends-early.xpm': b'/* XPM */\nstatic char *cut[] = {\n',
    }


def main(argv):
    folder = argv[1] if len(argv) > 1 else HERE
    for name, data in sorted(files().items()):
        with open(os.path.join(folder, name), 'wb') as f:
            f.write(data)
        print(name, len(data))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
