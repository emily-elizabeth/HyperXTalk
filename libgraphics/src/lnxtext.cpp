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

#include "graphics.h"
#include "graphics-internal.h"

#include <pango/pangoft2.h>
#include <pango/pangofc-font.h>
#include <fontconfig/fontconfig.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_OUTLINE_H
#include <glib.h>
#include <pthread.h>

#include <SkCanvas.h>
#include <SkPaint.h>
#include <SkPath.h>

////////////////////////////////////////////////////////////////////////////////

// MW-2013-12-19: [[ Bug 11559 ]] If 'false' after initializing we have no
//   text support as the needed libs are not available.
static bool s_has_text_support = false;

////////////////////////////////////////////////////////////////////////////////

extern "C" int initialise_weak_link_pango();
extern "C" int initialise_weak_link_pangoft2();
extern "C" int initialise_weak_link_glib();
extern "C" int initialise_weak_link_gobject();

extern void MCCStringFree(char *p_string);
extern bool MCCStringFromUnicodeSubstring(const unichar_t *p_chars, uint32_t p_char_count, char*& r_string);

////////////////////////////////////////////////////////////////////////////////

static inline MCGRectangle MCGRectangleFromPangoRectangle(const PangoRectangle &p_rect)
{
	return MCGRectangleMake(p_rect.x / (MCGFloat)PANGO_SCALE, p_rect.y / (MCGFloat)PANGO_SCALE, p_rect.width / (MCGFloat)PANGO_SCALE, p_rect.height / (MCGFloat)PANGO_SCALE);
}

static inline PangoMatrix MCGAffineTransformToPangoMatrix(const MCGAffineTransform &p_transform)
{
	PangoMatrix t_matrix;
	t_matrix . xx = p_transform . a;
	t_matrix . yx = p_transform . b;
	t_matrix . xy = p_transform . c;
	t_matrix . yy = p_transform . d;
	t_matrix . x0 = p_transform . tx;
	t_matrix . y0 = p_transform . ty;
	return t_matrix;
}

////////////////////////////////////////////////////////////////////////////////

static PangoFontMap *s_font_map = NULL;
static PangoContext *s_pango = NULL;
static PangoLayout *s_layout = NULL;

static bool lnx_pango_objects_initialize()
{
    bool t_success;
	t_success = true;
    
    if (t_success)
    {
        s_font_map = pango_ft2_font_map_new();
        t_success = s_font_map != NULL;
    }
    
	if (t_success)
    {
        s_pango = pango_ft2_font_map_create_context((PangoFT2FontMap *) s_font_map);
        t_success = s_pango != NULL;
    }
	
	if (t_success)
    {
        s_layout = pango_layout_new(s_pango);
        t_success = s_layout != NULL;
    }
    
	return t_success;
}

static bool lnx_pango_initialize(void)
{
	bool t_success;
	t_success = true;
	
	// Note: these libraries should be listed in dependency order
	if (t_success)
		t_success =
			initialise_weak_link_glib() != 0 &&
			initialise_weak_link_gobject() != 0 &&
			initialise_weak_link_pango() != 0 &&
			initialise_weak_link_pangoft2() != 0;
			
    
    if (t_success)
        t_success = lnx_pango_objects_initialize();
	
	return t_success;
}

static void lnx_pango_finalize(void)
{
    if (s_layout != NULL)
        g_object_unref(s_layout);
    
    if (s_pango != NULL)
        g_object_unref(s_pango);

    if (s_font_map != NULL)
        g_object_unref(s_font_map);
}

////////////////////////////////////////////////////////////////////////////////

void MCGPlatformInitialize(void)
{
	s_has_text_support = lnx_pango_initialize();
}

void MCGPlatformFinalize(void)
{
	lnx_pango_finalize();
}
////////////////////////////////////////////////////////////////////////////////

////////////////////////////////////////////////////////////////////////////////

// The outlines of a line of text, for a context that keeps what is drawn as
// SVG: there text drawn the usual way, as a bitmap, would no longer be text
// that stays sharp at any size.

