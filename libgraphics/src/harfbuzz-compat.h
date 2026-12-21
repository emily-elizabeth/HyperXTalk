/* Copyright (C) 2026 OXT-Beyond contributors.

This file is part of OXT-Beyond.

OXT-Beyond is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

OXT-Beyond is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more
details.

You should have received a copy of the GNU General Public License
along with OXT-Beyond.  If not see <http://www.gnu.org/licenses/>.  */

// What keeps text where HarfBuzz 0.9.28 put it, now that the engine shapes
// with a current HarfBuzz (thirdparty/libharfbuzz/ORIGIN).
//
// The web and Android engines measured and drew every piece of text with
// HarfBuzz 0.9.28 and its FreeType font functions for twelve years, at a
// scale of 64 to the em whatever the size. Stacks are laid out around the
// widths that gave, so they are kept, to the unit:
//
// - The font's functions are 0.9.28's hb-ft.cc, as the engine built it: a
//   glyph's unhinted advance at the size FreeType is set to, FreeType's
//   kerning where the font has no GPOS kerning, its hinted extents for a
//   mark the font does not place, and no variation selectors (it was built
//   without them, so a selector never chose a glyph). A current hb-ft sets
//   FreeType to HarfBuzz's scale instead, which at 64 would measure every
//   glyph at one pixel.
// - The text goes in as 0.9.28 took it: a cluster for every character, a
//   mark in the cluster of the character before it and nothing else
//   joined (a current HarfBuzz joins whole graphemes), and a character
//   the font does not have replaced by its compatibility decomposition
//   when the font has all of that (which HarfBuzz stopped doing in 2.0).
//
// The rest is in the library, as three small changes to it and its build
// settings: thirdparty/libharfbuzz/ORIGIN lists them.
//
// tools/ci/tests/test_thirdparty_libraries.py shapes a corpus through this
// file and the library and holds the result to 0.9.28's, so this file
// includes nothing of the engine's: HarfBuzz, FreeType and ICU only.

#ifndef __MC_HARFBUZZ_COMPAT_H__
#define __MC_HARFBUZZ_COMPAT_H__

#include <stdlib.h>
#include <stdint.h>

#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_ADVANCES_H
#include FT_TRUETYPE_TABLES_H

// ICU's C functions only. The web and Android engines are compiled as an
// older C++ than the classes in their ICU's headers need, and
// unicode/unorm2.h brings those classes in unless told not to.
#ifndef U_SHOW_CPLUSPLUS_API
#define U_SHOW_CPLUSPLUS_API 0
#endif
// (ICU 76 and later have a second switch, for the classes that are in
// their headers alone)
#ifndef U_SHOW_CPLUSPLUS_HEADER_API
#define U_SHOW_CPLUSPLUS_HEADER_API 0
#endif

#include <hb.h>
#include <hb-icu.h>

#include <unicode/uchar.h>
#include <unicode/unorm2.h>
#include <unicode/utf16.h>

////////////////////////////////////////////////////////////////////////////////
//
//  The font functions of 0.9.28's hb-ft.cc
//

static hb_bool_t MCHarfbuzzCompatNominalGlyph(hb_font_t *, void *p_face, hb_codepoint_t p_unicode, hb_codepoint_t *r_glyph, void *)
{
	*r_glyph = FT_Get_Char_Index((FT_Face)p_face, p_unicode);
	return *r_glyph != 0;
}

// The engine's 0.9.28 was built without HAVE_FT_FACE_GETCHARVARIANTINDEX,
// so a character with a variation selector got the character's own glyph
// and the selector was dropped.
static hb_bool_t MCHarfbuzzCompatVariationGlyph(hb_font_t *, void *p_face, hb_codepoint_t p_unicode, hb_codepoint_t, hb_codepoint_t *r_glyph, void *)
{
	*r_glyph = FT_Get_Char_Index((FT_Face)p_face, p_unicode);
	return *r_glyph != 0;
}

static hb_position_t MCHarfbuzzCompatHAdvance(hb_font_t *, void *p_face, hb_codepoint_t p_glyph, void *)
{
	FT_Fixed t_advance;
	if (FT_Get_Advance((FT_Face)p_face, p_glyph, FT_LOAD_DEFAULT | FT_LOAD_NO_HINTING, &t_advance))
		return 0;
	return (hb_position_t)((t_advance + (1 << 9)) >> 10);
}

static hb_position_t MCHarfbuzzCompatVAdvance(hb_font_t *, void *p_face, hb_codepoint_t p_glyph, void *)
{
	FT_Fixed t_advance;
	if (FT_Get_Advance((FT_Face)p_face, p_glyph, FT_LOAD_DEFAULT | FT_LOAD_NO_HINTING | FT_LOAD_VERTICAL_LAYOUT, &t_advance))
		return 0;
	// FreeType's vertical metrics grow downward
	return (hb_position_t)((-t_advance + (1 << 9)) >> 10);
}

