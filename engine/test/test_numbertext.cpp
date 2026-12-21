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
#include "util.h"
#include "osspec.h"

#include <cmath>
#include <random>

// MCU_r8tos formats whole numbers directly (HyperXTalk pull request #628).
// Every number here is also formatted the way it always was, by sprintf and
// MCU_strip, and the two texts must be the same.

static void reference_r8tos(char *d, real8 n, uint2 fw, uint2 trailing, uint2 force)
{
    if (n < 0.0 && n >= -MC_EPSILON)
        n = 0.0;
    if (MCS_isfinite(n))
    {
        sprintf(d, "%0*.*f", fw, trailing, n);
        MCU_strip(d, trailing, force);
    }
    else
        sprintf(d, "%f", n);
    if (*d == '-')
    {
        bool t_is_zero = true;
        for (char *p = d + 1; *p != '\0'; ++p)
            if (*p == 'e')
                break;
            else if (*p != '.' && *p != '0')
            {
                t_is_zero = false;
                break;
            }
        if (t_is_zero)
            memmove(d, d + 1, strlen(d));
    }
}

static void check(real8 n, uint2 fw, uint2 trailing, uint2 force)
{
    char t_expected[R8L];
    reference_r8tos(t_expected, n, fw, trailing, force);

    char t_buffer[R8L];
    char *t_text = t_buffer;
    uint4 t_size = R8L;
    uint4 t_length = MCU_r8tos(t_text, t_size, n, fw, trailing, force);
    ASSERT_EQ(t_text, t_buffer);
    ASSERT_STREQ(t_text, t_expected) << n << " " << fw << " " << trailing << " " << force;
    ASSERT_EQ(t_length, strlen(t_expected));

    MCAutoStringRef t_string;
    ASSERT_TRUE(MCU_r8tos(n, fw, trailing, force, &t_string));
    ASSERT_TRUE(MCStringIsEqualToCString(*t_string, t_expected, kMCStringOptionCompareExact));
    double t_numeric;
    ASSERT_TRUE(MCStringGetNumericValue(*t_string, t_numeric));
    ASSERT_TRUE(t_numeric == n || (std::isnan(t_numeric) && std::isnan(n)));
}

// The kernel tests run without an environment, so the strings these checks
// make need libfoundation started and stopped around each test, as the path
// tests do.
class numbertext : public ::testing::Test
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

TEST_F(numbertext, awkward_whole_numbers_every_format)
{
    static const real8 s_values[] =
    {
        0.0, -0.0, 1, -1, 9, 10, -10, 99, 100, 123456789, -123456789,
        4294967295.0, 4294967296.0, 2147483647.0, -2147483648.0,
        1e15, -1e15, 9007199254740991.0, 9007199254740992.0, -9007199254740992.0,
        9007199254740994.0, 1e16, 1e20, 1e300, -1e300,
        0.5, -0.5, 1.5, 2.0000000001, -1e-20, 1e-20,
        INFINITY, -INFINITY,
    };
    for (real8 t_value : s_values)
        for (uint2 fw = 0; fw <= 70; fw += 1)
            for (uint2 trailing = 0; trailing <= 70; trailing += 1)
                for (uint2 force = 0; force <= 72; force += 3)
                    check(t_value, fw, trailing, force);
}

TEST_F(numbertext, random_whole_numbers)
{
    std::mt19937_64 t_random(628);
    for (int i = 0; i < 200000; i++)
    {
        int64_t t_whole = (int64_t)(t_random() % 20000000000000000ULL) - 10000000000000000LL;
        real8 t_value = (real8)(t_whole >> (t_random() % 60));
        check(t_value, t_random() % 20, t_random() % 12, t_random() % 14);
    }
}
