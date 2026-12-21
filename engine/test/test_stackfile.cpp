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

#include "globdefs.h"
#include "filedefs.h"
#include "objdefs.h"
#include "parsedef.h"
#include "mcio.h"

#include "objectstream.h"
#include "objectpropsets.h"

#include <cstring>
#include <string>

// The readers of stack files (mcio.cpp, objectstream.cpp,
// objectpropsets.cpp), given damaged ones: those that a mutation fuzzer
// made of small stacks crashed the engine (tests/lcs-input-files/
// damaged-stacks, whose test, tests/lcs/core/files/damaged-stacks, opens
// them). Here the readers are given the damage itself, from memory. Each
// file the engine writes is read as before
// (tests/lcs/core/files/stack-formats).

// What the readers of values read, as mcio.cpp numbers them
enum
{
	kValueTrue = 2,
	kValueStringAny = 8,
	kValueDataAny = 10,
	kValueArrayEmpty = 11,
	kValueArrayMap = 13,
};

// libFoundation started and stopped around each test, as the number tests
// do: strings, names and arrays need it. The readers turn the file's
// big-endian numbers round when the engine has said that it runs on a
// little-endian processor, as it does when it starts (dskmain.cpp)
extern Boolean MCswapbytes;

class stackfile : public ::testing::Test
{
protected:
	void SetUp() override
	{
		ASSERT_TRUE(MCInitialize());
		m_swapbytes = MCswapbytes;
		MCswapbytes = MCSwapInt32HostToNetwork(1) != 1;
	}

	void TearDown() override
	{
		MCswapbytes = m_swapbytes;
		MCFinalize();
	}

private:
	Boolean m_swapbytes;
};

// The bytes of a stack file, as the engine writes them: big-endian
class Bytes
{
public:
	Bytes& u8(uint8_t p_value)
	{
		m_bytes.push_back(char(p_value));
		return *this;
	}

	Bytes& u16(uint16_t p_value)
	{
		return u8(uint8_t(p_value >> 8)).u8(uint8_t(p_value));
	}

	Bytes& u32(uint32_t p_value)
	{
		return u16(uint16_t(p_value >> 16)).u16(uint16_t(p_value));
	}

	// A length as IO_read_uint2or4 reads it: 2 bytes below 16384, else 4
	// with the top bit of the first set
	Bytes& u2or4(uint32_t p_value)
	{
		if (p_value < 16384)
			return u16(uint16_t(p_value));
		return u16(uint16_t((p_value & 0x7fff) | 0x8000)).u16(uint16_t(p_value >> 15));
	}

	Bytes& text(const std::string& p_text)
	{
		m_bytes += p_text;
		return *this;
	}

	// A stream that reads them, from memory, as a stack file is read
	IO_handle open(void)
	{
		return MCS_fakeopen(m_bytes.data(), uindex_t(m_bytes.size()));
	}

	size_t size(void) const
	{
		return m_bytes.size();
	}

private:
	std::string m_bytes;
};

// A stream that cannot say its size, as a custom one (a standalone's
// stacks, the CGI's input) cannot: all it has is a place
static IO_stat custom_read(void *, void *, uint32_t, uint32_t& r_filled)
{
	r_filled = 0;
	return IO_EOF;
}

static int64_t custom_tell(void *)
{
	return 100;
}

static IO_stat custom_seek(void *, int64_t)
{
	return IO_NORMAL;
}

TEST_F(stackfile, bytes_left)
{
	Bytes t_bytes;
	t_bytes.text("0123456789");
	IO_handle t_stream = t_bytes.open();
	ASSERT_NE(t_stream, nullptr);
	EXPECT_EQ(IO_bytes_left(t_stream), 10u);

	uint4 t_word;
	ASSERT_EQ(IO_read_uint4(&t_word, t_stream), IO_NORMAL);
	EXPECT_EQ(IO_bytes_left(t_stream), 6u);
	MCS_close(t_stream);

	// A file of no bytes, and one that cannot say its size, are not known:
	// no length is too long for them
	Bytes t_empty;
	t_stream = t_empty.open();
	ASSERT_NE(t_stream, nullptr);
	EXPECT_EQ(IO_bytes_left(t_stream), UINT64_MAX);
	MCS_close(t_stream);

	MCFakeOpenCallbacks t_callbacks = {custom_read, custom_tell, custom_seek, custom_seek};
	t_stream = MCS_fakeopencustom(&t_callbacks, nullptr);
	ASSERT_NE(t_stream, nullptr);
	EXPECT_EQ(IO_bytes_left(t_stream), UINT64_MAX);
	EXPECT_FALSE(IO_too_long_to_read(0x7fffffff, t_stream));
	MCS_close(t_stream);
}

