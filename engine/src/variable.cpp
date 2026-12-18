/* Copyright (C) 2003-2015 LiveCode Ltd.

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

#include "prefix.h"

#include "globdefs.h"
#include "parsedef.h"
#include "filedefs.h"
#include "objdefs.h"
#include "mcio.h"

#include "stack.h"
#include "card.h"
#include "field.h"
#include "handler.h"
#include "hndlrlst.h"

#include "scriptpt.h"
#include "mcerror.h"
#include "util.h"
#include "debug.h"
#include "globals.h"
#include "objectstream.h"
#include "parentscript.h"
#include "osspec.h"
#include "variable.h"
#include "literal.h"

#include <utility>

////////////////////////////////////////////////////////////////////////////////

// The frame allocator keeps one free list per block size, for each thread.
// Sizes are rounded up to a multiple of kMCFrameBlockGranularity; anything
// over kMCFrameBlockMaxSize goes straight to the heap, as does a block freed
// when its list already holds kMCFrameBlockListLimit bytes.
enum
{
    kMCFrameBlockGranularity = 16,
    kMCFrameBlockMaxSize = 256,
    kMCFrameBlockListCount = kMCFrameBlockMaxSize / kMCFrameBlockGranularity,
    kMCFrameBlockListLimit = 8192,
};

struct MCFrameBlock
{
    MCFrameBlock *next;
};

struct MCFrameBlockList
{
    MCFrameBlock *head;
    size_t count;
};

// Until a worker thread exists everything runs on the main thread, which uses
// plain static lists: reaching a thread_local is not free on every platform and
// this is hit on every handler call.  Once threading is enabled each thread
// uses its own thread_local lists.  A free block is just a block of memory, so
// it does not matter which list one came from or goes back to.  Both are
// zero-initialised, so no set-up is needed.
static MCFrameBlockList s_unthreaded_frame_blocks[kMCFrameBlockListCount];
static thread_local MCFrameBlockList s_frame_blocks[kMCFrameBlockListCount];

static inline MCFrameBlockList& MCFrameBlockListFor(size_t p_index)
{
    return g_MCVariableThreadingActive.load(std::memory_order_relaxed)
            ? s_frame_blocks[p_index] : s_unthreaded_frame_blocks[p_index];
}

void *MCFrameAllocate(size_t p_size)
{
    if (p_size > kMCFrameBlockMaxSize)
        return ::operator new(p_size, std::nothrow);
    
    // A request for no bytes still gets a distinct block.
    size_t t_index = p_size == 0 ? 0 : (p_size - 1) / kMCFrameBlockGranularity;
    
    MCFrameBlockList& t_list = MCFrameBlockListFor(t_index);
    if (t_list.head != nullptr)
    {
        MCFrameBlock *t_block = t_list.head;
        t_list.head = t_block->next;
        t_list.count -= 1;
        return t_block;
    }
    
    return ::operator new((t_index + 1) * kMCFrameBlockGranularity, std::nothrow);
}

void MCFrameDeallocate(void *p_block, size_t p_size)
{
    if (p_block == nullptr)
        return;
    
    if (p_size > kMCFrameBlockMaxSize)
    {
        ::operator delete(p_block);
        return;
    }
    
    size_t t_index = p_size == 0 ? 0 : (p_size - 1) / kMCFrameBlockGranularity;
    
    MCFrameBlockList& t_list = MCFrameBlockListFor(t_index);
    if ((t_list.count + 1) * (t_index + 1) * kMCFrameBlockGranularity > kMCFrameBlockListLimit)
    {
        ::operator delete(p_block);
        return;
    }
    
    MCFrameBlock *t_block = static_cast<MCFrameBlock *>(p_block);
    t_block->next = t_list.head;
    t_list.head = t_block;
    t_list.count += 1;
}

void MCFrameDrainForThread(void)
{
    for(size_t i = 0; i < kMCFrameBlockListCount; i++)
    {
        MCFrameBlockList& t_list = s_frame_blocks[i];
        while(t_list.head != nullptr)
        {
            MCFrameBlock *t_block = t_list.head;
            t_list.head = t_block->next;
            ::operator delete(t_block);
        }
        t_list.count = 0;
    }
}

////////////////////////////////////////////////////////////////////////////////

bool MCVariable::create(MCVariable*& r_var)
{
	MCVariable *self;
	self = new (nothrow) MCVariable;
	if (self == nil)
		return false;

	r_var = self;
	
	return true;
}

bool MCVariable::createwithname(MCNameRef p_name, MCVariable*& r_var)
{
	MCVariable *self;
	if (!create(self))
		return false;

    self->name.Reset(p_name);

	r_var = self;

	return true;
}

// This is only called by MCObject to create copies of prop sets.
bool MCVariable::createcopy(MCVariable& p_var, MCVariable*& r_new_var)
{
	MCVariable *self = nullptr;
	if (!create(self))
        return false;

    self->name.Reset(*p_var.name);
    p_var . value . valueref_value = self -> value . valueref_value;
    p_var . value . type = self -> value . type;

    r_new_var = self;

    return true;
}

bool MCVariable::encode(void *&r_buffer, uindex_t& r_size)
{
    IO_handle t_stream;
    t_stream = MCS_fakeopenwrite();
    if (t_stream == NULL)
        return false;

    IO_stat t_stat;
    t_stat = IO_NORMAL;

    if (value . type == kMCExecValueTypeArrayRef)
    {
        t_stat = IO_write_uint1(kMCEncodedValueTypeLegacyArray, t_stream);

        if (t_stat == IO_NORMAL)
            t_stat = MCArraySaveToHandleLegacy(value . arrayref_value, t_stream);
    }
    else if (value . type == kMCExecValueTypeDataRef)
    {
        t_stat = IO_write_uint1(kMCEncodedValueTypeString, t_stream);
        if (t_stat == IO_NORMAL)
            t_stat = IO_write(MCDataGetBytePtr(value . dataref_value), 1, MCDataGetLength(value . dataref_value), t_stream);
    }
    else if (value . type == kMCExecValueTypeStringRef)
    {
        t_stat = IO_write_uint1(kMCEncodedValueTypeString, t_stream);
        if (t_stat == IO_NORMAL)
            t_stat = IO_write_stringref_legacy(value . stringref_value, t_stream, false);
    }
    else if (value . type == kMCExecValueTypeNone)
    {
        t_stat = IO_write_uint1((uint1)kMCEncodedValueTypeEmpty, t_stream);
    }
    else if (MCExecTypeIsNumber(value . type))
    {
        double t_value = 0.0;
        if (value . type == kMCExecValueTypeUInt)
            t_value = (double)value . uint_value;
        else if (value . type == kMCExecValueTypeUInt)
            t_value = (double) value . int_value;
        else if (value . type == kMCExecValueTypeUInt)
            t_value = (double) value . float_value;
        else if (value . type == kMCExecValueTypeUInt)
            t_value = value . double_value;

        t_stat = IO_write_uint1((uint1)kMCEncodedValueTypeNumber, t_stream);

        if (t_stat == IO_NORMAL)
            t_stat = IO_write_real8(t_value, t_stream);
    }
    else
        t_stat = IO_ERROR;

    if (t_stat == IO_NORMAL)
    {
        char *t_buffer;
        size_t t_length;
        t_stat = MCS_closetakingbuffer(t_stream, (void*&)t_buffer, t_length);

        if (t_stat == IO_NORMAL)
        {
            r_buffer = t_buffer;
            r_size = t_length;
        }
        else
            delete t_buffer;
    }
    else
        MCS_close(t_stream);
    
    return t_stat == IO_NORMAL;
}

bool MCVariable::decode(void *p_buffer, uindex_t p_size)
{
    IO_handle t_stream;
    t_stream = MCS_fakeopen(p_buffer, p_size);
    if (t_stream == NULL)
        return false;

    IO_stat t_stat;
    t_stat = IO_NORMAL;

    uint8_t t_type;
    t_stat = IO_read_uint1((uint1*)&t_type, t_stream);
    if (t_stat == IO_NORMAL)
    {
        switch(t_type)
        {
        case kMCEncodedValueTypeEmpty:
            clear();
        break;
        case kMCEncodedValueTypeString:
        {
            MCAutoStringRef t_value;
            t_stat = IO_read_stringref_legacy(&t_value, t_stream, false);

            if (t_stat == IO_NORMAL)
                /* UNCHECKED */ setvalueref(*t_value);
        }
        break;
        case kMCEncodedValueTypeNumber:
        {
            real8 t_value;
            t_stat = IO_read_real8(&t_value, t_stream);

            if (t_stat == IO_NORMAL)
                setnvalue(t_value);
        }
        break;
        case kMCEncodedValueTypeLegacyArray:
        {
            MCAutoArrayRef t_array;
			if (!MCArrayCreateMutable(&t_array))
				t_stat = IO_ERROR;
				
			if (t_stat == IO_NORMAL)
            	t_stat = MCArrayLoadFromHandleLegacy(*t_array, t_stream);

            if (t_stat == IO_NORMAL && !setvalueref(*t_array))
                t_stat = IO_ERROR;
        }
		break;
        default:
            t_stat = IO_ERROR;
        break;
        }
    }

    MCS_close(t_stream);
    return t_stat == IO_NORMAL;
}

