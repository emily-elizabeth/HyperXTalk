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
#include "filedefs.h"
#include "objdefs.h"
#include "parsedef.h"
#include "mcio.h"

#include "param.h"
#include "mcerror.h"

#include "util.h"
#include "object.h"
#include "socket.h"
#include "osspec.h"

#include "globals.h"
#include "text.h"
#include "stacksecurity.h"
#include "securemode.h"
#include "securemode.h"

#include "system.h"

#include "foundation.h"
#include "foundation-system.h"

#if defined(_IOS_MOBILE) || defined(_ANDROID_MOBILE)
#include "mblcontrol.h"
#endif

#include <signal.h>
#ifdef _WIN32
#include <float.h> // _isnan()
#endif 

////////////////////////////////////////////////////////////////////////////////

extern bool MCSystemLaunchUrl(MCStringRef p_document);
extern char *MCSystemGetVersion(void);
extern char *MCSystemGetAddress(void);
extern uint32_t MCSystemPerformTextConversion(const char *string, uint32_t string_length, char *buffer, uint32_t buffer_length, uint1 from_charset, uint1 to_charset);

////////////////////////////////////////////////////////////////////////////////

MCSystemInterface *MCsystem;

////////////////////////////////////////////////////////////////////////////////

extern MCSystemInterface *MCDesktopCreateMacSystem(void);
extern MCSystemInterface *MCDesktopCreateWindowsSystem(void);
extern MCSystemInterface *MCDesktopCreateLinuxSystem(void);
extern MCSystemInterface *MCMobileCreateIPhoneSystem(void);
extern MCSystemInterface *MCMobileCreateAndroidSystem(void);
extern MCSystemInterface *MCDesktopCreateEmscriptenSystem(void);

////////////////////////////////////////////////////////////////////////////////

#ifdef _SERVER
extern "C" char *__cxa_demangle(const char *, char *, size_t *, int*);

char *strndup(const char *s, size_t n)
{
	char *r;
	r = (char *)malloc(n + 1);
	strncpy(r, s, n);
	r[n] = '\0';
	return r;
}

#ifdef _LINUX_SERVER
#include <execinfo.h>
#include <dlfcn.h>

#define dl_info Dl_info

static void handle_backtrace()
{
	void *t_callstack[16];
	int t_frame_count;
	t_frame_count = backtrace(t_callstack, 16);
	
	for(int i = 1; i < t_frame_count; i++)
	{
		dl_info t_info;
		if (dladdr(t_callstack[i], &t_info) != 0 && t_info . dli_sname != NULL)
		{
			bool t_handled;
			t_handled = false;
			
			if (t_info . dli_sname[0] == '_' && t_info . dli_sname[1] == 'Z')
			{
				int t_status;
				char *t_symbol;
				t_symbol = __cxa_demangle(t_info . dli_sname, NULL, NULL, &t_status);
				if (t_status == 0)
				{
					fprintf(stderr, "  in %s @ %u\n", t_symbol, (char *)t_callstack[i] - (char *)t_info . dli_saddr);
					t_handled = true;
				}
			}
			
			if (!t_handled)
				fprintf(stderr, "  in %s @ %u\n", t_info . dli_sname, (char *)t_callstack[i] - (char *)t_info . dli_saddr);
		}
		else
			fprintf(stderr, "  in <unknown> @ %p\n", t_callstack[i]);
	}
}
#else
void handle_backtrace(void)
{
}
#endif

#ifdef _WINDOWS_SERVER
static void handle_signal(int p_signal)
{
	switch(p_signal)
	{
		case SIGTERM:
			fprintf(stderr, "livecode-server exited by request\n");
			MCquit = True;
			MCexitall = True;
			break;
		case SIGILL:
		case SIGSEGV:
		case SIGABRT:
			fprintf(stderr, "livecode-server exited due to fatal signal %d\n", p_signal);
			handle_backtrace();
			exit(-1);
			break;
		case SIGINT:
			// We received an interrupt so let the debugger (if present) handle it.
			extern void MCServerDebugInterrupt();
			MCServerDebugInterrupt();
			break;
		case SIGFPE:
			errno = EDOM;
			break;
		default:
			break;
	}
}
#else
static void handle_signal(int p_signal)
{
	switch(p_signal)
	{
		case SIGUSR1:
			MCsiguser1++;
			break;
		case SIGUSR2:
			MCsiguser2++;
			break;
		case SIGTERM:
			fprintf(stderr, "livecode-server exited by request\n");
			MCquit = True;
			MCexitall = True;
			break;
		case SIGILL:
		case SIGSEGV:
		case SIGABRT:
			fprintf(stderr, "livecode-server exited due to fatal signal %d\n", p_signal);
			handle_backtrace();
			exit(-1);
			break;
		case SIGINT:
			// We received an interrupt so let the debugger (if present) handle it.
			extern void MCServerDebugInterrupt();
			MCServerDebugInterrupt();
			break;
		case SIGHUP:
		case SIGQUIT:
			fprintf(stderr, "livecode-server exited due to termination signal %d\n", p_signal);
			exit(1);
			break;
		case SIGFPE:
			MCS_seterrno(EDOM);
			break;
		case SIGCHLD:
			break;
		case SIGALRM:
			break;
		case SIGPIPE:
			break;
		default:
			break;
	}
}
#endif
#endif

#if defined(_IOS_MOBILE) || defined(_ANDROID_MOBILE)
extern bool MCIsPlatformMessage(MCNameRef name);
extern bool MCHandlePlatformMessage(MCNameRef name, MCParameter *parameters, Exec_stat& r_result);
static MCHookGlobalHandlersDescriptor s_global_handlers_desc =
{
    MCIsPlatformMessage,
    MCHandlePlatformMessage,
};

extern bool MCNativeControlCreate(MCNativeControlType type, MCNativeControl*& r_control);
static MCHookNativeControlsDescriptor s_native_control_desc =
{
    (bool(*)(MCStringRef,intenum_t&))MCNativeControl::LookupType,
    (bool(*)(MCStringRef,intenum_t&))MCNativeControl::LookupProperty,
    (bool(*)(MCStringRef,intenum_t&))MCNativeControl::LookupAction,
    (bool(*)(intenum_t,void*&))MCNativeControlCreate,
    nil,
};
#endif

void MCS_common_init(void)
{
	MCsystem -> Initialize();    
    MCsystem -> SetErrno(errno);
	
	MCinfinity = HUGE_VAL;
    
#if defined(_IOS_MOBILE) || defined(_ANDROID_MOBILE)
    MCHookRegister(kMCHookGlobalHandlers, &s_global_handlers_desc);
    MCHookRegister(kMCHookNativeControls, &s_native_control_desc);
#endif
    
	MCStackSecurityInit();
}

void MCS_preinit()
{
#if defined(_WINDOWS_SERVER)
	MCsystem = MCDesktopCreateWindowsSystem();
#elif defined(_MAC_SERVER)
	MCsystem = MCDesktopCreateMacSystem();
#elif defined(_LINUX_SERVER) /*|| defined(_DARWIN_SERVER)*/
	MCsystem = MCDesktopCreateLinuxSystem();
#elif defined(_MAC_DESKTOP)
    MCsystem = MCDesktopCreateMacSystem();
#elif defined(_WINDOWS_DESKTOP)
    MCsystem = MCDesktopCreateWindowsSystem();
#elif defined(_LINUX_DESKTOP)
    MCsystem = MCDesktopCreateLinuxSystem();
#elif defined (_IOS_MOBILE)
    MCsystem = MCMobileCreateIPhoneSystem();
#elif defined (_ANDROID_MOBILE)
    MCsystem = MCMobileCreateAndroidSystem();
#elif defined (__EMSCRIPTEN__)
    MCsystem = MCDesktopCreateEmscriptenSystem();
#else
#error Unknown server platform.
#endif
}

void MCS_init()
{
    // Do the pre-init if not already complete
    if (MCsystem == nil)
        MCS_preinit();
    
#ifdef _SERVER
#ifndef _WINDOWS_SERVER
	signal(SIGUSR1, handle_signal);
	signal(SIGUSR2, handle_signal);
	signal(SIGBUS, handle_signal);
	signal(SIGHUP, handle_signal);
	signal(SIGQUIT, handle_signal);
	signal(SIGCHLD, handle_signal);
	signal(SIGALRM, handle_signal);
	signal(SIGPIPE, handle_signal);
#endif
	
	signal(SIGTERM, handle_signal);
	signal(SIGILL, handle_signal);
	signal(SIGSEGV, handle_signal);
	signal(SIGINT, handle_signal);
	signal(SIGABRT, handle_signal);
	signal(SIGFPE, handle_signal);
    
#endif // _SERVER

	MCS_common_init();
}

void MCS_shutdown(void)
{
	MCsystem -> Finalize();
}

////////////////////////////////////////////////////////////////////////////////

real8 MCS_time(void)
{
	return MCsystem -> GetCurrentTime();
}

void MCS_setenv(MCStringRef p_name_string, MCStringRef p_value_string)
{
	MCsystem -> SetEnv(p_name_string, p_value_string);
}

void MCS_unsetenv(MCStringRef p_name_string)
{
	MCsystem -> SetEnv(p_name_string, NULL);
}

bool MCS_getenv(MCStringRef p_name_string, MCStringRef& r_result)
{
    return MCsystem -> GetEnv(p_name_string, r_result);
}

real8 MCS_getfreediskspace(void)
{
    return MCsystem -> GetFreeDiskSpace();
}

void MCS_launch_document(MCStringRef p_document)
{
    MCsystem -> LaunchDocument(p_document);
}

void MCS_launch_url(MCStringRef p_document_string)
{
    MCsystem -> LaunchUrl(p_document_string);
}

/* WRAPPER */
Boolean MCS_getspecialfolder(MCNameRef p_type, MCStringRef& r_path)
{
    MCAutoStringRef t_path;
    if (!MCsystem -> GetStandardFolder(p_type, &t_path))
        return False;
    
    return MCS_pathfromnative(*t_path, r_path);
}