TEST_F(stackfile, too_long_to_read)
{
	Bytes t_bytes;
	t_bytes.text(std::string(70000, 'x'));
	IO_handle t_stream = t_bytes.open();
	ASSERT_NE(t_stream, nullptr);

	// What the file has is read
	EXPECT_FALSE(IO_too_long_to_read(70000, t_stream));
	// One byte more is damage
	EXPECT_TRUE(IO_too_long_to_read(70001, t_stream));
	EXPECT_TRUE(IO_too_long_to_read(0xffffffff, t_stream));

	// A short length is not asked about (its read fails, as before)
	MCS_seek_set(t_stream, 69990);
	EXPECT_FALSE(IO_too_long_to_read(kIOLongRead, t_stream));
	EXPECT_TRUE(IO_too_long_to_read(kIOLongRead + 1, t_stream));
	MCS_close(t_stream);
}

// A string of the 7.0 format (a name, a key, a property's value)
TEST_F(stackfile, string_longer_than_the_file)
{
	// One the file has, long enough to be asked about, is read
	Bytes t_whole;
	t_whole.u2or4(100000).text(std::string(100000, 'a'));
	IO_handle t_stream = t_whole.open();
	ASSERT_NE(t_stream, nullptr);
	MCStringRef t_string = nullptr;
	ASSERT_EQ(IO_read_stringref_new(t_string, t_stream, true), IO_NORMAL);
	EXPECT_EQ(MCStringGetLength(t_string), 100000u);
	MCValueRelease(t_string);
	MCS_close(t_stream);

	// One byte short: refused, before anything past its length is read
	// (a buffer of 100001 bytes was made, and the read failed)
	Bytes t_short;
	t_short.u2or4(100001).text(std::string(100000, 'a'));
	t_stream = t_short.open();
	ASSERT_NE(t_stream, nullptr);
	t_string = nullptr;
	EXPECT_NE(IO_read_stringref_new(t_string, t_stream, true), IO_NORMAL);
	EXPECT_EQ(t_string, nullptr);
	EXPECT_EQ(MCS_tell(t_stream), 4);
	MCS_close(t_stream);

	// The longest length there is: before, a buffer of 2 GiB, filled with
	// zeros, for a file of 8 bytes
	Bytes t_damaged;
	t_damaged.u2or4(0x7fffffff).text("abcd");
	t_stream = t_damaged.open();
	ASSERT_NE(t_stream, nullptr);
	t_string = nullptr;
	EXPECT_NE(IO_read_stringref_new(t_string, t_stream, true), IO_NORMAL);
	EXPECT_EQ(t_string, nullptr);
	EXPECT_EQ(MCS_tell(t_stream), 4);
	MCS_close(t_stream);
}