std::atomic<bool> g_MCVariableThreadingActive{false};

MCVariable::~MCVariable(void)
{
    MCExecTypeRelease(value);
    delete m_value_mutex;
}

////////////////////////////////////////////////////////////////////////////////

bool MCVariable::isuql(void) const
{
	return is_uql;
}

void MCVariable::clearuql(void)
{    
    if (!is_uql)
        return;

    // SN-2014-04-09 [[ Bug 12160 ]] Put after/before on an uninitialised, by-reference parameter inserts the variable's name in it
    // The content of a UQL value was not cleared when needed
    if (value . type == kMCExecValueTypeNameRef && MCNameIsEqualToCaseless(value . nameref_value, *name))
        clear();

    is_uql = false;
}

Boolean MCVariable::isclear(void) const
{
    return value . type == kMCExecValueTypeNone;
}

Boolean MCVariable::isfree(void) const
{
	return value . type == kMCExecValueTypeNone;
}

Boolean MCVariable::isarray(void) const
{
	return value . type == kMCExecValueTypeArrayRef;
}

Boolean MCVariable::isempty(void) const
{
	if (value . nameref_value== kMCEmptyName)
		return True;
	return value . type == kMCExecValueTypeStringRef && MCValueIsEmpty(value . stringref_value);
}

void MCVariable::clear(Boolean p_delete_buffer)
{
    MCExecTypeRelease(value);
    value . type = kMCExecValueTypeNone;
}

Exec_stat MCVariable::sets(const MCString& p_string)
{
	copysvalue(p_string);
	return ES_NORMAL;
}

void MCVariable::copysvalue(const MCString& p_string)
{
	MCStringRef t_string;
	if (MCStringCreateWithNativeChars((const char_t *)p_string . getstring(), p_string . getlength(), t_string))
	{
        MCExecTypeRelease(value);
        value . type = kMCExecValueTypeStringRef;
		value . stringref_value = t_string;
		return;
	}
}

void MCVariable::grab(char *p_buffer, uint32_t p_length)
{
	copysvalue(MCString(p_buffer, p_length));
	free(p_buffer);
}

void MCVariable::setnvalue(real8 p_number)
{
	MCExecTypeRelease(value);
	value . type = kMCExecValueTypeDouble;
    value . double_value = p_number;
}

bool MCVariable::setvalueref(MCValueRef p_value)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
	return setvalueref({}, false, p_value);
}

bool MCVariable::setvalueref(MCSpan<MCNameRef> p_path, bool p_case_sensitive, MCValueRef p_value)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
	if (p_path.empty())
	{
		MCValueRef t_new_value;
		if (!MCValueCopy(p_value, t_new_value))
			return false;
        
		MCExecTypeRelease(value);
		MCExecTypeSetValueRef(value, t_new_value);
		return true;
	}

	if (!converttomutablearray())
		return false;

    MCAutoValueRef t_copied_value;
    if (!MCValueCopy(p_value, &t_copied_value))
        return false;

    if (MCArrayStoreValueOnPath(value . arrayref_value, p_case_sensitive, p_path, *t_copied_value))
		return true;

	return false;
}

MCValueRef MCVariable::getvalueref(void)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
	if (!is_uql)
    {
        if (!MCExecTypeIsValueRef(value . type))
        {
            MCExecContext ctxt(nil, nil, nil);
            /* UNCHECKED */ MCExecTypeConvertAndReleaseAlways(ctxt, value . type, &value, kMCExecValueTypeValueRef, &value);
            // SN-2014-07-28: [[ Bug 12937 ]] The value stored is now a valueRef
            value . type = kMCExecValueTypeValueRef;
        }
        
        return value . valueref_value;
    }
	return *name;
}

MCValueRef MCVariable::getvalueref(MCSpan<MCNameRef> p_path, bool p_case_sensitive)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
	if (p_path.empty())
		return getvalueref();

	MCValueRef t_value;
	if (value . type == kMCExecValueTypeArrayRef &&
            MCArrayFetchValueOnPath(value . arrayref_value, p_case_sensitive, p_path, t_value))
		return t_value;

	return kMCEmptyString;
}

bool MCVariable::copyasexecvalue(MCExecValue& r_value)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    MCExecTypeCopy(value, r_value);
    return true;
}

MCExecValue MCVariable::getexecvalue(void)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    return value;
}

bool MCVariable::copyasvalueref(MCValueRef& r_value)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    return copyasvalueref({}, false, r_value);
}

bool MCVariable::copyasvalueref(MCSpan<MCNameRef> p_path, bool p_case_sensitive, MCValueRef& r_value)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    return MCValueCopy(getvalueref(p_path, p_case_sensitive), r_value);
}

bool MCVariable::eval(MCExecContext& ctxt, MCValueRef& r_value)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    return eval(ctxt, {}, r_value);
}

bool MCVariable::eval(MCExecContext& ctxt, MCSpan<MCNameRef> p_path, MCValueRef& r_value)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    return copyasvalueref(p_path, ctxt . GetCaseSensitive(), r_value);
}

bool MCVariable::eval_ctxt(MCExecContext& ctxt, MCExecValue& r_value)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    MCExecTypeCopy(value, r_value);
    return true;
}

bool MCVariable::eval_ctxt(MCExecContext& ctxt, MCSpan<MCNameRef> p_path, MCExecValue& r_value)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    if (p_path.empty())
        return eval_ctxt(ctxt, r_value);
    
    if (copyasvalueref(p_path, ctxt . GetCaseSensitive(), r_value . valueref_value))
    {
        r_value . type = kMCExecValueTypeValueRef;
        return true;
    }
    return false;
}

bool MCVariable::set(MCExecContext& ctxt, MCValueRef p_value, MCVariableSettingStyle p_setting)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    return set(ctxt, p_value, {}, p_setting);
}