static hb_bool_t MCHarfbuzzCompatHOrigin(hb_font_t *, void *, hb_codepoint_t, hb_position_t *, hb_position_t *, void *)
{
	// always in horizontal coordinates
	return true;
}

static hb_bool_t MCHarfbuzzCompatVOrigin(hb_font_t *, void *p_face, hb_codepoint_t p_glyph, hb_position_t *r_x, hb_position_t *r_y, void *)
{
	FT_Face t_face = (FT_Face)p_face;
	if (FT_Load_Glyph(t_face, p_glyph, FT_LOAD_DEFAULT))
		return false;
	*r_x = (hb_position_t)(t_face->glyph->metrics.horiBearingX - t_face->glyph->metrics.vertBearingX);
	*r_y = (hb_position_t)(t_face->glyph->metrics.horiBearingY - (-t_face->glyph->metrics.vertBearingY));
	return true;
}

static hb_position_t MCHarfbuzzCompatHKerning(hb_font_t *p_font, void *p_face, hb_codepoint_t p_left, hb_codepoint_t p_right, void *)
{
	unsigned int t_x_ppem, t_y_ppem;
	hb_font_get_ppem(p_font, &t_x_ppem, &t_y_ppem);

	FT_Vector t_kerning;
	if (FT_Get_Kerning((FT_Face)p_face, p_left, p_right, t_x_ppem ? FT_KERNING_DEFAULT : FT_KERNING_UNFITTED, &t_kerning))
		return 0;
	return (hb_position_t)t_kerning.x;
}

static hb_bool_t MCHarfbuzzCompatExtents(hb_font_t *, void *p_face, hb_codepoint_t p_glyph, hb_glyph_extents_t *r_extents, void *)
{
	FT_Face t_face = (FT_Face)p_face;
	if (FT_Load_Glyph(t_face, p_glyph, FT_LOAD_DEFAULT))
		return false;
	r_extents->x_bearing = (hb_position_t)t_face->glyph->metrics.horiBearingX;
	r_extents->y_bearing = (hb_position_t)t_face->glyph->metrics.horiBearingY;
	r_extents->width = (hb_position_t)t_face->glyph->metrics.width;
	r_extents->height = (hb_position_t)-t_face->glyph->metrics.height;
	return true;
}

static hb_bool_t MCHarfbuzzCompatContourPoint(hb_font_t *, void *p_face, hb_codepoint_t p_glyph, unsigned int p_index, hb_position_t *r_x, hb_position_t *r_y, void *)
{
	FT_Face t_face = (FT_Face)p_face;
	if (FT_Load_Glyph(t_face, p_glyph, FT_LOAD_DEFAULT))
		return false;
	if (t_face->glyph->format != FT_GLYPH_FORMAT_OUTLINE)
		return false;
	if (p_index >= (unsigned int)t_face->glyph->outline.n_points)
		return false;
	*r_x = (hb_position_t)t_face->glyph->outline.points[p_index].x;
	*r_y = (hb_position_t)t_face->glyph->outline.points[p_index].y;
	return true;
}

////////////////////////////////////////////////////////////////////////////////
//
//  The face of 0.9.28's hb-ft.cc: the font's tables, through FreeType
//

static void MCHarfbuzzCompatFree(void *p_block)
{
	free(p_block);
}

static hb_blob_t *MCHarfbuzzCompatReferenceTable(hb_face_t *, hb_tag_t p_tag, void *p_face)
{
	FT_Face t_face = (FT_Face)p_face;
	FT_ULong t_length = 0;
	// (for FreeType as for HarfBuzz, no tag is the whole file)
	if (FT_Load_Sfnt_Table(t_face, p_tag, 0, NULL, &t_length))
		return NULL;

	FT_Byte *t_buffer = (FT_Byte *)malloc(t_length);
	if (t_buffer == NULL)
		return NULL;

	if (FT_Load_Sfnt_Table(t_face, p_tag, 0, t_buffer, &t_length))
	{
		free(t_buffer);
		return NULL;
	}

	return hb_blob_create((const char *)t_buffer, (unsigned int)t_length, HB_MEMORY_MODE_WRITABLE, t_buffer, MCHarfbuzzCompatFree);
}