// A string of the formats before 7.0, which the engine writes with a nul
// after it and counts that nul in its length
TEST_F(stackfile, legacy_string)
{
	char *t_string = nullptr;
	uint32_t t_length = 0;

	Bytes t_whole;
	t_whole.u32(70001).text(std::string(70000, 'b')).u8(0);
	IO_handle t_stream = t_whole.open();
	ASSERT_NE(t_stream, nullptr);
	ASSERT_EQ(IO_read_string_legacy_full(t_string, t_length, t_stream, 4, true, false), IO_NORMAL);
	EXPECT_EQ(t_length, 70000u);
	EXPECT_EQ(strlen(t_string), 70000u);
	MCMemoryDeallocate(t_string);
	MCS_close(t_stream);

	// A damaged nul: the string still ends there (strlen and strtok ran on
	// past it)
	Bytes t_no_nul;
	t_no_nul.u32(5).text("abcdX").text("more");
	t_stream = t_no_nul.open();
	ASSERT_NE(t_stream, nullptr);
	t_string = nullptr;
	ASSERT_EQ(IO_read_string_legacy_full(t_string, t_length, t_stream, 4, true, false), IO_NORMAL);
	EXPECT_EQ(t_length, 4u);
	EXPECT_EQ(t_string[4], '\0');
	EXPECT_STREQ(t_string, "abcd");
	MCMemoryDeallocate(t_string);
	MCS_close(t_stream);

	// Read as bytes (no nul), the last byte is kept
	Bytes t_bytes;
	t_bytes.u32(5).text("abcdX");
	t_stream = t_bytes.open();
	ASSERT_NE(t_stream, nullptr);
	t_string = nullptr;
	ASSERT_EQ(IO_read_string_legacy_full(t_string, t_length, t_stream, 4, false, false), IO_NORMAL);
	EXPECT_EQ(t_length, 5u);
	EXPECT_EQ(memcmp(t_string, "abcdX", 5), 0);
	MCMemoryDeallocate(t_string);
	MCS_close(t_stream);

	// Longer than the file: refused before it is made
	Bytes t_damaged;
	t_damaged.u32(0x10000000).text("abcd");
	t_stream = t_damaged.open();
	ASSERT_NE(t_stream, nullptr);
	t_string = nullptr;
	EXPECT_NE(IO_read_string_legacy_full(t_string, t_length, t_stream, 4, true, false), IO_NORMAL);
	EXPECT_EQ(MCS_tell(t_stream), 4);
	MCS_close(t_stream);
}

// Data of the 7.0 format (a custom property's binary value)
TEST_F(stackfile, data_longer_than_the_file)
{
	Bytes t_whole;
	t_whole.u8(kValueDataAny).u32(70000).text(std::string(70000, 'c'));
	IO_handle t_stream = t_whole.open();
	ASSERT_NE(t_stream, nullptr);
	MCValueRef t_value = nullptr;
	ASSERT_EQ(IO_read_valueref_new(t_value, t_stream), IO_NORMAL);
	ASSERT_EQ(MCValueGetTypeCode(t_value), kMCValueTypeCodeData);
	EXPECT_EQ(MCDataGetLength((MCDataRef)t_value), 70000u);
	MCValueRelease(t_value);
	MCS_close(t_stream);

	// Before, a buffer of 4 GiB, filled with zeros, for a file of 9 bytes
	Bytes t_damaged;
	t_damaged.u8(kValueDataAny).u32(0xfffffff0).text("abcd");
	t_stream = t_damaged.open();
	ASSERT_NE(t_stream, nullptr);
	t_value = nullptr;
	EXPECT_NE(IO_read_valueref_new(t_value, t_stream), IO_NORMAL);
	EXPECT_EQ(MCS_tell(t_stream), 5);
	MCS_close(t_stream);
}

// An array (a custom property set) whose key cannot be read: the element
// after it was read anyway and stored under no key (a crash in MCValueHash;
// unreadable-array-key.livecode)
TEST_F(stackfile, array_key_that_cannot_be_read)
{
	Bytes t_damaged;
	t_damaged.u8(kValueArrayMap).u32(1).u2or4(0x7fffffff).u8(kValueTrue);
	IO_handle t_stream = t_damaged.open();
	ASSERT_NE(t_stream, nullptr);
	MCValueRef t_value = nullptr;
	EXPECT_NE(IO_read_valueref_new(t_value, t_stream), IO_NORMAL);
	MCS_close(t_stream);

	// An array whose key can be read, as before
	Bytes t_whole;
	t_whole.u8(kValueArrayMap).u32(1).u2or4(3).text("key").u8(kValueTrue);
	t_stream = t_whole.open();
	ASSERT_NE(t_stream, nullptr);
	t_value = nullptr;
	ASSERT_EQ(IO_read_valueref_new(t_value, t_stream), IO_NORMAL);
	ASSERT_EQ(MCValueGetTypeCode(t_value), kMCValueTypeCodeArray);
	EXPECT_EQ(MCArrayGetCount((MCArrayRef)t_value), 1u);
	MCNewAutoNameRef t_key;
	ASSERT_TRUE(MCNameCreateWithNativeChars((const char_t *)"key", 3, &t_key));
	MCValueRef t_element = nullptr;
	ASSERT_TRUE(MCArrayFetchValue((MCArrayRef)t_value, false, *t_key, t_element));
	EXPECT_EQ(t_element, kMCTrue);
	MCValueRelease(t_value);
	MCS_close(t_stream);
}