struct lnx_outline_context_t
{
	SkPath *path;
	double x, y;
	bool open;
};

static inline SkScalar lnx_outline_x(lnx_outline_context_t *ctxt, const FT_Vector *p_point)
{
	return (SkScalar)(ctxt->x + p_point->x / 64.0);
}

static inline SkScalar lnx_outline_y(lnx_outline_context_t *ctxt, const FT_Vector *p_point)
{
	// FreeType's y goes up from the baseline
	return (SkScalar)(ctxt->y - p_point->y / 64.0);
}

static int lnx_outline_move_to(const FT_Vector *p_to, void *p_context)
{
	lnx_outline_context_t *ctxt = (lnx_outline_context_t *)p_context;
	if (ctxt->open)
		ctxt->path->close();
	ctxt->path->moveTo(lnx_outline_x(ctxt, p_to), lnx_outline_y(ctxt, p_to));
	ctxt->open = true;
	return 0;
}

static int lnx_outline_line_to(const FT_Vector *p_to, void *p_context)
{
	lnx_outline_context_t *ctxt = (lnx_outline_context_t *)p_context;
	ctxt->path->lineTo(lnx_outline_x(ctxt, p_to), lnx_outline_y(ctxt, p_to));
	return 0;
}

static int lnx_outline_conic_to(const FT_Vector *p_control, const FT_Vector *p_to, void *p_context)
{
	lnx_outline_context_t *ctxt = (lnx_outline_context_t *)p_context;
	ctxt->path->quadTo(lnx_outline_x(ctxt, p_control), lnx_outline_y(ctxt, p_control),
	                   lnx_outline_x(ctxt, p_to), lnx_outline_y(ctxt, p_to));
	return 0;
}

static int lnx_outline_cubic_to(const FT_Vector *p_control1, const FT_Vector *p_control2, const FT_Vector *p_to, void *p_context)
{
	lnx_outline_context_t *ctxt = (lnx_outline_context_t *)p_context;
	ctxt->path->cubicTo(lnx_outline_x(ctxt, p_control1), lnx_outline_y(ctxt, p_control1),
	                    lnx_outline_x(ctxt, p_control2), lnx_outline_y(ctxt, p_control2),
	                    lnx_outline_x(ctxt, p_to), lnx_outline_y(ctxt, p_to));
	return 0;
}

