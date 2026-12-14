/* Copyright (C) 2026 HyperXTalk contributors.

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

// A canvas that writes what is drawn on it as SVG.
//
// Paths, solid colours, linear and radial gradients, strokes, dashes, clips
// and text (as outlines) come out as SVG elements. Anything SVG cannot say
// the same way (effects, patterns, unusual blends) is drawn into a bitmap
// covering just that operation and placed as an image, so the result always
// looks like the raster rendering.

#include "graphics.h"
#include "graphics-internal.h"

#include <SkCanvas.h>
#include <SkNoDrawCanvas.h>
#include <SkPaint.h>
#include <SkPath.h>
#include <SkPathOps.h>
#include <SkPathEffect.h>
#include <SkShader.h>
#include <SkBitmap.h>
#include <SkImage.h>
#include <SkRegion.h>
#include <SkRRect.h>
#include <SkStream.h>
#include <SkString.h>
#include <SkTArray.h>
#include <SkTDArray.h>
#include <SkColorPriv.h>
#include <SkUnPreMultiply.h>
#include <SkTextBlob.h>

#include <png.h>
#include <stdio.h>
#include <string.h>

////////////////////////////////////////////////////////////////////////////////

static void svg_append_scalar(SkString& x_string, SkScalar p_value)
{
	char t_buffer[32];
	snprintf(t_buffer, sizeof(t_buffer), "%.3f", (double)p_value);

	// trim trailing zeros, and the point if nothing follows it
	size_t t_length = strlen(t_buffer);
	if (strchr(t_buffer, '.') != nullptr)
	{
		while (t_length > 0 && t_buffer[t_length - 1] == '0')
			t_length--;
		if (t_length > 0 && t_buffer[t_length - 1] == '.')
			t_length--;
	}
	t_buffer[t_length] = '\0';
	if (strcmp(t_buffer, "-0") == 0)
		strcpy(t_buffer, "0");
	x_string.append(t_buffer);
}

static void svg_append_matrix(SkString& x_string, const char *p_attribute, const SkMatrix& p_matrix)
{
	if (p_matrix.isIdentity())
		return;
	x_string.appendf(" %s=\"matrix(", p_attribute);
	const SkScalar t_values[6] =
	{
		p_matrix.getScaleX(), p_matrix.getSkewY(),
		p_matrix.getSkewX(), p_matrix.getScaleY(),
		p_matrix.getTranslateX(), p_matrix.getTranslateY(),
	};
	for (int i = 0; i < 6; i++)
	{
		if (i != 0)
			x_string.append(" ");
		svg_append_scalar(x_string, t_values[i]);
	}
	x_string.append(")\"");
}

static void svg_append_attribute(SkString& x_string, const char *p_name, SkScalar p_value)
{
	x_string.appendf(" %s=\"", p_name);
	svg_append_scalar(x_string, p_value);
	x_string.append("\"");
}

static void svg_append_color(SkString& x_string, const char *p_name, SkColor p_color)
{
	x_string.appendf(" %s=\"#%02x%02x%02x\"", p_name, SkColorGetR(p_color), SkColorGetG(p_color), SkColorGetB(p_color));
}

// The path as the "d" of an SVG path. Conics (which is how circles and round
// corners are held) become quadratic curves.
static void svg_append_path_data(SkString& x_string, const SkPath& p_path)
{
	SkPath::Iter t_iter(p_path, false);
	SkPoint t_points[4];
	SkPath::Verb t_verb;
	while ((t_verb = t_iter.next(t_points, false)) != SkPath::kDone_Verb)
	{
		switch (t_verb)
		{
			case SkPath::kMove_Verb:
				x_string.append("M");
				svg_append_scalar(x_string, t_points[0].x());
				x_string.append(" ");
				svg_append_scalar(x_string, t_points[0].y());
				break;
			case SkPath::kLine_Verb:
				x_string.append("L");
				svg_append_scalar(x_string, t_points[1].x());
				x_string.append(" ");
				svg_append_scalar(x_string, t_points[1].y());
				break;
			case SkPath::kQuad_Verb:
				x_string.append("Q");
				for (int i = 1; i < 3; i++)
				{
					if (i != 1)
						x_string.append(" ");
					svg_append_scalar(x_string, t_points[i].x());
					x_string.append(" ");
					svg_append_scalar(x_string, t_points[i].y());
				}
				break;
			case SkPath::kConic_Verb:
			{
				// four quadratics for each conic
				SkPoint t_quads[1 + 2 * 4];
				int t_count = SkPath::ConvertConicToQuads(t_points[0], t_points[1], t_points[2], t_iter.conicWeight(), t_quads, 2);
				for (int q = 0; q < t_count; q++)
				{
					x_string.append("Q");
					svg_append_scalar(x_string, t_quads[1 + q * 2].x());
					x_string.append(" ");
					svg_append_scalar(x_string, t_quads[1 + q * 2].y());
					x_string.append(" ");
					svg_append_scalar(x_string, t_quads[2 + q * 2].x());
					x_string.append(" ");
					svg_append_scalar(x_string, t_quads[2 + q * 2].y());
				}
				break;
			}
			case SkPath::kCubic_Verb:
				x_string.append("C");
				for (int i = 1; i < 4; i++)
				{
					if (i != 1)
						x_string.append(" ");
					svg_append_scalar(x_string, t_points[i].x());
					x_string.append(" ");
					svg_append_scalar(x_string, t_points[i].y());
				}
				break;
			case SkPath::kClose_Verb:
				x_string.append("Z");
				break;
			default:
				break;
		}
	}
}

static bool svg_path_is_even_odd(const SkPath& p_path)
{
	return p_path.getFillType() == SkPath::kEvenOdd_FillType;
}

static const char *svg_blend_mode_name(SkBlendMode p_mode)
{
	switch (p_mode)
	{
		case SkBlendMode::kSrcOver: return "normal";
		case SkBlendMode::kMultiply: return "multiply";
		case SkBlendMode::kScreen: return "screen";
		case SkBlendMode::kOverlay: return "overlay";
		case SkBlendMode::kDarken: return "darken";
		case SkBlendMode::kLighten: return "lighten";
		case SkBlendMode::kColorDodge: return "color-dodge";
		case SkBlendMode::kColorBurn: return "color-burn";
		case SkBlendMode::kHardLight: return "hard-light";
		case SkBlendMode::kSoftLight: return "soft-light";
		case SkBlendMode::kDifference: return "difference";
		case SkBlendMode::kExclusion: return "exclusion";
		case SkBlendMode::kHue: return "hue";
		case SkBlendMode::kSaturation: return "saturation";
		case SkBlendMode::kColor: return "color";
		case SkBlendMode::kLuminosity: return "luminosity";
		default: return nullptr;
	}
}

////////////////////////////////////////////////////////////////////////////////

// PNG, then base64, of a bitmap.

static void svg_png_write(png_structp p_png, png_bytep p_data, png_size_t p_length)
{
	SkDynamicMemoryWStream *t_stream = (SkDynamicMemoryWStream *)png_get_io_ptr(p_png);
	t_stream->write(p_data, p_length);
}

static void svg_png_flush(png_structp)
{
}

static bool svg_encode_png(const SkBitmap& p_bitmap, SkDynamicMemoryWStream& r_png)
{
	SkBitmap t_bitmap;
	if (p_bitmap.colorType() == kN32_SkColorType)
		t_bitmap = p_bitmap;
	else if (!p_bitmap.copyTo(&t_bitmap, kN32_SkColorType))
		return false;

	SkAutoLockPixels t_lock(t_bitmap);
	if (t_bitmap.getPixels() == nullptr || t_bitmap.width() <= 0 || t_bitmap.height() <= 0)
		return false;

	png_structp t_png = png_create_write_struct(PNG_LIBPNG_VER_STRING, nullptr, nullptr, nullptr);
	if (t_png == nullptr)
		return false;
	png_infop t_info = png_create_info_struct(t_png);
	if (t_info == nullptr)
	{
		png_destroy_write_struct(&t_png, nullptr);
		return false;
	}

	uint8_t *t_row = (uint8_t *)malloc((size_t)t_bitmap.width() * 4);
	if (t_row == nullptr || setjmp(png_jmpbuf(t_png)))
	{
		free(t_row);
		png_destroy_write_struct(&t_png, &t_info);
		return false;
	}

	png_set_write_fn(t_png, &r_png, svg_png_write, svg_png_flush);
	png_set_IHDR(t_png, t_info, t_bitmap.width(), t_bitmap.height(), 8, PNG_COLOR_TYPE_RGB_ALPHA,
	             PNG_INTERLACE_NONE, PNG_COMPRESSION_TYPE_DEFAULT, PNG_FILTER_TYPE_DEFAULT);
	png_write_info(t_png, t_info);

	bool t_opaque = t_bitmap.alphaType() == kOpaque_SkAlphaType;
	bool t_premultiplied = t_bitmap.alphaType() == kPremul_SkAlphaType;
	for (int y = 0; y < t_bitmap.height(); y++)
	{
		const uint32_t *t_source = t_bitmap.getAddr32(0, y);
		for (int x = 0; x < t_bitmap.width(); x++)
		{
			uint32_t t_pixel = t_source[x];
			unsigned t_a = SkGetPackedA32(t_pixel), t_r = SkGetPackedR32(t_pixel),
			         t_g = SkGetPackedG32(t_pixel), t_b = SkGetPackedB32(t_pixel);
			if (t_opaque)
				t_a = 255;
			else if (t_premultiplied && t_a != 255 && t_a != 0)
			{
				t_r = SkTMin<unsigned>(255, (t_r * 255 + t_a / 2) / t_a);
				t_g = SkTMin<unsigned>(255, (t_g * 255 + t_a / 2) / t_a);
				t_b = SkTMin<unsigned>(255, (t_b * 255 + t_a / 2) / t_a);
			}
			t_row[x * 4 + 0] = (uint8_t)t_r;
			t_row[x * 4 + 1] = (uint8_t)t_g;
			t_row[x * 4 + 2] = (uint8_t)t_b;
			t_row[x * 4 + 3] = (uint8_t)t_a;
		}
		png_write_row(t_png, t_row);
	}
	png_write_end(t_png, t_info);

	free(t_row);
	png_destroy_write_struct(&t_png, &t_info);
	return true;
}

static void svg_write_base64(SkWStream& x_stream, const uint8_t *p_bytes, size_t p_size)
{
	static const char s_digits[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	char t_out[4];
	size_t i = 0;
	for (; i + 2 < p_size; i += 3)
	{
		uint32_t t_value = (p_bytes[i] << 16) | (p_bytes[i + 1] << 8) | p_bytes[i + 2];
		t_out[0] = s_digits[(t_value >> 18) & 63];
		t_out[1] = s_digits[(t_value >> 12) & 63];
		t_out[2] = s_digits[(t_value >> 6) & 63];
		t_out[3] = s_digits[t_value & 63];
		x_stream.write(t_out, 4);
	}
	if (i < p_size)
	{
		uint32_t t_value = p_bytes[i] << 16;
		if (i + 1 < p_size)
			t_value |= p_bytes[i + 1] << 8;
		t_out[0] = s_digits[(t_value >> 18) & 63];
		t_out[1] = s_digits[(t_value >> 12) & 63];
		t_out[2] = (i + 1 < p_size) ? s_digits[(t_value >> 6) & 63] : '=';
		t_out[3] = '=';
		x_stream.write(t_out, 4);
	}
}

////////////////////////////////////////////////////////////////////////////////

class MCGSvgCanvas: public SkNoDrawCanvas
{
public:
	MCGSvgCanvas(int p_width, int p_height, SkScalar p_scale)
		: SkNoDrawCanvas(p_width, p_height),
		  m_width(p_width), m_height(p_height), m_scale(p_scale),
		  m_next_id(1), m_open_clip(0)
	{
		m_states.push_back();
	}

	// The whole document. The caller frees the bytes with free().
	bool CopyData(void*& r_bytes, size_t& r_size)
	{
		CloseClipGroup();

		SkDynamicMemoryWStream t_document;
		SkString t_head;
		t_head.append("<svg xmlns=\"http://www.w3.org/2000/svg\"");
		svg_append_attribute(t_head, "width", m_width / m_scale);
		svg_append_attribute(t_head, "height", m_height / m_scale);
		t_head.appendf(" viewBox=\"0 0 %d %d\">", m_width, m_height);
		t_document.write(t_head.c_str(), t_head.size());
		if (m_defs.bytesWritten() != 0)
		{
			t_document.writeText("<defs>");
			AppendStream(t_document, m_defs);
			t_document.writeText("</defs>");
		}
		AppendStream(t_document, m_body);
		t_document.writeText("</svg>");

		size_t t_size = t_document.bytesWritten();
		void *t_bytes = malloc(t_size == 0 ? 1 : t_size);
		if (t_bytes == nullptr)
			return false;
		t_document.copyTo(t_bytes);
		r_bytes = t_bytes;
		r_size = t_size;
		return true;
	}

protected:
	////////// state

	void willSave() override
	{
		PushState(false);
		INHERITED::willSave();
	}

	SaveLayerStrategy getSaveLayerStrategy(const SaveLayerRec& p_rec) override
	{
		// a layer is a group, with the layer's opacity and blend
		CloseClipGroup();
		SkString t_group("<g");
		if (p_rec.fPaint != nullptr)
		{
			if (p_rec.fPaint->getAlpha() != 255)
				svg_append_attribute(t_group, "opacity", p_rec.fPaint->getAlpha() / 255.0f);
			const char *t_blend = svg_blend_mode_name(p_rec.fPaint->getBlendMode());
			if (t_blend != nullptr && !p_rec.fPaint->isSrcOver())
				t_group.appendf(" style=\"mix-blend-mode:%s\"", t_blend);
		}
		if (m_states.back().has_clip)
			t_group.appendf(" clip-path=\"url(#c%d)\"", ClipId());
		t_group.append(">");
		m_body.write(t_group.c_str(), t_group.size());
		PushState(true);

		(void)INHERITED::getSaveLayerStrategy(p_rec);
		return kNoLayer_SaveLayerStrategy;
	}

	void willRestore() override
	{
		if (m_states.count() > 1)
		{
			if (m_states.back().is_layer)
			{
				CloseClipGroup();
				m_body.writeText("</g>");
			}
			m_states.pop_back();
		}
		INHERITED::willRestore();
	}

	////////// clips

	void onClipRect(const SkRect& p_rect, ClipOp p_op, ClipEdgeStyle p_style) override
	{
		SkPath t_path;
		t_path.addRect(p_rect);
		t_path.transform(getTotalMatrix());
		ApplyClip(t_path, p_op);
		INHERITED::onClipRect(p_rect, p_op, p_style);
	}

	void onClipRRect(const SkRRect& p_rrect, ClipOp p_op, ClipEdgeStyle p_style) override
	{
		SkPath t_path;
		t_path.addRRect(p_rrect);
		t_path.transform(getTotalMatrix());
		ApplyClip(t_path, p_op);
		INHERITED::onClipRRect(p_rrect, p_op, p_style);
	}

	void onClipPath(const SkPath& p_path, ClipOp p_op, ClipEdgeStyle p_style) override
	{
		SkPath t_path(p_path);
		t_path.transform(getTotalMatrix());
		ApplyClip(t_path, p_op);
		INHERITED::onClipPath(p_path, p_op, p_style);
	}

	void onClipRegion(const SkRegion& p_region, ClipOp p_op) override
	{
		// a region is in device co-ordinates already
		SkPath t_path;
		p_region.getBoundaryPath(&t_path);
		ApplyClip(t_path, p_op);
		INHERITED::onClipRegion(p_region, p_op);
	}

	////////// shapes

	void onDrawPaint(const SkPaint& p_paint) override
	{
		SkIRect t_bounds;
		if (!getClipDeviceBounds(&t_bounds))
			return;
		SkPath t_path;
		t_path.addRect(SkRect::Make(t_bounds));
		if (p_paint.getShader() == nullptr && CanDescribe(p_paint))
			EmitPath(t_path, p_paint, SkMatrix::I());
		else
			Rasterize(nullptr, nullptr, [&](SkCanvas& p_canvas) { p_canvas.drawPaint(p_paint); });
	}

	void onDrawRect(const SkRect& p_rect, const SkPaint& p_paint) override
	{
		SkPath t_path;
		t_path.addRect(p_rect);
		DrawPath(t_path, p_paint);
	}

	void onDrawOval(const SkRect& p_oval, const SkPaint& p_paint) override
	{
		SkPath t_path;
		t_path.addOval(p_oval);
		DrawPath(t_path, p_paint);
	}

	void onDrawArc(const SkRect& p_oval, SkScalar p_start, SkScalar p_sweep, bool p_use_center, const SkPaint& p_paint) override
	{
		SkPath t_path;
		if (p_use_center)
			t_path.moveTo(p_oval.centerX(), p_oval.centerY());
		t_path.arcTo(p_oval, p_start, p_sweep, !p_use_center);
		if (p_use_center)
			t_path.close();
		DrawPath(t_path, p_paint);
	}

	void onDrawRRect(const SkRRect& p_rrect, const SkPaint& p_paint) override
	{
		SkPath t_path;
		t_path.addRRect(p_rrect);
		DrawPath(t_path, p_paint);
	}

	void onDrawDRRect(const SkRRect& p_outer, const SkRRect& p_inner, const SkPaint& p_paint) override
	{
		SkPath t_path;
		t_path.addRRect(p_outer);
		t_path.addRRect(p_inner);
		t_path.setFillType(SkPath::kEvenOdd_FillType);
		DrawPath(t_path, p_paint);
	}

	void onDrawRegion(const SkRegion& p_region, const SkPaint& p_paint) override
	{
		SkPath t_path;
		p_region.getBoundaryPath(&t_path);
		DrawPath(t_path, p_paint);
	}

	void onDrawPoints(PointMode p_mode, size_t p_count, const SkPoint p_points[], const SkPaint& p_paint) override
	{
		SkPath t_path;
		if (p_mode == kLines_PointMode)
		{
			for (size_t i = 0; i + 1 < p_count; i += 2)
			{
				t_path.moveTo(p_points[i]);
				t_path.lineTo(p_points[i + 1]);
			}
		}
		else if (p_mode == kPolygon_PointMode && p_count > 0)
		{
			t_path.moveTo(p_points[0]);
			for (size_t i = 1; i < p_count; i++)
				t_path.lineTo(p_points[i]);
		}
		else
		{
			SkRect t_bounds;
			t_bounds.set(p_points, (int)p_count);
			Rasterize(&t_bounds, &p_paint, [&](SkCanvas& p_canvas) { p_canvas.drawPoints(p_mode, p_count, p_points, p_paint); });
			return;
		}
		SkPaint t_paint(p_paint);
		t_paint.setStyle(SkPaint::kStroke_Style);
		DrawPath(t_path, t_paint);
	}

	void onDrawPath(const SkPath& p_path, const SkPaint& p_paint) override
	{
		DrawPath(p_path, p_paint);
	}

	////////// text, as outlines

	void onDrawText(const void *p_text, size_t p_length, SkScalar p_x, SkScalar p_y, const SkPaint& p_paint) override
	{
		SkPath t_path;
		p_paint.getTextPath(p_text, p_length, 0, 0, &t_path);
		if (t_path.isEmpty())
		{
			// no outline: a blank, or a glyph that is a picture (an emoji)
			SkRect t_bounds;
			p_paint.measureText(p_text, p_length, &t_bounds);
			if (t_bounds.isEmpty())
				return;
			t_bounds.offset(p_x, p_y);
			Rasterize(&t_bounds, &p_paint, [&](SkCanvas& p_canvas) { p_canvas.drawText(p_text, p_length, p_x, p_y, p_paint); });
			return;
		}

		if (p_paint.getShader() != nullptr || p_paint.getPathEffect() != nullptr || !CanDescribe(p_paint))
		{
			t_path.offset(p_x, p_y);
			DrawPath(t_path, p_paint);
			return;
		}

		// The same glyph at the same size has the same outline wherever it is
		// drawn, so it is written once and referred to after that.
		SkString t_data;
		svg_append_path_data(t_data, t_path);
		int t_id = SharedPathId(t_data);

		if (!BeginDraw())
			return;
		SkMatrix t_matrix = getTotalMatrix();
		t_matrix.preTranslate(p_x, p_y);
		SkString t_element;
		t_element.appendf("<use href=\"#p%d\"", t_id);
		svg_append_matrix(t_element, "transform", t_matrix);
		AppendPaint(t_element, p_paint, t_path);
		t_element.append("/>");
		m_body.write(t_element.c_str(), t_element.size());
	}

	void onDrawPosText(const void *p_text, size_t p_length, const SkPoint p_positions[], const SkPaint& p_paint) override
	{
		SkPath t_path;
		p_paint.getPosTextPath(p_text, p_length, p_positions, &t_path);
		if (t_path.isEmpty())
		{
			Rasterize(nullptr, nullptr, [&](SkCanvas& p_canvas) { p_canvas.drawPosText(p_text, p_length, p_positions, p_paint); });
			return;
		}
		DrawPath(t_path, p_paint);
	}

	void onDrawPosTextH(const void *p_text, size_t p_length, const SkScalar p_xs[], SkScalar p_y, const SkPaint& p_paint) override
	{
		int t_count = p_paint.countText(p_text, p_length);
		SkTDArray<SkPoint> t_positions;
		t_positions.setCount(t_count);
		for (int i = 0; i < t_count; i++)
			t_positions[i].set(p_xs[i], p_y);
		onDrawPosText(p_text, p_length, t_positions.begin(), p_paint);
	}

	void onDrawTextOnPath(const void *p_text, size_t p_length, const SkPath& p_path, const SkMatrix *p_matrix, const SkPaint& p_paint) override
	{
		Rasterize(nullptr, nullptr, [&](SkCanvas& p_canvas) { p_canvas.drawTextOnPath(p_text, p_length, p_path, p_matrix, p_paint); });
	}

	void onDrawTextBlob(const SkTextBlob *p_blob, SkScalar p_x, SkScalar p_y, const SkPaint& p_paint) override
	{
		SkRect t_bounds = p_blob->bounds();
		t_bounds.offset(p_x, p_y);
		Rasterize(&t_bounds, &p_paint, [&](SkCanvas& p_canvas) { p_canvas.drawTextBlob(p_blob, p_x, p_y, p_paint); });
	}

	////////// pictures

	void onDrawBitmap(const SkBitmap& p_bitmap, SkScalar p_x, SkScalar p_y, const SkPaint *p_paint) override
	{
		SkRect t_dst = SkRect::MakeXYWH(p_x, p_y, p_bitmap.width(), p_bitmap.height());
		if (CanPlace(p_bitmap, p_paint))
			EmitImage(p_bitmap, t_dst, p_paint);
		else
			Rasterize(&t_dst, p_paint, [&](SkCanvas& p_canvas) { p_canvas.drawBitmap(p_bitmap, p_x, p_y, p_paint); });
	}

	void onDrawBitmapRect(const SkBitmap& p_bitmap, const SkRect *p_src, const SkRect& p_dst, const SkPaint *p_paint, SrcRectConstraint p_constraint) override
	{
		if (CanPlace(p_bitmap, p_paint))
		{
			SkIRect t_whole = SkIRect::MakeWH(p_bitmap.width(), p_bitmap.height());
			SkIRect t_part = t_whole;
			if (p_src != nullptr)
				p_src->roundOut(&t_part);
			if (t_part == t_whole)
			{
				EmitImage(p_bitmap, p_dst, p_paint);
				return;
			}
			// only whole pixels can be cut out without changing the picture
			SkBitmap t_subset;
			if (p_src != nullptr && SkRect::Make(t_part) == *p_src && t_whole.contains(t_part) &&
			    p_bitmap.extractSubset(&t_subset, t_part))
			{
				EmitImage(t_subset, p_dst, p_paint);
				return;
			}
		}
		Rasterize(&p_dst, p_paint, [&](SkCanvas& p_canvas)
		{
			if (p_src != nullptr)
				p_canvas.drawBitmapRect(p_bitmap, *p_src, p_dst, p_paint, p_constraint);
			else
				p_canvas.drawBitmapRect(p_bitmap, p_dst, p_paint, p_constraint);
		});
	}

	void onDrawBitmapNine(const SkBitmap& p_bitmap, const SkIRect& p_center, const SkRect& p_dst, const SkPaint *p_paint) override
	{
		Rasterize(&p_dst, p_paint, [&](SkCanvas& p_canvas) { p_canvas.drawBitmapNine(p_bitmap, p_center, p_dst, p_paint); });
	}

	void onDrawImage(const SkImage *p_image, SkScalar p_x, SkScalar p_y, const SkPaint *p_paint) override
	{
		SkBitmap t_bitmap;
		if (p_image->asLegacyBitmap(&t_bitmap, SkImage::kRO_LegacyBitmapMode))
			onDrawBitmap(t_bitmap, p_x, p_y, p_paint);
	}

	void onDrawImageRect(const SkImage *p_image, const SkRect *p_src, const SkRect& p_dst, const SkPaint *p_paint, SrcRectConstraint p_constraint) override
	{
		SkBitmap t_bitmap;
		if (p_image->asLegacyBitmap(&t_bitmap, SkImage::kRO_LegacyBitmapMode))
			onDrawBitmapRect(t_bitmap, p_src, p_dst, p_paint, p_constraint);
	}

	void onDrawImageNine(const SkImage *p_image, const SkIRect& p_center, const SkRect& p_dst, const SkPaint *p_paint) override
	{
		SkBitmap t_bitmap;
		if (p_image->asLegacyBitmap(&t_bitmap, SkImage::kRO_LegacyBitmapMode))
			onDrawBitmapNine(t_bitmap, p_center, p_dst, p_paint);
	}

private:
	struct State
	{
		State(): has_clip(false), clip_id(0), is_layer(false) {}
		bool has_clip;
		SkPath clip;	// in device co-ordinates
		int clip_id;	// 0 until it has been written
		bool is_layer;
	};

	void PushState(bool p_is_layer)
	{
		State t_copy = m_states.back();
		t_copy.is_layer = p_is_layer;
		m_states.push_back(t_copy);
	}

	void ApplyClip(const SkPath& p_device_path, ClipOp p_op)
	{
		State& t_state = m_states.back();
		SkPath t_current;
		if (t_state.has_clip)
			t_current = t_state.clip;
		else
			t_current.addRect(SkRect::MakeWH(m_width, m_height));

		SkPath t_result;
		bool t_ok = true;
		switch (p_op)
		{
			case SkRegion::kReplace_Op:
				t_result = p_device_path;
				break;
			case SkRegion::kIntersect_Op:
				if (!t_state.has_clip)
					t_result = p_device_path;
				else
					t_ok = Op(t_current, p_device_path, kIntersect_SkPathOp, &t_result);
				break;
			case SkRegion::kDifference_Op:
				t_ok = Op(t_current, p_device_path, kDifference_SkPathOp, &t_result);
				break;
			case SkRegion::kUnion_Op:
				t_ok = Op(t_current, p_device_path, kUnion_SkPathOp, &t_result);
				break;
			case SkRegion::kXOR_Op:
				t_ok = Op(t_current, p_device_path, kXOR_SkPathOp, &t_result);
				break;
			case SkRegion::kReverseDifference_Op:
				t_ok = Op(t_current, p_device_path, kReverseDifference_SkPathOp, &t_result);
				break;
			default:
				t_ok = false;
				break;
		}
		// if the shapes could not be combined the clip is left as it was,
		// which shows too much rather than too little
		if (!t_ok)
			return;

		t_state.has_clip = true;
		t_state.clip = t_result;
		t_state.clip_id = 0;
	}

	int ClipId()
	{
		State& t_state = m_states.back();
		if (t_state.clip_id == 0)
		{
			t_state.clip_id = m_next_id++;
			SkString t_def;
			t_def.appendf("<clipPath id=\"c%d\"><path", t_state.clip_id);
			if (svg_path_is_even_odd(t_state.clip))
				t_def.append(" clip-rule=\"evenodd\"");
			t_def.append(" d=\"");
			svg_append_path_data(t_def, t_state.clip);
			t_def.append("\"/></clipPath>");
			m_defs.write(t_def.c_str(), t_def.size());
		}
		return t_state.clip_id;
	}

	void CloseClipGroup()
	{
		if (m_open_clip != 0)
		{
			m_body.writeText("</g>");
			m_open_clip = 0;
		}
	}

	// Gets ready to write an element: whatever follows is inside the group
	// for the current clip. False if nothing can show.
	bool BeginDraw()
	{
		State& t_state = m_states.back();
		if (t_state.has_clip && t_state.clip.isEmpty())
			return false;
		int t_wanted = t_state.has_clip ? ClipId() : 0;
		if (t_wanted != m_open_clip)
		{
			CloseClipGroup();
			if (t_wanted != 0)
			{
				SkString t_group;
				t_group.appendf("<g clip-path=\"url(#c%d)\">", t_wanted);
				m_body.write(t_group.c_str(), t_group.size());
				m_open_clip = t_wanted;
			}
		}
		return true;
	}

	////////// paint

	// Whether SVG can say what this paint does to a shape.
	bool CanDescribe(const SkPaint& p_paint)
	{
		if (p_paint.getMaskFilter() != nullptr || p_paint.getImageFilter() != nullptr ||
		    p_paint.getColorFilter() != nullptr || p_paint.getLooper() != nullptr)
			return false;
		if (!p_paint.isSrcOver() && svg_blend_mode_name(p_paint.getBlendMode()) == nullptr)
			return false;
		SkShader *t_shader = p_paint.getShader();
		if (t_shader != nullptr)
		{
			SkShader::GradientInfo t_info;
			t_info.fColorCount = 0;
			t_info.fColors = nullptr;
			t_info.fColorOffsets = nullptr;
			SkShader::GradientType t_type = t_shader->asAGradient(&t_info);
			if (t_type == SkShader::kLinear_GradientType || t_type == SkShader::kRadial_GradientType)
				return t_info.fColorCount > 0;
			// two circles are a radial gradient with a focus only when the
			// first is a point
			if (t_type == SkShader::kConical_GradientType)
			{
				SkTDArray<SkColor> t_colors;
				SkTDArray<SkScalar> t_offsets;
				t_colors.setCount(t_info.fColorCount);
				t_offsets.setCount(t_info.fColorCount);
				t_info.fColors = t_colors.begin();
				t_info.fColorOffsets = t_offsets.begin();
				t_shader->asAGradient(&t_info);
				return t_info.fColorCount > 0 && t_info.fRadius[0] == 0;
			}
			return false;
		}
		return true;
	}

	// Writes the gradient as a definition and returns its number, or the
	// plain colour to use.
	int GradientId(const SkPaint& p_paint)
	{
		SkShader *t_shader = p_paint.getShader();
		SkShader::GradientInfo t_info;
		t_info.fColorCount = 0;
		t_info.fColors = nullptr;
		t_info.fColorOffsets = nullptr;
		t_shader->asAGradient(&t_info);

		SkTDArray<SkColor> t_colors;
		SkTDArray<SkScalar> t_offsets;
		t_colors.setCount(t_info.fColorCount);
		t_offsets.setCount(t_info.fColorCount);
		t_info.fColors = t_colors.begin();
		t_info.fColorOffsets = t_offsets.begin();
		SkShader::GradientType t_type = t_shader->asAGradient(&t_info);

		int t_id = m_next_id++;
		SkString t_def;
		const char *t_tag;
		if (t_type == SkShader::kLinear_GradientType)
		{
			t_tag = "linearGradient";
			t_def.appendf("<linearGradient id=\"g%d\" gradientUnits=\"userSpaceOnUse\"", t_id);
			svg_append_attribute(t_def, "x1", t_info.fPoint[0].x());
			svg_append_attribute(t_def, "y1", t_info.fPoint[0].y());
			svg_append_attribute(t_def, "x2", t_info.fPoint[1].x());
			svg_append_attribute(t_def, "y2", t_info.fPoint[1].y());
		}
		else
		{
			t_tag = "radialGradient";
			t_def.appendf("<radialGradient id=\"g%d\" gradientUnits=\"userSpaceOnUse\"", t_id);
			if (t_type == SkShader::kConical_GradientType)
			{
				svg_append_attribute(t_def, "fx", t_info.fPoint[0].x());
				svg_append_attribute(t_def, "fy", t_info.fPoint[0].y());
				svg_append_attribute(t_def, "cx", t_info.fPoint[1].x());
				svg_append_attribute(t_def, "cy", t_info.fPoint[1].y());
				svg_append_attribute(t_def, "r", t_info.fRadius[1]);
			}
			else
			{
				svg_append_attribute(t_def, "cx", t_info.fPoint[0].x());
				svg_append_attribute(t_def, "cy", t_info.fPoint[0].y());
				svg_append_attribute(t_def, "r", t_info.fRadius[0]);
			}
		}
		svg_append_matrix(t_def, "gradientTransform", t_shader->getLocalMatrix());
		if (t_info.fTileMode == SkShader::kRepeat_TileMode)
			t_def.append(" spreadMethod=\"repeat\"");
		else if (t_info.fTileMode == SkShader::kMirror_TileMode)
			t_def.append(" spreadMethod=\"reflect\"");
		t_def.append(">");
		for (int i = 0; i < t_info.fColorCount; i++)
		{
			t_def.append("<stop");
			svg_append_attribute(t_def, "offset", t_offsets[i]);
			svg_append_color(t_def, "stop-color", t_colors[i]);
			if (SkColorGetA(t_colors[i]) != 255)
				svg_append_attribute(t_def, "stop-opacity", SkColorGetA(t_colors[i]) / 255.0f);
			t_def.append("/>");
		}
		t_def.appendf("</%s>", t_tag);
		m_defs.write(t_def.c_str(), t_def.size());
		return t_id;
	}

	void AppendPaintServer(SkString& x_element, const char *p_name, const char *p_opacity_name, const SkPaint& p_paint, int p_gradient)
	{
		if (p_gradient != 0)
			x_element.appendf(" %s=\"url(#g%d)\"", p_name, p_gradient);
		else
			svg_append_color(x_element, p_name, p_paint.getColor());
		if (p_paint.getAlpha() != 255)
			svg_append_attribute(x_element, p_opacity_name, p_paint.getAlpha() / 255.0f);
	}

	// The fill, stroke and blend of a shape. Only for paints CanDescribe
	// accepts, with no path effect other than a dash.
	void AppendPaint(SkString& x_element, const SkPaint& p_paint, const SkPath& p_path)
	{
		int t_gradient = 0;
		if (p_paint.getShader() != nullptr)
			t_gradient = GradientId(p_paint);

		SkPaint::Style t_style = p_paint.getStyle();
		if (t_style == SkPaint::kStroke_Style)
			x_element.append(" fill=\"none\"");
		else
		{
			AppendPaintServer(x_element, "fill", "fill-opacity", p_paint, t_gradient);
			if (svg_path_is_even_odd(p_path))
				x_element.append(" fill-rule=\"evenodd\"");
		}

		if (t_style != SkPaint::kFill_Style)
		{
			AppendPaintServer(x_element, "stroke", "stroke-opacity", p_paint, t_gradient);
			if (p_paint.getStrokeWidth() == 0)
				x_element.append(" stroke-width=\"1\" vector-effect=\"non-scaling-stroke\"");
			else
				svg_append_attribute(x_element, "stroke-width", p_paint.getStrokeWidth());
			if (p_paint.getStrokeCap() == SkPaint::kRound_Cap)
				x_element.append(" stroke-linecap=\"round\"");
			else if (p_paint.getStrokeCap() == SkPaint::kSquare_Cap)
				x_element.append(" stroke-linecap=\"square\"");
			if (p_paint.getStrokeJoin() == SkPaint::kRound_Join)
				x_element.append(" stroke-linejoin=\"round\"");
			else if (p_paint.getStrokeJoin() == SkPaint::kBevel_Join)
				x_element.append(" stroke-linejoin=\"bevel\"");
			else
				svg_append_attribute(x_element, "stroke-miterlimit", p_paint.getStrokeMiter());

			SkPathEffect *t_effect = p_paint.getPathEffect();
			if (t_effect != nullptr)
			{
				SkPathEffect::DashInfo t_dash;
				if (t_effect->asADash(&t_dash) == SkPathEffect::kDash_DashType && t_dash.fCount > 0)
				{
					SkTDArray<SkScalar> t_intervals;
					t_intervals.setCount(t_dash.fCount);
					t_dash.fIntervals = t_intervals.begin();
					t_effect->asADash(&t_dash);
					x_element.append(" stroke-dasharray=\"");
					for (int i = 0; i < t_dash.fCount; i++)
					{
						if (i != 0)
							x_element.append(" ");
						svg_append_scalar(x_element, t_intervals[i]);
					}
					x_element.append("\"");
					if (t_dash.fPhase != 0)
						svg_append_attribute(x_element, "stroke-dashoffset", t_dash.fPhase);
				}
			}
		}

		if (!p_paint.isSrcOver())
			x_element.appendf(" style=\"mix-blend-mode:%s\"", svg_blend_mode_name(p_paint.getBlendMode()));
	}

	////////// output

	void DrawPath(const SkPath& p_path, const SkPaint& p_paint)
	{
		if (p_path.isInverseFillType() || !CanDescribe(p_paint))
		{
			if (p_path.isInverseFillType())
				Rasterize(nullptr, nullptr, [&](SkCanvas& p_canvas) { p_canvas.drawPath(p_path, p_paint); });
			else
				Rasterize(&p_path.getBounds(), &p_paint, [&](SkCanvas& p_canvas) { p_canvas.drawPath(p_path, p_paint); });
			return;
		}

		// A path effect that is not a plain dash: let the paint work out the
		// shape it ends up filling, and fill that.
		SkPathEffect *t_effect = p_paint.getPathEffect();
		if (t_effect != nullptr && t_effect->asADash(nullptr) != SkPathEffect::kDash_DashType)
		{
			SkPath t_outline;
			p_paint.getFillPath(p_path, &t_outline);
			SkPaint t_fill(p_paint);
			t_fill.setPathEffect(nullptr);
			t_fill.setStyle(SkPaint::kFill_Style);
			EmitPath(t_outline, t_fill, getTotalMatrix());
			return;
		}

		EmitPath(p_path, p_paint, getTotalMatrix());
	}

	void EmitPath(const SkPath& p_path, const SkPaint& p_paint, const SkMatrix& p_matrix)
	{
		if (p_path.isEmpty() || !BeginDraw())
			return;
		SkString t_element("<path");
		svg_append_matrix(t_element, "transform", p_matrix);
		t_element.append(" d=\"");
		svg_append_path_data(t_element, p_path);
		t_element.append("\"");
		AppendPaint(t_element, p_paint, p_path);
		t_element.append("/>");
		m_body.write(t_element.c_str(), t_element.size());
	}

	// The number of the shared outline with this data, written the first
	// time it is asked for.
	int SharedPathId(const SkString& p_data)
	{
		for (int i = 0; i < m_shared.count(); i++)
			if (m_shared[i].data.equals(p_data))
				return m_shared[i].id;
		SharedPath& t_new = m_shared.push_back();
		t_new.data = p_data;
		t_new.id = m_next_id++;
		SkString t_def;
		// (not appendf: that cuts a long string short)
		t_def.appendf("<path id=\"p%d\" d=\"", t_new.id);
		t_def.append(p_data);
		t_def.append("\"/>");
		m_defs.write(t_def.c_str(), t_def.size());
		return t_new.id;
	}

	// Whether a bitmap can be placed as it is: a colour picture, drawn with
	// at most an opacity and a blend SVG knows.
	bool CanPlace(const SkBitmap& p_bitmap, const SkPaint *p_paint)
	{
		if (p_bitmap.colorType() == kAlpha_8_SkColorType)
			return false;
		if (p_paint == nullptr)
			return true;
		if (p_paint->getMaskFilter() != nullptr || p_paint->getImageFilter() != nullptr ||
		    p_paint->getColorFilter() != nullptr || p_paint->getLooper() != nullptr)
			return false;
		return p_paint->isSrcOver() || svg_blend_mode_name(p_paint->getBlendMode()) != nullptr;
	}

	void EmitImage(const SkBitmap& p_bitmap, const SkRect& p_dst, const SkPaint *p_paint)
	{
		EmitImageWithMatrix(p_bitmap, p_dst, p_paint, getTotalMatrix());
	}

	void EmitImageWithMatrix(const SkBitmap& p_bitmap, const SkRect& p_dst, const SkPaint *p_paint, const SkMatrix& p_matrix)
	{
		SkDynamicMemoryWStream t_png;
		if (!svg_encode_png(p_bitmap, t_png) || !BeginDraw())
			return;

		SkString t_element("<image");
		svg_append_matrix(t_element, "transform", p_matrix);
		svg_append_attribute(t_element, "x", p_dst.x());
		svg_append_attribute(t_element, "y", p_dst.y());
		svg_append_attribute(t_element, "width", p_dst.width());
		svg_append_attribute(t_element, "height", p_dst.height());
		t_element.append(" preserveAspectRatio=\"none\"");
		if (p_paint != nullptr)
		{
			if (p_paint->getAlpha() != 255)
				svg_append_attribute(t_element, "opacity", p_paint->getAlpha() / 255.0f);
			if (!p_paint->isSrcOver())
				t_element.appendf(" style=\"mix-blend-mode:%s\"", svg_blend_mode_name(p_paint->getBlendMode()));
		}
		t_element.append(" href=\"data:image/png;base64,");
		m_body.write(t_element.c_str(), t_element.size());

		sk_sp<SkData> t_data(t_png.detachAsData());
		svg_write_base64(m_body, t_data->bytes(), t_data->size());
		m_body.writeText("\"/>");
	}

	// Draws one operation into a bitmap just big enough for it, with the
	// current transform and clip, and places that. p_local_bounds is where
	// the operation draws, if known; without it the whole clip is used.
	template<typename Draw> void Rasterize(const SkRect *p_local_bounds, const SkPaint *p_paint, Draw p_draw)
	{
		State& t_state = m_states.back();
		if (t_state.has_clip && t_state.clip.isEmpty())
			return;

		SkIRect t_bounds;
		if (!getClipDeviceBounds(&t_bounds))
			return;
		if (t_state.has_clip)
		{
			SkIRect t_clip_bounds;
			t_state.clip.getBounds().roundOut(&t_clip_bounds);
			if (!t_bounds.intersect(t_clip_bounds))
				return;
		}
		if (p_local_bounds != nullptr && (p_paint == nullptr || p_paint->canComputeFastBounds()))
		{
			SkRect t_storage;
			SkRect t_drawn = p_paint != nullptr ? p_paint->computeFastBounds(*p_local_bounds, &t_storage) : *p_local_bounds;
			getTotalMatrix().mapRect(&t_drawn);
			SkIRect t_device;
			t_drawn.roundOut(&t_device);
			t_device.outset(1, 1);
			if (!t_bounds.intersect(t_device))
				return;
		}
		if (!t_bounds.intersect(SkIRect::MakeWH(m_width, m_height)))
			return;

		SkBitmap t_bitmap;
		if (!t_bitmap.tryAllocN32Pixels(t_bounds.width(), t_bounds.height()))
			return;
		t_bitmap.eraseARGB(0, 0, 0, 0);
		{
			SkCanvas t_canvas(t_bitmap);
			t_canvas.translate(-t_bounds.x(), -t_bounds.y());
			if (t_state.has_clip)
				t_canvas.clipPath(t_state.clip, true);
			t_canvas.concat(getTotalMatrix());
			p_draw(t_canvas);
		}

		// already clipped and in device co-ordinates
		int t_was = t_state.clip_id;
		bool t_had = t_state.has_clip;
		t_state.has_clip = false;
		EmitImageWithMatrix(t_bitmap, SkRect::Make(t_bounds), nullptr, SkMatrix::I());
		t_state.has_clip = t_had;
		t_state.clip_id = t_was;
	}

	static void AppendStream(SkWStream& x_to, SkDynamicMemoryWStream& p_from)
	{
		size_t t_size = p_from.bytesWritten();
		if (t_size == 0)
			return;
		void *t_bytes = malloc(t_size);
		if (t_bytes == nullptr)
			return;
		p_from.copyTo(t_bytes);
		x_to.write(t_bytes, t_size);
		free(t_bytes);
	}

	struct SharedPath
	{
		SkString data;
		int id;
	};

	int m_width;
	int m_height;
	SkScalar m_scale;
	int m_next_id;
	int m_open_clip;
	SkTArray<State> m_states;
	SkTArray<SharedPath> m_shared;
	SkDynamicMemoryWStream m_defs;
	SkDynamicMemoryWStream m_body;

	typedef SkNoDrawCanvas INHERITED;
};

////////////////////////////////////////////////////////////////////////////////

SkCanvas *MCGSvgCanvasCreate(uint32_t p_width, uint32_t p_height, MCGFloat p_scale)
{
	return new (std::nothrow) MCGSvgCanvas((int)p_width, (int)p_height, p_scale);
}

bool MCGSvgCanvasCopyData(SkCanvas *p_canvas, void*& r_bytes, size_t& r_size)
{
	return static_cast<MCGSvgCanvas *>(p_canvas)->CopyData(r_bytes, r_size);
}
