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

#include "sysdefs.h"
#include "system.h"
#include "parsedef.h"
#include "filedefs.h"
#include "osspec.h"

#include "util.h"
#include "mcssl.h"

#include "variable.h"


#include "srvmain.h"
#include "srvsession.h"

typedef struct
{
    MCStringRef				save_path;
	MCSystemFileHandle *	file;
	
	uint32_t				session_count;
	MCSession **			session;
} MCSessionIndex, *MCSessionIndexRef;

////////////////////////////////////////////////////////////////////////////////

extern bool MCSystemLockFile(IO_handle p_file, bool p_shared, bool p_wait);
bool MCServerSetSessionCookie(MCStringRef p_name, MCStringRef p_value, uint32_t p_expires);
// OXT-Beyond: lets the file's owner alone read and write it, where the
// system has file modes
extern void MCSystemMakeFilePrivate(IO_handle p_file);

////////////////////////////////////////////////////////////////////////////////

bool MCSessionGenerateID(MCStringRef &r_id);
void MCSessionRefreshExpireTime(MCSession *p_session);

bool MCSessionOpenIndex(MCSessionIndexRef &r_index);
bool MCSessionCloseIndex(MCSessionIndexRef p_index, bool p_update);
void MCSessionDisposeIndex(MCSessionIndexRef p_index);
bool MCSessionIndexAddSession(MCSessionIndexRef p_index, MCSession *p_session);

bool MCSessionWriteIndex(MCSessionIndexRef p_index);
bool MCSessionReadIndex(MCSessionIndexRef p_index);

bool MCSessionOpenSession(MCStringRef p_save_path, MCSession *p_session);
bool MCSessionCreateSession(MCSessionIndexRef p_index, MCStringRef p_session_id, MCSession *&r_session);
bool MCSessionCloseSession(MCSession *p_session, bool p_update);
void MCSessionDisposeSession(MCSession *p_session);
bool MCSessionCopySession(MCSession *p_src, MCSession *&r_dst);
bool MCSessionWriteSession(MCSession *p_session);
bool MCSessionReadSession(MCSession *p_session);

////////////////////////////////////////////////////////////////////////////////

bool MCSessionOpenIndex(MCSessionIndexRef &r_index)
{
	bool t_success = true;
	
	MCSessionIndexRef t_index = nil;

	t_success = MCMemoryNew(t_index);
	
	MCAutoStringRef t_save_path;
	if (t_success)
		t_success = MCS_get_session_save_path(&t_save_path);
	
	if (t_success)
        t_success = MCStringCopy(*t_save_path, t_index->save_path);
	
	MCAutoStringRef t_path_string;
	if (t_success)
        t_success = MCStringFormat(&t_path_string, "%@/lcsessions.idx", t_index->save_path);
	
	// open file
	if (t_success)
		t_success = NULL != (t_index->file = MCsystem->OpenFile(*t_path_string, kMCOpenFileModeUpdate, false));

	// OXT-Beyond: the index names every session and the address it came
	// from, and it was made readable by every user of the machine. It is
	// written after this, so nothing is in it while it can still be read.
	if (t_success)
		MCSystemMakeFilePrivate(t_index->file);

	// lock file
	if (t_success)
		t_success = MCSystemLockFile(t_index->file, false, true);
	
	// read index
	if (t_success && t_index->file->GetFileSize() > 0)
		t_success = MCSessionReadIndex(t_index);
	
	if (t_success)
		r_index = t_index;
	else
		MCSessionCloseIndex(t_index, false);
	
	return t_success;
}

void MCSessionDisposeIndex(MCSessionIndexRef p_index)
{
	if (p_index == NULL)
		return;
	
    MCValueRelease(p_index->save_path);
	
	if (p_index->session != NULL)
	{
		for (uint32_t i = 0; i < p_index->session_count; i++)
		{
			MCSessionDisposeSession(p_index->session[i]);
		}
	}
	MCMemoryDelete(p_index);
}

bool MCSessionCloseIndex(MCSessionIndexRef p_index, bool p_update)
{
	bool t_success = true;
	
	if (p_index == NULL)
		return true;
	
	if (p_index->file != NULL)
	{
		if (p_update)
		{
			// write data to file
			t_success = p_index->file->Seek(0, 1);
			if (t_success)
				t_success = MCSessionWriteIndex(p_index);
			if (t_success)
				t_success = p_index->file->Flush();
			if (t_success)
				t_success = p_index->file->Truncate();
		}
		p_index->file->Close();
	}
	
	MCSessionDisposeIndex(p_index);
	
	return t_success;
}