// SN-2015-01-16: [[ Bug 14295 ]] Will return an error on Server
void MCS_getresourcesfolder(bool p_standalone, MCStringRef &r_resources_folder)
{
#ifdef _SERVER
    r_resources_folder = MCValueRetain(kMCEmptyString);
#else
    // Add a check, in case MCS_getspecialfolder failed.
    if (p_standalone)
    {
        if (!MCS_getspecialfolder(MCN_resources, r_resources_folder))
            r_resources_folder = MCValueRetain(kMCEmptyString);
    }
    else
    {
        // If we are not in a standalone, we return the folder in which sits 'this stack'
        uindex_t t_slash_index;
        MCStringRef t_stack_filename;
        t_stack_filename = MCdefaultstackptr -> getfilename();
		
		// PM-2015-12-10: [[ Bug 16577 ]] If we are on a substack, use the parent stack filename
		if (MCStringIsEmpty(t_stack_filename))
		{
			MCStack *t_parent_stack;
			t_parent_stack = static_cast<MCStack *>(MCdefaultstackptr -> getparent());
			if (t_parent_stack != NULL)
				t_stack_filename = t_parent_stack -> getfilename();
		}

        if (!MCStringLastIndexOfChar(t_stack_filename, '/', UINDEX_MAX, kMCStringOptionCompareExact, t_slash_index))
            t_slash_index = MCStringGetLength(t_stack_filename);

        // If we can't copy the name, then we assign an empty string.
        if (!MCStringCopySubstring(t_stack_filename, MCRangeMake(0, t_slash_index), r_resources_folder))
            r_resources_folder = MCValueRetain(kMCEmptyString);
    }
#endif
}

void MCS_doalternatelanguage(MCStringRef p_script, MCStringRef p_language)
{
    MCsystem -> DoAlternateLanguage(p_script, p_language);
}

bool MCS_alternatelanguages(MCListRef& r_list)
{
    return MCsystem -> AlternateLanguages(r_list);
}

////////////////////////////////////////////////////////////////////////////////
//
//  Alternate languages that run as a separate process.
//
//  'do <script> as "python"' (and the other languages in the table below)
//  writes the script to a temporary file, runs the language's interpreter on
//  it through the same machinery as shell(), and puts what the script printed
//  (stdout and stderr together) into the result.
//
//  A language that is not in the table can be run too: its name is then the
//  name of a program, either one set for it with the alternateLanguagePaths
//  or one found in a folder of the PATH (see MCS_processlanguage_run_other).
//
//  The language name never becomes part of the command line as text: it only
//  selects a row of the table or is looked for as a file in a folder, and the
//  file that is found is quoted. The only other things on the command line are
//  the temporary file's path and any arguments that were set, together with
//  the interpreter, in the alternateLanguagePaths.
//

struct MCSProcessLanguage
{
	// The name used in 'do ... as <name>'.
	const char *name;
	// Its key in the alternateLanguagePaths; an alias is not listed by the
	// alternateLanguages and has the key of the language it is another name for.
	const char *key;
	// The interpreter's file name(s), comma separated, most wanted first.
	const char *programs;
	// Placed between the interpreter and the script file, or nil.
	const char *arguments;
	// The extension given to the temporary script file.
	const char *extension;
};

#if defined(_WIN32)
// python.org and Scoop installs provide python.exe; 'py' is the launcher that
// python.org installs even when Python is not added to the PATH.
#define MCS_PROCESS_PYTHON_PROGRAMS "python,python3,py"
#define MCS_PROCESS_PATH_SEPARATOR ';'
#define MCS_PROCESS_PROGRAM_SUFFIX ".exe"
#else
#define MCS_PROCESS_PYTHON_PROGRAMS "python3,python"
#define MCS_PROCESS_PATH_SEPARATOR ':'
#define MCS_PROCESS_PROGRAM_SUFFIX ""
#endif

static const MCSProcessLanguage s_process_languages[] =
{
	{ "python", "python", MCS_PROCESS_PYTHON_PROGRAMS, nil, ".py" },
	{ "python3", "python", MCS_PROCESS_PYTHON_PROGRAMS, nil, ".py" },
	{ "ruby", "ruby", "ruby", nil, ".rb" },
	{ "perl", "perl", "perl", nil, ".pl" },
	{ "R", "R", "Rscript", nil, ".R" },
	{ "go", "go", "go", "run", ".go" },
	{ "lua", "lua", "lua", nil, ".lua" },
#if defined(_LINUX)
	// macOS and Windows have javascript built in; on Linux it is run with node.
	{ "javascript", "javascript", "node", nil, ".js" },
#endif
};

static bool MCS_processlanguage_is_listed(const MCSProcessLanguage& p_language)
{
	return strcmp(p_language . name, p_language . key) == 0;
}

// The interpreters set with the alternateLanguagePaths (language -> path), or
// nil if none have been.
static MCArrayRef s_process_language_paths = nil;

// Returns the string that is an element of the alternateLanguagePaths, or nil.
static MCStringRef MCS_processlanguage_path_value(MCValueRef p_value)
{
	// A value put into an array from a literal is a name.
	MCStringRef t_path;
	if (MCValueGetTypeCode(p_value) == kMCValueTypeCodeString)
		t_path = (MCStringRef)p_value;
	else if (MCValueGetTypeCode(p_value) == kMCValueTypeCodeName)
		t_path = MCNameGetString((MCNameRef)p_value);
	else
		return nil;

	return MCStringIsEmpty(t_path) ? nil : t_path;
}

// Returns true if something has been set for the language with this key in
// the alternateLanguagePaths. r_path is what was set: the interpreter's path,
// which may be followed by arguments.
static bool MCS_processlanguage_get_set_path(MCStringRef p_key, MCStringRef& r_path)
{
	if (s_process_language_paths == nil)
		return false;

	MCNewAutoNameRef t_key;
	MCValueRef t_value;
	if (!MCNameCreate(p_key, &t_key) ||
		!MCArrayFetchValue(s_process_language_paths, false, *t_key, t_value))
		return false;

	MCStringRef t_path = MCS_processlanguage_path_value(t_value);
	if (t_path == nil)
		return false;

	r_path = MCValueRetain(t_path);
	return true;
}

static bool MCS_processlanguage_get_set_path(const MCSProcessLanguage& p_language, MCStringRef& r_path)
{
	MCAutoStringRef t_key;
	return MCStringCreateWithCString(p_language . key, &t_key) &&
			MCS_processlanguage_get_set_path(*t_key, r_path);
}

// Splits what was set for a language into the interpreter and the arguments
// to give it before the script file, as in "/usr/local/bin/sbcl --script".
// The path may itself contain spaces, so the interpreter is the longest
// leading part, ending at a space, that is a file. Returns false if there is
// no such file.
static bool MCS_processlanguage_split_set_path(MCStringRef p_value, MCStringRef& r_program, MCStringRef& r_arguments)
{
	if (MCS_exists(p_value, true))
	{
		r_program = MCValueRetain(p_value);
		r_arguments = MCValueRetain(kMCEmptyString);
		return true;
	}

	uindex_t t_length = MCStringGetLength(p_value);
	for (uindex_t i = t_length; i > 1; i--)
	{
		if (MCStringGetCharAtIndex(p_value, i - 1) != ' ')
			continue;

		MCAutoStringRef t_program;
		if (!MCStringCopySubstring(p_value, MCRangeMake(0, i - 1), &t_program))
			return false;
		if (!MCS_exists(*t_program, true))
			continue;

		if (!MCStringCopySubstring(p_value, MCRangeMake(i, t_length - i), r_arguments))
			return false;
		r_program = MCValueRetain(*t_program);
		return true;
	}
	return false;
}

// Folders searched in addition to the PATH. An application started from the
// Finder gets only the system folders in its PATH, so the places interpreters
// are usually installed into on macOS have to be named.
static const char *s_process_language_folders[] =
{
#if defined(_MACOSX)
	// The python.org installer's own folder comes first: it is a deliberate
	// install, where Homebrew's python is often only there as a dependency.
	"/Library/Frameworks/Python.framework/Versions/Current/bin",
	"/usr/local/bin",
	"/opt/homebrew/bin",
	"/opt/local/bin",
	"/Library/Frameworks/R.framework/Resources/bin",
	"/usr/local/go/bin",
	"/usr/bin",
#elif !defined(_WIN32)
	"/usr/local/bin",
	"/usr/bin",
	"/bin",
#endif
	nil
};

// Returns true if the interpreter at p_path can be run without side effects.
static bool MCS_processlanguage_usable(MCStringRef p_path)
{
#if defined(_MACOSX)
	// /usr/bin/python3 is a placeholder: without Xcode or the Command Line
	// Tools, running it puts up the 'install the developer tools' dialog. Only
	// use it if the tools that back it are there.
	if (MCStringIsEqualToCString(p_path, "/usr/bin/python3", kMCStringOptionCompareExact))
		return MCS_exists(MCSTR("/var/db/xcode_select_link/usr/bin/python3"), true) ||
				MCS_exists(MCSTR("/Library/Developer/CommandLineTools/usr/bin/python3"), true) ||
				MCS_exists(MCSTR("/Applications/Xcode.app/Contents/Developer/usr/bin/python3"), true);
#elif defined(_WIN32)
	// Windows puts python.exe and python3.exe 'app execution aliases' in the
	// WindowsApps folder. They are the real thing if Python came from the
	// Microsoft Store and otherwise a stub: run without arguments the stub
	// opens the Store, run with one it prints a message and fails. So ask
	// anything found there for its version to see which it is.
	if (MCStringContains(p_path, MCSTR("/WindowsApps/"), kMCStringOptionCompareCaseless))
	{
		MCAutoStringRef t_native, t_command;
		MCAutoDataRef t_output;
		int t_retcode = 0;
		if (!MCS_pathtonative(p_path, &t_native) ||
			!MCStringFormat(&t_command, "\"%@\" --version", *t_native))
			return false;

		Boolean t_hide_windows = MChidewindows;
		MChidewindows = True;
		bool t_ran = MCsystem -> Shell(*t_command, &t_output, t_retcode);
		MChidewindows = t_hide_windows;
		return t_ran && t_retcode == 0;
	}
#endif
	return true;
}

// Looks for p_program in p_folder (a standard, not native, path).
static bool MCS_processlanguage_find_in_folder(MCStringRef p_folder, MCStringRef p_program, MCStringRef& r_path)
{
	if (MCStringIsEmpty(p_folder))
		return false;

	MCAutoStringRef t_path;
	if (!MCStringFormat(&t_path,
						MCStringEndsWithCString(p_folder, (const char_t *)"/", kMCStringOptionCompareExact) ? "%@%@%s" : "%@/%@%s",
						p_folder, p_program, MCS_PROCESS_PROGRAM_SUFFIX))
		return false;

	if (!MCS_exists(*t_path, true) || !MCS_processlanguage_usable(*t_path))
		return false;

	r_path = MCValueRetain(*t_path);
	return true;
}

