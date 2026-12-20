# Modified from LiveCode Community. This copy, OpenXTalk-Beyond's
# (https://github.com/SethMorrowSoftware/OpenXTalk-Beyond), has changes by
# Seth Morrow (2026); its Git history and CHANGELOG.md say what changed.

{
	'includes':
	[
		'../../common.gypi',
	],
	
	'targets':
	[
		{
			'target_name': 'libharfbuzz',
			'type': 'static_library',

			'toolsets': ['target', 'host'],

			'variables':
			{
				'silence_warnings': 1,
			},
			
			'dependencies':
			[
				'../../prebuilt/libicu.gyp:libicu_include',
				'../libfreetype/libfreetype.gyp:libfreetype',
			],
			
			# What the library is built with decides what text measures: see
			# ORIGIN before changing a line. tools/ci/tests/
			# test_thirdparty_libraries.py builds the library with these
			# and holds what it shapes to HarfBuzz 0.9.28's answers.
			'defines':
			[
				'HB_NO_MT',
				'HAVE_ICU',

				# As 0.9.28 shaped: FreeType's kerning for a font with a kern
				# table and no GPOS kerning (not HarfBuzz's reading of the
				# table), no AAT tables, no variations, and no list of fonts
				# whose GDEF is set aside
				'HB_NO_OT_KERN',
				'HB_NO_AAT',
				'HB_NO_VAR',
				'HB_NO_OT_LAYOUT_BLOCKLIST',

				# Left out because the engine calls none of it: the web
				# engine is downloaded
				'HB_NO_FALLBACK_SHAPE',
				'HB_NO_COLOR',
				'HB_NO_DRAW',
				'HB_NO_PAINT',
				'HB_NO_BITMAP',
				'HB_NO_MATH',
				'HB_NO_META',
				'HB_NO_METRICS',
				'HB_NO_NAME',
				'HB_NO_STYLE',
				'HB_NO_BUFFER_SERIALIZE',
				'HB_NO_BUFFER_VERIFY',
				'HB_NO_BUFFER_MESSAGE',
				'HB_NO_LAYOUT_COLLECT_GLYPHS',
				'HB_NO_LAYOUT_FEATURE_PARAMS',
				'HB_NO_FACE_COLLECT_UNICODES',
				'HB_NO_GETENV',
				'HB_NO_SETLOCALE',
				'HB_NO_MMAP',
				'HB_NO_OPEN',
				'HB_NO_ATEXIT',
				'HB_DISABLE_DEPRECATED',
			],
			
			'include_dirs':
			[
				'src',
			],
			
			# harfbuzz.cc is upstream's one-file build of the library: it
			# includes every other source file
			'sources':
			[
				'src/harfbuzz.cc',
				'src/hb-icu.cc',
			],
			
			'direct_dependent_settings':
			{
				'include_dirs':
				[
					'src',
					'../../prebuilt/include',
				],
			},

			'target_conditions':
			[
				# This library is only required on Emscripten and Android
				[
					'toolset_os not in ("emscripten", "android")',
					{
						'type': 'none',
					},
				],
				[
					# hb-icu.cc includes ICU's headers, and ICU 75 and
					# later need C++17 for them (as libfoundation does);
					# HarfBuzz itself needs C++11.
					# A web or Android build merges in its build settings,
					# -std among them, at this late stage
					# (config/emscripten.gypi, config/android.gypi), so the
					# flag goes here, after them: a later -std wins.
					'toolset_os in ("emscripten", "android")',
					{
						'cflags_cc':
						[
							'-std=c++17',
						],
					},
				],
			],
		},
	],
}
