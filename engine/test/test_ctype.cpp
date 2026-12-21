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

// The Linux and web engines classify characters with a table of their own
// (MCctypetable, ISO 8859-1, through the macros of sysdefs.h). It has the
// first 256 characters, but the engine asks it about any character of a
// string (date parsing asks whether a Unicode character is a digit) and
// about the bytes of C strings, which are negative where char is signed.
// Those read past the table: a character over 255 had the classes of
// whatever came after it, and a byte over 127 as a signed char read 8 GB
// past it, which ended the engine (a URL starting with "é" did). Neither has
// a class now, as with the C libraries of macOS and Windows.

#if defined(_LINUX_DESKTOP) || defined(_LINUX_SERVER) || defined(__EMSCRIPTEN__)

static int classes_of(int c)
{
    return (isalpha(c) ? 1 << 0 : 0) | (isupper(c) ? 1 << 1 : 0) | (islower(c) ? 1 << 2 : 0) |
           (isdigit(c) ? 1 << 3 : 0) | (isspace(c) ? 1 << 4 : 0) | (isxdigit(c) ? 1 << 5 : 0) |
           (ispunct(c) ? 1 << 6 : 0) | (isalnum(c) ? 1 << 7 : 0) | (isprint(c) ? 1 << 8 : 0) |
           (isgraph(c) ? 1 << 9 : 0) | (iscntrl(c) ? 1 << 10 : 0);
}

TEST(ctype, the_first_256_characters_have_the_tables_classes)
{
    for (int c = 0; c < 256; c++)
        EXPECT_EQ(classes_of(c), MCctypetable[c] & 0x7ff) << "character " << c;
}

TEST(ctype, the_classes_are_iso_8859_1s)
{
    for (int c = '0'; c <= '9'; c++)
    {
        EXPECT_TRUE(isdigit(c));
        EXPECT_TRUE(isxdigit(c));
    }
    EXPECT_TRUE(isspace(' '));
    EXPECT_TRUE(isspace('\t'));
    EXPECT_TRUE(isalpha('A') && isupper('A') && !islower('A'));
    // e acute, a Latin-1 letter
    EXPECT_TRUE(isalpha(0xe9) && islower(0xe9));
    EXPECT_FALSE(isdigit('a'));
    EXPECT_TRUE(ispunct('%'));
}

TEST(ctype, characters_past_the_table_have_no_class)
{
    for (int c = 256; c <= 0x10ffff; c++)
        if (classes_of(c) != 0)
        {
            ADD_FAILURE() << "character " << c << " has the classes " << classes_of(c);
            break;
        }

    // what date parsing and the format function ask (an Arabic-Indic digit,
    // an em space)
    unichar_t t_digit = 0x0663, t_space = 0x2003;
    EXPECT_FALSE(isdigit(t_digit));
    EXPECT_FALSE(isspace(t_space));
}

// char is signed on x86 and in the web engine, unsigned on Arm
TEST(ctype, bytes_over_127_as_signed_chars_have_no_class)
{
    for (int c = -128; c < 0; c++)
    {
        signed char t_byte = (signed char) c;
        EXPECT_EQ(classes_of(t_byte), 0) << "byte " << c;
        EXPECT_FALSE(isalpha(t_byte));
    }
    // EOF too
    EXPECT_EQ(classes_of(-1), 0);
}

#endif