// Looks for p_program in the folders of the PATH, then in the usual install
// folders. r_path is a standard path.
static bool MCS_processlanguage_find_program(MCStringRef p_program, MCStringRef& r_path)
{
	MCAutoStringRef t_path_var;
	if (MCS_getenv(MCSTR("PATH"), &t_path_var) && *t_path_var != nil)
	{
		uindex_t t_length = MCStringGetLength(*t_path_var);
		uindex_t t_start = 0;
		while (t_start < t_length)
		{
			uindex_t t_end;
			if (!MCStringFirstIndexOfChar(*t_path_var, MCS_PROCESS_PATH_SEPARATOR, t_start, kMCStringOptionCompareExact, t_end))
				t_end = t_length;

			MCAutoStringRef t_native_folder, t_folder;
			if (t_end > t_start &&
				MCStringCopySubstring(*t_path_var, MCRangeMake(t_start, t_end - t_start), &t_native_folder) &&
				MCS_pathfromnative(*t_native_folder, &t_folder))
			{
#if defined(_MACOSX)
				// /usr/bin is always in the PATH and holds Apple's own, older,
				// copies. It is searched last (see the folder list) so that an
				// interpreter the user installed wins however the app was started.
				bool t_skip = MCStringIsEqualToCString(*t_folder, "/usr/bin", kMCStringOptionCompareExact) ||
								MCStringIsEqualToCString(*t_folder, "/usr/bin/", kMCStringOptionCompareExact);
#else
				bool t_skip = false;
#endif
				if (!t_skip && MCS_processlanguage_find_in_folder(*t_folder, p_program, r_path))
					return true;
			}

			t_start = t_end + 1;
		}
	}

	for (uindex_t i = 0; s_process_language_folders[i] != nil; i++)
		if (MCS_processlanguage_find_in_folder(MCSTR(s_process_language_folders[i]), p_program, r_path))
			return true;

	return false;
}

// Finds the interpreter for a language: the first of its programs that is
// installed. r_path is a standard path; r_arguments is what was set to follow
// it in the alternateLanguagePaths, or empty.
static bool MCS_processlanguage_find(const MCSProcessLanguage& p_language, MCStringRef& r_path, MCStringRef& r_arguments)
{
	// An interpreter set with the alternateLanguagePaths is the one to use. If
	// it is not there the language is not available: nothing else is tried.
	MCAutoStringRef t_set_path;
	if (MCS_processlanguage_get_set_path(p_language, &t_set_path))
		return MCS_processlanguage_split_set_path(*t_set_path, r_path, r_arguments);

	r_arguments = MCValueRetain(kMCEmptyString);

	const char *t_ptr = p_language . programs;
	while (*t_ptr != '\0')
	{
		const char *t_end = strchr(t_ptr, ',');
		if (t_end == nil)
			t_end = t_ptr + strlen(t_ptr);

		MCAutoStringRef t_program;
		if (MCStringCreateWithNativeChars((const char_t *)t_ptr, (uindex_t)(t_end - t_ptr), &t_program) &&
			MCS_processlanguage_find_program(*t_program, r_path))
			return true;

		t_ptr = *t_end == ',' ? t_end + 1 : t_end;
	}
	return false;
}

static bool MCS_processlanguage_find(const MCSProcessLanguage& p_language, MCStringRef& r_path)
{
	MCAutoStringRef t_arguments;
	return MCS_processlanguage_find(p_language, r_path, &t_arguments);
}

static const MCSProcessLanguage *MCS_processlanguage_lookup(MCStringRef p_name)
{
	for (uindex_t i = 0; i < sizeof(s_process_languages) / sizeof(s_process_languages[0]); i++)
		if (MCStringIsEqualToCString(p_name, s_process_languages[i] . name, kMCStringOptionCompareCaseless))
			return &s_process_languages[i];
	return nil;
}

// Finds the program for a language that is not in the table: the one set for
// it in the alternateLanguagePaths or, if nothing is set, a program with the
// language's name in a folder of the PATH (or a usual install folder).
static bool MCS_processlanguage_find_other(MCStringRef p_name, MCStringRef& r_path, MCStringRef& r_arguments)
{
	MCAutoStringRef t_set_path;
	if (MCS_processlanguage_get_set_path(p_name, &t_set_path))
		return MCS_processlanguage_split_set_path(*t_set_path, r_path, r_arguments);

	// The name has to be a plain file name: it is only ever looked for
	// inside a folder.
	uindex_t t_length = MCStringGetLength(p_name);
	if (t_length == 0 || t_length > 64 || MCStringGetCharAtIndex(p_name, 0) == '.')
		return false;
	for (uindex_t i = 0; i < t_length; i++)
	{
		unichar_t t_char = MCStringGetCharAtIndex(p_name, i);
		if (t_char <= ' ' || t_char == '/' || t_char == '\\' || t_char == ':' || t_char == 0x7F)
			return false;
	}

	r_arguments = MCValueRetain(kMCEmptyString);
	if (MCS_processlanguage_find_program(p_name, r_path))
		return true;

	// Program names are usually lower case, whatever the script calls them.
	MCAutoStringRef t_lowercase;
	return MCStringMutableCopy(p_name, &t_lowercase) &&
			MCStringLowercase(*t_lowercase, kMCSystemLocale) &&
			!MCStringIsEqualTo(*t_lowercase, p_name, kMCStringOptionCompareExact) &&
			MCS_processlanguage_find_program(*t_lowercase, r_path);
}

// Quotes a native path as one argument of a command line for MCshellcmd.
static bool MCS_processlanguage_quote(MCStringRef p_path, MCStringRef& r_quoted)
{
	MCAutoStringRef t_native;
	if (!MCS_pathtonative(p_path, &t_native))
		return false;

#if defined(_WIN32)
	// A Windows file name cannot contain a double quote.
	return MCStringFormat(r_quoted, "\"%@\"", *t_native);
#else
	MCAutoStringRef t_escaped;
	if (!MCStringMutableCopy(*t_native, &t_escaped) ||
		!MCStringFindAndReplace(*t_escaped, MCSTR("'"), MCSTR("'\\''"), kMCStringOptionCompareExact))
		return false;
	return MCStringFormat(r_quoted, "'%@'", *t_escaped);
#endif
}

static bool MCS_processlanguage_is_utf8(const byte_t *p_bytes, uindex_t p_length)
{
	uindex_t i = 0;
	while (i < p_length)
	{
		byte_t t_byte = p_bytes[i];
		uindex_t t_trail;
		if (t_byte < 0x80)
			t_trail = 0;
		else if (t_byte >= 0xC2 && t_byte <= 0xDF)
			t_trail = 1;
		else if (t_byte >= 0xE0 && t_byte <= 0xEF)
			t_trail = 2;
		else if (t_byte >= 0xF0 && t_byte <= 0xF4)
			t_trail = 3;
		else
			return false;

		if (t_trail > p_length - i - 1)
			return false;
		for (uindex_t j = 1; j <= t_trail; j++)
			if ((p_bytes[i + j] & 0xC0) != 0x80)
				return false;

		i += t_trail + 1;
	}
	return true;
}

// Runs p_program on the script. p_language_arguments (from the table, or nil)
// and p_set_arguments (from the alternateLanguagePaths, or empty) go between
// the program and the script file.
static void MCS_processlanguage_execute(MCStringRef p_script, MCStringRef p_language, MCStringRef p_program, const char *p_language_arguments, MCStringRef p_set_arguments, const char *p_extension);

bool MCS_processlanguage_run(MCStringRef p_script, MCStringRef p_language)
{
	const MCSProcessLanguage *t_language = MCS_processlanguage_lookup(p_language);
	if (t_language == nil)
		return false;

	MCAutoStringRef t_program, t_arguments;
	if (!MCS_processlanguage_find(*t_language, &t_program, &t_arguments))
		return false;

	MCS_processlanguage_execute(p_script, p_language, *t_program, t_language -> arguments, *t_arguments, t_language -> extension);
	return true;
}

bool MCS_processlanguage_run_other(MCStringRef p_script, MCStringRef p_language)
{
	// A language in the table is only ever run as the table says.
	if (MCS_processlanguage_lookup(p_language) != nil)
		return false;

	MCAutoStringRef t_program, t_arguments;
	if (!MCS_processlanguage_find_other(p_language, &t_program, &t_arguments))
		return false;

	MCS_processlanguage_execute(p_script, p_language, *t_program, nil, *t_arguments, "");
	return true;
}