// The path has the start of the baseline at its origin. False if any of the
// text has no outline to give (a glyph that is a picture, a character no
// font has): the text is then drawn the usual way.
static bool lnx_text_to_path(const char *p_text, const MCGFont &p_font, SkPath &r_path)
{
	pango_context_set_matrix(s_pango, NULL);
	pango_layout_set_font_description(s_layout, (PangoFontDescription *) p_font . fid);
	pango_layout_set_text(s_layout, p_text, -1);
	
	PangoLayoutLine *t_line;
	t_line = pango_layout_get_line(s_layout, 0);
	if (t_line == nil)
		return false;
	
	FT_Outline_Funcs t_funcs;
	t_funcs . move_to = lnx_outline_move_to;
	t_funcs . line_to = lnx_outline_line_to;
	t_funcs . conic_to = lnx_outline_conic_to;
	t_funcs . cubic_to = lnx_outline_cubic_to;
	t_funcs . shift = 0;
	t_funcs . delta = 0;
	
	lnx_outline_context_t t_context;
	t_context . path = &r_path;
	t_context . open = false;
	
	double t_pen_x;
	t_pen_x = 0;
	
	bool t_success;
	t_success = true;
	
G_GNUC_BEGIN_IGNORE_DEPRECATIONS
	for (GSList *t_link = t_line -> runs; t_link != nil && t_success; t_link = t_link -> next)
	{
		PangoGlyphItem *t_run;
		t_run = (PangoGlyphItem *)t_link -> data;
		
		PangoFont *t_font;
		t_font = t_run -> item -> analysis . font;
		if (t_font == nil || !PANGO_IS_FC_FONT(t_font))
			return false;
		
		// What the font map adds to a font with no bold or italic of its
		// own (a slant, a thickening) is not in the font's outlines: it is
		// applied to them here, as it is when the glyphs are rendered.
		FcPattern *t_pattern;
		t_pattern = PANGO_FC_FONT(t_font) -> font_pattern;
		
		bool t_embolden, t_slant;
		t_embolden = false;
		t_slant = false;
		
		FT_Matrix t_ft_matrix;
		if (t_pattern != nil)
		{
			FcBool t_fc_embolden;
			if (FcPatternGetBool(t_pattern, FC_EMBOLDEN, 0, &t_fc_embolden) == FcResultMatch && t_fc_embolden)
				t_embolden = true;
			
			FcMatrix *t_fc_matrix;
			if (FcPatternGetMatrix(t_pattern, FC_MATRIX, 0, &t_fc_matrix) == FcResultMatch &&
			    (t_fc_matrix -> xx != 1.0 || t_fc_matrix -> xy != 0.0 ||
			     t_fc_matrix -> yx != 0.0 || t_fc_matrix -> yy != 1.0))
			{
				t_slant = true;
				t_ft_matrix . xx = (FT_Fixed)(t_fc_matrix -> xx * 65536.0);
				t_ft_matrix . xy = (FT_Fixed)(t_fc_matrix -> xy * 65536.0);
				t_ft_matrix . yx = (FT_Fixed)(t_fc_matrix -> yx * 65536.0);
				t_ft_matrix . yy = (FT_Fixed)(t_fc_matrix -> yy * 65536.0);
			}
		}
		
		FT_Face t_face;
		t_face = pango_fc_font_lock_face(PANGO_FC_FONT(t_font));
		if (t_face == nil)
			return false;
		
		for (int i = 0; i < t_run -> glyphs -> num_glyphs && t_success; i++)
		{
			PangoGlyphInfo *t_glyph;
			t_glyph = &t_run -> glyphs -> glyphs[i];
			
			if (t_glyph -> glyph != PANGO_GLYPH_EMPTY)
			{
				if ((t_glyph -> glyph & PANGO_GLYPH_UNKNOWN_FLAG) != 0 ||
				    FT_Load_Glyph(t_face, t_glyph -> glyph, FT_LOAD_NO_BITMAP | FT_LOAD_NO_HINTING) != 0 ||
				    t_face -> glyph -> format != FT_GLYPH_FORMAT_OUTLINE)
					t_success = false;
				else
				{
					t_context . x = t_pen_x + t_glyph -> geometry . x_offset / (double)PANGO_SCALE;
					t_context . y = t_glyph -> geometry . y_offset / (double)PANGO_SCALE;
					
					FT_Outline *t_outline;
					t_outline = &t_face -> glyph -> outline;
					if (t_embolden)
						FT_Outline_Embolden(t_outline, FT_MulFix(t_face -> units_per_EM, t_face -> size -> metrics . y_scale) / 24);
					if (t_slant)
						FT_Outline_Transform(t_outline, &t_ft_matrix);
					
					t_success = FT_Outline_Decompose(t_outline, &t_funcs, &t_context) == 0;
				}
			}
			
			t_pen_x += t_glyph -> geometry . width / (double)PANGO_SCALE;
		}
		
		pango_fc_font_unlock_face(PANGO_FC_FONT(t_font));
	}
G_GNUC_END_IGNORE_DEPRECATIONS
	
	if (t_context . open)
		r_path . close();
	
	return t_success;
}