bool MCVariable::set(MCExecContext& ctxt, MCValueRef p_value, MCSpan<MCNameRef> p_path, MCVariableSettingStyle p_setting)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    if (p_setting != kMCVariableSetInto)
        return modify(ctxt, p_value, p_path, p_setting);
    
    if (setvalueref(p_path, ctxt . GetCaseSensitive(), p_value))
    {
        synchronize(ctxt, true);
        return true;
    }
    
    return false;
}

bool MCVariable::give_value(MCExecContext& ctxt, MCExecValue p_value, MCVariableSettingStyle p_setting)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    if (p_setting != kMCVariableSetInto)
        return modify_ctxt(ctxt, p_value, p_setting);
    
    if (MCExecTypeIsValueRef(p_value . type))
    {
        setvalueref(p_value . valueref_value);
        MCValueRelease(p_value . valueref_value);
    }
    else
    {
        MCExecTypeRelease(value);
        value = p_value;
    }
    
    // SN-2014-09-18 [[ Bug 13453 ]] give_value should notify the debugger about it
    synchronize(ctxt, true);
    return true;
}

bool MCVariable::give_value(MCExecContext& ctxt, MCExecValue p_value, MCSpan<MCNameRef> p_path, MCVariableSettingStyle p_setting)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    if (p_setting != kMCVariableSetInto)
        return modify_ctxt(ctxt, p_value, p_path, p_setting);
    
    if (p_path.empty())
        return give_value(ctxt, p_value, p_setting);
    
    MCAutoValueRef t_value;
    MCExecTypeConvertAndReleaseAlways(ctxt, p_value . type, &p_value, kMCExecValueTypeValueRef, &(&t_value));
    
    if (!ctxt . HasError() && setvalueref(p_path, ctxt . GetCaseSensitive(), *t_value))
    {
        synchronize(ctxt, true);
        return true;
    }
    
    return false;
}

bool MCVariable::can_become_data(MCExecContext& ctxt, MCSpan<MCNameRef> p_path)
{
    MCValueRef t_current_value;
    t_current_value = nil;
 
    if (p_path.empty())
    {
        // If we are already data, then we can stay data
        if (value . type == kMCExecValueTypeDataRef)
            return true;
        
        // If we are anything other than a value, we can always convert to data safely
        if (!MCExecTypeIsValueRef(value . type))
            return true;
        
        // Otherwise, check the value ref
        t_current_value = value . valueref_value;
    }
    else
        t_current_value = getvalueref(p_path, ctxt . GetCaseSensitive());
    
    // The only values that cannot convert losslessly to data are strings or names that contain non-native characters
    if (MCValueGetTypeCode(t_current_value) == kMCValueTypeCodeString)
        return MCStringIsNative((MCStringRef)t_current_value);
    
    if (MCValueGetTypeCode(t_current_value) == kMCValueTypeCodeName)
        return MCStringIsNative(MCNameGetString((MCNameRef)t_current_value));
    
    return true;
}

bool MCVariable::modify(MCExecContext& ctxt, MCValueRef p_value, MCVariableSettingStyle p_setting)
{
	return modify(ctxt, p_value, {}, p_setting);
}

bool MCVariable::modify_data(MCExecContext& ctxt, MCDataRef p_data, MCSpan<MCNameRef> p_path, MCVariableSettingStyle p_setting)
{    
	if (p_path.empty())
	{
        if (!converttomutabledata(ctxt))
            return false;
        
        bool t_success = false;
        // SN-2014-04-11 [[ FasterVariable ]] now chose between appending or prepending
        if (p_setting == kMCVariableSetAfter)
            t_success = MCDataAppend(value . dataref_value, p_data);
        else if (p_setting == kMCVariableSetBefore)
            t_success = MCDataPrepend(value . dataref_value, p_data);
        
        if (!t_success)
			return false;
        
        synchronize(ctxt, true);
        
		return true;
	}
    
	MCValueRef t_current_value;
	t_current_value = getvalueref(p_path, ctxt . GetCaseSensitive());

    MCDataRef t_value_as_data;
    t_value_as_data = nil;
    // SN-2014-04-11 [[ FasterVariable ]] now chose between appending or prepending
	if (ctxt . ConvertToData(t_current_value, t_value_as_data) &&
	    MCDataMutableCopyAndRelease(t_value_as_data, t_value_as_data) &&
		((p_setting == kMCVariableSetAfter && MCDataAppend(t_value_as_data, p_data)) ||
         (p_setting == kMCVariableSetBefore && MCDataPrepend(t_value_as_data, p_data))) &&
		setvalueref(p_path, ctxt . GetCaseSensitive(), t_value_as_data))
	{
		MCValueRelease(t_value_as_data);
        synchronize(ctxt, true);
		return true;
	}
    
	MCValueRelease(t_value_as_data);
	return false;
}

bool MCVariable::modify_string(MCExecContext& ctxt, MCStringRef p_value, MCSpan<MCNameRef> p_path, MCVariableSettingStyle p_setting)
{
    if (p_path.empty())
    {
        if (!converttomutablestring(ctxt))
            return false;
        
        bool t_success = false;
        // SN-2014-04-11 [[ FasterVariable ]] now chose between appending or prepending
        // The value is now a stringref
        if (p_setting == kMCVariableSetAfter)
            t_success = MCStringAppend(value . stringref_value, p_value);
        else if (p_setting == kMCVariableSetBefore)
            t_success = MCStringPrepend(value . stringref_value, p_value);
        
        if (!t_success)
            return false;
        
        synchronize(ctxt, true);
        
        return true;
    }
    
    MCValueRef t_current_value;
    t_current_value = getvalueref(p_path, ctxt . GetCaseSensitive());
    
    MCStringRef t_current_value_as_string;
    t_current_value_as_string = nil;
    // SN-2014-04-11 [[ FasterVariable ]] now chose between appending or prepending
    if (ctxt . ConvertToString(t_current_value, t_current_value_as_string) &&
        MCStringMutableCopyAndRelease(t_current_value_as_string, t_current_value_as_string) &&
        ((p_setting == kMCVariableSetAfter && MCStringAppend(t_current_value_as_string, p_value)) ||
         (p_setting == kMCVariableSetBefore && MCStringPrepend(t_current_value_as_string, p_value))) &&
        setvalueref(p_path, ctxt . GetCaseSensitive(), t_current_value_as_string))
    {
        MCValueRelease(t_current_value_as_string);
        synchronize(ctxt, true);
        return true;
    }
    
    MCValueRelease(t_current_value_as_string);
    return false;
}

bool MCVariable::modify(MCExecContext& ctxt, MCValueRef p_value, MCSpan<MCNameRef> p_path, MCVariableSettingStyle p_setting)
{
    if (MCValueGetTypeCode(p_value) == kMCValueTypeCodeData && can_become_data(ctxt, p_path))
        return modify_data(ctxt, (MCDataRef)p_value, p_path, p_setting);

    MCAutoStringRef t_value;
    if (!ctxt . ConvertToString(p_value, &t_value))
        return false;
    
    return modify_string(ctxt, *t_value, p_path, p_setting);
}

bool MCVariable::modify_ctxt(MCExecContext& ctxt, MCExecValue p_value, MCVariableSettingStyle p_setting)
{
	return modify_ctxt(ctxt, p_value, {}, p_setting);
}