static void MCS_processlanguage_execute(MCStringRef p_script, MCStringRef p_language, MCStringRef p_program, const char *p_language_arguments, MCStringRef p_set_arguments, const char *p_extension)
{
	// From here on the language is installed, so any failure is reported as
	// an execution error.

	// The script goes into a temporary file as UTF-8, so it can hold any
	// quotes and any characters.
	MCAutoStringRef t_tmp_name, t_script_file;
	MCAutoDataRef t_script_data;
	if (!MCS_tmpnam(&t_tmp_name) || MCStringIsEmpty(*t_tmp_name) ||
		!MCStringFormat(&t_script_file, "%@%s", *t_tmp_name, p_extension) ||
		!MCStringEncode(p_script, kMCStringEncodingUTF8, false, &t_script_data) ||
		!MCS_savebinaryfile(*t_script_file, *t_script_data))
	{
		MCresult -> sets("execution error");
		return;
	}

	MCAutoStringRef t_quoted_program, t_quoted_file, t_command;
	bool t_success;
	t_success = MCS_processlanguage_quote(p_program, &t_quoted_program) &&
				MCS_processlanguage_quote(*t_script_file, &t_quoted_file) &&
				MCStringMutableCopy(*t_quoted_program, &t_command);
	if (t_success && p_language_arguments != nil)
		t_success = MCStringAppendFormat(*t_command, " %s", p_language_arguments);
	if (t_success && !MCStringIsEmpty(p_set_arguments))
		t_success = MCStringAppendFormat(*t_command, " %@", p_set_arguments);
	if (t_success)
		t_success = MCStringAppendFormat(*t_command, " %@", *t_quoted_file);

	MCAutoDataRef t_output;
	if (t_success)
	{
		// Python encodes what it prints to a pipe in the ANSI code page on
		// Windows; ask it for UTF-8 on every platform unless the user has
		// already chosen an encoding. It also buffers what it prints to a pipe
		// but not its error messages, which would put them out of order.
		bool t_set_unbuffered = false;
		if (MCStringBeginsWithCString(p_language, (const char_t *)"python", kMCStringOptionCompareCaseless))
		{
			MCAutoStringRef t_unbuffered;
			if (!MCS_getenv(MCSTR("PYTHONUNBUFFERED"), &t_unbuffered) ||
				*t_unbuffered == nil || MCStringIsEmpty(*t_unbuffered))
			{
				MCS_setenv(MCSTR("PYTHONUNBUFFERED"), MCSTR("1"));
				t_set_unbuffered = true;
			}
		}
		bool t_set_encoding = false;
		if (MCStringBeginsWithCString(p_language, (const char_t *)"python", kMCStringOptionCompareCaseless))
		{
			MCAutoStringRef t_encoding;
			if (!MCS_getenv(MCSTR("PYTHONIOENCODING"), &t_encoding) ||
				*t_encoding == nil || MCStringIsEmpty(*t_encoding))
			{
				MCS_setenv(MCSTR("PYTHONIOENCODING"), MCSTR("utf-8"));
				t_set_encoding = true;
			}
		}

		// Do not flash a console window on Windows.
		Boolean t_hide_windows = MChidewindows;
		MChidewindows = True;

		int t_retcode = 0;
		t_success = MCsystem -> Shell(*t_command, &t_output, t_retcode);

		MChidewindows = t_hide_windows;
		if (t_set_encoding)
			MCS_unsetenv(MCSTR("PYTHONIOENCODING"));
		if (t_set_unbuffered)
			MCS_unsetenv(MCSTR("PYTHONUNBUFFERED"));
	}

	MCS_unlink(*t_script_file);

	MCAutoStringRef t_text;
	if (t_success)
	{
		const byte_t *t_bytes = MCDataGetBytePtr(*t_output);
		uindex_t t_length = MCDataGetLength(*t_output);
		if (MCS_processlanguage_is_utf8(t_bytes, t_length))
			t_success = MCStringCreateWithBytes(t_bytes, t_length, kMCStringEncodingUTF8, false, &t_text);
		else
			t_success = MCStringCreateWithNativeChars((const char_t *)t_bytes, t_length, &t_text);
	}

#if defined(_WIN32)
	if (t_success)
	{
		// Windows interpreters end their lines with CRLF.
		MCAutoStringRef t_normalized;
		if (MCStringNormalizeLineEndings(*t_text,
										 kMCStringLineEndingStyleLF,
										 kMCStringLineEndingOptionNormalizePSToLineEnding |
										 kMCStringLineEndingOptionNormalizeLSToVT,
										 &t_normalized,
										 nullptr))
		{
			MCresult -> setvalueref(*t_normalized);
			return;
		}
	}
#endif

	if (t_success)
		MCresult -> setvalueref(*t_text);
	else
		MCresult -> sets("execution error");
}

// Calls the callback for each language that is not in the table and has a
// program, which is there, set for it in the alternateLanguagePaths.
template<typename T> static bool MCS_processlanguage_each_other(T p_callback)
{
	if (s_process_language_paths == nil)
		return true;

	uintptr_t t_iterator = 0;
	MCNameRef t_key;
	MCValueRef t_value;
	while (MCArrayIterate(s_process_language_paths, t_iterator, t_key, t_value))
	{
		if (MCS_processlanguage_lookup(MCNameGetString(t_key)) != nil)
			continue;

		MCStringRef t_set_path = MCS_processlanguage_path_value(t_value);
		MCAutoStringRef t_program, t_arguments;
		if (t_set_path == nil ||
			!MCS_processlanguage_split_set_path(t_set_path, &t_program, &t_arguments))
			continue;

		if (!p_callback(t_key, t_set_path))
			return false;
	}
	return true;
}

bool MCS_processlanguages_list(MCListRef p_list)
{
	for (uindex_t i = 0; i < sizeof(s_process_languages) / sizeof(s_process_languages[0]); i++)
	{
		if (!MCS_processlanguage_is_listed(s_process_languages[i]))
			continue;

		MCAutoStringRef t_program;
		if (!MCS_processlanguage_find(s_process_languages[i], &t_program))
			continue;

		if (!MCListAppendFormat(p_list, "%s", s_process_languages[i] . name))
			return false;
	}

	// The languages added with the alternateLanguagePaths. (A program that is
	// only in the PATH can be run but is not listed.)
	return MCS_processlanguage_each_other([&](MCNameRef p_key, MCStringRef p_set_path)
	{
		return MCListAppend(p_list, MCNameGetString(p_key));
	});
}

bool MCS_processlanguage_getpaths(MCArrayRef& r_paths)
{
	MCAutoArrayRef t_paths;
	if (!MCArrayCreateMutable(&t_paths))
		return false;

	for (uindex_t i = 0; i < sizeof(s_process_languages) / sizeof(s_process_languages[0]); i++)
	{
		if (!MCS_processlanguage_is_listed(s_process_languages[i]))
			continue;

		MCAutoStringRef t_program;
		if (!MCS_processlanguage_find(s_process_languages[i], &t_program))
			continue;

		// What was set is reported as it was set, arguments included.
		MCAutoStringRef t_set_path;
		MCStringRef t_reported = *t_program;
		if (MCS_processlanguage_get_set_path(s_process_languages[i], &t_set_path))
			t_reported = *t_set_path;

		MCNewAutoNameRef t_key;
		if (!MCNameCreateWithNativeChars((const char_t *)s_process_languages[i] . key, (uindex_t)strlen(s_process_languages[i] . key), &t_key) ||
			!MCArrayStoreValue(*t_paths, false, *t_key, t_reported))
			return false;
	}

	if (!MCS_processlanguage_each_other([&](MCNameRef p_key, MCStringRef p_set_path)
		{
			return MCArrayStoreValue(*t_paths, false, p_key, p_set_path);
		}))
		return false;

	return MCArrayCopy(*t_paths, r_paths);
}

bool MCS_processlanguage_setpaths(MCArrayRef p_paths)
{
	MCArrayRef t_paths = nil;
	if (p_paths != nil && !MCArrayIsEmpty(p_paths) && !MCArrayCopy(p_paths, t_paths))
		return false;

	if (s_process_language_paths != nil)
		MCValueRelease(s_process_language_paths);
	s_process_language_paths = t_paths;
	return true;
}

////////////////////////////////////////////////////////////////////////////////


void MCS_nativetoutf16(const char *p_native, uint4 p_native_length, unsigned short *&r_utf16, uint4& r_utf16_length)
{
    MCAutoStringRef t_string;
    /* UNCHECKED */ MCStringCreateWithBytes((const byte_t *)p_native, p_native_length, kMCStringEncodingNative, false, &t_string);
    byte_t *t_bytes;
    uindex_t t_len;
    /* UNCHECKED */ MCStringConvertToBytes(*t_string, kMCStringEncodingUTF16, false, t_bytes, t_len);
    r_utf16 = (unsigned short *)t_bytes;
    r_utf16_length = (uint4) t_len;
}

void MCS_utf16tonative(const unsigned short *p_utf16, uint4 p_utf16_length, char *&r_native, uint4& r_native_length)
{
    MCAutoStringRef t_string;
    /* UNCHECKED */ MCStringCreateWithBytes((const byte_t *)p_utf16, p_utf16_length, kMCStringEncodingUTF16, false, &t_string);
    byte_t *t_bytes;
    uindex_t t_len;
    /* UNCHECKED */ MCStringConvertToBytes(*t_string, kMCStringEncodingNative, false, t_bytes, t_len);
    r_native = (char *)t_bytes;
    r_native_length = (uint4)t_len;
}

void MCS_nativetoutf8(const char *p_native, uint4 p_native_length, char *&r_utf8, uint4& r_utf8_length)
{
    MCAutoStringRef t_string;
    /* UNCHECKED */ MCStringCreateWithBytes((const byte_t *)p_native, p_native_length, kMCStringEncodingNative, false, &t_string);
    byte_t *t_bytes;
    uindex_t t_len;
    /* UNCHECKED */ MCStringConvertToBytes(*t_string, kMCStringEncodingUTF8, false, t_bytes, t_len);
    r_utf8 = (char *)t_bytes;
    r_utf8_length = (uint4) t_len;
}

void MCS_utf8tonative(const char *p_utf8, uint4 p_utf8_length, char *&r_native, uint4& r_native_length)
{
    MCAutoStringRef t_string;
    /* UNCHECKED */ MCStringCreateWithBytes((const byte_t *)p_utf8, p_utf8_length, kMCStringEncodingUTF8, false, &t_string);
    byte_t *t_bytes;
    uindex_t t_len;
    /* UNCHECKED */ MCStringConvertToBytes(*t_string, kMCStringEncodingNative, false, t_bytes, t_len);
    r_native = (char *)t_bytes;
    r_native_length = (uint4)t_len;
}

void MCS_seterrno(int value)
{
    MCsystem -> SetErrno(value);
}

int MCS_geterrno(void)
{
    return MCsystem -> GetErrno();
}

void MCS_sleep(real8 p_delay)
{
	MCsystem -> Sleep(p_delay);
}

void MCS_alarm(real8 p_delay)
{
	MCsystem -> Alarm(p_delay);
}

uint32_t MCS_getpid(void)
{
	return MCsystem -> GetProcessId();
}

////////////////////////////////////////////////////////////////////////////////

// As there is no clear way (at present) to see how to indirect these through
// the system interface we just implement them as is in srvwindows.cpp, providing
// the default 'dummy' functions here.

// Fixed by using MCServiceInterface
bool MCS_query_registry(MCStringRef p_key, MCValueRef& r_value, MCStringRef& r_type, MCStringRef& r_error)
{
    MCWindowsSystemServiceInterface *t_service;
    t_service = (MCWindowsSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeWindowsSystem);
    
    if (t_service != nil)
        return t_service -> QueryRegistry(p_key, r_value, r_type, r_error);
    
	return MCStringCreateWithCString("not supported", r_error);
}

bool MCS_set_registry(MCStringRef p_key, MCValueRef p_value, MCSRegistryValueType p_type, MCStringRef& r_error)
{
    MCWindowsSystemServiceInterface *t_service;
    t_service = (MCWindowsSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeWindowsSystem);
    
if (t_service != nil)
        return t_service -> SetRegistry(p_key, p_value, p_type, r_error);
    
	return MCStringCreateWithCString("not supported", r_error);
}

bool MCS_delete_registry(MCStringRef p_key, MCStringRef& r_error)
{
    MCWindowsSystemServiceInterface *t_service;
    t_service = (MCWindowsSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeWindowsSystem);
    
    if (t_service != nil)
        return t_service -> DeleteRegistry(p_key, r_error);
		
	return MCStringCreateWithCString("not supported", r_error);
}