// A custom property set of the 7.0 format is an array (saveprops_new): one
// that is not was copied as if it were (a crash in __MCArrayCreateIndirect;
// set-not-an-array.livecode)
TEST_F(stackfile, property_set_that_is_not_an_array)
{
	MCObjectPropertySet *t_set = nullptr;
	ASSERT_TRUE(MCObjectPropertySet::createwithname(kMCEmptyName, t_set));

	Bytes t_string;
	t_string.u8(kValueStringAny).u2or4(1).text("x");
	IO_handle t_stream = t_string.open();
	ASSERT_NE(t_stream, nullptr);
	EXPECT_NE(t_set->loadprops_new(t_stream), IO_NORMAL);
	MCS_close(t_stream);

	Bytes t_empty;
	t_empty.u8(kValueArrayEmpty);
	t_stream = t_empty.open();
	ASSERT_NE(t_stream, nullptr);
	EXPECT_EQ(t_set->loadprops_new(t_stream), IO_NORMAL);
	MCS_close(t_stream);

	Bytes t_array;
	t_array.u8(kValueArrayMap).u32(1).u2or4(1).text("k").u8(kValueTrue);
	t_stream = t_array.open();
	ASSERT_NE(t_stream, nullptr);
	EXPECT_EQ(t_set->loadprops_new(t_stream), IO_NORMAL);
	MCS_close(t_stream);

	MCAutoArrayRef t_props;
	ASSERT_TRUE(t_set->fetch(&t_props));
	EXPECT_EQ(MCArrayGetCount(*t_props), 1u);

	delete t_set;
}

// The extended data of an object, which the object stream reads as a
// block of known length
TEST_F(stackfile, object_stream)
{
	// 12 bytes of block, then 8 more in the file
	Bytes t_bytes;
	t_bytes.u32(1).u32(2).u32(3).u32(4).u32(5);
	IO_handle t_stream = t_bytes.open();
	ASSERT_NE(t_stream, nullptr);
	{
		MCObjectInputStream t_block(t_stream, 12, true);
		EXPECT_EQ(t_block.GetFileRemaining(), 20u);
		uint32_t t_word;
		ASSERT_EQ(t_block.ReadU32(t_word), IO_NORMAL);
		EXPECT_EQ(t_word, 1u);
		// What the stream holds (8 of the block) and what the file still
		// has (8): set indexes up to this far on can be named later on
		EXPECT_EQ(t_block.GetFileRemaining(), 16u);
	}
	MCS_close(t_stream);

	// A string longer than the block: refused before anything past its
	// length is read (the 4 bytes after it are still to be read)
	Bytes t_damaged;
	t_damaged.u32(100000).text("abcd").text("more of the file");
	t_stream = t_damaged.open();
	ASSERT_NE(t_stream, nullptr);
	{
		MCObjectInputStream t_block(t_stream, 8, true);
		MCStringRef t_string = nullptr;
		EXPECT_NE(t_block.ReadStringRefNew(t_string, true), IO_NORMAL);
		EXPECT_EQ(t_string, nullptr);
		EXPECT_EQ(t_block.GetFileRemaining(), 20u);
	}
	MCS_close(t_stream);

	// The longest: before, a buffer of 4 GiB, filled with zeros
	Bytes t_longest;
	t_longest.u32(0xfffffff0).text("abcd").text("more of the file");
	t_stream = t_longest.open();
	ASSERT_NE(t_stream, nullptr);
	{
		MCObjectInputStream t_block(t_stream, 8, true);
		MCStringRef t_string = nullptr;
		EXPECT_NE(t_block.ReadStringRefNew(t_string, true), IO_NORMAL);
		EXPECT_EQ(t_string, nullptr);
		EXPECT_EQ(t_block.GetFileRemaining(), 20u);
	}
	MCS_close(t_stream);

	// One the block holds is read
	Bytes t_whole;
	t_whole.u32(4).text("abcd");
	t_stream = t_whole.open();
	ASSERT_NE(t_stream, nullptr);
	{
		MCObjectInputStream t_block(t_stream, 8, true);
		MCStringRef t_string = nullptr;
		ASSERT_EQ(t_block.ReadStringRefNew(t_string, true), IO_NORMAL);
		EXPECT_TRUE(MCStringIsEqualToCString(t_string, "abcd", kMCStringOptionCompareExact));
		MCValueRelease(t_string);
	}
	MCS_close(t_stream);

	// A stream that cannot say its size never refuses an index
	MCFakeOpenCallbacks t_callbacks = {custom_read, custom_tell, custom_seek, custom_seek};
	t_stream = MCS_fakeopencustom(&t_callbacks, nullptr);
	ASSERT_NE(t_stream, nullptr);
	{
		MCObjectInputStream t_block(t_stream, 12, true);
		EXPECT_EQ(t_block.GetFileRemaining(), UINT64_MAX);
	}
	MCS_close(t_stream);
}