bool MCVariable::modify_ctxt(MCExecContext& ctxt, MCExecValue p_value, MCSpan<MCNameRef> p_path, MCVariableSettingStyle p_setting)
{
    if (MCExecTypeIsValueRef(p_value.type) &&
        MCValueGetTypeCode(p_value.valueref_value) == kMCValueTypeCodeData)
    {
        if (can_become_data(ctxt, p_path))
        {
            // AL-2014-11-20: In this codepath, we are taking the value rather than retaining, so make sure the DataRef is released.
            MCAutoDataRef t_value;
            MCExecTypeConvertAndReleaseAlways(ctxt, p_value . type, &p_value, kMCExecValueTypeDataRef, &(&t_value));
            return modify_data(ctxt, *t_value, p_path, p_setting);
        }
    }
    
    MCAutoStringRef t_value;
    MCExecTypeConvertAndReleaseAlways(ctxt, p_value . type, &p_value, kMCExecValueTypeStringRef, &(&t_value));
    
    if (ctxt . HasError())
        return ctxt . IgnoreLastError(), false;
    
    return modify_string(ctxt, *t_value, p_path, p_setting);
}

bool MCVariable::replace(MCExecContext& ctxt, MCValueRef p_replacement, MCRange p_range)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    return replace(ctxt, p_replacement, p_range, {});
}

bool MCVariable::replace_data(MCExecContext& ctxt, MCDataRef p_replacement, MCRange p_range, MCSpan<MCNameRef> p_path)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    if (p_path.empty())
    {
        if (!converttomutabledata(ctxt))
            return false;
            
        // We are now sure to have a dataref in our ExecValue
        MCDataReplace(value . dataref_value, p_range, (MCDataRef)p_replacement);
        
        synchronize(ctxt, true);
        
        return true;
    }
    
    MCValueRef t_current_value;
    t_current_value = getvalueref(p_path, ctxt . GetCaseSensitive());
    
    MCDataRef t_current_value_as_data;
    t_current_value_as_data = nil;
        
    if (ctxt . ConvertToData(t_current_value, t_current_value_as_data) &&
        MCDataMutableCopyAndRelease(t_current_value_as_data, t_current_value_as_data) &&
        MCDataReplace(t_current_value_as_data, p_range, (MCDataRef)p_replacement) &&
        setvalueref(p_path, ctxt . GetCaseSensitive(), t_current_value_as_data))
    {
        MCValueRelease(t_current_value_as_data);
        synchronize(ctxt, true);
        return true;
    }
        
    MCValueRelease(t_current_value_as_data);
    return false;
}

bool MCVariable::replace_string(MCExecContext& ctxt, MCStringRef p_replacement, MCRange p_range, MCSpan<MCNameRef> p_path)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    if (p_path.empty())
    {
        if (!converttomutablestring(ctxt))
            return false;
        
        // We are now sure to have a stringref in our ExecValue
        MCStringReplace(value . stringref_value, p_range, p_replacement);
        
        synchronize(ctxt, true);
        
        return true;
    }
    
    MCValueRef t_current_value;
    t_current_value = getvalueref(p_path, ctxt . GetCaseSensitive());
    
    MCStringRef t_current_value_as_string;
    t_current_value_as_string = nil;
    // SN-2014-04-11 [[ FasterVariable ]] now chose between appending or prepending
    if (ctxt . ConvertToString(t_current_value, t_current_value_as_string) &&
        MCStringMutableCopyAndRelease(t_current_value_as_string, t_current_value_as_string) &&
        MCStringReplace(t_current_value_as_string, p_range, p_replacement) &&
        setvalueref(p_path, ctxt . GetCaseSensitive(), t_current_value_as_string))
    {
        MCValueRelease(t_current_value_as_string);
        synchronize(ctxt, true);
        return true;
    }
    
    MCValueRelease(t_current_value_as_string);
    return false;
}

bool MCVariable::replace(MCExecContext& ctxt, MCValueRef p_replacement, MCRange p_range, MCSpan<MCNameRef> p_path)
{
    if (MCValueGetTypeCode(p_replacement) == kMCValueTypeCodeData && can_become_data(ctxt, p_path))
        return replace_data(ctxt, (MCDataRef)p_replacement, p_range, p_path);
    
    MCAutoStringRef t_replacement;
    if (!ctxt . ConvertToString(p_replacement, &t_replacement))
        return false;
    
    return replace_string(ctxt, *t_replacement, p_range, p_path);
}

bool MCVariable::deleterange(MCExecContext& ctxt, MCRange p_range)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    if (value . type == kMCExecValueTypeDataRef)
        return replace_data(ctxt, kMCEmptyData, p_range, {});
    
    return replace_string(ctxt, kMCEmptyString, p_range, {});
}

bool MCVariable::deleterange(MCExecContext& ctxt, MCRange p_range, MCSpan<MCNameRef> p_path)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
    if (MCValueGetTypeCode(getvalueref(p_path, ctxt . GetCaseSensitive())) == kMCValueTypeCodeData)
        return replace_data(ctxt, kMCEmptyData, p_range, p_path);
    
    return replace_string(ctxt, kMCEmptyString, p_range, p_path);
}

bool MCVariable::remove(MCExecContext& ctxt)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
	return remove(ctxt, {});
}

bool MCVariable::remove(MCExecContext& ctxt, MCSpan<MCNameRef> p_path)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
	if (p_path.empty())
	{
		clear();
		
		if (is_env)
		{
            MCStringRef t_name_string = MCNameGetString(*name);
			if (!isdigit(MCStringGetNativeCharAtIndex(t_name_string, 1)) && MCStringGetNativeCharAtIndex(t_name_string, 1) != '#')
			{
				MCAutoStringRef t_env;
				/* UNCHECKED */ MCStringCopySubstring(MCNameGetString(*name), MCRangeMake(1, MCStringGetLength(t_name_string)), &t_env);
				MCS_unsetenv(*t_env);
			}
		}
	}
    
	if (value . type != kMCExecValueTypeArrayRef)
		return true;
    
	if (!converttomutablearray())
		return false;
    
	MCArrayRemoveValueOnPath(value . arrayref_value, ctxt . GetCaseSensitive(), p_path);
    
	return true;
    
}


bool MCVariable::converttomutablearray(void)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
	if (value . type == kMCExecValueTypeArrayRef)
	{
        if (!MCArrayIsMutable(value . arrayref_value))
        {
            MCArrayRef t_array;
            if (!MCArrayMutableCopyAndRelease(value . arrayref_value, t_array))
                return false;
            value . arrayref_value = t_array;
        }
	}
	else
	{
		MCArrayRef t_array;
		if (!MCArrayCreateMutable(t_array))
			return false;
		MCExecTypeRelease(value);
		MCExecTypeSetValueRef(value, t_array);
	}

	return true;
}

bool MCVariable::converttoarrayofstrings(MCExecContext& ctxt)
{
	return false;
}

bool MCVariable::converttomutablestring(MCExecContext& ctxt)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
	if (value . type != kMCExecValueTypeStringRef)
	{
		MCStringRef t_string = nil;
        
        // If we have nothing stored, we don't try to convert - but we may need to release kMCNull in case it has been stored
        if (value . type != kMCExecValueTypeNone)
            MCExecTypeConvertAndReleaseAlways(ctxt, value . type, &value, kMCExecValueTypeStringRef, &t_string);
        else
            MCExecTypeRelease(value);
        
        if (t_string == nil || ctxt . HasError())
        {
            MCStringRef t_mutable_string;
            ctxt . IgnoreLastError();
            if (MCStringCreateMutable(0, t_mutable_string))
            {
                MCExecTypeRelease(value);
                MCExecTypeSetValueRef(value, t_mutable_string);
                return true;
            }
            
            return false;
        }
        else
        {
            MCExecTypeSetValueRef(value, t_string);
        }
	}
    
    if (!MCStringIsMutable(value . stringref_value))
    {
        MCStringRef t_mutable_string;
        if (MCStringMutableCopyAndRelease(value . stringref_value, t_mutable_string))
        {
            value . stringref_value = t_mutable_string;
            return true;
        }
        return false;
    }
    return true;
}