void MCGContextDrawPlatformText(MCGContextRef self, const unichar_t *p_text, uindex_t p_length, MCGPoint p_location, const MCGFont &p_font, bool p_rtl)
{
	// TODO: RTL
    
    // MW-2013-12-19: [[ Bug 11559 ]] Do nothing if no text support.
	if (!s_has_text_support)
		return;
	
	if (!MCGContextIsValid(self))
		return;	
	
	bool t_success;
	t_success = true;

	char *t_text;
	t_text = nil;
	if (t_success)
		t_success = MCCStringFromUnicodeSubstring(p_text, p_length / 2, t_text);
	
	// Where what is drawn is kept as SVG, text goes in as its outlines.
	if (t_success && self -> is_svg && self -> layer -> parent == nil)
	{
		SkPath t_path;
		if (lnx_text_to_path(t_text, p_font, t_path))
		{
			MCCStringFree(t_text);
			
			SkPaint t_paint;
			if (MCGContextSetupFill(self, t_paint))
			{
				t_path . offset(p_location . x, p_location . y);
				self -> layer -> canvas -> drawPath(t_path, t_paint);
			}
			else
				self -> is_valid = false;
			return;
		}
	}
	
	MCGAffineTransform t_transform;
	t_transform = MCGContextGetDeviceTransform(self);

	PangoLayoutLine *t_line;
	t_line = nil;
	if (t_success)
	{
		// The transform needs to be applied before setting the text + font,
		// otherwise the glyph orientation will be incorrectly set from the
		// previous transform.
		PangoMatrix t_ptransform;
		t_ptransform = MCGAffineTransformToPangoMatrix(t_transform);
		pango_context_set_matrix(s_pango, &t_ptransform);

		pango_layout_set_font_description(s_layout, (PangoFontDescription *) p_font . fid);
		pango_layout_set_text(s_layout, t_text, -1);
		MCCStringFree(t_text);
		
		extern PangoLayoutLine *(*pango_layout_get_line_readonly_ptr)(PangoLayout *, int);
		if (pango_layout_get_line_readonly_ptr != nil)
			t_line = pango_layout_get_line_readonly_ptr(s_layout, 0);
		else
			t_line = pango_layout_get_line(s_layout, 0);
		t_success = t_line != nil;
	}
	
	MCGIntegerRectangle t_bitmap_bounds;
	if (t_success)
	{
		PangoRectangle t_pbounds;
		pango_layout_line_get_extents(t_line, NULL, &t_pbounds);
		
		MCGRectangle t_float_text_bounds;
		t_float_text_bounds = MCGRectangleFromPangoRectangle(t_pbounds);
		
		// Apply translation to put target location at the origin
		t_transform = MCGAffineTransformPostTranslate(t_transform, p_location.x, p_location.y);

		MCGRectangle t_device_text_bounds;
		t_device_text_bounds = MCGRectangleApplyAffineTransform(t_float_text_bounds, t_transform);
		
		MCGRectangle t_device_clip;
		t_device_clip = MCGContextGetDeviceClipBounds(self);

		t_bitmap_bounds = MCGRectangleGetBounds(MCGRectangleIntersection(t_device_text_bounds, t_device_clip));
		
		if (t_bitmap_bounds.size.width == 0 || t_bitmap_bounds.size.height == 0)
			return;
	}
	
	void *t_data;
	t_data = nil;
	if (t_success)
		t_success = MCMemoryNew(t_bitmap_bounds.size.width * t_bitmap_bounds.size.height, t_data);
	
	if (t_success)
	{
		FT_Bitmap t_ftbitmap;
		t_ftbitmap . rows = t_bitmap_bounds.size.height;
		t_ftbitmap . width = t_bitmap_bounds.size.width;
		t_ftbitmap . pitch = t_bitmap_bounds.size.width;
		t_ftbitmap . buffer = (unsigned char*) t_data;
		t_ftbitmap . num_grays = 256;
		t_ftbitmap . pixel_mode = FT_PIXEL_MODE_GRAY;
		t_ftbitmap . palette_mode = 0;
		t_ftbitmap . palette = nil;

		// Apply translation to offset drawing into the bitmap
		t_transform = MCGAffineTransformPreTranslate(t_transform, -t_bitmap_bounds.origin.x, -t_bitmap_bounds.origin.y);
		
		PangoMatrix t_ptransform;
		t_ptransform = MCGAffineTransformToPangoMatrix(t_transform);
		pango_context_set_matrix(s_pango, &t_ptransform);
		
		pango_ft2_render_layout_line(&t_ftbitmap, t_line, 0, 0);
		
        // The paint containing the fill settings
        SkPaint t_paint;
        if (MCGContextSetupFill(self, t_paint))
        {
            SkImageInfo t_info = SkImageInfo::MakeA8(t_bitmap_bounds.size.width, t_bitmap_bounds.size.height);
            
            SkBitmap t_bitmap;
            t_bitmap.setInfo(t_info);
            t_bitmap.setPixels(t_data);

            self->layer->canvas->save();
            self->layer->canvas->resetMatrix();
            self->layer->canvas->drawBitmap(t_bitmap,
                            t_bitmap_bounds.origin.x,
                            t_bitmap_bounds.origin.y,
                            &t_paint);
            self->layer->canvas->restore();
        }
        else
        {
            self->is_valid = false;
        }
	}
    
	MCMemoryDelete(t_data);
	self -> is_valid = t_success;
}