bool MCS_list_registry(MCStringRef p_path, MCListRef& r_list, MCStringRef& r_error)
{
    MCWindowsSystemServiceInterface *t_service;
    t_service = (MCWindowsSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeWindowsSystem);
    
    if (t_service != nil)
    {
		// SN-2014-12-15: [[ Bug 14219 ]] The path to keys must have 
		//  backslashes, not slashes
        //MCAutoStringRef t_native_path;
        //if (!MCS_pathtonative(p_path, &t_native_path))
        //    return false;
        
        return t_service -> ListRegistry(p_path, r_list, r_error);        
    }
    
	return MCStringCreateWithCString("not supported", r_error);
}

#ifndef __WINDOWS__

// For Win32, this function is implemented in dskw32.cpp
MCSRegistryValueType MCS_registry_type_from_string(MCStringRef)
{
	return kMCSRegistryValueTypeNone;
}

#endif

void MCS_reset_time(void)
{
    MCWindowsSystemServiceInterface *t_service;
    t_service = (MCWindowsSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeWindowsSystem);
    
    if (t_service != nil)
    {
		t_service -> ResetTime();
	}

//	MCresult -> sets("not supported");
}

////////////////////////////////////////////////////////////////////////////////

bool MCS_getsystemversion(MCStringRef& r_string)
{
	return MCsystem->GetVersion(r_string);
}

bool MCS_getprocessor(MCStringRef& r_string)
{
    return MCSInfoGetArchitecture(r_string);
}

bool MCS_getmachine(MCStringRef& r_string)
{
	return MCsystem->GetMachine(r_string);
}

// Returns true when the system's "natural scrolling" (aka reverse scrolling)
// preference is enabled.  On macOS this is the Trackpad → Natural Scrolling
// setting; on other platforms natural scrolling is not a system-level concept
// so the function always returns false.
#if defined(_MAC_DESKTOP)
extern bool MCMacPlatformGetNaturalScrolling(void);
#endif
bool MCS_getnaturalscrolling(void)
{
#if defined(_MAC_DESKTOP)
    return MCMacPlatformGetNaturalScrolling();
#else
    return false;
#endif
}

bool MCS_getaddress(MCStringRef& r_address)
{
	return MCsystem -> GetAddress(r_address);
}

////////////////////////////////////////////////////////////////////////////////

Boolean MCS_mkdir(MCStringRef p_path)
{
    MCAutoStringRef t_native_path;
	MCAutoStringRef t_resolved_path;
    
    if (!MCS_resolvepath(p_path, &t_resolved_path))
        return False;
    
    if (!MCS_pathtonative(*t_resolved_path, &t_native_path))
        return False;
    
	if (MCsystem -> CreateFolder(*t_native_path) == False)
        return False;

	return True;
}

Boolean MCS_rmdir(MCStringRef p_path)
{
	MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path;
    
	if (!MCS_resolvepath(p_path, &t_resolved_path))
        return False;
    
    if (!MCS_pathtonative(*t_resolved_path, &t_native_path))
        return False;
	
	return MCsystem -> DeleteFolder(*t_native_path);
}

Boolean MCS_rename(MCStringRef p_old_name, MCStringRef p_new_name)
{
	MCAutoStringRef t_old_resolved_path, t_new_resolved_path;
    MCAutoStringRef t_old_native_path, t_new_native_path;
    
	if (!MCS_resolvepath(p_old_name, &t_old_resolved_path) || !MCS_resolvepath(p_new_name, &t_new_resolved_path))
        return False;
    
    if (!MCS_pathtonative(*t_old_resolved_path, &t_old_native_path) || !MCS_pathtonative(*t_new_resolved_path, &t_new_native_path))
        return False;
	
	return MCsystem -> RenameFileOrFolder(*t_old_native_path, *t_new_native_path);
}

/* LEGACY */
bool MCS_unlink(const char *p_path)
{
	MCAutoStringRef t_resolved_path;
	if (!MCStringCreateWithCString(p_path, &t_resolved_path))
        return false;
	
	return MCS_unlink(*t_resolved_path) == True;
}

Boolean MCS_unlink(MCStringRef p_path)
{
	MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path;
    
	if (!MCS_resolvepath(p_path, &t_resolved_path))
        return False;
    
    if (!MCS_pathtonative(*t_resolved_path, &t_native_path))
        return False;
	
	return MCsystem -> DeleteFile(*t_native_path);
}

Boolean MCS_movefiletotrash(MCStringRef p_path)
{
	MCAutoStringRef t_resolved_path;
	MCAutoStringRef t_native_path;

	if (!MCS_resolvepath(p_path, &t_resolved_path))
	{
		return False;
	}

	if (!MCS_pathtonative(*t_resolved_path, &t_native_path))
	{
		return False;
	}

	Boolean t_result = MCsystem -> MoveFileToTrash(*t_native_path);
	return t_result;
}

Boolean MCS_backup(MCStringRef p_old_name, MCStringRef p_new_name)
{
    MCAutoStringRef t_old_resolved, t_new_resolved;
    MCAutoStringRef t_old_native, t_new_native;
    
    if (!MCS_resolvepath(p_old_name, &t_old_resolved) || !MCS_resolvepath(p_new_name, &t_new_resolved))
        return False;
    
    if (!MCS_pathtonative(*t_old_resolved, &t_old_native) || !MCS_pathtonative(*t_new_resolved, &t_new_native))
        return False;
        
	return MCsystem -> BackupFile(*t_old_native, *t_new_native);
}

Boolean MCS_unbackup(MCStringRef p_old_name, MCStringRef p_new_name)
{
    MCAutoStringRef t_old_resolved, t_new_resolved;
    MCAutoStringRef t_old_native, t_new_native;
    
    if (!MCS_resolvepath(p_old_name, &t_old_resolved) || !MCS_resolvepath(p_new_name, &t_new_resolved))
        return False;
    
    if (!MCS_pathtonative(*t_old_resolved, &t_old_native) || !MCS_pathtonative(*t_new_resolved, &t_new_native))
        return False;
    
	return MCsystem -> UnbackupFile(*t_old_resolved, *t_new_resolved);
}

Boolean MCS_createalias(MCStringRef p_target, MCStringRef p_alias)
{
    MCAutoStringRef t_target_resolved, t_alias_resolved;
    MCAutoStringRef t_target_native, t_alias_native;
    
    if (!MCS_resolvepath(p_target, &t_target_resolved) || !MCS_resolvepath(p_alias, &t_alias_resolved))
        return False;
    
    if (!MCS_pathtonative(*t_target_resolved, &t_target_native) || !MCS_pathtonative(*t_alias_resolved, &t_alias_native))
        return False;
    
	return MCsystem -> CreateAlias(*t_target_native, *t_alias_native);
}

Boolean MCS_resolvealias(MCStringRef p_path, MCStringRef& r_resolved)
{
    MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path;
    
    if (!MCS_resolvepath(p_path, &t_resolved_path))
        return False;
    
    if (!MCS_pathtonative(*t_resolved_path, &t_native_path))
        return False;
    
	return MCsystem -> ResolveAlias(*t_native_path, r_resolved);
}

bool MCS_setresource(MCStringRef p_source, MCStringRef p_type, MCStringRef p_id, MCStringRef p_name,
							MCStringRef p_flags, MCStringRef p_value, MCStringRef& r_error)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    if (t_service != nil)
    {
        MCAutoStringRef t_native_path;
        
        if (!MCS_pathtonative(p_source, &t_native_path))
            return false;
        
        return t_service -> SetResource(*t_native_path, p_type, p_id, p_name, p_flags, p_value, r_error);
    }
    
	return MCStringCreateWithCString("not supported", r_error);
}

bool MCS_getresource(MCStringRef p_source, MCStringRef p_type, MCStringRef p_name, MCStringRef& r_value, MCStringRef& r_error)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    if (t_service != nil)
    {
        MCAutoStringRef t_native_path;
        
        if (!MCS_pathtonative(p_source, &t_native_path))
            return false;
        
        return t_service -> GetResource(*t_native_path, p_type, p_name, r_value, r_error);
    }
    
	return MCStringCreateWithCString("not supported", r_error);
}

bool MCS_copyresource(MCStringRef p_source, MCStringRef p_dest, MCStringRef p_type,
					  MCStringRef p_name, MCStringRef p_newid, MCStringRef& r_error)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    if (t_service != nil)
    {
        MCAutoStringRef t_native_source, t_native_dest;
        
        if (!MCS_pathtonative(p_source, &t_native_source) || !MCS_pathtonative(p_dest, &t_native_dest))
            return false;
        
        return t_service -> CopyResource(*t_native_source, *t_native_dest, p_type, p_name, p_newid, r_error);
    }
    
	return MCStringCreateWithCString("not supported", r_error);
}

void MCS_copyresourcefork(MCStringRef p_source, MCStringRef p_dst)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    if (t_service != nil)
    {
        MCAutoStringRef t_native_source, t_native_dest;
        
        if (!MCS_pathtonative(p_source, &t_native_source) || !MCS_pathtonative(p_dst, &t_native_dest))
            return;
        
        t_service -> CopyResourceFork(*t_native_source, *t_native_dest);
		
		return;
    }
    
//    MCresult -> sets("not supported");
}

bool MCS_deleteresource(MCStringRef p_source, MCStringRef p_type, MCStringRef p_name, MCStringRef& r_error)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    if (t_service != nil)
    {
        MCAutoStringRef t_native_source;
        
        if (!MCS_pathtonative(p_source, &t_native_source))
            return false;
        
        return t_service -> DeleteResource(*t_native_source, p_type, p_name, r_error);
    }
    
	return MCStringCreateWithCString("not supported", r_error);
}

bool MCS_getresources(MCStringRef p_source, MCStringRef p_type, MCListRef& r_list, MCStringRef& r_error)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    if (t_service != nil)
    {
        MCAutoStringRef t_native_path;
        
        if (!MCS_pathtonative(p_source, &t_native_path))
            return false;
        
        return t_service -> GetResources(*t_native_path, p_type, r_list, r_error);
    }
    
	return MCStringCreateWithCString("not supported", r_error);
}

void MCS_loadresfile(MCStringRef p_filename, MCStringRef& r_data)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    if (t_service != nil)
    {
        MCAutoStringRef t_resolved_path;
        MCAutoStringRef t_native_path;
        
        if (!MCS_resolvepath(p_filename, &t_resolved_path) || !MCS_pathtonative(*t_resolved_path, &t_native_path))
            return;
        
        t_service -> LoadResFile(*t_native_path, r_data);
		
		return;
    }
    
    MCresult -> sets("not supported");
}