bool MCVariable::converttomutabledata(MCExecContext& ctxt)
{
    MCVariableOptionalLock t_lock(m_value_mutex);
	if (value . type != kMCExecValueTypeDataRef)
	{
		MCAutoStringRef t_string;
        
        // If we have nothing stored, we don't try to convert - but we may need to release kMCNull in case it has been stored
        if (value . type != kMCExecValueTypeNone)
            MCExecTypeConvertAndReleaseAlways(ctxt, value . type, &value, kMCExecValueTypeStringRef, &(&t_string));
        else
            MCExecTypeRelease(value);
        
        if (*t_string == nil || ctxt . HasError())
        {
            MCDataRef t_mutable_data;
            ctxt . IgnoreLastError();
            if (MCDataCreateMutable(0, t_mutable_data))
            {
                MCExecTypeRelease(value);
                MCExecTypeSetValueRef(value, t_mutable_data);
                return true;
            }
            
            return false;
        }
        else
        {
            MCDataRef t_data;
            if (!ctxt . ConvertToData(*t_string, t_data))
                return false;
            
            MCExecTypeSetValueRef(value, t_data);
        }
	}
    
    if (!MCDataIsMutable(value . dataref_value))
    {
        MCDataRef t_mutable_data;
        if (MCDataMutableCopyAndRelease(value . dataref_value, t_mutable_data))
        {
            value . dataref_value = t_mutable_data;
            return true;
        }
        return false;
    }
    return true;
}

////////////////////////////////////////////////////////////////////////////////

MCVariable *MCVariable::lookupglobal_cstring(const char *p_name)
{
    MCAutoStringRef t_string;
    /* UNCHECKED */ MCStringCreateWithCString(p_name, &t_string);

	// If we can't find an existing name, then there can be no global with
	// name 'p_name'.
	MCNameRef t_name;
	t_name = MCNameLookupCaseless(*t_string);
	if (t_name == nil)
		return nil;

	// The name is in use, so check to see if there is a global using it.
	return lookupglobal(t_name);
}

// Serialises lookup, creation and insertion on the MCglobals list.  A worker
// can declare a global (ensureglobal) at the same moment as the main script or
// another worker, so the list needs protecting once workers exist.  Used via
// MCVariableOptionalLock, so it costs nothing until the first worker starts.
// Recursive because ensureglobal calls lookupglobal.
static std::recursive_mutex s_globals_list_mutex;

MCVariable *MCVariable::lookupglobal(MCNameRef p_name)
{
	MCVariableOptionalLock t_list_lock(&s_globals_list_mutex);

	// See if the global already exists.
	for(MCVariable *t_var = MCglobals; t_var != nil; t_var = t_var -> next)
		if (t_var -> hasname(p_name))
			return t_var;

	return nil;
}

bool MCVariable::ensureglobal(MCNameRef p_name, MCVariable*& r_var)
{
	// Hold the list lock across check-then-create-then-insert, so two threads
	// declaring the same new global end up sharing one variable.
	MCVariableOptionalLock t_list_lock(&s_globals_list_mutex);

	// First check to see if the global variable already exists
	MCVariable *t_var;
	t_var = lookupglobal(p_name);
	if (t_var != nil)
	{
		r_var = t_var;
		return true;
	}

	// Didn't find one, so create a shiny new one!
	MCVariable *t_new_global;
	if (!createwithname(p_name, t_new_global))
		return false;

	if (MCStringGetNativeCharAtIndex(MCNameGetString(p_name), 0) == '$')
    {
        MCAutoStringRef t_env;
        /* UNCHECKED */ MCStringCopySubstring(MCNameGetString(p_name),
                                              MCRangeMake(1, MCStringGetLength(MCNameGetString(p_name))),
                                              &t_env);
            
        MCAutoStringRef t_value;
        if (MCS_getenv(*t_env, &t_value))
            t_new_global -> setvalueref(*t_value);

        t_new_global -> is_env = true;
    }

	t_new_global -> is_global = true;
	// Globals can be shared with workers; locals never get a mutex.
	t_new_global -> makethreadshared();

	t_new_global -> next = MCglobals;
	MCglobals = t_new_global;

	r_var = t_new_global;

	return true;
}

////////////////////////////////////////////////////////////////////////////////

void MCVariable::synchronize(MCExecContext& ctxt, bool p_notify)
{
    // Nearly every variable is neither an environment variable nor the
    // message box, and is not being watched by the debugger, so there is
    // nothing to bring up to date.
    if (!is_env && !is_msg && !(p_notify && MCnwatchedvars != 0))
        return;
    
    MCExecValue t_value;
    MCAutoStringRef t_stringref_value;
	if (is_env)
	{
        MCStringRef t_name_string = MCNameGetString(*name);
		if (!isdigit(MCStringGetNativeCharAtIndex(t_name_string, 1)) && MCStringGetNativeCharAtIndex(t_name_string, 1) != '#')
		{
            MCExecTypeCopy(value, t_value);
            MCExecTypeConvertAndReleaseAlways(ctxt, t_value . type, &t_value, kMCExecValueTypeStringRef, &(&t_stringref_value));
            if (!ctxt . HasError())
            {
                MCAutoStringRef t_env;
				/* UNCHECKED */ MCStringCopySubstring(MCNameGetString(*name), MCRangeMake(1, MCStringGetLength(MCNameGetString(*name))), &t_env);
				MCS_setenv(*t_env, *t_stringref_value);
            }
		}
	}
	else if (is_msg)
    {
        MCExecTypeCopy(value, t_value);
        MCExecTypeConvertAndReleaseAlways(ctxt, t_value . type, &t_value, kMCExecValueTypeStringRef, &(&t_stringref_value));
        if (!ctxt . HasError())
            MCB_setmsg(ctxt, *t_stringref_value);
	}
    
	if (p_notify && MCnwatchedvars)
	{
		uint2 i;
		for (i = 0 ; i < MCnwatchedvars ; i++)
		{
			if ((!MCwatchedvars[i].object.IsValid() || MCwatchedvars[i].object == ctxt.GetObject())
				&& (!MCwatchedvars[i].handlername.IsSet() 
					|| (ctxt.GetHandler() != nil && ctxt.GetHandler()->hasname(*MCwatchedvars[i].handlername)))
				&& hasname(*MCwatchedvars[i].varname))
			{
				// If this is a global watch (object == handlername == nil) then
				// check that this var is a global - if not carry on the search.
				if (!MCwatchedvars[i].object.IsBound() &&
					!MCwatchedvars[i].handlername.IsSet() &&
					!is_global)
					continue;

				if (MCwatchedvars[i].expression.IsSet() && !MCStringIsEmpty(*MCwatchedvars[i].expression))
				{
                    MCAutoValueRef t_val;
                    ctxt.eval(ctxt, *MCwatchedvars[i].expression, &t_val);
                    
					MCAutoBooleanRef t_bool;
					if (!ctxt.HasError() && ctxt.ConvertToBoolean(*t_val, &t_bool) && *t_bool == kMCTrue)
						MCB_setvalue(ctxt, value, *name);
				}
				else
                {
                    MCB_setvalue(ctxt, value, *name);
                }
                
				break;
			}
		}
	}
}