MCGFloat __MCGContextMeasurePlatformText(MCGContextRef self, const unichar_t *p_text, uindex_t p_length, const MCGFont &p_font, const MCGAffineTransform &p_transform)
{	
	// MW-2013-12-19: [[ Bug 11559 ]] Do nothing if no text support.
	if (!s_has_text_support)
		return 0.0;
	
	bool t_success;
	t_success = true;
	
	char *t_text;
	t_text = nil;
	if (t_success)
		t_success = MCCStringFromUnicodeSubstring(p_text, p_length / 2, t_text);
	
	MCGFloat t_width;
	t_width = 0.0;
	if (t_success)
	{
		pango_layout_set_text(s_layout, t_text, -1);
		pango_layout_set_font_description(s_layout, (PangoFontDescription *) p_font . fid);
		
		PangoRectangle t_bounds;
		pango_layout_get_pixel_extents(s_layout, NULL, &t_bounds);
		t_width = t_bounds . width;
	}
	
	MCCStringFree(t_text);

	return t_width;
}

bool MCGContextMeasurePlatformTextImageBounds(MCGContextRef self, const unichar_t *p_text, uindex_t p_length, const MCGFont &p_font, const MCGAffineTransform &p_transform, MCGRectangle &r_bounds)
{
	// MW-2013-12-19: [[ Bug 11559 ]] Do nothing if no text support.
	if (!s_has_text_support)
		return false;
	
	bool t_success;
	t_success = true;
	
	// The Pango objects are created once in MCGPlatformInitialize (s_has_text_support
	// is only true if that succeeded).  This used to call
	// lnx_pango_objects_initialize() again on every call, which leaked a font
	// map, context and layout each time and replaced the shared ones -- throwing
	// away Pango's font cache, so every later measurement had to reload fonts.
	if (t_success)
		t_success = s_layout != NULL;
	
	char *t_text;
	t_text = nil;
	if (t_success)
		t_success = MCCStringFromUnicodeSubstring(p_text, p_length / 2, t_text);
	
	// Get extents of first line in order to get correct offset to baseline
	PangoLayoutLine *t_line;
	if (t_success)
	{
		pango_layout_set_text(s_layout, t_text, -1);
		pango_layout_set_font_description(s_layout, (PangoFontDescription *) p_font . fid);
		
		extern PangoLayoutLine *(*pango_layout_get_line_readonly_ptr)(PangoLayout *, int);
		if (pango_layout_get_line_readonly_ptr != nil)
			t_line = pango_layout_get_line_readonly_ptr(s_layout, 0);
		else
			t_line = pango_layout_get_line(s_layout, 0);
		t_success = t_line != nil;
	}
	
	if (t_success)
	{
		PangoRectangle t_layout_bounds, t_image_bounds;
		pango_layout_line_get_extents(t_line, &t_image_bounds, &t_layout_bounds);
		
		r_bounds = MCGRectangleFromPangoRectangle(t_image_bounds);
	}
	
	MCCStringFree(t_text);
	
	return t_success;
}

////////////////////////////////////////////////////////////////////////////////