// The formats before 7.0 keep text native: a key or a value with a
// character that has no native form is written with "?" for it. They are
// written by MCArraySaveToStreamLegacy (arrayEncode with a version before
// 7.0, and the array custom properties of a stack saved in such a format),
// whose size MCArrayMeasureForStreamLegacy says beforehand.

// The bytes MCArraySaveToStreamLegacy writes for an array
static std::string legacy_array_bytes(MCArrayRef p_array, bool p_nested_only)
{
	IO_handle t_handle = MCS_fakeopenwrite();
	if (t_handle == nullptr)
		return std::string();
	bool t_written;
	{
		MCObjectOutputStream t_stream(t_handle);
		t_written = MCArraySaveToStreamLegacy(p_array, p_nested_only, t_stream) == IO_NORMAL &&
					t_stream.Flush(true) == IO_NORMAL;
	}
	void *t_buffer = nullptr;
	size_t t_length = 0;
	if (MCS_closetakingbuffer(t_handle, t_buffer, t_length) != IO_NORMAL)
		return std::string();
	std::string t_bytes(static_cast<const char *>(t_buffer), t_length);
	free(t_buffer);
	return t_written ? t_bytes : std::string();
}

static void make_string(const unichar_t *p_chars, uindex_t p_count, MCStringRef& r_string)
{
	ASSERT_TRUE(MCStringCreateWithChars(p_chars, p_count, r_string));
}

// A key is a name, shared by every array with it: writing one changed it
// to its native form ("?"), so the script's own arrays, and a stack's
// custom properties, had "?" keys after arrayEncode(..., "6.0") or a save
// in the 5.5 format, and their old key found nothing
TEST_F(stackfile, legacy_array_keys_are_not_changed)
{
	const unichar_t t_hon[] = {0x672C};
	const unichar_t t_nichi[] = {0x65E5};
	MCAutoStringRef t_hon_string, t_nichi_string;
	make_string(t_hon, 1, &t_hon_string);
	make_string(t_nichi, 1, &t_nichi_string);
	MCNewAutoNameRef t_hon_key, t_nichi_key, t_n_key;
	ASSERT_TRUE(MCNameCreate(*t_hon_string, &t_hon_key));
	ASSERT_TRUE(MCNameCreate(*t_nichi_string, &t_nichi_key));
	ASSERT_TRUE(MCNameCreateWithNativeChars((const char_t *)"n", 1, &t_n_key));

	// {"本": "v", "n": {"日": "w"}}
	MCAutoArrayRef t_inner, t_outer;
	ASSERT_TRUE(MCArrayCreateMutable(&t_inner));
	ASSERT_TRUE(MCArrayStoreValue(*t_inner, false, *t_nichi_key, MCSTR("w")));
	ASSERT_TRUE(MCArrayCreateMutable(&t_outer));
	ASSERT_TRUE(MCArrayStoreValue(*t_outer, false, *t_hon_key, MCSTR("v")));
	ASSERT_TRUE(MCArrayStoreValue(*t_outer, false, *t_n_key, *t_inner));

	std::string t_bytes = legacy_array_bytes(*t_outer, false);
	ASSERT_FALSE(t_bytes.empty());
	// Each key is written as "?" and its nul
	EXPECT_NE(t_bytes.find(std::string("?\0\0\0\0\x01v", 7)), std::string::npos);
	EXPECT_NE(t_bytes.find(std::string("?\0\0\0\0\x01w", 7)), std::string::npos);

	// The keys are what they were (each its one character)
	MCStringRef t_key = MCNameGetString(*t_hon_key);
	ASSERT_EQ(MCStringGetLength(t_key), 1u);
	EXPECT_EQ(MCStringGetCharAtIndex(t_key, 0), 0x672C);
	t_key = MCNameGetString(*t_nichi_key);
	ASSERT_EQ(MCStringGetLength(t_key), 1u);
	EXPECT_EQ(MCStringGetCharAtIndex(t_key, 0), 0x65E5);

	// and find their elements, by a name made again
	MCNewAutoNameRef t_again;
	ASSERT_TRUE(MCNameCreateWithChars(t_hon, 1, &t_again));
	MCValueRef t_found = nullptr;
	ASSERT_TRUE(MCArrayFetchValue(*t_outer, false, *t_again, t_found));
	EXPECT_TRUE(MCStringIsEqualToCString((MCStringRef)t_found, "v", kMCStringOptionCompareExact));

	// The same bytes again
	EXPECT_EQ(legacy_array_bytes(*t_outer, false), t_bytes);
}