MCVarref *MCVariable::newvarref(void)
{
	if (!is_deferred)
		return new MCVarref(this);

	return new MCDeferredVarref(this);
}

////////////////////////////////////////////////////////////////////////////////

MCContainer *MCContainer::createarray(uindex_t p_count)
{
    // Always ask for room for at least one container, so that there is valid
    // storage to refer to even when a call has no container arguments.
    void *t_storage = MCFrameAllocate((p_count != 0 ? p_count : 1) * sizeof(MCContainer));
    if (t_storage == nullptr)
        return nullptr;
    
    MCContainer *t_containers = static_cast<MCContainer *>(t_storage);
    for(uindex_t i = 0; i < p_count; i++)
        ::new (static_cast<void *>(&t_containers[i])) MCContainer;
    
    return t_containers;
}

void MCContainer::destroyarray(MCContainer *p_containers, uindex_t p_count)
{
    if (p_containers == nullptr)
        return;
    
    for(uindex_t i = p_count; i > 0; i--)
        p_containers[i - 1].~MCContainer();
    
    MCFrameDeallocate(p_containers, (p_count != 0 ? p_count : 1) * sizeof(MCContainer));
}

MCContainer::~MCContainer(void)
{
    /* If the path_length < 6, then use fallthrough to release each element
     * explicitly. This should compile to a 'jump' followed by straight thru
     * execution on most archs. */
    switch(m_path_length)
    {
    case 6:
        MCValueRelease(m_short_path[5]);
    case 5:
        MCValueRelease(m_short_path[4]);
    case 4:
        MCValueRelease(m_short_path[3]);
    case 3:
        MCValueRelease(m_short_path[2]);
    case 2:
        MCValueRelease(m_short_path[1]);
    case 1:
        MCValueRelease(m_short_path[0]);
    case 0:
        break;
    default:
        for(unsigned i = 0; i < m_path_length; i++)
            MCValueRelease(m_long_path[i]);
        MCMemoryDeleteArray(m_long_path);
        break;
    }
}

bool MCContainer::eval(MCExecContext& ctxt, MCValueRef& r_value)
{
    return m_variable -> eval(ctxt, getpath(), r_value);
}

bool MCContainer::set(MCExecContext& ctxt, MCValueRef p_value, MCVariableSettingStyle p_setting)
{
	return m_variable -> set(ctxt, p_value, getpath(), p_setting);
}

bool MCContainer::eval_ctxt(MCExecContext& ctxt, MCExecValue& r_value)
{
    return m_variable -> eval_ctxt(ctxt, getpath(), r_value);
}

bool MCContainer::give_value(MCExecContext& ctxt, MCExecValue p_value, MCVariableSettingStyle p_setting)
{
	return m_variable -> give_value(ctxt, p_value, getpath(), p_setting);
}

bool MCContainer::replace(MCExecContext &ctxt, MCValueRef p_replacement, MCRange p_range)
{
    return m_variable -> replace(ctxt, p_replacement, p_range, getpath());
}

bool MCContainer::deleterange(MCExecContext &ctxt, MCRange p_range)
{
    return m_variable -> deleterange(ctxt, p_range, getpath());
}

bool MCContainer::remove(MCExecContext& ctxt)
{
	return m_variable -> remove(ctxt, getpath());
}

bool MCContainer::set_valueref(MCValueRef p_value)
{
    m_variable -> clearuql();
    return m_variable -> setvalueref(getpath(), false, p_value);
}

MCValueRef MCContainer::get_valueref()
{
	return m_variable -> getvalueref(getpath(), false);
}

bool MCContainer::clear(void)
{
	return set_valueref(kMCEmptyString);
}

bool MCContainer::set_real(double p_real)
{
    if (m_path_length == 0)
    {
        m_variable -> setnvalue(p_real);
        return true;
    }
    
	MCAutoNumberRef t_number;
	if (!MCNumberCreateWithReal(p_real, &t_number))
		return false;
	return set_valueref(*t_number);
}

MCSpan<MCNameRef> MCContainer::getpath()
{
    MCNameRef *t_path = nullptr;
    if (m_path_length <= sizeof(m_short_path) / sizeof(m_short_path[0]))
        t_path = m_short_path;
    else
        t_path = m_long_path;
    return MCMakeSpan(t_path, m_path_length);
}

////////////////////////////////////////////////////////////////////////////////

MCVarref::~MCVarref()
{
    if (dimensions <= 1)
        delete exp;
    else
    {
        for(uint4 i = 0; i < dimensions; ++i)
            delete exps[i];
        MCMemoryDeleteArray(exps); /* Allocated with MCMemoryNewArray() */
    }
}

MCVariable *MCVarref::fetchvar(MCExecContext& ctxt)
{
	// MW-2009-01-28: [[ Inherited parentScripts ]]
	// If we are in parentScript context, then fetch the script local from there,
	// otherwise use the information stored in this.
	MCParentScriptUse *t_parentscript;
	t_parentscript = ctxt . GetParentScript();
	if (!isscriptlocal || t_parentscript == NULL)
	{
		if (ref != NULL)
			return ref;
        
		return handler -> getvar(index, isparam);
	}
	
	return t_parentscript -> GetVariable(index);
}

MCContainer *MCVarref::fetchcontainer(MCExecContext& ctxt)
{
	// MW-2009-01-28: [[ Inherited parentScripts ]]
	// If we are in parentScript context, then fetch the script local from there,
	// otherwise use the information stored in this.
	MCParentScriptUse *t_parentscript;
	t_parentscript = ctxt . GetParentScript();
	if (!isscriptlocal || t_parentscript == NULL)
		return handler -> getcontainer(index, isparam);
    
    return nil;
}

MCVariable *MCVarref::fetchwholevar(MCExecContext& ctxt)
{
    if (dimensions != 0 || isparam)
        return nullptr;
    
    // A deferred variable is computed by MCDeferredVarref::evalcontainer, so
    // it has to go the long way round until that has happened.
    if (ref != nullptr && ref->isdeferred())
        return nullptr;
    
    return fetchvar(ctxt);
}

void MCVarref::eval_ctxt(MCExecContext &ctxt, MCExecValue &r_value)
{
    // The common cases - a whole variable, or a whole parameter - can be read
    // directly rather than through a temporary container.
    if (dimensions == 0)
    {
        if (isparam)
        {
            if (fetchcontainer(ctxt)->eval_ctxt(ctxt, r_value))
                return;
            
            ctxt . Throw();
            return;
        }
        
        MCVariable *t_var = fetchwholevar(ctxt);
        if (t_var != nullptr)
        {
            if (t_var->eval_ctxt(ctxt, MCSpan<MCNameRef>(), r_value))
                return;
            
            ctxt . Throw();
            return;
        }
    }
    
    MCContainer t_container;
    if (evalcontainer(ctxt, t_container)
            && t_container.eval_ctxt(ctxt, r_value))
        return;
    
    ctxt . Throw();
}

bool MCVarref::evalcontainer(MCExecContext& ctxt, MCContainer& r_container)
{
    return resolve(ctxt, r_container);
}

MCVarref *MCVarref::getrootvarref(void)
{
	return this;
}