void MCS_saveresfile(MCStringRef p_path, MCDataRef p_data)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    if (t_service != nil)
    {
        MCAutoStringRef t_resolved_path;
        MCAutoStringRef t_native_path;
        
        if (!MCS_resolvepath(p_path, &t_resolved_path) || !MCS_pathtonative(*t_resolved_path, &t_native_path))
            return;
        
        t_service -> SaveResFile(*t_native_path, p_data);
		
		return;
    }
    
    MCresult -> sets("not supported");
}

bool MCS_longfilepath(MCStringRef p_path, MCStringRef& r_long_path)
{
    MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path, t_native_long_path;
    
    if (!(MCS_resolvepath(p_path, &t_resolved_path) &&
          MCS_pathtonative(*t_resolved_path, &t_native_path)))
        return false;
    
    if (!MCsystem->LongFilePath(*t_native_path, &t_native_long_path))
        return false;
    
    return MCS_pathfromnative(*t_native_long_path, r_long_path);
}

bool MCS_shortfilepath(MCStringRef p_path, MCStringRef& r_short_path)
{
    MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path, t_native_long_path;
    
    if (!(MCS_resolvepath(p_path, &t_resolved_path) &&
          MCS_pathtonative(*t_resolved_path, &t_native_path)))
        return false;
    
    if (!MCsystem->ShortFilePath(*t_native_path, &t_native_long_path))
        return false;
    
    return MCS_pathfromnative(*t_native_long_path, r_short_path);
}

Boolean MCS_setcurdir(MCStringRef p_path)
{
	MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path;
    
	if (!MCS_resolvepath(p_path, &t_resolved_path))
        return False;
    
    if (!MCS_pathtonative(*t_resolved_path, &t_native_path))
        return False;
    
    return MCsystem -> SetCurrentFolder(*t_native_path);
}

void MCS_getcurdir(MCStringRef& r_path)
{
	MCAutoStringRef t_current_native;
    if (!MCsystem->GetCurrentFolder(&t_current_native))
    {
        r_path = MCValueRetain(kMCEmptyString);
        return;
    }
    
    if (!MCsystem->PathFromNative(*t_current_native, r_path))
        r_path = MCValueRetain(kMCEmptyString);
}

struct MCS_getentries_state
{
	bool files;
	bool details;
    bool utf8;
	MCListRef list;
};

bool MCFiltersUrlEncode(MCStringRef p_source, bool p_use_utf8, MCStringRef& r_result);

static bool MCS_getentries_callback(void *p_context, const MCSystemFolderEntry *p_entry)
{
	MCS_getentries_state *t_state;
	t_state = static_cast<MCS_getentries_state *>(p_context);

    // We never list '..', if the OS / filesystem lets us get it
    if (MCStringIsEqualToCString(p_entry -> name, "..", kMCStringOptionCompareExact))
        return true;
	
	// If we're looking for files and entry is a folder (or vice versa) then skip to next entry.
    if (t_state -> files == p_entry -> is_folder)
        return true;
	
	if (t_state -> details)
	{
        MCAutoStringRef t_details;
		
		// The current expectation is that urlEncode maps to and from the native
		// encoding. This causes a problem on Mac where filenames are stored in
		// NFD form - i.e. u-umlaut is u then umlaut. As the decomposed form has
		// no representation when urlEncoded via the native encoding, it does no
		// harm to first normalize to NFC - i.e. decomposed strings won't work now
		// but at least these means some strings will work.
		MCAutoStringRef t_normalized;
		if (!MCStringNormalizedCopyNFC(p_entry -> name, &t_normalized))
			return false;
        
        // SN-2015-01-22: [[ Bug 14412 ]] the detailed files should return
        //   URL-encoded filenames
        MCAutoStringRef t_url_encoded;
        if (!MCU_urlencode(*t_normalized, t_state -> utf8, &t_url_encoded))
			return false;
        
#ifdef _WIN32
		if (!MCStringFormat(&t_details,
							"%@,%I64d,,%ld,%ld,%ld,,,,%03o,",
							*t_url_encoded,
							p_entry -> data_size,
							p_entry -> creation_time,
							p_entry -> modification_time,
							p_entry -> access_time,
							p_entry -> permissions))
			return false;
#elif defined(_MACOSX)
		if (!MCStringFormat(&t_details,
							"%@,%lld,%lld,%u,%u,%u,%u,%d,%d,%03o,%.8s",
							*t_url_encoded,
							p_entry -> data_size,
							p_entry -> resource_size,
							p_entry -> creation_time,
							p_entry -> modification_time,
							p_entry -> access_time,
							p_entry -> backup_time,
							p_entry -> user_id,
							p_entry -> group_id,
							p_entry -> permissions,
							p_entry -> file_type))
			return false;
#else
		if (!MCStringFormat(&t_details,
							"%@,%lld,,,%u,%u,,%d,%d,%03o,",
							*t_url_encoded,
							p_entry -> data_size,
							p_entry -> modification_time,
							p_entry -> access_time,
							p_entry -> user_id,
							p_entry -> group_id,
							p_entry -> permissions))
			return false;
        
#endif

		if (!MCListAppend(t_state->list, *t_details))
			return false;
	}
	else
	{
		if (!MCListAppendFormat(t_state->list, "%@", p_entry -> name))
			return false;
	}
	
	return true;
}

bool MCS_getentries(MCStringRef p_folder,
                    bool p_files,
                    bool p_detailed,
                    bool p_utf8,
                    MCListRef& r_list)
{
	MCAutoStringRef t_resolved_folder;
	MCAutoStringRef t_native_folder;
	if (p_folder != nil)
	{
		if (!(MCS_resolvepath(p_folder, &t_resolved_folder) &&
			  MCS_pathtonative(*t_resolved_folder, &t_native_folder)))
			return false;
	}
	
	MCAutoListRef t_list;
	if (!MCListCreateMutable('\n', &t_list))
		return false;

	MCS_getentries_state t_state;	
	t_state.files = p_files;
	t_state.details = p_detailed;
    t_state.utf8 = p_utf8;
	t_state.list = *t_list;
	
    // SN-2015-11-09: [[ Bug 16223 ]] Make sure that the list starts with ..
    // if we ask for folders.
    if (!p_files)
	{
		if (!MCListAppendCString(*t_list, ".."))
			return false;
	}
    
	if (!MCsystem -> ListFolderEntries(*t_native_folder, MCS_getentries_callback, (void*)&t_state))
		return false;
    
	if (!MCListCopy(*t_list, r_list))
        return false;
    
    return true;
}

Boolean MCS_chmod(MCStringRef p_path, uint2 p_mask)
{
    MCAutoStringRef t_resolved;
    MCAutoStringRef t_native;
    
    if (!(MCS_resolvepath(p_path, &t_resolved) &&
          MCS_pathtonative(*t_resolved, &t_native)))
        return False;
    
	return MCsystem -> ChangePermissions(*t_native, p_mask);
}

int4 MCS_getumask(void)
{
	int4 t_old_mask;
	t_old_mask = MCsystem -> UMask(0);
	MCsystem -> UMask(t_old_mask);
	return t_old_mask;
}

void MCS_setumask(uint2 p_mask)
{
    MCsystem -> UMask(p_mask);
}

/* WRAPPER */
Boolean MCS_exists(MCStringRef p_path, bool p_is_file)
{
	// Shortcut: this is necessary because MCS_resolvepath turns an empty path
    // into the path to the current directory, which is really not wanted here.
    if (MCStringIsEmpty(p_path))
        return False;
    
    MCAutoStringRef t_resolved;
    MCAutoStringRef t_native;
	if (!(MCS_resolvepath(p_path, &t_resolved) && MCS_pathtonative(*t_resolved, &t_native)))
		return False;
    
    Boolean t_success;
	if (p_is_file)
		t_success = MCsystem->FileExists(*t_native);
	else
		t_success = MCsystem->FolderExists(*t_native);
    
    if (!t_success)
        return False;
    
    return True;
}

Boolean MCS_noperm(MCStringRef p_path)
{
    MCAutoStringRef t_resolved;
    MCAutoStringRef t_native;
    if (!(MCS_resolvepath(p_path, &t_resolved) && MCS_pathtonative(*t_resolved, &t_native)))
        return False;
    
	return MCsystem -> FileNotAccessible(*t_native);
}

Boolean MCS_getdrives(MCStringRef& r_drives)
{
    return MCsystem -> GetDrives(r_drives);
}

Boolean MCS_getdevices(MCStringRef& r_devices)
{
    return MCsystem -> GetDevices(r_devices);
}

bool MCS_resolvepath(MCStringRef p_path, MCStringRef& r_resolved)
{
    MCAutoStringRef t_native;
    MCAutoStringRef t_native_resolved;
    MCAutoStringRef t_std_resolved;
    
    if (!MCS_pathtonative(p_path, &t_native))
        return false;
    
	if (!MCsystem -> ResolvePath(*t_native, &t_native_resolved))
        return false;
    
    if (!MCS_pathfromnative(*t_native_resolved, &t_std_resolved))
        return false;
    
    MCU_fix_path(*t_std_resolved, r_resolved);
    return true;
}

bool MCS_pathtonative(MCStringRef p_livecode_path, MCStringRef& r_native_path)
{
    return MCsystem -> PathToNative(p_livecode_path, r_native_path);
}

bool MCS_pathfromnative(MCStringRef p_native_path, MCStringRef& r_livecode_path)
{
    return MCsystem -> PathFromNative(p_native_path, r_livecode_path);
}

////////////////////////////////////////////////////////////////////////////////

IO_handle MCS_fakeopen(const void *p_data, uindex_t p_size)
{
	MCMemoryFileHandle *t_handle;
    t_handle = new (nothrow) MCMemoryFileHandle(p_data, p_size);
	return t_handle;
}

IO_handle MCS_fakeopenwrite(void)
{
	MCMemoryFileHandle *t_handle;
	t_handle = new (nothrow) MCMemoryFileHandle();
	return t_handle;
}

IO_stat MCS_closetakingbuffer(IO_handle& p_stream, void*& r_buffer, size_t& r_length)
{
    bool t_success;

    t_success = p_stream -> TakeBuffer(r_buffer, r_length);
	
	MCS_close(p_stream);
	
    if (!t_success)
        return IO_ERROR;
    
	return IO_NORMAL;
}