// The size said beforehand is the size written. A value's was its length
// in UTF-16, more than is written for a character outside the BMP (one
// native "?") or one that NFC composes (an "e" and its accent, a native
// "é"), and an empty array's was that of an array, where it is written as
// empty text: the size of a stack's array custom properties was then too
// big, and a stack saved in the 2.7 or 5.5 format could not be opened.
TEST_F(stackfile, legacy_array_size_is_what_is_written)
{
	// 本, two of U+1F600, "end"
	const unichar_t t_emoji[] = {0x672C, 0xD83D, 0xDE00, 0xD83D, 0xDE00, 'e', 'n', 'd'};
	// "e" and a combining acute, twice
	const unichar_t t_combining[] = {'e', 0x0301, 'e', 0x0301};
	// é and 本: a character for each
	const unichar_t t_one_each[] = {0x00E9, 0x672C, 'x'};

	MCAutoStringRef t_emoji_string, t_combining_string, t_one_each_string;
	make_string(t_emoji, 8, &t_emoji_string);
	make_string(t_combining, 4, &t_combining_string);
	make_string(t_one_each, 3, &t_one_each_string);

	MCNewAutoNameRef t_a, t_b, t_c, t_d, t_e, t_n, t_m;
	ASSERT_TRUE(MCNameCreateWithNativeChars((const char_t *)"a", 1, &t_a));
	ASSERT_TRUE(MCNameCreateWithNativeChars((const char_t *)"b", 1, &t_b));
	ASSERT_TRUE(MCNameCreateWithNativeChars((const char_t *)"c", 1, &t_c));
	ASSERT_TRUE(MCNameCreateWithNativeChars((const char_t *)"d", 1, &t_d));
	ASSERT_TRUE(MCNameCreateWithNativeChars((const char_t *)"e", 1, &t_e));
	ASSERT_TRUE(MCNameCreateWithNativeChars((const char_t *)"n", 1, &t_n));
	ASSERT_TRUE(MCNameCreateWithNativeChars((const char_t *)"m", 1, &t_m));

	MCAutoNumberRef t_number;
	ASSERT_TRUE(MCNumberCreateWithReal(1.5, &t_number));

	// One array of each value, and one of them all, nested
	MCValueRef t_values[] = {MCSTR("plain"), *t_emoji_string, *t_combining_string, *t_one_each_string,
							 kMCEmptyArray, *t_number, kMCTrue, kMCEmptyString};
	MCAutoArrayRef t_all;
	ASSERT_TRUE(MCArrayCreateMutable(&t_all));
	MCNameRef t_keys[] = {*t_a, *t_b, *t_c, *t_d, *t_e, *t_m};
	for (size_t i = 0; i < sizeof(t_values) / sizeof(t_values[0]); i++)
	{
		MCAutoArrayRef t_inner, t_outer;
		ASSERT_TRUE(MCArrayCreateMutable(&t_inner));
		ASSERT_TRUE(MCArrayStoreValue(*t_inner, false, *t_a, t_values[i]));
		ASSERT_TRUE(MCArrayCreateMutable(&t_outer));
		ASSERT_TRUE(MCArrayStoreValue(*t_outer, false, *t_n, *t_inner));
		ASSERT_TRUE(MCArrayStoreValue(*t_outer, false, *t_b, t_values[i]));

		std::string t_bytes = legacy_array_bytes(*t_outer, false);
		ASSERT_FALSE(t_bytes.empty());
		EXPECT_EQ(MCArrayMeasureForStreamLegacy(*t_outer, false), t_bytes.size()) << "value " << i;
		t_bytes = legacy_array_bytes(*t_outer, true);
		ASSERT_FALSE(t_bytes.empty());
		EXPECT_EQ(MCArrayMeasureForStreamLegacy(*t_outer, true), t_bytes.size()) << "nested value " << i;

		ASSERT_TRUE(MCArrayStoreValue(*t_all, false, t_keys[i % 6], t_values[i]));
	}

	MCAutoArrayRef t_deep;
	ASSERT_TRUE(MCArrayCreateMutable(&t_deep));
	ASSERT_TRUE(MCArrayStoreValue(*t_deep, false, *t_n, *t_all));
	ASSERT_TRUE(MCArrayStoreValue(*t_deep, false, *t_m, *t_emoji_string));
	MCAutoArrayRef t_deeper;
	ASSERT_TRUE(MCArrayCreateMutable(&t_deeper));
	ASSERT_TRUE(MCArrayStoreValue(*t_deeper, false, *t_n, *t_deep));
	ASSERT_TRUE(MCArrayStoreValue(*t_deeper, false, *t_e, *t_all));
	std::string t_bytes = legacy_array_bytes(*t_deeper, false);
	ASSERT_FALSE(t_bytes.empty());
	EXPECT_EQ(MCArrayMeasureForStreamLegacy(*t_deeper, false), t_bytes.size());
	t_bytes = legacy_array_bytes(*t_deeper, true);
	EXPECT_EQ(MCArrayMeasureForStreamLegacy(*t_deeper, true), t_bytes.size());

	// What is written for each is as before: the native characters
	MCAutoArrayRef t_text;
	ASSERT_TRUE(MCArrayCreateMutable(&t_text));
	ASSERT_TRUE(MCArrayStoreValue(*t_text, false, *t_a, *t_emoji_string));
	ASSERT_TRUE(MCArrayStoreValue(*t_text, false, *t_b, *t_combining_string));
	t_bytes = legacy_array_bytes(*t_text, false);
	EXPECT_NE(t_bytes.find(std::string("\0\0\0\x06???end", 10)), std::string::npos);
	// (é is 0xE9 in ISO-8859-1 and Windows-1252, 0x8E in Mac Roman)
	EXPECT_TRUE(t_bytes.find(std::string("\0\0\0\x02\xe9\xe9", 6)) != std::string::npos ||
				t_bytes.find(std::string("\0\0\0\x02\x8e\x8e", 6)) != std::string::npos);
}