bool MCVarref::set(MCExecContext& ctxt, MCValueRef p_value, MCVariableSettingStyle p_setting)
{
    // As for eval_ctxt, a whole variable or parameter is written directly.
    if (dimensions == 0)
    {
        if (isparam)
            return fetchcontainer(ctxt)->set(ctxt, p_value, p_setting);
        
        MCVariable *t_var = fetchwholevar(ctxt);
        if (t_var != nullptr)
            return t_var->set(ctxt, p_value, MCSpan<MCNameRef>(), p_setting);
    }
    
	MCContainer t_container;
    if (!evalcontainer(ctxt, t_container))
		return false;
	
	return t_container.set(ctxt, p_value, p_setting);
}

bool MCVarref::give_value(MCExecContext& ctxt, MCExecValue p_value, MCVariableSettingStyle p_setting)
{
    // As for eval_ctxt, a whole variable or parameter is written directly.
    if (dimensions == 0)
    {
        if (isparam)
            return fetchcontainer(ctxt)->give_value(ctxt, p_value, p_setting);
        
        MCVariable *t_var = fetchwholevar(ctxt);
        if (t_var != nullptr)
            return t_var->give_value(ctxt, p_value, MCSpan<MCNameRef>(), p_setting);
    }
    
    MCContainer t_container;
    if (!evalcontainer(ctxt, t_container))
		return false;
	
    return t_container.give_value(ctxt, p_value, p_setting);
}

bool MCVarref::replace(MCExecContext &ctxt, MCValueRef p_replacement, MCRange p_range)
{
    MCContainer t_container;
    if (!evalcontainer(ctxt, t_container))
        return false;
    
    return t_container.replace(ctxt, p_replacement, p_range);
}

bool MCVarref::deleterange(MCExecContext &ctxt, MCRange p_range)
{
    MCContainer t_container;
    if (!evalcontainer(ctxt, t_container))
        return false;
    
    return t_container.deleterange(ctxt, p_range);
}

Parse_stat MCVarref::parsearray(MCScriptPoint &sp)
{
	Symbol_type type;

	for(;;)
	{
		if (sp.next(type) != PS_NORMAL)
			return PS_NORMAL;

		if (type != ST_LB)
		{
			sp.backup();
			return PS_NORMAL;
		}

		MCExpression *t_new_dimension = NULL;
		bool t_rb_consumed = false;

		if (dimensions < 255)
		{
			MCScriptPoint t_saved_sp(sp);
			MCerrorlock++;
			bool t_parse_ok = (sp.parseexp(False, True, &t_new_dimension) == PS_NORMAL);
			MCerrorlock--;

			if (!t_parse_ok)
			{
				// parseexp may have partially allocated an expression; discard it
				if (t_new_dimension != NULL)
				{
					delete t_new_dimension;
					t_new_dimension = NULL;
				}
				sp = t_saved_sp; // restore to just after '['

				// Keyword-as-literal fallback: handles reserved words (from, to,
				// before, after, ...) that are valid array key names but trip the
				// expression parser because they appear in the factor_table with
				// types (TT_FROM, TT_TO, TT_PREP, ...) that have no factor case.
				Symbol_type t_key_type;
				if (sp.next(t_key_type) == PS_NORMAL && t_key_type == ST_ID)
				{
					MCNameRef t_key_name = sp.gettoken_nameref();
					Symbol_type t_rb_type;
					if (sp.next(t_rb_type) == PS_NORMAL && t_rb_type == ST_RB)
					{
						t_new_dimension = new (nothrow) MCLiteral(t_key_name);
						t_rb_consumed = true;
					}
				}
			}
		}

		if (t_new_dimension == NULL)
		{
			MCperror->add(PE_VARIABLE_BADINDEX, sp);
			return PS_ERROR;
		}

		if (!t_rb_consumed)
		{
			if (sp.next(type) != PS_NORMAL || type != ST_RB)
			{
				delete t_new_dimension;
				MCperror->add(PE_VARIABLE_NORBRACE, sp);
				return PS_ERROR;
			}
		}

        if (dimensions == 0)
		{
			exp = t_new_dimension;
			dimensions = 1;
		}
		else if (dimensions == 1)
		{
			MCExpression *t_current_exp = exp;
			uindex_t t_dimensions = dimensions;
			if (!MCMemoryNewArray(2, exps, t_dimensions))
				return PS_ERROR;
			exps[0] = t_current_exp;
			exps[1] = t_new_dimension;
			dimensions = t_dimensions;
		}
		else
		{
			uindex_t t_dimensions = dimensions;
			if (!MCMemoryResizeArray(t_dimensions + 1, exps, t_dimensions))
				return PS_ERROR;
			exps[dimensions] = t_new_dimension;
			dimensions = t_dimensions;
		}
	}

	return PS_NORMAL;
}

Exec_stat MCVarref::sets(const MCString &s)
{
	if (ref != NULL)
		return ref->sets(s);
	return handler->getvar(index, isparam)->sets(s);
}

void MCVarref::clear()
{
	if (ref != NULL)
		ref->clear(True);
	else
		handler->getvar(index, isparam)->clear(True);
}

void MCVarref::clearuql()
{
	if (ref != NULL)
		ref->clearuql();
	else if (!isparam)
		handler->getvar(index, isparam)->clearuql();
    // SN-2015-02-25: [[ Bug 14536 ]] Reinstate the UQL unsetting
    //  for the container as well.
    else
        handler->getcontainer(index, isparam)->getvar()->clearuql();
}

// MW-2008-08-18: [[ Bug 6945 ]] Cannot delete a nested array key.
bool MCVarref::dofree(MCExecContext& ctxt)
{
    MCContainer t_container;
    if (!resolve(ctxt, t_container))
        return false;

    return t_container.remove(ctxt);
}

class MCContainerBuilder
{
public:
    MCContainerBuilder(MCContainer& p_target)
        : m_container(p_target)
    {
    }
    
    /* Append a value-ref to the path. If the value-ref is a sequence array then
     * each element of the sequence will be added (as a value-ref); otherwise
     * value is converted to a name and appended. */
    bool AppendValueRef(MCExecContext& ctxt, MCValueRef p_value)
    {
        MCValueTypeCode t_code = MCValueGetTypeCode(p_value);
        if (t_code == kMCValueTypeCodeName)
            return AppendNameRef((MCNameRef)p_value);
        else if (t_code != kMCValueTypeCodeArray ||
                 (MCArrayRef)p_value == kMCEmptyArray)
            return AppendNonArrayRef(ctxt, p_value);
        else
            return AppendArrayRef(ctxt, (MCArrayRef)p_value);
    }
    
    bool AppendNameSpan(MCSpan<MCNameRef> p_path)
    {
        for (MCNameRef t_name : p_path)
            if (!AppendNameRef(t_name))
                return false;
        return true;
    }

    // HXT: Fast path — append a pre-known integer index directly, skipping the
    // temporary MCNumberRef heap allocation that AppendNonArrayRef would incur.
    bool AppendIntegerIndex(index_t p_index)
    {
        MCNewAutoNameRef t_name;
        if (!MCNameCreateWithIndex(p_index, &t_name))
            return false;
        return AppendNameRef(*t_name);
    }

private:
    bool AppendNonArrayRef(MCExecContext& ctxt, MCValueRef p_value)
    {
        MCNewAutoNameRef t_name;
        if (!ctxt.ConvertToName(p_value, &t_name))
        {
            ctxt.LegacyThrow(EE_VARIABLE_BADINDEX);
            return false;
        }
        return AppendNameRef(*t_name);
    }
    