bool MCSessionIndexAddSession(MCSessionIndexRef p_index, MCSession *p_session)
{
	bool t_success = true;
	t_success = MCMemoryResizeArray(p_index->session_count + 1, p_index->session, p_index->session_count);
	if (t_success)
		t_success = MCSessionCopySession(p_session, p_index->session[p_index->session_count - 1]);
	
	return t_success;
}

bool MCSessionIndexRemoveSession(MCSessionIndexRef p_index, MCSession *p_session)
{
	for (uint32_t i = 0; i < p_index->session_count; i++)
	{
		if (MCCStringEqual(p_session->id, p_index->session[i]->id) && MCCStringEqual(p_session->ip, p_index->session[i]->ip))
		{
			MCSessionDisposeSession(p_index->session[i]);
			MCMemoryMove(p_index->session + i, p_index->session + i + 1, (p_index->session_count - i - 1) * sizeof(MCSession*));
			p_index->session_count -= 1;
			
			return true;
		}
	}
	
	return false;
}

////////

bool write_uint32(MCSystemFileHandle *p_file, uint32_t p_val)
{
	return p_file->Write(&p_val, sizeof(p_val));
}

bool write_real64(MCSystemFileHandle *p_file, real64_t p_val)
{
	return p_file->Write(&p_val, sizeof(p_val));
}

bool write_cstring(MCSystemFileHandle *p_file, const char *p_string)
{
	uint32_t t_strlen = MCCStringLength(p_string);
	if (!write_uint32(p_file, t_strlen))
		return false;

	return p_file->Write(p_string, t_strlen);
}

bool write_binary(MCSystemFileHandle *p_file, void *p_data, uint32_t p_length)
{	
	if (!write_uint32(p_file, p_length))
		return false;
	
	return p_file->Write(p_data, p_length);
}

bool read_uint32(MCSystemFileHandle *p_file, uint32_t &r_val)
{
	uint32_t t_read;
	return p_file->Read(&r_val, sizeof(r_val), t_read) && t_read == sizeof(r_val);
}

bool read_real64(MCSystemFileHandle *p_file, real64_t &r_val)
{
	uint32_t t_read;
	return p_file->Read(&r_val, sizeof(r_val), t_read) && t_read == sizeof(r_val);
}

bool read_cstring(MCSystemFileHandle *p_file, char *&r_string)
{
	uint32_t t_strlen;
	if (!read_uint32(p_file, t_strlen))
		return false;
	
	uint32_t t_read;
	char *t_str = NULL;
	
	if (!MCMemoryAllocate(t_strlen + 1, t_str))
		return false;
	
	if (p_file->Read(t_str, t_strlen, t_read) && t_read == t_strlen)
	{
		t_str[t_strlen] = '\0';
		r_string = t_str;
		return true;
	}
	else
	{
		MCMemoryDeallocate(t_str);
		return false;
	}
}

bool read_binary(MCSystemFileHandle *p_file, void *&r_data, uint32_t &r_length)
{
	if (!read_uint32(p_file, r_length))
		return false;
	
	uint32_t t_read;
	void *t_data = NULL;
	
	if (!MCMemoryAllocate(r_length, t_data))
		return false;
	
	if (p_file->Read(t_data, r_length, t_read) && t_read == r_length)
	{
		r_data = t_data;
		return true;
	}
	else
	{
		MCMemoryDeallocate(t_data);
		return false;
	}
}

// session index file format:
// entry count (uint32_t)
// followed by entries of format:
// session id (string) + originating ip (string) + session filename (string) + expires (uint32_t seconds)

bool MCSessionWriteIndex(MCSessionIndexRef p_index)
{
	bool t_success = true;
	
	t_success = write_uint32(p_index->file, p_index->session_count);

	for (uint32_t i = 0; t_success && i < p_index->session_count; i++)
	{
		t_success = write_cstring(p_index->file, p_index->session[i]->id) &&
					write_cstring(p_index->file, p_index->session[i]->ip) &&
					write_cstring(p_index->file, p_index->session[i]->filename) &&
					write_real64(p_index->file, p_index->session[i]->expires);
	}
	
	return t_success;
}