// A font for the face, which must outlive it, measuring at the size
// FreeType is set to when text is shaped. The caller sets its scale and
// ppem (hb_font_set_scale, hb_font_set_ppem), as it did after
// hb_ft_font_create.
static hb_font_t *MCHarfbuzzCompatFontCreate(FT_Face p_face)
{
	hb_face_t *t_hb_face;
	if (p_face->stream->read == NULL)
	{
		hb_blob_t *t_blob;
		t_blob = hb_blob_create((const char *)p_face->stream->base, (unsigned int)p_face->stream->size, HB_MEMORY_MODE_READONLY, NULL, NULL);
		t_hb_face = hb_face_create(t_blob, (unsigned int)p_face->face_index);
		hb_blob_destroy(t_blob);
	}
	else
		t_hb_face = hb_face_create_for_tables(MCHarfbuzzCompatReferenceTable, p_face, NULL);

	hb_face_set_index(t_hb_face, (unsigned int)p_face->face_index);
	hb_face_set_upem(t_hb_face, p_face->units_per_EM);

	hb_font_t *t_font;
	t_font = hb_font_create(t_hb_face);
	hb_face_destroy(t_hb_face);

	hb_font_funcs_t *t_funcs;
	t_funcs = hb_font_funcs_create();
	hb_font_funcs_set_nominal_glyph_func(t_funcs, MCHarfbuzzCompatNominalGlyph, NULL, NULL);
	hb_font_funcs_set_variation_glyph_func(t_funcs, MCHarfbuzzCompatVariationGlyph, NULL, NULL);
	hb_font_funcs_set_glyph_h_advance_func(t_funcs, MCHarfbuzzCompatHAdvance, NULL, NULL);
	hb_font_funcs_set_glyph_v_advance_func(t_funcs, MCHarfbuzzCompatVAdvance, NULL, NULL);
	hb_font_funcs_set_glyph_h_origin_func(t_funcs, MCHarfbuzzCompatHOrigin, NULL, NULL);
	hb_font_funcs_set_glyph_v_origin_func(t_funcs, MCHarfbuzzCompatVOrigin, NULL, NULL);
	hb_font_funcs_set_glyph_h_kerning_func(t_funcs, MCHarfbuzzCompatHKerning, NULL, NULL);
	hb_font_funcs_set_glyph_extents_func(t_funcs, MCHarfbuzzCompatExtents, NULL, NULL);
	hb_font_funcs_set_glyph_contour_point_func(t_funcs, MCHarfbuzzCompatContourPoint, NULL, NULL);
	hb_font_funcs_make_immutable(t_funcs);
	hb_font_set_funcs(t_font, t_funcs, p_face, NULL);
	hb_font_funcs_destroy(t_funcs);

	return t_font;
}

////////////////////////////////////////////////////////////////////////////////
//
//  The text, as 0.9.28 took it
//

// 0.9.28 tried a character's canonical decomposition before its
// compatibility one: whether that gave it glyphs
// (hb-ot-shape-normalize.cc, decompose).
static bool MCHarfbuzzCompatDecomposes(FT_Face p_face, hb_codepoint_t p_ab)
{
	hb_codepoint_t t_a, t_b;
	if (!hb_unicode_decompose(hb_icu_get_unicode_funcs(), p_ab, &t_a, &t_b))
		return false;
	if (t_b != 0 && FT_Get_Char_Index(p_face, t_b) == 0)
		return false;
	return FT_Get_Char_Index(p_face, t_a) != 0 || MCHarfbuzzCompatDecomposes(p_face, t_a);
}

// The most characters 0.9.28 took a decomposition of
// (HB_UNICODE_MAX_DECOMPOSITION_LEN)
#define kMCHarfbuzzCompatMaxDecomposition 19

// hb_unicode_funcs_t::is_variation_selector of 0.9.28
static inline bool MCHarfbuzzCompatIsVariationSelector(hb_codepoint_t p_char)
{
	return (p_char >= 0x180B && p_char <= 0x180D) ||
		(p_char >= 0xFE00 && p_char <= 0xFE0F) ||
		(p_char >= 0xE0100 && p_char <= 0xE01EF);
}