IO_stat MCS_closetakingbuffer_uint32(IO_handle& p_stream, void*& r_buffer, uint32_t& r_length)
{
    size_t t_size;
    void *t_buffer;
    if (MCS_closetakingbuffer(p_stream, t_buffer, t_size) != IO_NORMAL)
        return IO_ERROR;
    
    if (t_size > UINT32_MAX)
    {
        free(t_buffer);
        return IO_ERROR;
    }
    
    r_buffer = t_buffer;
    r_length = (uint32_t)t_size;
    
	return IO_NORMAL;
}

IO_stat MCS_writeat(const void *p_buffer, uint32_t p_size, uint32_t p_pos, IO_handle p_stream)
{
    uint64_t t_old_pos;
    bool t_success;
    
    t_old_pos = p_stream -> Tell();
    
    t_success = p_stream -> Seek(p_pos, kMCSystemFileSeekSet);
    
    if (t_success)
        t_success = p_stream -> Write(p_buffer, p_size);
    
    if (t_success)
        t_success = p_stream -> Seek(t_old_pos, kMCSystemFileSeekSet);
    
    if (!t_success)
        return IO_ERROR;
    
    return IO_NORMAL;
}

bool MCS_tmpnam(MCStringRef& r_path)
{
	return MCsystem->GetTemporaryFileName(r_path);
}

////////////////////////////////////////////////////////////////////////////////

IO_handle MCS_fakeopencustom(MCFakeOpenCallbacks *p_callbacks, void *p_state)
{
	MCSystemFileHandle *t_handle;
	t_handle = new (nothrow) MCCustomFileHandle(p_callbacks, p_state);
	return t_handle;
}

////////////////////////////////////////////////////////////////////////////////

IO_handle MCS_deploy_open(MCStringRef path, intenum_t p_mode)
{
    return MCsystem -> DeployOpen(path, p_mode);
}

IO_handle MCS_open(MCStringRef path, intenum_t p_mode, Boolean p_map, Boolean p_driver, uint32_t p_offset)
{
	MCAutoStringRef t_resolved;
    MCAutoStringRef t_native;
    
	if (!(MCS_resolvepath(path, &t_resolved) && MCS_pathtonative(*t_resolved, &t_native)))
        return NULL;
	
	IO_handle t_handle;
	if (!p_driver)
    {
		t_handle = MCsystem -> OpenFile(*t_native, p_mode, p_map && MCmmap);
    }
	else
	{
        t_handle = MCsystem -> OpenDevice(*t_native, p_mode);
	}
	
	// MW-2011-06-12: Fix memory leak - make sure we delete the resolved path.
    //	delete t_resolved_path;

	if (t_handle == NULL)
		return NULL;

    if (p_mode == kMCOpenFileModeAppend)
        t_handle -> Seek(0, kMCSystemFileSeekEnd);
    else if (p_offset > 0)
        t_handle -> Seek(p_offset, kMCSystemFileSeekSet);
	
	return t_handle;
}

void MCS_close(IO_handle &x_stream)
{
	x_stream -> Close();
}

MCFileEncodingType MCS_resolve_BOM_from_bytes(byte_t *p_bytes, uindex_t p_size, uint32_t &r_size)
{
    if (p_size > 3)
    {
        if (p_bytes[0] == 0xFF
            && p_bytes[1] == 0xFE
            && p_bytes[2] == 0x0
            && p_bytes[3] == 0x0)
        {
            r_size = 4;
            return kMCFileEncodingUTF32LE;
        }
        else if (p_bytes[0] == 0x0
                 && p_bytes[1] == 0x0
                 && p_bytes[2] == 0xFE
                 && p_bytes[3] == 0xFF)
        {
            r_size = 4;
            return kMCFileEncodingUTF32BE;
        }
    }
    
    if (p_size > 1)
    {
        if (p_bytes[0] == 0xFE && p_bytes[1] == 0xFF)
        {
            r_size = 2;
            return kMCFileEncodingUTF16BE;
        }
        else if (p_bytes[0] == 0xFF && p_bytes[1] == 0xFE)
        {
            r_size = 2;
            return kMCFileEncodingUTF16LE;
        }
    }
    
    if (p_size > 2)
    {
        if (p_bytes[0] == 0xEF
            && p_bytes[1] == 0xBB
            && p_bytes[2] == 0xBF)
        {
            r_size = 3;
            return kMCFileEncodingUTF8;
        }
    }
    
    r_size = 0;
    return kMCFileEncodingNative;
}

// Inspects the BOM of a text file to retrieve its encoding
MCFileEncodingType MCS_resolve_BOM(IO_handle &x_stream, uint32_t &r_size)
{
    byte_t t_BOM[4];
    int64_t t_size = x_stream -> GetFileSize();
    uint32_t t_size_read;
    uint32_t t_bom_size = 0;
    uint32_t t_position = static_cast<uint32_t>(x_stream -> Tell());


    x_stream -> Seek(0, 1);
    
    uint32_t t_to_read = MCMin(4, t_size);
    x_stream -> Read(t_BOM, t_to_read, t_size_read);
    
    MCFileEncodingType t_encoding =
        MCS_resolve_BOM_from_bytes(t_BOM, t_size_read, t_bom_size);
    
    x_stream -> Seek(t_position, 1);
    
    r_size = t_bom_size;
    return t_encoding;
}

IO_stat MCS_putback(char p_char, IO_handle p_stream)
{
	if (!p_stream -> PutBack(p_char))
		return IO_ERROR;
	return IO_NORMAL;
}

IO_stat MCS_seek_cur(IO_handle p_stream, int64_t p_offset)
{
    if (!p_stream -> Seek(p_offset, kMCSystemFileSeekCurrent))
        return IO_ERROR;
    return IO_NORMAL;
}

IO_stat MCS_seek_set(IO_handle p_stream, int64_t p_offset)
{
    if (!p_stream -> Seek(p_offset, kMCSystemFileSeekSet))
        return IO_ERROR;
    return IO_NORMAL;
}

IO_stat MCS_seek_end(IO_handle p_stream, int64_t p_offset)
{
    if (!p_stream -> Seek(p_offset, kMCSystemFileSeekEnd))
        return IO_ERROR;
    return IO_NORMAL;
}

bool MCS_loadtextfile(MCStringRef p_filename, MCStringRef& r_text)
{
	if (!MCSecureModeCanAccessDisk())
	{
		MCresult->sets("can't open file");
		return false;
	}
    
	MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path;
	
	if (!(MCS_resolvepath(p_filename, &t_resolved_path) && MCS_pathtonative(*t_resolved_path, &t_native_path)))
        return false;
	
	IO_handle t_file;
    t_file = MCsystem -> OpenFile(*t_native_path, (intenum_t)kMCOpenFileModeRead, false);
	
	if (t_file == NULL)
	{
		MCresult -> sets("can't open file");
		return false;
	}
	
    bool t_success;
	uint32_t t_size;
	t_size = (uint32_t)t_file -> GetFileSize();
	
	MCAutoNativeCharArray t_buffer;
	t_success = t_buffer . New(t_size);
	
	if (t_success)
        t_success = MCS_readfixed(t_buffer.Chars(), t_size, t_file) == IO_NORMAL;

    if (t_success)
    {
        MCFileEncodingType t_file_encoding;
        MCAutoStringRef t_text;

        t_buffer . Shrink(t_size);

        uindex_t t_bom_size;
        t_file_encoding = MCS_resolve_BOM(t_file, t_bom_size);
        
        if (t_success)
            t_success =  MCStringCreateWithBytes((byte_t*)t_buffer.Chars() + t_bom_size, t_buffer.CharCount() - t_bom_size, MCS_file_to_string_encoding(t_file_encoding), false, &t_text);
        
        if (t_success)
            t_success = MCStringNormalizeLineEndings(*t_text, 
                                                     kMCStringLineEndingStyleLF, 
                                                     kMCStringLineEndingOptionNormalizePSToLineEnding |
                                                     kMCStringLineEndingOptionNormalizeLSToVT, 
                                                     r_text, 
                                                     nullptr);
        
        MCresult -> clear();
    }

	t_file -> Close();
    
	if (!t_success)
	{
		MCresult -> sets("error reading file");
        return false;
	}
    
    return true;
}

bool MCS_loadbinaryfile(MCStringRef p_filename, MCDataRef& r_data)
{
	if (!MCSecureModeCanAccessDisk())
	{
		MCresult->sets("can't open file");
		return false;
	}
    
	MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path;
	
	if (!(MCS_resolvepath(p_filename, &t_resolved_path) && MCS_pathtonative(*t_resolved_path, &t_native_path)))
        return false;
	
	IO_handle t_file;
    t_file = MCsystem -> OpenFile(*t_native_path, (intenum_t)kMCOpenFileModeRead, false);
	
	if (t_file == NULL)
	{
		MCresult -> sets("can't open file");
		return false;
	}
	
    bool t_success;
	uint32_t t_size;
	t_size = (uint32_t)t_file -> GetFileSize();
	
	MCAutoByteArray t_buffer;
	t_success = t_buffer . New(t_size);
	
	if (t_success)
        t_success = MCS_readfixed(t_buffer.Bytes(), t_size, t_file) == IO_NORMAL;
    
    if (t_success)
    {
		t_buffer . Shrink(t_size);
        t_success = t_buffer.CreateData(r_data);
    }
    
    if (t_success)
    {
        MCresult -> clear();
    }
    
	t_file -> Close();
    
	if (!t_success)
	{
		MCresult -> sets("error reading file");
        return false;
	}
    
    return true;	
}

bool MCS_savetextfile(MCStringRef p_filename, MCStringRef p_string)
{
    // AL-2014-10-29: Reinstate secure mode check when trying to save file
    if (!MCSecureModeCanAccessDisk())
	{
		MCresult->sets("can't open file");
		return false;
	}
    
	MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path;
	
	if (!(MCS_resolvepath(p_filename, &t_resolved_path) && MCS_pathtonative(*t_resolved_path, &t_native_path)))
        return false;
	
    // MW-2014-10-24: [[ Bug 13797 ]] Don't create executable file.
	IO_handle t_file;
    t_file = MCsystem -> OpenFile(*t_native_path, (intenum_t)kMCOpenFileModeWrite, false);
	
	if (t_file == NULL)
	{
		MCresult -> sets("can't open file");
		return false;
	}
    
    bool t_success;
    t_success = true;
    
    // convert the line endings before writing
    MCAutoStringRef t_converted;
    if (t_success)
        t_success = MCStringNormalizeLineEndings(p_string, 
                                                 kMCStringLineEndingStyleLegacyNative, 
                                                 false, 
                                                 &t_converted, 
                                                 nullptr);
    
    // Need to convert the string to a binary string
    MCAutoDataRef t_data;
    /* UNCHECKED */ MCStringEncode(*t_converted, kMCStringEncodingNative, false, &t_data);
    
	if (!t_file -> Write(MCDataGetBytePtr(*t_data), MCDataGetLength(*t_data)))
		MCresult -> sets("error writing file");
	
	t_file -> Close();
    
    if (!MCresult -> isclear())
        return false;
    
    return true;
}