// MCStringToInteger, which reads a resource's or a mobile control's name
// as a number, made the string itself native: the script's own name then
// had "?" for a character with no native form
TEST_F(stackfile, string_to_integer_leaves_the_string)
{
	integer_t t_value = 0;
	EXPECT_TRUE(MCStringToInteger(MCSTR("12"), t_value));
	EXPECT_EQ(t_value, 12);
	EXPECT_TRUE(MCStringToInteger(MCSTR("-3"), t_value));
	EXPECT_EQ(t_value, -3);
	EXPECT_TRUE(MCStringToInteger(MCSTR(" 7"), t_value));
	EXPECT_EQ(t_value, 7);
	EXPECT_FALSE(MCStringToInteger(MCSTR("12x"), t_value));
	// (empty text is 0, as before)
	EXPECT_TRUE(MCStringToInteger(kMCEmptyString, t_value));
	EXPECT_EQ(t_value, 0);

	const unichar_t t_name[] = {'1', '2', 0x672C};
	MCAutoStringRef t_string;
	make_string(t_name, 3, &t_string);
	EXPECT_FALSE(MCStringToInteger(*t_string, t_value));
	ASSERT_EQ(MCStringGetLength(*t_string), 3u);
	EXPECT_EQ(MCStringGetCharAtIndex(*t_string, 2), 0x672C);

	const unichar_t t_accent[] = {'1', 0x0301};
	MCAutoStringRef t_accented;
	make_string(t_accent, 2, &t_accented);
	EXPECT_FALSE(MCStringToInteger(*t_accented, t_value));
	ASSERT_EQ(MCStringGetLength(*t_accented), 2u);
	EXPECT_EQ(MCStringGetCharAtIndex(*t_accented, 1), 0x0301);
}