bool MCSessionReadIndex(MCSessionIndexRef p_index)
{
	bool t_success = true;
	
	t_success = read_uint32(p_index->file, p_index->session_count);
	if (t_success)
		t_success = MCMemoryNewArray(p_index->session_count, p_index->session);

	for (uint32_t i = 0; t_success && i < p_index->session_count; i++)
	{
		t_success = MCMemoryNew(p_index->session[i]);
		if (t_success)
			t_success = read_cstring(p_index->file, p_index->session[i]->id) &&
						read_cstring(p_index->file, p_index->session[i]->ip) &&
						read_cstring(p_index->file, p_index->session[i]->filename) &&
						read_real64(p_index->file, p_index->session[i]->expires);
	}

	return t_success;
}

// session file format:
// entry count (uint32_t)
// followed by entries of format:
// entry key (binary data) + entry value (binary data)

bool MCSessionWriteSession(MCSession *p_session)
{
	bool t_success = true;
	
	t_success = write_binary(p_session->filehandle, p_session->data, p_session->data_length);

	return t_success;
}

bool MCSessionReadSession(MCSession *p_session)
{
	bool t_success = true;
	
	t_success = read_binary(p_session->filehandle, (void*&)p_session->data, p_session->data_length);
	
	return t_success;
}

////////////////////////////////////////////////////////////////////////////////

// OXT-Beyond: a session's file is named "<address>_<ID>" in the session
// folder, and the ID is whatever the browser's cookie says. An ID with a
// folder separator in it named a file somewhere else: on Windows, where
// "..\" needs no folder to exist, "start session" made or rewrote that file
// and the clean-up after the session expired deleted it. (On other systems
// the path did not open, and "start session" failed.) A backslash is a
// separator on Windows only and a legal character of a name elsewhere, where
// it stays allowed.
static bool MCSessionNameIsFileName(const char *p_name)
{
	for (; *p_name != '\0'; p_name++)
	{
		if (*p_name == '/')
			return false;
#ifdef _WINDOWS_SERVER
		if (*p_name == '\\')
			return false;
#endif
	}
	return true;
}

static bool MCSessionIdIsFileName(MCStringRef p_session_id)
{
	MCAutoStringRefAsCString t_chars;
	return t_chars.Lock(p_session_id) && MCSessionNameIsFileName(*t_chars);
}

static MCAutoStringRef
MCSessionGetRemoteAddress()
{
    MCAutoStringRef t_remote_addr;
    if (!MCS_getenv(MCSTR("REMOTE_ADDR"), &t_remote_addr))
        t_remote_addr = kMCEmptyString;
    return t_remote_addr;
}

bool MCSessionFindMatchingSession(MCSessionIndexRef p_index, MCStringRef p_session_id, MCSession *&r_session)
{
    MCAutoStringRef t_remote_addr = MCSessionGetRemoteAddress();

	for (uint32_t i = 0; i < p_index->session_count; i++)
	{
        if (MCStringIsEqualToCString(p_session_id,
                                     p_index->session[i]->id,
                                     kMCCompareExact) &&
            MCStringIsEqualToCString(*t_remote_addr,
                                     p_index->session[i]->ip,
                                     kMCCompareExact))
		{
			r_session = p_index->session[i];
			return true;
		}
	}
	
	return false;
}

// OXT-Beyond: the expiry of a session is read from the index again once its
// file is this request's. MCSessionStart copies the session's entry, lets the
// index go, and only then waits for the file (see there); a request that had
// the file meanwhile wrote the index as it ended (MCSessionCloseSession), so
// the copy could be out of date. A session that request had just made had no
// expiry yet in the copy: its $_SESSION was not read, and this request wrote
// what it began from nothing over it. The locks are taken in the order
// MCSessionCloseSession takes them, the session's file and then the index.
// An entry that is not there (the clean-up took it) leaves the copy as it was,
// and so does an index that does not open.
static void MCSessionReadExpiry(MCSession *p_session)
{
	MCSessionIndexRef t_index = NULL;
	if (!MCSessionOpenIndex(t_index))
		return;
	
	MCAutoStringRef t_session_id;
	MCSession *t_index_session = NULL;
	if (MCStringCreateWithCString(p_session->id, &t_session_id) &&
		MCSessionFindMatchingSession(t_index, *t_session_id, t_index_session))
		p_session->expires = t_index_session->expires;
	
	MCSessionCloseIndex(t_index, false);
}