// Adds UTF-16 text to an empty buffer, in place of hb_buffer_add_utf16.
static void MCHarfbuzzCompatBufferAddUTF16(hb_buffer_t *p_buffer, FT_Face p_face, const uint16_t *p_text, unsigned int p_length)
{
	// the clusters given here are kept; only what shaping itself joins
	// (a ligature, reordered marks) is joined, as it was
	hb_buffer_set_cluster_level(p_buffer, HB_BUFFER_CLUSTER_LEVEL_MONOTONE_CHARACTERS);
	hb_buffer_set_content_type(p_buffer, HB_BUFFER_CONTENT_TYPE_UNICODE);

	UErrorCode t_error = U_ZERO_ERROR;
	const UNormalizer2 *t_nfkd;
	t_nfkd = unorm2_getNFKDInstance(&t_error);

	// In text of the Thai or the Lao script, 0.9.28's shaper for them took
	// SARA AM apart itself (U+0E33, U+0EB3: into a Nikhahit, moved before
	// the tone marks, and SARA AA) before any decomposition was tried, so
	// it is left whole here for the shaper to take apart the same way.
	// The buffer's script is set before the text is added.
	hb_script_t t_script = hb_buffer_get_script(p_buffer);
	bool t_sara_am_is_the_shapers = t_script == HB_SCRIPT_THAI || t_script == HB_SCRIPT_LAO;

	unsigned int t_previous_cluster = 0;
	bool t_cluster_has_selector = false;
	for (unsigned int i = 0; i < p_length; )
	{
		unsigned int t_cluster = i;

		// 0.9.28 gave half a surrogate pair no glyph; so does the half
		// itself, which no font maps
		hb_codepoint_t t_char = p_text[i++];
		if (t_char >= 0xD800 && t_char <= 0xDBFF && i < p_length &&
			p_text[i] >= 0xDC00 && p_text[i] <= 0xDFFF)
			t_char = 0x10000 + ((t_char - 0xD800) << 10) + (p_text[i++] - 0xDC00);

		// hb_form_clusters: a mark joins the character before it
		int8_t t_category = u_charType((UChar32)t_char);
		if (t_cluster != 0 &&
			(t_category == U_NON_SPACING_MARK || t_category == U_ENCLOSING_MARK || t_category == U_COMBINING_SPACING_MARK))
			t_cluster = t_previous_cluster;
		else
		{
			// decompose_multi_char_cluster: a cluster with a variation
			// selector in it went to handle_variation_selector_cluster,
			// which did no compatibility decomposition
			t_cluster_has_selector = MCHarfbuzzCompatIsVariationSelector(t_char);
			for (unsigned int j = i; !t_cluster_has_selector && j < p_length; )
			{
				hb_codepoint_t t_next = p_text[j++];
				if (t_next >= 0xD800 && t_next <= 0xDBFF && j < p_length &&
					p_text[j] >= 0xDC00 && p_text[j] <= 0xDFFF)
					t_next = 0x10000 + ((t_next - 0xD800) << 10) + (p_text[j++] - 0xDC00);
				int8_t t_next_category = u_charType((UChar32)t_next);
				if (t_next_category != U_NON_SPACING_MARK && t_next_category != U_ENCLOSING_MARK && t_next_category != U_COMBINING_SPACING_MARK)
					break;
				t_cluster_has_selector = MCHarfbuzzCompatIsVariationSelector(t_next);
			}
		}
		t_previous_cluster = t_cluster;

		// decompose_current_character: the character's glyph, else its
		// canonical decomposition (which HarfBuzz still does), else its
		// compatibility decomposition if the font has every part of it
		if (t_nfkd != NULL && !t_cluster_has_selector &&
			!(t_sara_am_is_the_shapers && (t_char == 0x0E33 || t_char == 0x0EB3)) &&
			FT_Get_Char_Index(p_face, t_char) == 0 && !MCHarfbuzzCompatDecomposes(p_face, t_char))
		{
			UChar t_source[2], t_normalized[2 * kMCHarfbuzzCompatMaxDecomposition + 1];
			int32_t t_source_length = 0;
			UBool t_bad = 0;
			U16_APPEND(t_source, t_source_length, 2, t_char, t_bad);

			t_error = U_ZERO_ERROR;
			int32_t t_normalized_length = 0;
			if (!t_bad)
				t_normalized_length = unorm2_normalize(t_nfkd, t_source, t_source_length, t_normalized, 2 * kMCHarfbuzzCompatMaxDecomposition + 1, &t_error);

			hb_codepoint_t t_parts[kMCHarfbuzzCompatMaxDecomposition];
			unsigned int t_part_count = 0;
			bool t_use = !t_bad && U_SUCCESS(t_error) && t_error != U_STRING_NOT_TERMINATED_WARNING && t_normalized_length > 0;
			for (int32_t j = 0; t_use && j < t_normalized_length; )
			{
				UChar32 t_part;
				U16_NEXT(t_normalized, j, t_normalized_length, t_part);
				if (t_part_count == kMCHarfbuzzCompatMaxDecomposition || FT_Get_Char_Index(p_face, (FT_ULong)t_part) == 0)
					t_use = false;
				else
					t_parts[t_part_count++] = (hb_codepoint_t)t_part;
			}

			if (t_use)
			{
				for (unsigned int j = 0; j < t_part_count; j++)
					hb_buffer_add(p_buffer, t_parts[j], t_cluster);
				continue;
			}
		}

		hb_buffer_add(p_buffer, t_char, t_cluster);
	}
}

#endif
