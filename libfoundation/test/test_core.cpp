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

#include "foundation.h"
#include "foundation-system.h"

// libFoundation finalized and initialized again in one process, as the
// engine's C++ tests do around each of their tests (engine/test: path,
// numbertext). MCFinalize released the empty array, set, data and proper
// list and the pending error but kept pointing at them, and MCArrayCreate,
// MCSetCreateWithIndices and MCDataCreateWithBytes hand out the kept empty
// value while it is not nil: the second MCInitialize retained a freed
// array (AddressSanitizer: heap-use-after-free in __MCArrayInitialize,
// 2026-12-05). The tests after this one run on the library as it is made
// again here, which tests the rest of it the same way.
TEST(core, initialize_again)
{
    MCSFinalize();
    MCFinalize();
    ASSERT_TRUE(MCInitialize());
    ASSERT_TRUE(MCSInitialize());

    EXPECT_FALSE(MCErrorIsPending());

    MCArrayRef t_array = nil;
    ASSERT_TRUE(MCArrayCreate(false, nil, nil, 0, t_array));
    EXPECT_TRUE(MCArrayIsEmpty(t_array));
    EXPECT_EQ(t_array, kMCEmptyArray);
    MCValueRelease(t_array);

    MCSetRef t_set = nil;
    ASSERT_TRUE(MCSetCreateWithIndices(nil, 0, t_set));
    EXPECT_TRUE(MCSetIsEmpty(t_set));
    EXPECT_EQ(t_set, kMCEmptySet);
    MCValueRelease(t_set);

    MCDataRef t_data = nil;
    ASSERT_TRUE(MCDataCreateWithBytes(nil, 0, t_data));
    EXPECT_EQ(MCDataGetLength(t_data), 0u);
    EXPECT_EQ(t_data, kMCEmptyData);
    MCValueRelease(t_data);

    const byte_t t_byte = 'x';
    ASSERT_TRUE(MCDataCreateWithBytes(&t_byte, 1, t_data));
    ASSERT_EQ(MCDataGetLength(t_data), 1u);
    EXPECT_EQ(MCDataGetByteAtIndex(t_data, 0), t_byte);
    MCValueRelease(t_data);

    MCProperListRef t_list = nil;
    ASSERT_TRUE(MCProperListCreate(nil, 0, t_list));
    EXPECT_TRUE(MCProperListIsEmpty(t_list));
    MCValueRelease(t_list);

    MCStringRef t_string = nil;
    ASSERT_TRUE(MCStringCreateWithCString("again", t_string));
    EXPECT_TRUE(MCStringIsEqualToCString(t_string, "again", kMCStringOptionCompareExact));
    MCValueRelease(t_string);
}