bool MCS_savebinaryfile(MCStringRef p_filename, MCDataRef p_data)
{
    // AL-2014-10-29: Reinstate secure mode check when trying to save file
    if (!MCSecureModeCanAccessDisk())
	{
		MCresult->sets("can't open file");
		return false;
	}
    
	MCAutoStringRef t_resolved_path;
    MCAutoStringRef t_native_path;
	bool t_success = true;
	
	if (!(MCS_resolvepath(p_filename, &t_resolved_path) && MCS_pathtonative(*t_resolved_path, &t_native_path)))
        return false;
	
    // MW-2014-10-24: [[ Bug 13797 ]] Don't create executable file.
	IO_handle t_file;
    t_file = MCsystem -> OpenFile(*t_native_path, (intenum_t)kMCOpenFileModeWrite, false);
	
	if (t_file == NULL)
	{
		MCresult -> sets("can't open file");
		return false;
	}
    
	if (!t_file -> Write(MCDataGetBytePtr(p_data), MCDataGetLength(p_data)))
	{
		MCresult -> sets("error writing file");
		t_success = false;
	}
	
	t_file -> Close();
	
    return t_success;
}

int64_t MCS_fsize(IO_handle p_stream)
{
	return p_stream -> GetFileSize();
}

IO_stat MCS_readfixed(void *p_ptr, uint32_t p_byte_size, IO_handle p_stream)
{
	if (MCabortscript || p_ptr == NULL || p_stream == NULL)
		return IO_ERROR;
    
    uint32_t t_read;
	
    if (!p_stream -> Read(p_ptr, p_byte_size, t_read) ||
        t_read != p_byte_size)
        return IO_ERROR;
    
    return IO_NORMAL;
}

IO_stat MCS_readall(void *p_ptr, uint32_t p_byte_count, IO_handle p_stream, uint32_t& r_bytes_read)
{
	if (MCabortscript || p_ptr == NULL || p_stream == NULL)
		return IO_ERROR;
    
    // SN-2015-07-07: [[ Bug 15569 ]] Reading referenced images on Linux was
    //  always failing, since it was reading a input buffer of 4096 bytes.
    //  We should return IO_EOF in case the stream is exhausted, not an error.
    if (!p_stream -> Read(p_ptr, p_byte_count, r_bytes_read))
    {
        if (p_stream -> IsExhausted())
            return IO_EOF;
        else
            return IO_ERROR;
    }
    
    if (p_stream -> IsExhausted())
        return IO_EOF;
    
    return IO_NORMAL;
}

IO_stat MCS_write(const void *p_ptr, uint32_t p_size, uint32_t p_count, IO_handle p_stream)
{
	if (p_stream == IO_stdin)
		return IO_NORMAL;
	
	if (p_stream == NULL)
		return IO_ERROR;
	
	uint32_t t_to_write;
	t_to_write = p_size * p_count;
	
	if (!p_stream -> Write(p_ptr, t_to_write))
		return IO_ERROR;
	
	return IO_NORMAL;
}

IO_stat MCS_flush(IO_handle p_stream)
{
	if (!p_stream -> Flush())
		return IO_ERROR;
	return IO_NORMAL;
}

IO_stat MCS_trunc(IO_handle p_stream)
{
	if (!p_stream -> Truncate())
		return IO_ERROR;
	return IO_NORMAL;
}

int64_t MCS_tell(IO_handle p_stream)
{
	return p_stream -> Tell();
}

IO_stat MCS_sync(IO_handle p_stream)
{
	if (!p_stream -> Sync())
		return IO_ERROR;
	return IO_NORMAL;
}

Boolean MCS_eof(IO_handle p_stream)
{
	return (p_stream -> Tell() == p_stream ->  GetFileSize());
}

////////////////////////////////////////////////////////////////////////////////

void MCS_send(MCStringRef p_message, MCStringRef p_program, MCStringRef p_eventtype, Boolean reply)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    
    if (t_service != nil)
    {
	    t_service -> Send(p_message, p_program, p_eventtype, reply);
		return;
	}
    
	MCresult->sets("not supported");
}

void MCS_reply(MCStringRef p_message, MCStringRef p_keyword, Boolean p_error)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    
    if (t_service != nil)
	{
        t_service -> Reply(p_message, p_keyword, p_error);
		return;
	}
    
	MCresult->sets("not supported");
}

void MCS_request_ae(MCStringRef p_message, uint2 p_ae, MCStringRef& r_value)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    
    if (t_service != nil)
    {
	    t_service -> RequestAE(p_message, p_ae, r_value);
		return;
	}
    
	MCresult->sets("not supported");
}

bool MCS_request_program(MCStringRef p_message, MCStringRef p_program, MCStringRef& r_result)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeMacSystem);
    
    if (t_service != nil)
        return t_service -> RequestProgram(p_message, p_program, r_result);
    
	MCresult->sets("not supported");
	return true;
}

////////////////////////////////////////////////////////////////////////////////

IO_stat MCS_runcmd(MCStringRef p_command, MCStringRef& r_output)
{
    // TODO Change to MCDataRef or change Shell to MCStringRef
    MCAutoDataRef t_data;
    
    int t_retcode = 0;
    if (!MCsystem -> Shell(p_command, &t_data, t_retcode))
        return IO_ERROR;

    if (t_retcode)
        MCresult -> setnvalue(t_retcode);
    else
        MCresult -> clear();
    
    MCAutoStringRef t_data_string;
    // MW-2013-08-07: [[ Bug 11089 ]] The MCSystem::Shell() call returns binary data,
	//   so since uses of MCS_runcmd() expect text, we need to do EOL conversion.
    if (!MCStringCreateWithNativeChars((char_t*)MCDataGetBytePtr(*t_data), MCDataGetLength(*t_data), &t_data_string))
        r_output = MCValueRetain(kMCEmptyString);
    else
    {
        // SN-2014-10-14: [[ Bug 13658 ]] Get the behaviour back to what it was in 6.x:
        //  line-ending conversion for servers and Windows only
#if defined(_SERVER) || defined(_WINDOWS)
        if (!MCStringNormalizeLineEndings(*t_data_string, 
                                           kMCStringLineEndingStyleLF, 
                                           kMCStringLineEndingOptionNormalizePSToLineEnding |
                                           kMCStringLineEndingOptionNormalizeLSToVT, 
                                           r_output, 
                                           nullptr))
        {
            r_output = MCValueRetain(kMCEmptyString);
        }
#else
        r_output = MCValueRetain(*t_data_string);
#endif
    }
    
    return IO_NORMAL;
}

void MCS_startprocess(MCNameRef p_app, MCStringRef p_doc, intenum_t p_mode, Boolean p_elevated)
{
    MCsystem -> StartProcess(p_app, p_doc, p_mode, p_elevated);
}

void MCS_closeprocess(uint2 p_index)
{
    MCsystem -> CloseProcess(p_index);
}

void MCS_checkprocesses(void)
{
    MCsystem -> CheckProcesses();
}

void MCS_kill(int4 p_pid, int4 p_signal)
{
    MCsystem -> Kill(p_pid, p_signal);
}

void MCS_killall(void)
{
    MCsystem -> KillAll();
}

bool MCSTextConvertToUnicode(MCTextEncoding p_encoding, const void *p_input, uint4 p_input_length, void *p_output, uint4 p_output_length, uint4& r_used)
{
	return MCsystem -> TextConvertToUnicode(p_encoding, p_input, p_input_length, p_output, p_output_length, r_used);
}

////////////////////////////////////////////////////////////////////////////////

bool MCS_getDNSservers(MCListRef& r_list)
{
    return MCsystem -> GetDNSservers(r_list);
}

////////////////////////////////////////////////////////////////////////////////

Boolean MCS_poll(real8 p_delay, int p_fd)
{
    return MCsystem -> Poll(p_delay, p_fd);
}

////////////////////////////////////////////////////////////////////////////////

bool MCS_isinteractiveconsole(int p_fd)
{
    return MCsystem -> IsInteractiveConsole(p_fd);
}

bool MCS_isnan(double p_number)
{
    return isnan(p_number);
}

bool MCS_isfinite(double p_number)
{
    return isfinite(p_number);
}

////////////////////////////////////////////////////////////////////////////////

// TODO: move somewhere better
#if defined(_LINUX_DESKTOP) || defined(_LINUX_SERVER)
MCLocaleRef MCS_getsystemlocale()
{
    // TODO: implement properly
    MCLocaleRef t_locale;
    /* UNCHECKED */ MCLocaleCreateWithName(MCSTR("en_US"), t_locale);
    return t_locale;
}
#endif

////////////////////////////////////////////////////////////////////////////////

bool MCS_changeprocesstype(bool p_to_foreground)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface*) MCsystem -> QueryService(kMCServiceTypeMacSystem);
    
    if (t_service != nil)
        return t_service -> ChangeProcessType(p_to_foreground);
    
    MCresult -> sets("not supported");
    return true;
}

bool MCS_processtypeisforeground(void)
{
    MCMacSystemServiceInterface *t_service;
    t_service = (MCMacSystemServiceInterface*) MCsystem -> QueryService(kMCServiceTypeMacSystem);
    
    if (t_service != nil)
        return t_service -> ProcessTypeIsForeground();
    
    MCresult -> sets("not supported");
    return true;
}

////////////////////////////////////////////////////////////////////////////////

uint32_t MCS_getsyserror(void)
{
    return MCsystem -> GetSystemError();
}

bool MCS_mcisendstring(MCStringRef p_command, MCStringRef& r_result, bool& r_error)
{
    MCWindowsSystemServiceInterface *t_service;
    t_service = (MCWindowsSystemServiceInterface *)MCsystem -> QueryService(kMCServiceTypeWindowsSystem);
    
    if (t_service != nil)
        return t_service -> MCISendString(p_command, r_result, r_error);
	
    return MCStringCreateWithCString("not supported", r_result);
}

////////////////////////////////////////////////////////////////////////////////