    bool AppendArrayRef(MCExecContext& ctxt, MCArrayRef p_value)
    {
        if (!MCArrayIsSequence(p_value))
        {
            ctxt . LegacyThrow(EE_VARIABLE_BADINDEX);
            return false;
        }
        
        uindex_t t_length = MCArrayGetCount(p_value);
        for(uindex_t t_index = 1; t_index <= t_length; t_index += 1)
        {
            MCValueRef t_value_fetched;
            if (!MCArrayFetchValueAtIndex(p_value, t_index, t_value_fetched))
                return false;
            if (!AppendValueRef(ctxt, t_value_fetched))
                return false;
        }
        return true;
    }

    bool AppendNameRef(MCNameRef p_name)
    {
        if (m_container.m_path_length < MCContainer::kShortPathLength)
        {
            m_container.m_short_path[m_container.m_path_length++] = MCValueRetain(p_name);
            return true;
        }
        else if (m_container.m_path_length != MCContainer::kShortPathLength)
        {
            if (m_container.m_path_length == m_container.m_long_path_capacity)
            {
                if (!Extend())
                    return false;
            }
        }
        else
        {
            if (!Switch())
                return false;
        }
        
        m_container.m_long_path[m_container.m_path_length++] = MCValueRetain(p_name);
        
        return true;
    }
    
    bool Extend(void)
    {
        return MCMemoryResizeArray(m_container.m_long_path_capacity + MCContainer::kLongPathSegmentLength, 
                                   m_container.m_long_path,
                                   m_container.m_long_path_capacity);
    }
    
    bool Switch(void)
    {
        MCNameRef *t_long_path;
        if (!MCMemoryNewArray(MCContainer::kLongPathSegmentLength, t_long_path))
            return false;
        MCMemoryCopy(t_long_path, m_container.m_short_path, sizeof(m_container.m_short_path));
        m_container.m_long_path = t_long_path;
        m_container.m_long_path_capacity = MCContainer::kLongPathSegmentLength;
        return true;
    }
    
    MCContainer& m_container;
};

// Resolve references to the appropriate element refered to by this Varref.
bool MCVarref::resolve(MCExecContext& ctxt, MCContainer& r_container)
{
    MCAssert(r_container.m_variable == nullptr && r_container.m_path_length == 0);
    
    if (dimensions == 0 && !isparam)
    {
        r_container.m_variable = fetchvar(ctxt);
        return true;
    }

	MCExpression **t_dimensions;
	if (dimensions == 1)
		t_dimensions = &exp;
	else
		t_dimensions = exps;
    
    MCContainerBuilder t_builder(r_container);
    
    // AL-2014-08-20: [[ ArrayElementRefParams ]] If the Varref refers to a container then
    //  resolving the path requires appending the new dimensions to the old path
    MCSpan<MCNameRef> t_old_path = getpath(ctxt);
    if (t_old_path.length() > 0)
        if (!t_builder.AppendNameSpan(t_old_path))
            return false;
            
    for(uindex_t i = 0; i < dimensions; i++)
	{
        // HXT: Fast path — avoid the temporary MCNumberRef heap allocation that
        // EvalExprAsValueRef would incur for numeric array keys.
        //
        // A `repeat with x = 1 to N` loop counter is stored as
        // kMCExecValueTypeDouble.  The old path wrapped that double in a heap-
        // allocated MCNumberRef, handed it to ctxt.ConvertToName(), which
        // immediately called MCNumberStrictFetchAsIndex + MCNameCreateWithIndex
        // to extract the integer — then freed the MCNumberRef.  100,000 times
        // per benchmark that is 100,000 malloc/free pairs for no reason.
        //
        // We read the raw MCExecValue directly and skip straight to
        // MCNameCreateWithIndex for the three integer-compatible types.
        MCExecValue t_dim;
        t_dimensions[i]->eval_ctxt(ctxt, t_dim);
        if (ctxt.HasError())
        {
            ctxt.LegacyThrow(EE_VARIABLE_BADINDEX);
            return false;
        }

        if (t_dim.type == kMCExecValueTypeInt)
        {
            if (!t_builder.AppendIntegerIndex(t_dim.int_value))
                return false;
            continue;
        }
        else if (t_dim.type == kMCExecValueTypeUInt &&
                 t_dim.uint_value <= (uinteger_t)INT32_MAX)
        {
            // INT32_MAX guard keeps the cast defined on 32-bit platforms where
            // index_t is int32_t; on 64-bit all uint32 values are in range.
            if (!t_builder.AppendIntegerIndex((index_t)t_dim.uint_value))
                return false;
            continue;
        }
        else if (t_dim.type == kMCExecValueTypeDouble)
        {
            // Exact-integer check: the most common case (repeat-with counter).
            index_t t_index = (index_t)t_dim.double_value;
            if ((double)t_index == t_dim.double_value)
            {
                if (!t_builder.AppendIntegerIndex(t_index))
                    return false;
                continue;
            }
            // Non-integer double — fall through to slow path below.
        }

        // Slow path — string keys, non-integer doubles, and out-of-range uints.
        // MCExecTypeConvertToValueRefAndReleaseAlways releases t_dim for us,
        // so MCAutoValueRef just needs to own the resulting MCValueRef.
        MCAutoValueRef t_value;
        MCExecTypeConvertToValueRefAndReleaseAlways(ctxt, t_dim.type, &t_dim, &t_value);
        if (ctxt.HasError())
        {
            ctxt.LegacyThrow(EE_VARIABLE_BADINDEX);
            return false;
        }
        if (!t_builder.AppendValueRef(ctxt, *t_value))
            return false;
    }

    if (!isparam)
        r_container.m_variable = fetchvar(ctxt);
    else
        r_container.m_variable = fetchcontainer(ctxt)->getvar();
    
    return true;
}

MCSpan<MCNameRef> MCVarref::getpath(MCExecContext& ctxt)
{
    if (!isparam)
        return {};

    return fetchcontainer(ctxt) -> getpath();
}

////////////////////////////////////////////////////////////////////////////////

bool MCDeferredVariable::createwithname(MCNameRef p_name, MCDeferredVariableComputeCallback p_callback, void *p_context, MCVariable*& r_var)
{
	MCDeferredVariable *self;
	self = new (nothrow) MCDeferredVariable;
	if (self == nil)
		return false;

	self -> next = nil;
	self -> name = MCValueRetain(p_name);

	self -> value . type = kMCExecValueTypeNone;
    self -> value . valueref_value = nil;
	self -> is_msg = false;
	self -> is_env = false;
	self -> is_global = false;
	self -> is_deferred = true;
	self -> is_uql = false;

	self -> m_callback = p_callback;
	self -> m_context = p_context;

	r_var = self;

	return true;
}

bool MCDeferredVariable::compute(void)
{
	// Compute can only be called once. By setting deferred to false here, any
	// future access of the variable via an MCDeferredVarref will result in this
	// not being called.
	is_deferred = false;

    return m_callback(m_context, this);
}

void MCDeferredVarref::eval_ctxt(MCExecContext &ctxt, MCExecValue &r_value)
{
    bool t_error;
    if (ref -> isdeferred())
        t_error = static_cast<MCDeferredVariable *>(ref) -> compute() != ES_NORMAL;
    else
        t_error = false;

    if (!t_error)
        MCVarref::eval_ctxt(ctxt, r_value);
    else
        ctxt . Throw();
}

bool MCDeferredVarref::evalcontainer(MCExecContext &ctxt, MCContainer& r_container)
{
    bool t_error = false;
    if (ref -> isdeferred())
        t_error = static_cast<MCDeferredVariable *>(ref) -> compute() != ES_NORMAL;

    if (!t_error)
        t_error = MCVarref::evalcontainer(ctxt, r_container);

    return t_error;
}

////////////////////////////////////////////////////////////////////////////////