bool MCSessionOpenSession(MCStringRef p_save_path, MCSession *p_session)
{
	bool t_success = true;
	
	MCAutoStringRef t_path_string;
    t_success = MCStringFormat(&t_path_string, "%@/%s", p_save_path, p_session->filename);
	
	if (t_success)
		t_success = NULL != (p_session->filehandle = MCsystem->OpenFile(*t_path_string, kMCOpenFileModeUpdate, false));
	
	// OXT-Beyond: $_SESSION is this site's alone (see MCSessionOpenIndex)
	if (t_success)
		MCSystemMakeFilePrivate(p_session->filehandle);
	
	if (t_success)
		t_success = MCSystemLockFile(p_session->filehandle, false, true);
	
	if (t_success)
		MCSessionReadExpiry(p_session);
	
	if (t_success && p_session->filehandle->GetFileSize() > 0 && p_session->expires > MCS_time())
		t_success = MCSessionReadSession(p_session);
	
	return t_success;
}

bool MCSessionCreateSession(MCSessionIndexRef p_index, MCStringRef p_session_id, MCSession *&r_session)
{
    MCAutoStringRef t_remote_addr = MCSessionGetRemoteAddress();

    MCAutoStringRef t_session_id;
    if (p_session_id != nullptr && !MCStringIsEmpty(p_session_id))
    {
        t_session_id = p_session_id;
    }
    else
    {
        if (!MCSessionGenerateID(&t_session_id))
            return false;
    }

    MCAutoStringRefAsCString t_remote_addr_chars;
    MCAutoStringRefAsCString t_session_id_chars;
    if (!(t_remote_addr_chars.Lock(*t_remote_addr) &&
          t_session_id_chars.Lock(*t_session_id)))
        return false;

    MCAutoCustomPointer<MCSession,MCSessionDisposeSession> t_session;

    if (MCMemoryNew(&t_session) &&
        MCCStringClone(*t_remote_addr_chars, t_session->ip) &&
        MCCStringClone(*t_session_id_chars, t_session->id) &&
        MCCStringFormat(t_session->filename, "%s_%s",
                        *t_remote_addr_chars, t_session->id) &&
        MCSessionIndexAddSession(p_index, *t_session))
    {
        r_session = t_session.Release();
        return true;
    }

    return false;
}

bool MCSessionCopySession(MCSession *p_src, MCSession *&r_dst)
{
	bool t_success = true;
	
	MCSession *t_session;
	t_success = MCMemoryNew(t_session);
	
	if (t_success)
		t_success = MCCStringClone(p_src->id, t_session->id);
	if (t_success)
		t_success = MCCStringClone(p_src->ip, t_session->ip);
	if (t_success)
		t_success = MCCStringClone(p_src->filename, t_session->filename);
	if (t_success)
		t_session->expires = p_src->expires;
	
	if (t_success)
		r_dst = t_session;
	else
		MCSessionDisposeSession(t_session);
	
	return t_success;
}

void MCSessionDisposeSession(MCSession *p_session)
{
	if (p_session == NULL)
		return;
	
	MCCStringFree(p_session->id);
	MCCStringFree(p_session->ip);
	MCCStringFree(p_session->filename);

	MCMemoryDeallocate(p_session->data);
	
	MCMemoryDelete(p_session);
}

bool MCSessionCloseSession(MCSession *p_session, bool p_update)
{
	bool t_success = true;
	
	if (p_session == NULL)
		return true;
	
	if (p_update)
	{
		MCSessionIndexRef t_index = NULL;
		MCSession *t_index_session = NULL;
		
		t_success = MCSessionOpenIndex(t_index);
		if (t_success)
		{
			MCAutoStringRef t_session_id;
			/* UNCHECKED */ MCStringCreateWithCString(p_session->id, &t_session_id);
			if (!MCSessionFindMatchingSession(t_index, *t_session_id, t_index_session))
			{
				t_success = MCSessionIndexAddSession(t_index, p_session);
				if (t_success)
					t_success = MCSessionFindMatchingSession(t_index, *t_session_id, t_index_session);
			}
		}
		if (t_success)
			MCSessionRefreshExpireTime(t_index_session);

		MCSessionCloseIndex(t_index, true);
	}
	if (p_session->filehandle != NULL)
	{
		if (p_update)
		{
			if (t_success)
				t_success = p_session->filehandle->Seek(0, 1);
			if (t_success)
				t_success = MCSessionWriteSession(p_session);
			if (t_success)
				t_success = p_session->filehandle->Flush();
			if (t_success)
				t_success = p_session->filehandle->Truncate();
		}
		p_session->filehandle->Close();
	}
	
	MCSessionDisposeSession(p_session);
	
	return t_success;
}

