/* Copyright (C) 2026 OXT-Beyond contributors.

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

#include "gtest/gtest.h"

#include "prefix.h"

#include "filedefs.h"
#include "objdefs.h"
#include "parsedef.h"

#include "uidc.h"
#include "image.h"

#if defined(__linux__)
#include <sys/resource.h>
#include <unistd.h>
#include <cstdio>
#endif

// The run length encoding the engine keeps pictures in (irle.cpp). A
// picture of up to MAX_PLANES colours is split into a bit plane for each
// colour, and a transparent colour's plane becomes the mask. The size of
// the planes was 32-bit: those of a tall, narrow picture (a BMP one pixel
// wide and 600 million tall, a file of 68 bytes) wrapped round to a small
// buffer, which the planes after the first were written far past. When
// there was no memory for the planes, the compressor read the mask's plane
// through nil; with more colours, it went on as if the colours had been
// encoded. Each ended the engine (the fuzzing of file import found them).
// Planes of more than 4 GB are refused now, as bitmaps are, and a picture
// whose planes or colours cannot be made is not compressed.

bool rle_split_planes(MCImageIndexedBitmap *p_src, uindex_t t_first_plane, uindex_t p_plane_count,
                      uint8_t *&r_planes, uindex_t &r_plane_stride);

static MCColor s_palette[16] = {{0xffff, 0, 0}, {0, 0xffff, 0}, {0, 0, 0xffff}};

// libFoundation started and stopped around each test, as the number tests
// do: without it, memory that cannot be had ends the process (its error
// for that is made when it starts, MCErrorThrowOutOfMemory)
class irle : public ::testing::Test
{
protected:
	void SetUp() override
	{
		ASSERT_TRUE(MCInitialize());
	}

	void TearDown() override
	{
		MCFinalize();
	}
};

// An indexed picture with these pixels (nil: none, for a picture whose
// pixels must never be read), and colours from s_palette
static MCImageIndexedBitmap picture(uint32_t p_width, uint32_t p_height, uint32_t p_colours,
                                    uint32_t p_transparent, uint8_t *p_pixels)
{
	MCImageIndexedBitmap t_picture;
	t_picture.width = p_width;
	t_picture.height = p_height;
	t_picture.stride = p_width;
	t_picture.data = p_pixels;
	t_picture.palette_size = p_colours;
	t_picture.transparent_index = p_transparent;
	t_picture.palette = s_palette;
	return t_picture;
}

TEST_F(irle, a_picture_with_a_transparent_colour_comes_back_the_same)
{
	// Colour 0 and colour 1, with colour 2 transparent
	uint8_t t_pixels[] = {0, 2, 1, 1, 0, 2};
	MCImageIndexedBitmap t_picture = picture(3, 2, 3, 2, t_pixels);

	MCImageCompressedBitmap *t_compressed = nil;
	ASSERT_TRUE(MCImageCompressRLE(&t_picture, t_compressed));
	EXPECT_EQ(t_compressed->color_count, 2U);
	EXPECT_NE(t_compressed->mask, nullptr);

	MCImageBitmap *t_bitmap = nil;
	ASSERT_TRUE(MCImageDecompressRLE(t_compressed, t_bitmap));
	ASSERT_EQ(t_bitmap->width, 3U);
	ASSERT_EQ(t_bitmap->height, 2U);
	for (uint32_t y = 0; y < 2; y++)
		for (uint32_t x = 0; x < 3; x++)
		{
			uint32_t t_pixel = t_bitmap->data[y * t_bitmap->stride / 4 + x];
			uint8_t t_red, t_green, t_blue, t_alpha;
			MCGPixelUnpackNative(t_pixel, t_red, t_green, t_blue, t_alpha);
			uint8_t t_index = t_pixels[y * 3 + x];
			if (t_index == 2)
				EXPECT_EQ(t_alpha, 0) << x << "," << y;
			else
			{
				EXPECT_EQ(t_alpha, 255) << x << "," << y;
				EXPECT_EQ(t_red, t_index == 0 ? 255 : 0) << x << "," << y;
				EXPECT_EQ(t_green, t_index == 1 ? 255 : 0) << x << "," << y;
			}
		}

	MCImageFreeBitmap(t_bitmap);
	MCImageFreeCompressedBitmap(t_compressed);
}

TEST_F(irle, planes_of_more_than_4_gb_are_refused)
{
	uint8_t *t_planes = nil;
	uindex_t t_stride = 0;

	// A plane's rows are 4 bytes for a picture up to 32 pixels wide: two
	// planes of 2^29 rows are 4 GB, which wrapped round to a buffer of 1
	// byte. Refused before a pixel is read (this picture has none).
	MCImageIndexedBitmap t_tall = picture(1, 0x20000000, 2, 256, nil);
	EXPECT_FALSE(rle_split_planes(&t_tall, 0, 2, t_planes, t_stride));
	EXPECT_EQ(t_planes, nullptr);

	// One plane of 2^30 rows is 4 GB too
	MCImageIndexedBitmap t_taller = picture(1, 0x40000000, 1, 256, nil);
	EXPECT_FALSE(rle_split_planes(&t_taller, 0, 1, t_planes, t_stride));
	EXPECT_EQ(t_planes, nullptr);

	// The 600 million rows of the BMP, with its two colours
	MCImageIndexedBitmap t_bmp = picture(1, 600000000, 2, 1, nil);
	EXPECT_FALSE(rle_split_planes(&t_bmp, 0, 2, t_planes, t_stride));
	EXPECT_EQ(t_planes, nullptr);
}

TEST_F(irle, a_picture_whose_planes_are_refused_is_not_compressed)
{
	// A transparent colour, whose plane was read through nil
	MCImageIndexedBitmap t_bmp = picture(1, 600000000, 2, 1, nil);
	MCImageCompressedBitmap *t_compressed = nil;
	EXPECT_FALSE(MCImageCompressRLE(&t_bmp, t_compressed));
	EXPECT_EQ(t_compressed, nullptr);

	// and none
	MCImageIndexedBitmap t_opaque = picture(1, 600000000, 2, 256, nil);
	EXPECT_FALSE(MCImageCompressRLE(&t_opaque, t_compressed));
	EXPECT_EQ(t_compressed, nullptr);
}

// (Not under AddressSanitizer, whose allocator wants far more address space
// than these children may have)
#if defined(__SANITIZE_ADDRESS__)
#define IRLE_ASAN 1
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
#define IRLE_ASAN 1
#endif
#endif

#if defined(__linux__) && GTEST_HAS_DEATH_TEST && !defined(IRLE_ASAN)

// Runs p_picture's compression in a child process (a death test, forked)
// that may have only 64 MB more address space than it has, so that the
// compressor cannot have the memory the picture needs: it must fail, not end
// the engine. Exit status 0 when it failed, 1 when it compressed the picture
// (with _exit: the child must not write out what the parent has buffered).
static void compress_without_memory(MCImageIndexedBitmap p_picture)
{
	unsigned long t_pages = 0;
	FILE *t_statm = fopen("/proc/self/statm", "r");
	if (t_statm == nil || fscanf(t_statm, "%lu", &t_pages) != 1)
		_exit(2);
	fclose(t_statm);
	struct rlimit t_limit;
	t_limit.rlim_cur = t_limit.rlim_max = t_pages * (unsigned long)sysconf(_SC_PAGESIZE) + (64UL << 20);
	if (setrlimit(RLIMIT_AS, &t_limit) != 0)
		_exit(2);
	MCImageCompressedBitmap *t_compressed = nil;
	_exit(MCImageCompressRLE(&p_picture, t_compressed) ? 1 : 0);
}

class irle_death : public irle
{
};

TEST_F(irle_death, no_memory_for_the_planes_is_a_failure)
{
	// Two planes of 128 MB, one of them a transparent colour's: the
	// fuzzer's picture, a BMP 4 pixels wide and 67 million tall, ended the
	// engine so when it was given 2 GB
	EXPECT_EXIT(compress_without_memory(picture(32, 0x2000000, 2, 1, nil)), ::testing::ExitedWithCode(0), "");
}

TEST_F(irle_death, no_memory_for_the_colours_is_a_failure)
{
	// Nine colours, more than the planes take, with a transparent one: 128
	// MB of colours (two pixels a byte), which there is no memory for, and
	// a plane of 32 MB for the mask, which there is. The mask was made, as
	// if the colours had been, from pixels this picture does not have.
	EXPECT_EXIT(compress_without_memory(picture(64, 0x400000, 10, 9, nil)), ::testing::ExitedWithCode(0), "");
}

#endif