////////////////////////////////////////////////////////////////////////////////

bool MCSessionStart(MCStringRef p_session_id, bool p_known_only, MCSessionRef &r_session)
{
	bool t_success = true;
	
	MCSessionIndexRef t_index = NULL;
	MCSession *t_session = NULL;
	MCSession *t_index_session = NULL;
	bool t_created = false;
	MCAutoStringRef t_save_path;
	
	// OXT-Beyond: an ID that could not be a file's name is not looked up and
	// not taken: the session gets a new ID, as if none had been sent (see
	// MCSessionNameIsFileName)
	if (p_session_id != NULL && !MCSessionIdIsFileName(p_session_id))
		p_session_id = NULL;
	
	t_success = MCSessionOpenIndex(t_index);
	
	if (t_success)
	{
		// OXT-Beyond: an id that names no session for this address has always
		// been given a session of its own, under that id. So a page that
		// sends a visitor to the site with a cookie whose id it chose knows
		// the id of the session the visitor then starts, and once the visitor
		// has signed in, that session is the page's too (session fixation).
		// When p_known_only, such an id, or one whose session has expired, is
		// not taken: the session gets a new id, as if none had been sent, and
		// the cookie names it.
		if (p_session_id != NULL  && MCSessionFindMatchingSession(t_index, p_session_id, t_index_session) &&
			!(p_known_only && t_index_session->expires <= MCS_time()))
		{
			t_success = MCSessionCopySession(t_index_session, t_session);
		}
		else
		{
			t_success = MCSessionCreateSession(t_index, p_known_only ? NULL : p_session_id, t_session);
			t_created = t_success;
		}
		
		MCAutoStringRef t_session_name;
		if (t_success)
			t_success = MCS_get_session_name(&t_session_name);
			
		if (t_success)
		{
			MCAutoStringRef t_session_id_str;
			/* UNCHECKED */ MCStringCreateWithCString(t_session->id, &t_session_id_str);
			t_success = MCServerSetSessionCookie(*t_session_name, *t_session_id_str, 0);
		}
		
		// OXT-Beyond: in the sessionStrictMode the index's copy of a session
		// this request made gets an expiry now. MCSessionCreateSession adds
		// it with none, and only MCSessionCloseSession, at the end of the
		// request, gave it one; so a second request with the new id that came
		// in meanwhile (the cookie goes out with the page's first output)
		// found an expired session and got yet another id, with an empty
		// $_SESSION. By default an expired session is taken all the same, so
		// there the index is written as before.
		if (t_success && p_known_only && t_created)
		{
			MCAutoStringRef t_new_id;
			MCSession *t_new_entry = NULL;
			if (MCStringCreateWithCString(t_session->id, &t_new_id) &&
				MCSessionFindMatchingSession(t_index, *t_new_id, t_new_entry))
				MCSessionRefreshExpireTime(t_new_entry);
		}

		if (t_success)
			t_success = MCStringCopy(t_index->save_path, &t_save_path);
	}

	// OXT-Beyond: the index is let go before the session file is waited
	// for. Both were held together: a request whose session file another
	// request had locked held the index while it waited, and the other
	// request needed the index to end (MCSessionCloseSession), so two
	// requests of one session at a time (two calls a page makes at once)
	// each waited for the other until the web server ended one, and that
	// one's $_SESSION changes were lost. The session file's own lock still
	// keeps two requests from using one session at a time: the second now
	// waits until the first has written it, and goes on from there
	// (MCSessionReadExpiry).
	if (t_index != NULL)
		t_success &= MCSessionCloseIndex(t_index, t_success);

	if (t_success)
		t_success = MCSessionOpenSession(*t_save_path, t_session);

	if (t_success)
		MCSessionRefreshExpireTime(t_session);
	
	if (t_success)
		r_session = t_session;
	else
	{
		if (t_session != NULL)
			MCSessionCloseSession(t_session, false);
	}
	
	return t_success;
}

bool MCSessionCommit(MCSessionRef p_session)
{
	return MCSessionCloseSession(p_session, true);
}

void MCSessionDiscard(MCSessionRef p_session)
{
	MCSessionCloseSession(p_session, false);
}
bool MCSessionExpireSession(MCStringRef p_id)
{
	bool t_success = true;
	
	MCSession *t_session = NULL;
	MCSessionIndexRef t_index = NULL;
	
	t_success = MCSessionOpenIndex(t_index);
	if (t_success)
	{
		if (MCSessionFindMatchingSession(t_index, p_id, t_session))
			t_session->expires = MCS_time() - 60 * 60 * 24;
	}
	if (t_index)
		t_success &= MCSessionCloseIndex(t_index, t_success);
	
	return t_success;
}

bool MCSessionExpireCookie()
{
	MCAutoStringRef t_session_name;
	/* UNCHECKED */ MCS_get_session_name(&t_session_name);
	
	return MCServerSetSessionCookie(*t_session_name, MCSTR("EXPIRE"), MCS_time() - 60 * 60 * 24);
}

bool MCSessionExpire(MCStringRef p_id)
{
	return MCSessionExpireSession(p_id) && MCSessionExpireCookie();
}

bool MCSessionCleanup(void)
{
	bool t_success = true;
	
	MCSessionIndexRef t_index = NULL;
	t_success = MCSessionOpenIndex(t_index);
	
	real8 t_time;
	t_time = MCS_time();
	
	for (uint32_t i = 0; t_success && i < t_index->session_count; i++)
	{
		if (t_index->session[i]->expires <= t_time)
		{
			bool t_deleted = false;
			// check file not locked
			MCSystemFileHandle *t_file;
			MCAutoStringRef t_full_path_string;
            // OXT-Beyond: an entry an older engine wrote for an ID that names
            // a file outside the session folder is dropped, and that file
            // left alone
            if (!MCSessionNameIsFileName(t_index->session[i]->filename))
                t_deleted = true;
            else if (MCStringFormat(&t_full_path_string, "%@/%s", t_index->save_path, t_index->session[i]->filename)  && MCS_exists(*t_full_path_string, True))
			{
				t_file = MCsystem->OpenFile(*t_full_path_string, kMCOpenFileModeRead, false);
				if (t_file != NULL)
				{
					bool t_locked = false;
					t_locked = MCSystemLockFile(t_file, false, false);
					t_file->Close();
					
					if (t_locked)
						t_deleted = MCsystem->DeleteFile(*t_full_path_string);
				}
			}
			else
				t_deleted = true;

			if (t_deleted)
				MCSessionIndexRemoveSession(t_index, t_index->session[i]);
		}
	}
	
	if (t_index != NULL)
		t_success &= MCSessionCloseIndex(t_index, t_success);
	
	return t_success;
}

////////////////////////////////////////////////////////////////////////////////

#include "md5.h"

static const char *s_hex_char = "0123456789ABCDEF";
bool byte_to_hex(uint8_t *p_src, uint32_t p_len, MCStringRef &r_hex)
{
    char_t *t_dst, *t_ptr;
    if (!MCMemoryAllocate(p_len * 2, t_dst))
        return false;

    t_ptr = t_dst;
    
	for (uint32_t i = 0; i < p_len; i++)
	{
        *t_ptr++ = s_hex_char[(p_src[i] >> 4)];
        *t_ptr++ = s_hex_char[(p_src[i] & 0xF)];
    }
    
    return MCStringCreateWithNativeCharsAndRelease(t_dst, p_len * 2, r_hex);
}
				 
bool MCSessionGenerateID(MCStringRef &r_id)
{
	// php calculates session ids by hashing a string composed of REMOTE_ADDR, time in seconds & milliseconds, and a random value

	MCAutoStringRef t_remote_addr_string;
	const char *t_remote_addr;
	t_remote_addr = NULL;

	if (MCS_getenv(MCSTR("REMOTE_ADDR"), &t_remote_addr_string))
		t_remote_addr = MCStringGetCString(*t_remote_addr_string);
		
	time_t t_time;
	time(&t_time);
	
	MCAutoDataRef t_randombytes;
    
	/* UNCHECKED */ MCSRandomData (64, &t_randombytes);
	
	md5_state_t t_state;
	md5_byte_t t_digest[16];
	md5_init(&t_state);
	if (t_remote_addr != NULL)
		md5_append(&t_state, (md5_byte_t *)t_remote_addr, MCCStringLength(t_remote_addr));
	md5_append(&t_state, (md5_byte_t *)&t_time, sizeof(t_time));
	md5_append(&t_state, (md5_byte_t *)MCDataGetBytePtr(*t_randombytes), 64);
	md5_finish(&t_state, t_digest);
	
	return byte_to_hex((uint8_t*)t_digest, 16, r_id);
}

void MCSessionRefreshExpireTime(MCSession *p_session)
{
	p_session->expires = MCS_time() + MCS_get_session_lifetime();
}
