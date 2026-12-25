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

// fieldmarkdown.cpp
// Import and export of CommonMark-subset Markdown for MCField.
//
// Supported on import (setter):
//   Block: ATX headings (#–######), unordered lists (-, *, +), ordered lists
//          (N.), fenced code blocks (``` or ~~~), indented code blocks (4sp/tab),
//          blockquotes (>), horizontal rules (---/***/___ → blank paragraph),
//          setext headings (== / -- underlines), soft line breaks (trailing ••),
//          pipe tables (header row + delimiter row → one paragraph per row
//          with its own vGrid, hGrid, tabStops and tabAlign)
//   Inline: ***bold-italic***, **bold**, *italic*, `code span`, [text](url),
//           backslash escapes
//
// Supported on export (getter):
//   Lists → - / N., headings (detected by paragraph metadata set at import,
//   or by character style text-size), blockquote indent → > prefix,
//   bold → **, italic → *, bold+italic → ***, code span font → `...`,
//   links → [text](url), runs of paragraphs with their own vGrid → pipe tables
//
// Lossy: field styles not expressible in Markdown (colours, mixed fonts within
// a run, etc.) are silently dropped on export, matching the behaviour of rtfText.

#include "prefix.h"

#include "globdefs.h"
#include "filedefs.h"
#include "objdefs.h"
#include "parsedef.h"

#include "field.h"
#include "paragraf.h"
#include "text.h"
#include "osspec.h"

#include "mcstring.h"
#include "uidc.h"
#include "globals.h"
#include "util.h"

////////////////////////////////////////////////////////////////////////////////
// Helpers shared between import and export
////////////////////////////////////////////////////////////////////////////////

// Map heading level (1–6) to point size, matching the HTML importer.
static uint16_t s_md_heading_sizes[6] = { 34, 24, 18, 14, 12, 10 };

// Return heading level (1–6) for a known heading point size, or 0 if not a heading.
static uint32_t md_size_to_heading_level(uint16_t p_size)
{
    for (uint32_t i = 0; i < 6; i++)
        if (s_md_heading_sizes[i] == p_size)
            return i + 1;
    return 0;
}

////////////////////////////////////////////////////////////////////////////////
// IMPORTER
////////////////////////////////////////////////////////////////////////////////

struct import_md_t
{
    MCField        *field;
    MCParagraph    *paragraphs;     // circular list being built
    bool            need_paragraph; // true when we need a new paragraph before the next block

    // Style for the paragraph currently being assembled.
    MCFieldParagraphStyle para_style;
    bool                  has_para_style;

    // Style for the current character run.
    MCFieldCharacterStyle char_style;

    // Raw byte buffer for the current run.
    // When is_unicode is false: native (single-byte) encoding.
    // When is_unicode is true:  UTF-16 (two bytes per code unit).
    uint8_t  *bytes;
    uint32_t  byte_count;
    uint32_t  byte_capacity;
    bool      is_unicode;

    // Fenced code-block state.
    bool     in_fenced_code;
    char     fence_char;
    uint32_t fence_len;

    // True while the cells of a table row are being imported.
    bool     in_table_row;
};

// Forward declarations (these functions are mutually dependent).
static void import_md_flush(import_md_t& ctxt);

static bool import_md_ensure_bytes(import_md_t& ctxt, uint32_t p_amount)
{
    if (ctxt.byte_count + p_amount > ctxt.byte_capacity)
    {
        uint32_t t_new = (ctxt.byte_count + p_amount + 4096u) & ~4095u;
        if (!MCMemoryResizeArray(t_new, ctxt.bytes, ctxt.byte_capacity))
            return false;
    }
    return true;
}

static void import_md_append_bytes(import_md_t& ctxt, const char *p, uint32_t len)
{
    if (import_md_ensure_bytes(ctxt, len))
    {
        memcpy(ctxt.bytes + ctxt.byte_count, p, len);
        ctxt.byte_count += len;
    }
}

// Append a single UTF-16 code unit.  Flushes any pending native bytes first.
static void import_md_append_unicode_char(import_md_t& ctxt, unichar_t p_char)
{
    if (!ctxt.is_unicode && ctxt.byte_count > 0)
        import_md_flush(ctxt);
    if (!import_md_ensure_bytes(ctxt, 2))
        return;
    ctxt.is_unicode = true;
    memcpy(ctxt.bytes + ctxt.byte_count, &p_char, 2);
    ctxt.byte_count += 2;
}

// Append a UTF-8 byte sequence, decoding multi-byte characters to UTF-16.
// ASCII bytes are kept as native (single-byte); non-ASCII bytes are decoded
// from UTF-8 and stored as UTF-16, flushing between mode switches.
static void import_md_append_utf8(import_md_t& ctxt, const char *p, uint32_t len)
{
    while (len > 0)
    {
        // Collect a run of ASCII bytes (high bit clear).
        const char *q = p;
        while (len > 0 && (unsigned char)*q < 128) { q++; len--; }
        if (q > p)
        {
            // Flush if we were in unicode mode before writing native bytes.
            if (ctxt.is_unicode && ctxt.byte_count > 0)
                import_md_flush(ctxt);
            import_md_append_bytes(ctxt, p, (uint32_t)(q - p));
        }
        p = q;

        // Collect a run of non-ASCII bytes (high bit set = multi-byte UTF-8).
        while (len > 0 && (unsigned char)*q >= 128) { q++; len--; }
        if (q > p)
        {
            // Decode the UTF-8 sequence to a temporary MCStringRef (UTF-16).
            MCAutoStringRef t_str;
            /* UNCHECKED */ MCStringCreateWithBytes((const byte_t *)p, (uint32_t)(q - p),
                                                    kMCStringEncodingUTF8, false, &t_str);
            uindex_t t_len = MCStringGetLength(*t_str);
            const unichar_t *t_chars = MCStringGetCharPtr(*t_str);
            for (uindex_t i = 0; i < t_len; i++)
                import_md_append_unicode_char(ctxt, t_chars[i]);
        }
        p = q;
    }
}

static void import_md_flush(import_md_t& ctxt)
{
    if (ctxt.byte_count == 0)
        return;

    if (ctxt.need_paragraph)
    {
        ctxt.field->importparagraph(ctxt.paragraphs, ctxt.has_para_style ? &ctxt.para_style : nil);
        ctxt.need_paragraph = false;
    }

    ctxt.field->importblock(ctxt.paragraphs->prev(), ctxt.char_style,
                             ctxt.bytes, ctxt.byte_count, ctxt.is_unicode);
    ctxt.byte_count = 0;
    ctxt.is_unicode = false;
}

static void import_md_end_paragraph(import_md_t& ctxt)
{
    import_md_flush(ctxt);
    // Ensure a paragraph exists even if we flushed nothing (empty lines).
    if (!ctxt.need_paragraph)
        ctxt.need_paragraph = true;
}

static void import_md_begin_paragraph(import_md_t& ctxt,
                                       const MCFieldParagraphStyle *p_para,
                                       const MCFieldCharacterStyle *p_char)
{
    import_md_end_paragraph(ctxt);

    if (p_para != nil)
    {
        ctxt.para_style     = *p_para;
        ctxt.has_para_style = true;
    }
    else
    {
        memset(&ctxt.para_style, 0, sizeof(ctxt.para_style));
        ctxt.has_para_style = false;
    }

    if (p_char != nil)
        ctxt.char_style = *p_char;
    else
        memset(&ctxt.char_style, 0, sizeof(ctxt.char_style));
}

// Forward declaration – inline() is mutually recursive with itself for nested spans.
static void import_md_inline(import_md_t& ctxt,
                              const char *p, uint32_t len,
                              const MCFieldCharacterStyle& base_style);

// Emit a plain text segment, escaping nothing (raw bytes, native encoding).
static void import_md_emit_plain(import_md_t& ctxt,
                                  const char *p, uint32_t len,
                                  const MCFieldCharacterStyle& style)
{
    if (len == 0)
        return;
    if (ctxt.need_paragraph)
    {
        ctxt.field->importparagraph(ctxt.paragraphs, ctxt.has_para_style ? &ctxt.para_style : nil);
        ctxt.need_paragraph = false;
    }
    import_md_flush(ctxt);
    ctxt.char_style = style;
    import_md_append_utf8(ctxt, p, len);
    import_md_flush(ctxt);
}

// Count repeated occurrences of ch at *p (up to limit).
static uint32_t count_repeat(const char *p, const char *end, char ch)
{
    uint32_t n = 0;
    while (p < end && *p == ch) { n++; p++; }
    return n;
}

// Find the closing delimiter sequence (p_delim, p_delim_len) starting from
// p_search, returning a pointer to its start or nil if not found.
static const char *find_closing(const char *p_search, const char *p_end,
                                 const char *p_delim, uint32_t p_delim_len)
{
    while (p_search + p_delim_len <= p_end)
    {
        if (memcmp(p_search, p_delim, p_delim_len) == 0)
            return p_search;
        p_search++;
    }
    return nil;
}

static void import_md_inline(import_md_t& ctxt,
                              const char *p, uint32_t len,
                              const MCFieldCharacterStyle& base_style)
{
    const char *end = p + len;

    while (p < end)
    {
        char ch = *p;

        // ── Backslash escape ─────────────────────────────────────────────────
        if (ch == '\\' && p + 1 < end)
        {
            char next = p[1];
            if (next == '*' || next == '_' || next == '`' || next == '\\' ||
                next == '[' || next == ']' || next == '(' || next == ')' ||
                next == '#' || next == '+' || next == '-' || next == '.' ||
                next == '!' || next == '{' || next == '}' || next == '<' ||
                next == '>' || next == '~' || next == '|')
            {
                import_md_emit_plain(ctxt, &next, 1, base_style);
                p += 2;
                continue;
            }
        }

        // ── Code span: `...` or ``...`` etc. ────────────────────────────────
        if (ch == '`')
        {
            uint32_t tick_count = count_repeat(p, end, '`');
            const char *content_start = p + tick_count;

            // Search for closing run of same tick count.
            const char *close = nil;
            const char *search = content_start;
            while (search + tick_count <= end)
            {
                if (*search == '`' && count_repeat(search, end, '`') == tick_count)
                {
                    close = search;
                    break;
                }
                search++;
            }

            if (close != nil)
            {
                // Emit code span in Courier.
                MCFieldCharacterStyle code_style = base_style;
                code_style.has_text_font = true;
                { MCAutoStringRef t_font; /* UNCHECKED */ MCStringCreateWithCString("Courier", &t_font); /* UNCHECKED */ MCNameCreate(*t_font, code_style.text_font); }

                // Strip a single leading/trailing space (CommonMark rule).
                uint32_t content_len = (uint32_t)(close - content_start);
                const char *content = content_start;
                if (content_len >= 2 && content[0] == ' ' && content[content_len - 1] == ' ')
                {
                    content++;
                    content_len -= 2;
                }

                if (!ctxt.in_table_row)
                    import_md_emit_plain(ctxt, content, content_len, code_style);
                else
                {
                    // In a table cell a pipe is escaped even inside a code span.
                    const char *t_piece = content;
                    const char *t_content_end = content + content_len;
                    for (const char *q = content; q <= t_content_end; q++)
                    {
                        if (q < t_content_end &&
                            !(q[0] == '\\' && q + 1 < t_content_end && q[1] == '|'))
                            continue;
                        import_md_emit_plain(ctxt, t_piece, (uint32_t)(q - t_piece), code_style);
                        t_piece = q + 1;
                    }
                }
                MCValueRelease(code_style.text_font);
                p = close + tick_count;
                continue;
            }
            else
            {
                // Not a valid code span; treat backticks as literals.
                import_md_emit_plain(ctxt, p, tick_count, base_style);
                p += tick_count;
                continue;
            }
        }

        // ── Emphasis: *, _ ───────────────────────────────────────────────────
        if (ch == '*' || ch == '_')
        {
            // Determine delimiter run length (up to 3).
            uint32_t delim_len = count_repeat(p, end, ch);
            if (delim_len > 3) delim_len = 3;

            // Try to find a matching closing run, longest first.
            // NOTE: must use signed int so decrement from 1 reaches 0, not UINT32_MAX.
            bool matched = false;
            for (int32_t try_len = (int32_t)delim_len; try_len >= 1 && !matched; try_len--)
            {
                char delim_buf[3] = { ch, ch, ch };
                const char *close = find_closing(p + try_len, end, delim_buf, (uint32_t)try_len);
                if (close == nil)
                    continue;

                // Build span style.
                MCFieldCharacterStyle span_style = base_style;
                span_style.has_text_style = true;
                uint16_t extra = 0;
                if (try_len >= 2) extra |= FA_BOLD;
                if (try_len == 1 || try_len == 3) extra |= FA_ITALIC;
                span_style.text_style = (base_style.has_text_style ? base_style.text_style : 0) | extra;

                // Recurse into span content.
                import_md_inline(ctxt, p + try_len, (uint32_t)(close - p - try_len), span_style);
                p = close + try_len;
                matched = true;
            }

            if (!matched)
            {
                // No closing delimiter found; emit as literal characters.
                uint32_t raw = count_repeat(p, end, ch);
                import_md_emit_plain(ctxt, p, raw, base_style);
                p += raw;
            }
            continue;
        }

        // ── Inline link: [text](url) ─────────────────────────────────────────
        if (ch == '[')
        {
            const char *text_end = p + 1;
            while (text_end < end && *text_end != ']') text_end++;
            if (text_end < end && text_end + 1 < end && text_end[1] == '(')
            {
                const char *url_start = text_end + 2;
                const char *url_end   = url_start;
                while (url_end < end && *url_end != ')') url_end++;
                if (url_end < end)
                {
                    MCFieldCharacterStyle link_style = base_style;
                    link_style.has_link_text = true;
                    /* UNCHECKED */ MCStringCreateWithBytes(
                        (const byte_t *)url_start, (uint32_t)(url_end - url_start),
                        kMCStringEncodingUTF8, false, link_style.link_text);

                    import_md_inline(ctxt, p + 1, (uint32_t)(text_end - p - 1), link_style);
                    MCValueRelease(link_style.link_text);
                    p = url_end + 1;
                    continue;
                }
            }
            // Not a valid link (e.g. "[ ]", "[Topic]" with no following "(url)").
            // Emit '[' as a literal character and advance, otherwise p never moves.
            import_md_emit_plain(ctxt, p, 1, base_style);
            p++;
            continue;
        }

        // ── Regular character(s) ─────────────────────────────────────────────
        // Collect a run of plain characters to batch the emit call.
        const char *run_start = p;
        while (p < end && *p != '\\' && *p != '`' && *p != '*' && *p != '_' && *p != '[')
            p++;
        if (p > run_start)
            import_md_emit_plain(ctxt, run_start, (uint32_t)(p - run_start), base_style);
    }
}

// Emit a complete paragraph from a line range with the given paragraph and
// character base styles.
static void import_md_paragraph(import_md_t& ctxt,
                                  const char *content, uint32_t content_len,
                                  const MCFieldParagraphStyle *para_style,
                                  const MCFieldCharacterStyle *char_style)
{
    import_md_begin_paragraph(ctxt, para_style, char_style);
    MCFieldCharacterStyle base;
    if (char_style != nil)
        base = *char_style;
    else
        memset(&base, 0, sizeof(base));
    import_md_inline(ctxt, content, content_len, base);
    import_md_end_paragraph(ctxt);
}

// Strip trailing whitespace from a line (in-place via adjusting length).
static uint32_t rtrim(const char *p, uint32_t len)
{
    while (len > 0 && (p[len - 1] == ' ' || p[len - 1] == '\t'))
        len--;
    return len;
}

////////////////////////////////////////////////////////////////////////////////
// Tables (GFM pipe tables)
//
// A table becomes a run of consecutive paragraphs, one per row, with the cells
// separated by tabs. Each paragraph carries its own vGrid, hGrid, tabStops,
// tabAlign and padding, so the table sits inline between ordinary paragraphs.
// The tab stops end in a repeated value, which puts the paragraph into fixed
// width table mode: the grid stops at the last column rather than running to
// the edge of the field.

#define MD_TABLE_MAX_COLUMNS 64
#define MD_TABLE_PADDING 4
#define MD_TABLE_SPACING 6
#define MD_TABLE_MIN_COLUMN_WIDTH 24

struct md_span_t
{
    const char *p;
    uint32_t    len;
};

// True if the character at p is preceded by an odd number of backslashes.
static bool md_is_escaped(const char *p_start, const char *p)
{
    uint32_t t_count = 0;
    while (p > p_start && p[-1] == '\\') { t_count++; p--; }
    return (t_count & 1) != 0;
}

// True if the line holds at least one unescaped pipe.
static bool md_row_has_pipe(const char *p, uint32_t len)
{
    for (uint32_t i = 0; i < len; i++)
        if (p[i] == '|' && !md_is_escaped(p, p + i))
            return true;
    return false;
}

// Split a table row into cells, trimmed of surrounding whitespace. One leading
// and one trailing pipe are optional. Returns the number of cells in the row;
// at most p_max of them are stored in r_cells.
static uint32_t md_split_row(const char *p, uint32_t len, md_span_t *r_cells, uint32_t p_max)
{
    const char *end = p + len;
    while (p < end && (*p == ' ' || *p == '\t')) p++;
    while (end > p && (end[-1] == ' ' || end[-1] == '\t')) end--;

    if (p < end && *p == '|')
        p++;
    if (end > p && end[-1] == '|' && !md_is_escaped(p, end - 1))
        end--;

    uint32_t t_count = 0;
    const char *t_cell = p;
    for (const char *q = p; q <= end; q++)
    {
        if (q < end && !(*q == '|' && !md_is_escaped(t_cell, q)))
            continue;

        const char *t_start = t_cell;
        const char *t_end = q;
        while (t_start < t_end && (*t_start == ' ' || *t_start == '\t')) t_start++;
        while (t_end > t_start && (t_end[-1] == ' ' || t_end[-1] == '\t')) t_end--;
        if (t_count < p_max)
        {
            r_cells[t_count].p = t_start;
            r_cells[t_count].len = (uint32_t)(t_end - t_start);
        }
        t_count++;
        t_cell = q + 1;
    }
    return t_count;
}

// Parse a delimiter row ("| --- | :---: | ---: |"). Returns the number of
// columns, or 0 if the line is not a delimiter row.
static uint32_t md_parse_delimiter_row(const char *p, uint32_t len, intenum_t *r_aligns)
{
    if (!md_row_has_pipe(p, len))
        return 0;

    md_span_t t_cells[MD_TABLE_MAX_COLUMNS];
    uint32_t t_count = md_split_row(p, len, t_cells, MD_TABLE_MAX_COLUMNS);
    if (t_count == 0 || t_count > MD_TABLE_MAX_COLUMNS)
        return 0;

    for (uint32_t i = 0; i < t_count; i++)
    {
        const char *c = t_cells[i].p;
        uint32_t n = t_cells[i].len;
        bool t_left = n > 0 && c[0] == ':';
        bool t_right = n > 1 && c[n - 1] == ':';
        uint32_t t_from = t_left ? 1 : 0;
        uint32_t t_to = t_right ? n - 1 : n;
        if (t_to <= t_from)
            return 0;
        for (uint32_t j = t_from; j < t_to; j++)
            if (c[j] != '-')
                return 0;

        if (t_left && t_right)
            r_aligns[i] = kMCParagraphTextAlignCenter;
        else if (t_right)
            r_aligns[i] = kMCParagraphTextAlignRight;
        else
            r_aligns[i] = kMCParagraphTextAlignLeft;
    }
    return t_count;
}

// Estimate the rendered width of a cell: its text without the Markdown markup,
// measured in the field's font (or guessed, if the field is not open).
static int32_t md_measure_cell(import_md_t& ctxt, const md_span_t& p_cell, bool p_bold)
{
    MCAutoArray<char> t_plain;
    const char *p = p_cell.p;
    const char *end = p + p_cell.len;
    while (p < end)
    {
        char ch = *p;
        if (ch == '\\' && p + 1 < end)
        {
            /* UNCHECKED */ t_plain.Push(p[1]);
            p += 2;
            continue;
        }
        if (ch == '*' || ch == '_' || ch == '`' || ch == '[')
        {
            p++;
            continue;
        }
        if (ch == ']' && p + 1 < end && p[1] == '(')
        {
            // Skip the URL of a link.
            while (p < end && *p != ')') p++;
            if (p < end) p++;
            continue;
        }
        /* UNCHECKED */ t_plain.Push(ch);
        p++;
    }

    if (t_plain.Size() == 0)
        return 0;

    MCAutoStringRef t_string;
    if (!MCStringCreateWithBytes((const byte_t *)t_plain.Ptr(), t_plain.Size(),
                                 kMCStringEncodingUTF8, false, &t_string))
        return 0;

    int32_t t_width;
    MCFontRef t_font = ctxt.field->getfontref();
    if (t_font != nil)
        t_width = MCFontMeasureText(t_font, *t_string, ctxt.field->getstack()->getdevicetransform());
    else
        t_width = (int32_t)MCStringGetLength(*t_string) * 7;

    // Bold text runs a little wider than the field's own font.
    if (p_bold)
        t_width += t_width / 8 + 1;
    return t_width;
}

// Emit one table row as a paragraph.
static void import_md_table_row(import_md_t& ctxt, const md_span_t& p_line,
                                 uint32_t p_columns, uint16_t *p_tabs,
                                 intenum_t *p_aligns, bool p_header, bool p_last)
{
    md_span_t t_cells[MD_TABLE_MAX_COLUMNS];
    uint32_t t_count = md_split_row(p_line.p, p_line.len, t_cells, MD_TABLE_MAX_COLUMNS);

    MCFieldParagraphStyle para;
    memset(&para, 0, sizeof(para));
    para.has_vgrid = true;
    para.vgrid = true;
    para.has_hgrid = true;
    para.hgrid = true;
    para.has_padding = true;
    para.padding = MD_TABLE_PADDING;
    para.has_border_width = true;
    para.border_width = 1;
    para.has_tabs = true;
    para.tabs = p_tabs;
    para.tab_count = (uint16_t)(p_columns + 1);
    para.has_tab_alignments = true;
    para.tab_alignments = p_aligns;
    para.tab_alignment_count = p_columns;

    // Keep the text above and below clear of the table's outer border.
    if (p_header)
    {
        para.has_space_above = true;
        para.space_above = MD_TABLE_SPACING;
    }
    if (p_last)
    {
        para.has_space_below = true;
        para.space_below = MD_TABLE_SPACING;
    }

    MCFieldCharacterStyle cs;
    memset(&cs, 0, sizeof(cs));
    if (p_header)
    {
        cs.has_text_style = true;
        cs.text_style = FA_BOLD;
    }

    import_md_begin_paragraph(ctxt, &para, &cs);

    // Make the paragraph now, so that a row of empty cells still gets one.
    ctxt.field->importparagraph(ctxt.paragraphs, &ctxt.para_style);
    ctxt.need_paragraph = false;

    // Rows shorter than the header are padded with empty cells and longer
    // ones are cut, as GFM does.
    ctxt.in_table_row = true;
    for (uint32_t i = 0; i < p_columns; i++)
    {
        if (i > 0)
            import_md_emit_plain(ctxt, "\t", 1, cs);
        if (i < t_count && t_cells[i].len > 0)
            import_md_inline(ctxt, t_cells[i].p, t_cells[i].len, cs);
    }
    ctxt.in_table_row = false;

    import_md_flush(ctxt);
    ctxt.need_paragraph = true;
}

// Import a table whose header row starts at p_line and whose delimiter row
// has already been parsed into p_aligns. Returns the start of the first line
// after the table.
static const char *import_md_table(import_md_t& ctxt, const char *p_line, const char *p_end,
                                    uint32_t p_columns, intenum_t *p_aligns)
{
    // Collect the rows: header, (delimiter), then body rows up to the first
    // blank line or line with no pipe in it.
    MCAutoArray<md_span_t> t_rows;
    const char *t_line = p_line;
    uint32_t t_index = 0;
    while (t_line < p_end)
    {
        const char *t_line_end = t_line;
        while (t_line_end < p_end && *t_line_end != '\n' && *t_line_end != '\r')
            t_line_end++;
        uint32_t t_len = rtrim(t_line, (uint32_t)(t_line_end - t_line));

        if (t_index >= 2 && (t_len == 0 || !md_row_has_pipe(t_line, t_len)))
            break;

        if (t_index != 1)
        {
            md_span_t t_row;
            t_row.p = t_line;
            t_row.len = t_len;
            /* UNCHECKED */ t_rows.Push(t_row);
        }

        if (t_line_end < p_end && *t_line_end == '\r') t_line_end++;
        if (t_line_end < p_end && *t_line_end == '\n') t_line_end++;
        t_line = t_line_end;
        t_index++;
    }

    // Size each column to its widest cell.
    int32_t t_widths[MD_TABLE_MAX_COLUMNS];
    for (uint32_t i = 0; i < p_columns; i++)
        t_widths[i] = 0;
    for (uindex_t r = 0; r < t_rows.Size(); r++)
    {
        md_span_t t_cells[MD_TABLE_MAX_COLUMNS];
        uint32_t t_count = md_split_row(t_rows[r].p, t_rows[r].len, t_cells, MD_TABLE_MAX_COLUMNS);
        for (uint32_t i = 0; i < t_count && i < p_columns; i++)
            t_widths[i] = MCMax(t_widths[i], md_measure_cell(ctxt, t_cells[i], r == 0));
    }

    // Tab stops are the right-hand edges of the cells; the last one is
    // repeated to mark the table as fixed width.
    uint16_t t_tabs[MD_TABLE_MAX_COLUMNS + 1];
    int32_t t_x = 0;
    for (uint32_t i = 0; i < p_columns; i++)
    {
        t_x += MCMax(t_widths[i] + 4 * MD_TABLE_PADDING, MD_TABLE_MIN_COLUMN_WIDTH);
        t_tabs[i] = (uint16_t)MCMin(t_x, 65535);
    }
    t_tabs[p_columns] = t_tabs[p_columns - 1];

    for (uindex_t r = 0; r < t_rows.Size(); r++)
        import_md_table_row(ctxt, t_rows[r], p_columns, t_tabs, p_aligns, r == 0, r + 1 == t_rows.Size());

    // Start the next block with a clean style.
    import_md_begin_paragraph(ctxt, nil, nil);

    return t_line;
}

MCParagraph *MCField::importmarkdowntext(MCStringRef p_text)
{
    // Work in UTF-8 throughout.
    MCAutoPointer<char> t_utf8;
    uindex_t t_utf8_len;
    if (!MCStringConvertToUTF8(p_text, &t_utf8, t_utf8_len))
        return nil;

    import_md_t ctxt;
    memset(&ctxt, 0, sizeof(import_md_t));
    ctxt.field          = this;
    ctxt.need_paragraph = true;

    const char *text = *t_utf8;
    const char *end  = text + t_utf8_len;
    const char *line = text;

    // ── Line-by-line block parser ────────────────────────────────────────────
    while (line < end || (line == end && !ctxt.need_paragraph))
    {
        if (line >= end)
            break;

        // Find end of line.
        const char *line_end = line;
        while (line_end < end && *line_end != '\n' && *line_end != '\r')
            line_end++;

        const char *raw_line     = line;
        uint32_t    raw_line_len = (uint32_t)(line_end - line);
        uint32_t    trimmed_len  = rtrim(line, raw_line_len);

        // Advance line pointer past line ending.
        const char *next_line = line_end;
        if (next_line < end && *next_line == '\r') next_line++;
        if (next_line < end && *next_line == '\n') next_line++;

        // ── Fenced code block ────────────────────────────────────────────────
        if (ctxt.in_fenced_code)
        {
            // Check for closing fence.
            if (trimmed_len >= ctxt.fence_len && raw_line[0] == ctxt.fence_char)
            {
                uint32_t cnt = count_repeat(raw_line, line_end, ctxt.fence_char);
                if (cnt >= ctxt.fence_len)
                {
                    ctxt.in_fenced_code = false;
                    import_md_end_paragraph(ctxt);
                    line = next_line;
                    continue;
                }
            }

            // Inside code block: emit as monospace, no inline parsing.
            MCFieldParagraphStyle para;
            memset(&para, 0, sizeof(para));
            MCFieldCharacterStyle cs;
            memset(&cs, 0, sizeof(cs));
            cs.has_text_font = true;
            { MCAutoStringRef t_font; /* UNCHECKED */ MCStringCreateWithCString("Courier", &t_font); /* UNCHECKED */ MCNameCreate(*t_font, cs.text_font); }
            import_md_paragraph(ctxt, raw_line, raw_line_len, &para, &cs);
            MCValueRelease(cs.text_font);
            line = next_line;
            continue;
        }

        // ── Opening fence ────────────────────────────────────────────────────
        if (trimmed_len >= 3 && (raw_line[0] == '`' || raw_line[0] == '~'))
        {
            char fc = raw_line[0];
            uint32_t fc_len = count_repeat(raw_line, line_end, fc);
            if (fc_len >= 3)
            {
                ctxt.in_fenced_code = true;
                ctxt.fence_char     = fc;
                ctxt.fence_len      = fc_len;
                line = next_line;
                continue;
            }
        }

        // ── Blank line ───────────────────────────────────────────────────────
        if (trimmed_len == 0)
        {
            if (!ctxt.need_paragraph)
                import_md_end_paragraph(ctxt);
            line = next_line;
            continue;
        }

        const char *p = raw_line;

        // ── Table: a row with pipes followed by a delimiter row ──────────────
        if (next_line < end && md_row_has_pipe(raw_line, trimmed_len))
        {
            const char *dl_end = next_line;
            while (dl_end < end && *dl_end != '\n' && *dl_end != '\r') dl_end++;
            uint32_t dl_len = rtrim(next_line, (uint32_t)(dl_end - next_line));

            intenum_t t_aligns[MD_TABLE_MAX_COLUMNS];
            uint32_t t_columns = md_parse_delimiter_row(next_line, dl_len, t_aligns);
            if (t_columns != 0 &&
                t_columns == md_split_row(raw_line, trimmed_len, nil, 0))
            {
                line = import_md_table(ctxt, raw_line, end, t_columns, t_aligns);
                continue;
            }
        }

        // ── ATX heading: # through ###### ────────────────────────────────────
        if (p[0] == '#')
        {
            uint32_t level = count_repeat(p, line_end, '#');
            if (level <= 6 && (uint32_t)(line_end - p) > level && p[level] == ' ')
            {
                const char *content     = p + level + 1;
                uint32_t    content_len = trimmed_len - level - 1;
                // Strip trailing # markers.
                while (content_len > 0 && content[content_len - 1] == '#') content_len--;
                content_len = rtrim(content, content_len);

                MCFieldParagraphStyle para;
                memset(&para, 0, sizeof(para));

                MCFieldCharacterStyle cs;
                memset(&cs, 0, sizeof(cs));
                cs.has_text_style = true;
                cs.text_style     = FA_BOLD;
                if (level == 5) cs.text_style |= FA_ITALIC;
                cs.has_text_size  = true;
                cs.text_size      = s_md_heading_sizes[level - 1];

                import_md_paragraph(ctxt, content, content_len, &para, &cs);
                line = next_line;
                continue;
            }
        }

        // ── Blockquote: > ────────────────────────────────────────────────────
        if (p[0] == '>')
        {
            const char *content = p + 1;
            if (content < line_end && *content == ' ') content++;
            uint32_t content_len = (uint32_t)(line_end - content);

            MCFieldParagraphStyle para;
            memset(&para, 0, sizeof(para));
            para.has_left_indent = true;
            para.left_indent     = 30;

            import_md_paragraph(ctxt, content, content_len, &para, nil);
            line = next_line;
            continue;
        }

        // ── Unordered list: -, *, + ──────────────────────────────────────────
        if ((p[0] == '-' || p[0] == '*' || p[0] == '+') &&
            (uint32_t)(line_end - p) > 1 && p[1] == ' ')
        {
            // Distinguish from horizontal rules (--- etc.)
            bool is_hr = false;
            if (p[0] == '-' || p[0] == '*')
            {
                uint32_t hr_count = 0;
                bool only_delim = true;
                for (const char *q = p; q < line_end; q++)
                {
                    if (*q == p[0]) hr_count++;
                    else if (*q != ' ') { only_delim = false; break; }
                }
                if (only_delim && hr_count >= 3 && p[1] != ' ') is_hr = true;
            }

            if (!is_hr)
            {
                const char *content     = p + 2;
                uint32_t    content_len = (uint32_t)(line_end - content);

                MCFieldParagraphStyle para;
                memset(&para, 0, sizeof(para));
                para.has_list_style = true;
                para.list_style     = kMCParagraphListStyleDisc;
                para.list_depth     = 0;

                import_md_paragraph(ctxt, content, content_len, &para, nil);
                line = next_line;
                continue;
            }
        }

        // ── Ordered list: N. ─────────────────────────────────────────────────
        if (p[0] >= '1' && p[0] <= '9')
        {
            const char *np = p;
            while (np < line_end && *np >= '0' && *np <= '9') np++;
            if (np < line_end && *np == '.' && np + 1 < line_end && np[1] == ' ')
            {
                uint32_t idx = (uint32_t)strtoul(p, nil, 10);
                const char *content     = np + 2;
                uint32_t    content_len = (uint32_t)(line_end - content);

                MCFieldParagraphStyle para;
                memset(&para, 0, sizeof(para));
                para.has_list_style = true;
                para.list_style     = kMCParagraphListStyleNumeric;
                para.list_depth     = 0;
                para.has_list_index = true;
                para.list_index     = (uint16_t)idx;

                import_md_paragraph(ctxt, content, content_len, &para, nil);
                line = next_line;
                continue;
            }
        }

        // ── Indented code block (4 spaces or 1 tab) ──────────────────────────
        if ((raw_line_len >= 4 && p[0] == ' ' && p[1] == ' ' && p[2] == ' ' && p[3] == ' ') ||
            (raw_line_len >= 1 && p[0] == '\t'))
        {
            const char *content     = (p[0] == '\t') ? p + 1 : p + 4;
            uint32_t    content_len = (uint32_t)(line_end - content);

            MCFieldParagraphStyle para;
            memset(&para, 0, sizeof(para));
            MCFieldCharacterStyle cs;
            memset(&cs, 0, sizeof(cs));
            cs.has_text_font = true;
            { MCAutoStringRef t_font; /* UNCHECKED */ MCStringCreateWithCString("Courier", &t_font); /* UNCHECKED */ MCNameCreate(*t_font, cs.text_font); }
            import_md_paragraph(ctxt, content, content_len, &para, &cs);
            MCValueRelease(cs.text_font);
            line = next_line;
            continue;
        }

        // ── Horizontal rule: ---, ***, ___ ───────────────────────────────────
        {
            char hc = p[0];
            if (trimmed_len >= 3 && (hc == '-' || hc == '*' || hc == '_'))
            {
                uint32_t hr_count = 0;
                bool only_hr = true;
                for (const char *q = p; q < p + trimmed_len; q++)
                {
                    if (*q == hc) hr_count++;
                    else if (*q != ' ') { only_hr = false; break; }
                }
                if (only_hr && hr_count >= 3)
                {
                    // Emit an empty paragraph as a visual separator.
                    MCFieldParagraphStyle para;
                    memset(&para, 0, sizeof(para));
                    import_md_begin_paragraph(ctxt, &para, nil);
                    import_md_end_paragraph(ctxt);
                    line = next_line;
                    continue;
                }
            }
        }

        // ── Setext heading: underline with == or -- ───────────────────────────
        // Peek at the next line to detect "text\n====" or "text\n----".
        if (next_line < end)
        {
            const char *ul     = next_line;
            const char *ul_end = ul;
            while (ul_end < end && *ul_end != '\n' && *ul_end != '\r') ul_end++;
            uint32_t ul_len = rtrim(ul, (uint32_t)(ul_end - ul));

            if (ul_len >= 1 && (ul[0] == '=' || ul[0] == '-'))
            {
                bool all_same = true;
                char uc = ul[0];
                for (uint32_t i = 0; i < ul_len; i++)
                    if (ul[i] != uc) { all_same = false; break; }

                if (all_same)
                {
                    uint32_t level = (uc == '=') ? 1 : 2;

                    MCFieldParagraphStyle para;
                    memset(&para, 0, sizeof(para));

                    MCFieldCharacterStyle cs;
                    memset(&cs, 0, sizeof(cs));
                    cs.has_text_style = true;
                    cs.text_style     = FA_BOLD;
                    cs.has_text_size  = true;
                    cs.text_size      = s_md_heading_sizes[level - 1];

                    import_md_paragraph(ctxt, p, trimmed_len, &para, &cs);

                    // Advance past the underline line too.
                    const char *after_ul = ul_end;
                    if (after_ul < end && *after_ul == '\r') after_ul++;
                    if (after_ul < end && *after_ul == '\n') after_ul++;
                    line = after_ul;
                    continue;
                }
            }
        }

        // ── Regular paragraph ─────────────────────────────────────────────────
        // Each source line becomes its own field paragraph.  Blank lines are
        // already handled above (they set need_paragraph = true, which is a
        // no-op if it's already true after the previous line ended).
        {
            if (ctxt.need_paragraph)
            {
                MCFieldParagraphStyle para;
                memset(&para, 0, sizeof(para));
                ctxt.para_style     = para;
                ctxt.has_para_style = false;
                memset(&ctxt.char_style, 0, sizeof(ctxt.char_style));
            }

            MCFieldCharacterStyle base;
            memset(&base, 0, sizeof(base));
            import_md_inline(ctxt, p, trimmed_len, base);
            import_md_end_paragraph(ctxt);
        }

        line = next_line;
    }

    // Flush any trailing content.
    if (!ctxt.need_paragraph)
        import_md_end_paragraph(ctxt);

    // Guarantee at least one paragraph.
    if (ctxt.paragraphs == nil)
    {
        MCFieldParagraphStyle para;
        memset(&para, 0, sizeof(para));
        importparagraph(ctxt.paragraphs, &para);
    }

    MCMemoryDeleteArray(ctxt.bytes, ctxt.byte_capacity);
    return ctxt.paragraphs;
}

////////////////////////////////////////////////////////////////////////////////
// EXPORTER
////////////////////////////////////////////////////////////////////////////////

struct export_md_t
{
    MCStringRef m_text;         // output buffer
    uint32_t    ordered_index;  // running counter for ordered list items
    bool        at_line_start;  // whether we are at the start of a line
    bool        is_first_para;  // whether this is the first paragraph emitted

    // Inline state — which markers are currently open.
    bool bold_open;
    bool italic_open;
    bool code_open;

    // Table state. A paragraph with its own vGrid is a table row; the first of
    // a run of them (or the first with different tab stops) is the header.
    bool      in_row;       // the current paragraph is a table row
    bool      in_header;    // ... and it is the header row
    bool      prev_was_row; // the previous paragraph was a table row
    uint32_t  cell_count;   // cells emitted so far in the current row
    uint16_t  row_tabs[MD_TABLE_MAX_COLUMNS + 1];
    uint32_t  row_tab_count;
    intenum_t row_aligns[MD_TABLE_MAX_COLUMNS];
    uint32_t  row_align_count;
};

// Append a C-string literal to the output.
static void export_md_append(export_md_t& ctxt, const char *p_cstr)
{
    /* UNCHECKED */ MCStringAppendFormat(ctxt.m_text, "%s", p_cstr);
}

// Emit a substring of the field text, escaping Markdown special characters.
static void export_md_emit_text(export_md_t& ctxt,
                                 MCStringRef p_text, MCRange p_range,
                                 bool p_in_code)
{
    for (uindex_t i = p_range.offset; i < p_range.offset + p_range.length; i++)
    {
        unichar_t ch = MCStringGetCharAtIndex(p_text, i);

        if (!p_in_code)
        {
            // Escape characters that would be interpreted as Markdown syntax.
            switch (ch)
            {
                case '\\': case '*': case '_': case '`':
                case '[':  case ']': case '(':  case ')':
                    /* UNCHECKED */ MCStringAppendFormat(ctxt.m_text, "\\%c", (char)ch);
                    continue;
                case '|':
                    if (ctxt.in_row)
                    {
                        export_md_append(ctxt, "\\|");
                        continue;
                    }
                    break;
                default:
                    break;
            }
        }

        /* UNCHECKED */ MCStringAppendChar(ctxt.m_text, ch);
    }
}

// Simpler emit that appends the substring directly (for code spans where we
// already decided no escaping is needed inside backticks).
static void export_md_emit_code_text(export_md_t& ctxt,
                                      MCStringRef p_text, MCRange p_range)
{
    if (ctxt.in_row)
    {
        // A pipe would end the cell, even inside a code span.
        for (uindex_t i = p_range.offset; i < p_range.offset + p_range.length; i++)
        {
            unichar_t ch = MCStringGetCharAtIndex(p_text, i);
            if (ch == '|')
                export_md_append(ctxt, "\\|");
            else
                /* UNCHECKED */ MCStringAppendChar(ctxt.m_text, ch);
        }
        return;
    }

    MCAutoStringRef t_sub;
    if (MCStringCopySubstring(p_text, p_range, &t_sub))
        /* UNCHECKED */ MCStringAppend(ctxt.m_text, *t_sub);
}

// Close any open inline markers.
static void export_md_close_inline(export_md_t& ctxt)
{
    if (ctxt.code_open)   { export_md_append(ctxt, "`");  ctxt.code_open   = false; }
    if (ctxt.bold_open && ctxt.italic_open)
    {
        export_md_append(ctxt, "***");
        ctxt.bold_open = ctxt.italic_open = false;
    }
    else
    {
        if (ctxt.bold_open)   { export_md_append(ctxt, "**"); ctxt.bold_open   = false; }
        if (ctxt.italic_open) { export_md_append(ctxt, "*");  ctxt.italic_open = false; }
    }
}

// Emit one styled run of text (p_style is nil for an unstyled run).
static void export_md_emit_run(export_md_t& ctxt, const MCFieldCharacterStyle *p_style,
                               MCStringRef p_text, MCRange p_range)
{
    if (p_style == nil)
    {
        // Plain run — emit text directly (no inline markers needed).
        export_md_close_inline(ctxt);
        export_md_emit_text(ctxt, p_text, p_range, false);
        return;
    }

    const MCFieldCharacterStyle& cs = *p_style;

    bool want_bold   = cs.has_text_style && (cs.text_style & FA_WEIGHT) == (FA_BOLD & FA_WEIGHT);
    bool want_italic = cs.has_text_style && (cs.text_style & (FA_ITALIC | FA_OBLIQUE)) != 0;
    bool want_code   = cs.has_text_font  && MCNameIsEqualToCaseless(cs.text_font, MCNAME("Courier"));
    bool want_link   = cs.has_link_text;

    // The cells of a header row are bold by position, not by markup.
    if (ctxt.in_header)
        want_bold = false;

    // Heading detection: emit the ATX prefix before the first run of a
    // paragraph when the font size matches a heading size and style is bold.
    if (ctxt.at_line_start && cs.has_text_size && want_bold)
    {
        uint32_t level = md_size_to_heading_level(cs.text_size);
        if (level > 0)
        {
            for (uint32_t i = 0; i < level; i++)
                MCStringAppendChar(ctxt.m_text, '#');
            MCStringAppendChar(ctxt.m_text, ' ');
            // Headings don't get bold markers — the # prefix conveys it.
            want_bold = false;
        }
    }
    ctxt.at_line_start = false;

    if (want_link)
    {
        // Links wrap the entire run: [text](url)
        export_md_close_inline(ctxt);
        export_md_append(ctxt, "[");
        export_md_emit_text(ctxt, p_text, p_range, false);
        export_md_append(ctxt, "](");
        /* UNCHECKED */ MCStringAppend(ctxt.m_text, cs.link_text);
        export_md_append(ctxt, ")");
        return;
    }

    if (want_code)
    {
        export_md_close_inline(ctxt);
        export_md_append(ctxt, "`");
        export_md_emit_code_text(ctxt, p_text, p_range);
        export_md_append(ctxt, "`");
        return;
    }

    // Open/close bold and italic markers as needed.
    bool need_change = (want_bold != ctxt.bold_open || want_italic != ctxt.italic_open);
    if (need_change)
    {
        export_md_close_inline(ctxt);
        if (want_bold && want_italic) { export_md_append(ctxt, "***"); ctxt.bold_open = ctxt.italic_open = true; }
        else if (want_bold)           { export_md_append(ctxt, "**");  ctxt.bold_open   = true; }
        else if (want_italic)         { export_md_append(ctxt, "*");   ctxt.italic_open = true; }
    }

    export_md_emit_text(ctxt, p_text, p_range, false);
}

static bool export_md_emit_paragraphs(void *p_context,
                                       MCFieldExportEventType p_event,
                                       const MCFieldExportEventData& p_data)
{
    export_md_t& ctxt = *(export_md_t *)p_context;

    if (p_event == kMCFieldExportEventBeginParagraph)
    {
        // A paragraph with its own vGrid is a table row. It continues the
        // table of the previous paragraph if that was a row with the same
        // tab stops; otherwise it is the header row of a new table.
        bool t_is_row = p_data.has_paragraph_style &&
                        p_data.paragraph_style.has_vgrid && p_data.paragraph_style.vgrid &&
                        !p_data.paragraph_style.has_list_style;
        bool t_continues = false;
        if (t_is_row)
        {
            const MCFieldParagraphStyle& t_ps = p_data.paragraph_style;
            uint32_t t_tab_count = t_ps.has_tabs ? MCMin((uint32_t)t_ps.tab_count, (uint32_t)MD_TABLE_MAX_COLUMNS + 1) : 0;
            t_continues = ctxt.prev_was_row && t_tab_count == ctxt.row_tab_count &&
                          (t_tab_count == 0 ||
                           memcmp(t_ps.tabs, ctxt.row_tabs, t_tab_count * sizeof(uint16_t)) == 0);
            if (!t_continues)
            {
                ctxt.row_tab_count = t_tab_count;
                if (t_tab_count != 0)
                    memcpy(ctxt.row_tabs, t_ps.tabs, t_tab_count * sizeof(uint16_t));
                ctxt.row_align_count = t_ps.has_tab_alignments ? MCMin((uint32_t)t_ps.tab_alignment_count, (uint32_t)MD_TABLE_MAX_COLUMNS) : 0;
                if (ctxt.row_align_count != 0)
                    memcpy(ctxt.row_aligns, t_ps.tab_alignments, ctxt.row_align_count * sizeof(intenum_t));
            }
        }

        // Separate paragraphs with a blank line (except before the first, and
        // between the rows of a table).
        if (!ctxt.is_first_para && !t_continues)
            export_md_append(ctxt, "\n");
        ctxt.is_first_para  = false;
        ctxt.bold_open      = false;
        ctxt.italic_open    = false;
        ctxt.code_open      = false;
        ctxt.at_line_start  = true;
        ctxt.in_row         = t_is_row;
        ctxt.in_header      = t_is_row && !t_continues;
        ctxt.prev_was_row   = t_is_row;
        ctxt.cell_count     = 0;

        if (t_is_row)
        {
            export_md_append(ctxt, "| ");
            ctxt.cell_count = 1;
            ctxt.ordered_index = 0;
            ctxt.at_line_start = false;
            return true;
        }

        if (!p_data.has_paragraph_style)
            return true;

        const MCFieldParagraphStyle& ps = p_data.paragraph_style;

        // List items.
        if (ps.has_list_style)
        {
            if (ps.list_style == kMCParagraphListStyleSkip)
                return true; // continuation paragraph inside a list — no prefix
            if (ps.list_style == kMCParagraphListStyleNumeric ||
                ps.list_style == kMCParagraphListStyleLowerCase ||
                ps.list_style == kMCParagraphListStyleUpperCase ||
                ps.list_style == kMCParagraphListStyleLowerRoman ||
                ps.list_style == kMCParagraphListStyleUpperRoman)
            {
                uint32_t idx = ps.has_list_index ? ps.list_index : ++ctxt.ordered_index;
                /* UNCHECKED */ MCStringAppendFormat(ctxt.m_text, "%u. ", idx);
            }
            else // disc, circle, square → unordered
            {
                export_md_append(ctxt, "- ");
                ctxt.ordered_index = 0;
            }
            ctxt.at_line_start = false;
            return true;
        }

        ctxt.ordered_index = 0;

        // Blockquote heuristic: paragraph with a left indent.
        if (ps.has_left_indent && ps.left_indent > 0)
        {
            export_md_append(ctxt, "> ");
            ctxt.at_line_start = false;
        }
    }
    else if (p_event == kMCFieldExportEventEndParagraph)
    {
        export_md_close_inline(ctxt);
        if (ctxt.in_row)
        {
            export_md_append(ctxt, " |\n");
            if (ctxt.in_header)
            {
                // The delimiter row, carrying the column alignments.
                export_md_append(ctxt, "|");
                for (uint32_t i = 0; i < ctxt.cell_count; i++)
                {
                    intenum_t t_align = i < ctxt.row_align_count ? ctxt.row_aligns[i] : kMCParagraphTextAlignLeft;
                    if (t_align == kMCParagraphTextAlignCenter)
                        export_md_append(ctxt, " :---: |");
                    else if (t_align == kMCParagraphTextAlignRight)
                        export_md_append(ctxt, " ---: |");
                    else
                        export_md_append(ctxt, " --- |");
                }
                export_md_append(ctxt, "\n");
            }
        }
        else
            export_md_append(ctxt, "\n");
        ctxt.at_line_start = true;
    }
    else if (p_event == kMCFieldExportEventNativeRun ||
             p_event == kMCFieldExportEventUnicodeRun)
    {
        const MCFieldCharacterStyle *t_style = p_data.has_character_style ? &p_data.character_style : nil;

        if (!ctxt.in_row)
        {
            export_md_emit_run(ctxt, t_style, p_data.m_text, p_data.m_range);
            return true;
        }

        // In a table row each tab ends a cell. Inline markers are closed at
        // the cell boundary so that none spans two cells.
        uindex_t t_piece = p_data.m_range.offset;
        uindex_t t_end = p_data.m_range.offset + p_data.m_range.length;
        for (uindex_t i = t_piece; i <= t_end; i++)
        {
            if (i < t_end && MCStringGetCharAtIndex(p_data.m_text, i) != '\t')
                continue;
            if (i > t_piece)
                export_md_emit_run(ctxt, t_style, p_data.m_text, MCRangeMake(t_piece, i - t_piece));
            if (i < t_end)
            {
                export_md_close_inline(ctxt);
                export_md_append(ctxt, " | ");
                ctxt.cell_count++;
            }
            t_piece = i + 1;
        }
    }

    return true;
}

bool MCField::exportasmarkdowntext(uint32_t p_part_id,
                                    int32_t p_start, int32_t p_finish,
                                    MCStringRef& r_text)
{
    return exportasmarkdowntext(resolveparagraphs(p_part_id), p_start, p_finish, r_text);
}

bool MCField::exportasmarkdowntext(MCParagraph *p_paragraphs,
                                    int32_t p_start, int32_t p_finish,
                                    MCStringRef& r_text)
{
    export_md_t ctxt;
    memset(&ctxt, 0, sizeof(export_md_t));
    /* UNCHECKED */ MCStringCreateMutable(0, ctxt.m_text);
    ctxt.is_first_para = true;

    uint32_t t_flags = kMCFieldExportParagraphs | kMCFieldExportRuns |
                       kMCFieldExportParagraphStyles | kMCFieldExportCharacterStyles;

    doexport(t_flags, p_paragraphs, p_start, p_finish,
             export_md_emit_paragraphs, &ctxt);

    r_text = ctxt.m_text; // transfer ownership
    return true;
}

////////////////////////////////////////////////////////////////////////////////
// LIVE MARKDOWN
//
// When the liveMarkdown of a field is true its text is Markdown source, and the
// styling is derived from that text each time a paragraph is laid out: the
// paragraph's blocks are rebuilt, one per run of equal style. The markup itself
// (the '#', '**', '`' and so on) goes into blocks flagged as markup. Such a
// block is hidden - laid out with no width and not drawn - unless the caret is
// inside the element it belongs to, in which case it is shown in grey.
//
// An inline element (emphasis, a code span, a link, an escape) is revealed
// while the caret is anywhere from just before its opening markup to just
// after its closing markup. The markup of a heading, a rule, a code fence or a
// table's delimiter row is revealed while the caret is in the paragraph.
//
// Three things need more than one paragraph: fenced code (each paragraph
// records whether a fence is open after it), tables (a header row is a row
// with pipes followed by a delimiter row; the rows share column widths) and
// the styling these give their neighbours. When restyling a paragraph changes
// what its neighbours should look like they are marked for layout and the
// field is told to lay out again (MCField::mdcascade).
//
// A table row keeps its text ("| a | b |"). The pipes, with the spaces around
// them, become blocks with an explicit width, sized so that each cell starts
// at its column; the grid is drawn by MCParagraph::mddraw.
////////////////////////////////////////////////////////////////////////////////

#include "MCBlock.h"
#include "line.h"
#include "context.h"

enum
{
    kMDLiveBold   = 1 << 0,
    kMDLiveItalic = 1 << 1,
    kMDLiveCode   = 1 << 2,
    kMDLiveLink   = 1 << 3,
    kMDLiveMarkup = 1 << 4,     // markup: drawn grey when it is showing
    kMDLiveHidden = 1 << 5,     // ... and not showing at the moment
    kMDLiveBullet = 1 << 6,     // drawn as a bullet
    kMDLiveSpacer = 1 << 7,     // a table cell boundary
    kMDLiveAlt    = 1 << 8,     // keeps adjacent cell boundaries apart
};

enum
{
    kMDKindNormal,
    kMDKindRule,
    kMDKindCode,
    kMDKindFence,
    kMDKindTableHeader,
    kMDKindTableDelimiter,
    kMDKindTableRow,
    kMDKindSetext,          // a heading with a line of = or - under it
    kMDKindSetextUnderline,
    kMDKindQuote,
};

// The colour markup and table lines are drawn in: a mid grey that reads on
// both light and dark backgrounds.
#define MD_LIVE_MARKUP_COLOR 0x8E8E93
#define MD_LIVE_CELL_PADDING 6
#define MD_LIVE_MIN_CELL_WIDTH 12
#define MD_LIVE_ROW_PADDING 4
#define MD_LIVE_BULLET 0x2022
// How much (of 255) of the markup grey goes into the tint behind code, on a
// light and on a dark field.
#define MD_LIVE_CODE_TINT_LIGHT 34
#define MD_LIVE_CODE_TINT_DARK 80
// The font code is shown in.
#if defined(_WINDOWS)
#define MD_LIVE_CODE_FONT "Courier New"
#elif defined(_LINUX)
#define MD_LIVE_CODE_FONT "monospace"
#else
#define MD_LIVE_CODE_FONT "Courier"
#endif
// How far list items and blockquotes are indented.
#define MD_LIVE_LIST_INDENT 18
#define MD_LIVE_QUOTE_INDENT 18

struct MCParagraphMdTable
{
    uint32_t  columns;
    intenum_t aligns[MD_TABLE_MAX_COLUMNS];
    // The width of the content of each cell of this row, as last laid out.
    coord_t   cell_widths[MD_TABLE_MAX_COLUMNS];
    // The left edge of each column, and the right edge of the last.
    coord_t   edges[MD_TABLE_MAX_COLUMNS + 1];
};

struct md_live_t
{
    // In.
    MCStringRef text;
    findex_t    length;
    findex_t    caret;          // index of the caret in this paragraph, or -1
    // The caret is in the fenced code block that this paragraph would open
    // (in a paragraph after it) or close (in a paragraph before it).
    bool        caret_below;
    bool        caret_above;
    bool        prev_focused;   // the caret is in the paragraph before
    bool        table_focused;  // the caret is in another row of the table
                                // this paragraph would belong to
    bool        in_fence;       // a code fence is open before this paragraph
    unichar_t   fence_char;
    uint32_t    fence_length;
    uint32_t    prev_kind;
    MCParagraphMdTable *prev_table;
    MCStringRef next_text;      // nil if this is the last paragraph

    // Out.
    uint16_t   *styles;         // one set of kMDLive flags per character
    uint32_t    heading;        // heading level (1-6), or 0
    uint32_t    kind;
    bool        tiny;           // collapse the paragraph to almost no height
    bool        fence_after;
    bool        delimiter_shape;
    uint8_t     setext_shape;   // 1 if the text is a run of '=', 2 if of '-'
    // The indent of the paragraph, and where its content starts: wrapped
    // lines line up with that (a hanging indent as wide as the marker).
    int32_t     indent;
    findex_t    hang_end;
    uint32_t    columns;
    intenum_t   aligns[MD_TABLE_MAX_COLUMNS];
    // Table rows: the content of each cell, and whether the row starts with a
    // pipe (so that the first cell has a boundary block before it).
    uint32_t    cell_count;
    findex_t    cell_start[MD_TABLE_MAX_COLUMNS];
    findex_t    cell_end[MD_TABLE_MAX_COLUMNS];
    bool        leading_pipe;
    bool        in_row;
    bool        raw_table;      // a table row shown as its source
};

static inline unichar_t md_live_char(md_live_t& ctxt, findex_t p_index)
{
    return MCStringGetCharAtIndex(ctxt.text, p_index);
}

static inline bool md_live_is_space(unichar_t p_char)
{
    return p_char == ' ' || p_char == '\t' || p_char == 0x0B || p_char == 0xA0;
}

static inline bool md_live_is_alnum(unichar_t p_char)
{
    return (p_char >= '0' && p_char <= '9') || (p_char >= 'a' && p_char <= 'z') ||
           (p_char >= 'A' && p_char <= 'Z') || p_char >= 128;
}

static findex_t md_live_count(md_live_t& ctxt, findex_t p_from, findex_t p_to, unichar_t p_char)
{
    findex_t t_count = 0;
    while (p_from + t_count < p_to && md_live_char(ctxt, p_from + t_count) == p_char)
        t_count++;
    return t_count;
}

// Flag [p_from, p_to) as markup of an element that spans [p_start, p_end].
// The markup is hidden unless the caret is within the element or at either
// end of it.
static void md_live_markup(md_live_t& ctxt, findex_t p_from, findex_t p_to,
                           findex_t p_start, findex_t p_end)
{
    bool t_hidden = !(ctxt.caret >= p_start && ctxt.caret <= p_end);
    for (findex_t i = p_from; i < p_to; i++)
        ctxt.styles[i] = kMDLiveMarkup | (t_hidden ? kMDLiveHidden : 0);
}

// Flag [p_from, p_to) as markup that is always shown.
static void md_live_dim(md_live_t& ctxt, findex_t p_from, findex_t p_to)
{
    for (findex_t i = p_from; i < p_to; i++)
        ctxt.styles[i] = kMDLiveMarkup;
}

static void md_live_fill(md_live_t& ctxt, findex_t p_from, findex_t p_to, uint16_t p_style)
{
    for (findex_t i = p_from; i < p_to; i++)
        ctxt.styles[i] = p_style;
}

// Find the run of p_length p_chars that closes an emphasis span whose content
// starts at p_from. Returns -1 if there is none.
static findex_t md_live_find_closer(md_live_t& ctxt, findex_t p_from, findex_t p_to,
                                    unichar_t p_char, findex_t p_length)
{
    findex_t t_fallback = -1;
    findex_t q = p_from;
    while (q < p_to)
    {
        unichar_t t_char = md_live_char(ctxt, q);
        if (t_char == '\\')
        {
            q += 2;
            continue;
        }
        if (t_char != p_char)
        {
            q++;
            continue;
        }

        findex_t t_run = md_live_count(ctxt, q, p_to, p_char);

        // The content must not be empty or end in a space, and an underscore
        // inside a word (snake_case) closes nothing.
        bool t_ok = q > p_from && !md_live_is_space(md_live_char(ctxt, q - 1));
        if (t_ok && p_char == '_' && q + t_run < ctxt.length &&
            md_live_is_alnum(md_live_char(ctxt, q + t_run)))
            t_ok = false;

        if (t_ok)
        {
            if (t_run == p_length)
                return q;
            if (t_run > p_length && t_fallback < 0)
                t_fallback = q;
        }
        q += t_run;
    }
    return t_fallback;
}

static bool md_live_is_escapable(unichar_t p_char)
{
    switch (p_char)
    {
        case '*': case '_': case '`': case '\\': case '[': case ']':
        case '(': case ')': case '#': case '+':  case '-': case '.':
        case '!': case '{': case '}': case '<':  case '>': case '~':
        case '|':
            return true;
        default:
            return false;
    }
}

static void md_live_inline(md_live_t& ctxt, findex_t p_from, findex_t p_to, uint16_t p_base)
{
    findex_t i = p_from;
    while (i < p_to)
    {
        unichar_t t_char = md_live_char(ctxt, i);

        // Backslash escape: the backslash is the markup.
        if (t_char == '\\' && i + 1 < p_to && md_live_is_escapable(md_live_char(ctxt, i + 1)))
        {
            md_live_markup(ctxt, i, i + 1, i, i + 2);
            ctxt.styles[i + 1] = p_base;
            i += 2;
            continue;
        }

        // Code span.
        if (t_char == '`')
        {
            findex_t t_ticks = md_live_count(ctxt, i, p_to, '`');
            findex_t t_close = -1;
            for (findex_t q = i + t_ticks; q < p_to; )
            {
                if (md_live_char(ctxt, q) != '`')
                {
                    q++;
                    continue;
                }
                findex_t t_run = md_live_count(ctxt, q, p_to, '`');
                if (t_run == t_ticks)
                {
                    t_close = q;
                    break;
                }
                q += t_run;
            }

            if (t_close > i + t_ticks)
            {
                findex_t t_end = t_close + t_ticks;
                md_live_markup(ctxt, i, i + t_ticks, i, t_end);
                for (findex_t j = i + t_ticks; j < t_close; j++)
                {
                    // In a table row a pipe is escaped even inside a code span.
                    if (ctxt.in_row && md_live_char(ctxt, j) == '\\' &&
                        j + 1 < t_close && md_live_char(ctxt, j + 1) == '|')
                        md_live_markup(ctxt, j, j + 1, i, t_end);
                    else
                        ctxt.styles[j] = p_base | kMDLiveCode;
                }
                md_live_markup(ctxt, t_close, t_end, i, t_end);
                // The backticks are part of the span: they share its tint.
                for (findex_t j = i; j < i + t_ticks; j++)
                    ctxt.styles[j] |= kMDLiveCode;
                for (findex_t j = t_close; j < t_end; j++)
                    ctxt.styles[j] |= kMDLiveCode;
                i = t_end;
                continue;
            }

            md_live_fill(ctxt, i, i + t_ticks, p_base);
            i += t_ticks;
            continue;
        }

        // Emphasis.
        if (t_char == '*' || t_char == '_')
        {
            findex_t t_run = md_live_count(ctxt, i, p_to, t_char);
            bool t_matched = false;

            // The opening run must be followed by text, and an underscore
            // inside a word opens nothing.
            bool t_can_open = t_run <= 3 && i + t_run < p_to &&
                              !md_live_is_space(md_live_char(ctxt, i + t_run));
            if (t_can_open && t_char == '_' && i > 0 && md_live_is_alnum(md_live_char(ctxt, i - 1)))
                t_can_open = false;

            for (findex_t t_try = t_run; t_can_open && t_try >= 1 && !t_matched; t_try--)
            {
                findex_t t_close = md_live_find_closer(ctxt, i + t_try, p_to, t_char, t_try);
                if (t_close < 0)
                    continue;

                uint16_t t_style = p_base;
                if (t_try >= 2) t_style |= kMDLiveBold;
                if (t_try != 2) t_style |= kMDLiveItalic;

                findex_t t_end = t_close + t_try;
                md_live_markup(ctxt, i, i + t_try, i, t_end);
                md_live_inline(ctxt, i + t_try, t_close, t_style);
                md_live_markup(ctxt, t_close, t_end, i, t_end);
                i = t_end;
                t_matched = true;
            }

            if (!t_matched)
            {
                md_live_fill(ctxt, i, i + t_run, p_base);
                i += t_run;
            }
            continue;
        }

        // Link: [text](url)
        if (t_char == '[')
        {
            findex_t t_text_end = i + 1;
            while (t_text_end < p_to && md_live_char(ctxt, t_text_end) != ']')
                t_text_end++;
            if (t_text_end + 1 < p_to && md_live_char(ctxt, t_text_end + 1) == '(')
            {
                findex_t t_url_end = t_text_end + 2;
                while (t_url_end < p_to && md_live_char(ctxt, t_url_end) != ')')
                    t_url_end++;
                if (t_url_end < p_to)
                {
                    findex_t t_end = t_url_end + 1;
                    md_live_markup(ctxt, i, i + 1, i, t_end);
                    md_live_inline(ctxt, i + 1, t_text_end, p_base | kMDLiveLink);
                    md_live_markup(ctxt, t_text_end, t_end, i, t_end);
                    i = t_end;
                    continue;
                }
            }
            ctxt.styles[i++] = p_base;
            continue;
        }

        ctxt.styles[i++] = p_base;
    }
}

////////////////////////////////////////////////////////////////////////////////
// Live tables

// True if the character at p_index of p_text is an unescaped pipe.
static bool md_live_is_pipe(MCStringRef p_text, findex_t p_index)
{
    if (MCStringGetCharAtIndex(p_text, p_index) != '|')
        return false;
    uint32_t t_slashes = 0;
    while (p_index > 0 && MCStringGetCharAtIndex(p_text, p_index - 1) == '\\')
    {
        t_slashes++;
        p_index--;
    }
    return (t_slashes & 1) == 0;
}

// Split a row into the ranges of its cells' content (trimmed). Returns the
// number of cells, 0 if the text holds no pipe. At most MD_TABLE_MAX_COLUMNS
// cells are stored.
static uint32_t md_live_split_row(MCStringRef p_text, findex_t *r_starts, findex_t *r_ends,
                                  bool *r_leading_pipe)
{
    findex_t n = (findex_t)MCStringGetLength(p_text);
    findex_t t_from = 0, t_to = n;
    while (t_from < t_to && md_live_is_space(MCStringGetCharAtIndex(p_text, t_from))) t_from++;
    while (t_to > t_from && md_live_is_space(MCStringGetCharAtIndex(p_text, t_to - 1))) t_to--;

    bool t_any = false;
    for (findex_t i = t_from; i < t_to && !t_any; i++)
        t_any = md_live_is_pipe(p_text, i);
    if (!t_any)
        return 0;

    bool t_leading = md_live_is_pipe(p_text, t_from);
    if (r_leading_pipe != nil)
        *r_leading_pipe = t_leading;
    if (t_leading)
        t_from++;
    if (t_to > t_from && md_live_is_pipe(p_text, t_to - 1))
        t_to--;

    uint32_t t_count = 0;
    findex_t t_cell = t_from;
    for (findex_t i = t_from; i <= t_to; i++)
    {
        if (i < t_to && !md_live_is_pipe(p_text, i))
            continue;
        findex_t t_start = t_cell, t_end = i;
        while (t_start < t_end && md_live_is_space(MCStringGetCharAtIndex(p_text, t_start))) t_start++;
        while (t_end > t_start && md_live_is_space(MCStringGetCharAtIndex(p_text, t_end - 1))) t_end--;
        if (t_count < MD_TABLE_MAX_COLUMNS)
        {
            if (r_starts != nil) r_starts[t_count] = t_start;
            if (r_ends != nil) r_ends[t_count] = t_end;
        }
        t_count++;
        t_cell = i + 1;
    }
    return t_count;
}

// If p_text is a delimiter row return its column count, else 0.
static uint32_t md_live_delimiter_row(MCStringRef p_text, intenum_t *r_aligns)
{
    findex_t t_starts[MD_TABLE_MAX_COLUMNS], t_ends[MD_TABLE_MAX_COLUMNS];
    uint32_t t_count = md_live_split_row(p_text, t_starts, t_ends, nil);
    if (t_count == 0 || t_count > MD_TABLE_MAX_COLUMNS)
        return 0;
    for (uint32_t i = 0; i < t_count; i++)
    {
        findex_t s = t_starts[i], e = t_ends[i];
        bool t_left = e > s && MCStringGetCharAtIndex(p_text, s) == ':';
        bool t_right = e > s + 1 && MCStringGetCharAtIndex(p_text, e - 1) == ':';
        if (t_left) s++;
        if (t_right) e--;
        if (e <= s)
            return 0;
        for (findex_t j = s; j < e; j++)
            if (MCStringGetCharAtIndex(p_text, j) != '-')
                return 0;
        if (r_aligns != nil)
            r_aligns[i] = (t_left && t_right) ? kMCParagraphTextAlignCenter :
                          t_right ? kMCParagraphTextAlignRight : kMCParagraphTextAlignLeft;
    }
    return t_count;
}

// Style a header or body row: the pipes and the spaces around them become
// cell boundaries, and the cells are parsed as inline text.
static void md_live_table_row(md_live_t& ctxt, uint16_t p_base)
{
    ctxt.cell_count = md_live_split_row(ctxt.text, ctxt.cell_start, ctxt.cell_end, &ctxt.leading_pipe);
    if (ctxt.cell_count > MD_TABLE_MAX_COLUMNS)
        ctxt.cell_count = MD_TABLE_MAX_COLUMNS;

    // Everything outside the cells is a boundary; alternate a flag so that the
    // two boundaries around an empty cell stay separate blocks.
    // While the caret is in the table its rows show as their source, with
    // the pipes as markup.
    ctxt.raw_table = ctxt.caret >= 0 || ctxt.table_focused;
    findex_t t_at = 0;
    uint16_t t_alt = 0;
    ctxt.in_row = true;
    for (uint32_t i = 0; i <= ctxt.cell_count; i++)
    {
        findex_t t_gap_end = i < ctxt.cell_count ? ctxt.cell_start[i] : ctxt.length;
        if (t_gap_end > t_at)
        {
            if (ctxt.raw_table)
                md_live_dim(ctxt, t_at, t_gap_end);
            else
                md_live_fill(ctxt, t_at, t_gap_end, kMDLiveSpacer | t_alt);
            t_alt ^= kMDLiveAlt;
        }
        if (i < ctxt.cell_count)
        {
            md_live_inline(ctxt, ctxt.cell_start[i], ctxt.cell_end[i], p_base);
            t_at = ctxt.cell_end[i];
        }
    }
    ctxt.in_row = false;
}

////////////////////////////////////////////////////////////////////////////////

// If p_text is nothing but two or more '=' return 1, if two or more '-'
// return 2, otherwise 0: the line under a setext heading.
static uint8_t md_live_setext_shape(MCStringRef p_text)
{
    findex_t n = (findex_t)MCStringGetLength(p_text);
    while (n > 0 && md_live_is_space(MCStringGetCharAtIndex(p_text, n - 1)))
        n--;
    if (n < 2)
        return 0;
    unichar_t t_char = MCStringGetCharAtIndex(p_text, 0);
    if (t_char != '=' && t_char != '-')
        return 0;
    for (findex_t i = 1; i < n; i++)
        if (MCStringGetCharAtIndex(p_text, i) != t_char)
            return 0;
    return t_char == '=' ? 1 : 2;
}

// Work out the kind of the paragraph and the style of every character of it.
static void md_live_parse(md_live_t& ctxt)
{
    findex_t n = ctxt.length;
    ctxt.heading = 0;
    ctxt.kind = kMDKindNormal;
    ctxt.tiny = false;
    ctxt.fence_after = false;
    ctxt.delimiter_shape = false;
    ctxt.setext_shape = md_live_setext_shape(ctxt.text);
    ctxt.indent = 0;
    ctxt.hang_end = 0;
    ctxt.columns = 0;
    ctxt.cell_count = 0;
    ctxt.leading_pipe = false;
    ctxt.in_row = false;
    if (n != 0)
        memset(ctxt.styles, 0, n * sizeof(uint16_t));

    // Inside a fenced code block: either the closing fence, or code.
    if (ctxt.in_fence)
    {
        findex_t t_run = md_live_count(ctxt, 0, n, ctxt.fence_char);
        bool t_closing = t_run >= (findex_t)ctxt.fence_length;
        for (findex_t i = t_run; i < n && t_closing; i++)
            if (!md_live_is_space(md_live_char(ctxt, i)))
                t_closing = false;
        if (t_closing)
        {
            ctxt.kind = kMDKindFence;
            if (ctxt.caret < 0 && !ctxt.caret_above)
            {
                md_live_fill(ctxt, 0, n, kMDLiveMarkup | kMDLiveHidden);
                ctxt.tiny = true;
            }
            else
                md_live_dim(ctxt, 0, n);
            return;
        }
        ctxt.kind = kMDKindCode;
        ctxt.fence_after = true;
        md_live_fill(ctxt, 0, n, kMDLiveCode);
        return;
    }

    if (n == 0)
        return;

    // An opening code fence: three or more backticks or tildes.
    unichar_t t_first_char = md_live_char(ctxt, 0);
    if (t_first_char == '`' || t_first_char == '~')
    {
        findex_t t_run = md_live_count(ctxt, 0, n, t_first_char);
        bool t_fence = t_run >= 3;
        // The info string of a backtick fence can't hold a backtick.
        for (findex_t i = t_run; i < n && t_fence && t_first_char == '`'; i++)
            if (md_live_char(ctxt, i) == '`')
                t_fence = false;
        if (t_fence)
        {
            ctxt.kind = kMDKindFence;
            ctxt.fence_after = true;
            ctxt.fence_char = t_first_char;
            ctxt.fence_length = (uint32_t)t_run;
            if (ctxt.caret < 0 && !ctxt.caret_below)
            {
                md_live_fill(ctxt, 0, n, kMDLiveMarkup | kMDLiveHidden);
                ctxt.tiny = true;
            }
            else
                md_live_dim(ctxt, 0, n);
            return;
        }
    }

    // The line under a setext heading: shown while the caret is in it or in
    // the heading.
    if (ctxt.prev_kind == kMDKindSetext && ctxt.setext_shape != 0)
    {
        ctxt.kind = kMDKindSetextUnderline;
        if (ctxt.caret < 0 && !ctxt.prev_focused)
        {
            md_live_fill(ctxt, 0, n, kMDLiveMarkup | kMDLiveHidden);
            ctxt.tiny = true;
        }
        else
            md_live_dim(ctxt, 0, n);
        return;
    }

    // Tables.
    intenum_t t_own_aligns[MD_TABLE_MAX_COLUMNS];
    uint32_t t_own_delimiter = md_live_delimiter_row(ctxt.text, t_own_aligns);
    ctxt.delimiter_shape = t_own_delimiter != 0;
    uint32_t t_cells = md_live_split_row(ctxt.text, nil, nil, nil);
    if (t_cells != 0)
    {
        if (ctxt.prev_kind == kMDKindTableHeader && ctxt.prev_table != nil &&
            t_own_delimiter == ctxt.prev_table -> columns)
        {
            ctxt.kind = kMDKindTableDelimiter;
            ctxt.columns = t_own_delimiter;
            memcpy(ctxt.aligns, t_own_aligns, sizeof(intenum_t) * t_own_delimiter);
            ctxt.raw_table = ctxt.caret >= 0 || ctxt.table_focused;
            if (!ctxt.raw_table)
            {
                md_live_fill(ctxt, 0, n, kMDLiveMarkup | kMDLiveHidden);
                ctxt.tiny = true;
            }
            else
                md_live_dim(ctxt, 0, n);
            return;
        }

        if ((ctxt.prev_kind == kMDKindTableDelimiter || ctxt.prev_kind == kMDKindTableRow) &&
            ctxt.prev_table != nil)
        {
            ctxt.kind = kMDKindTableRow;
            ctxt.columns = ctxt.prev_table -> columns;
            memcpy(ctxt.aligns, ctxt.prev_table -> aligns, sizeof(intenum_t) * ctxt.columns);
            md_live_table_row(ctxt, 0);
            return;
        }

        if (ctxt.next_text != nil)
        {
            intenum_t t_next_aligns[MD_TABLE_MAX_COLUMNS];
            uint32_t t_next_columns = md_live_delimiter_row(ctxt.next_text, t_next_aligns);
            if (t_next_columns != 0 && t_next_columns == t_cells)
            {
                ctxt.kind = kMDKindTableHeader;
                ctxt.columns = t_next_columns;
                memcpy(ctxt.aligns, t_next_aligns, sizeof(intenum_t) * t_next_columns);
                md_live_table_row(ctxt, kMDLiveBold);
                return;
            }
        }
    }

    // Heading: one to six '#' and a space.
    findex_t t_hashes = md_live_count(ctxt, 0, n, '#');
    if (t_hashes >= 1 && t_hashes <= 6 && t_hashes < n && md_live_char(ctxt, t_hashes) == ' ')
    {
        ctxt.heading = (uint32_t)t_hashes;
        // The caret anywhere in the paragraph shows the markup.
        md_live_markup(ctxt, 0, t_hashes + 1, 0, n);
        md_live_inline(ctxt, t_hashes + 1, n, kMDLiveBold);
        return;
    }

    // Blockquote.
    if (t_first_char == '>')
    {
        findex_t t_start = (n > 1 && md_live_char(ctxt, 1) == ' ') ? 2 : 1;
        // The marker shows while the caret is in the paragraph; otherwise
        // the indent and the bar drawn beside it stand for it.
        ctxt.kind = kMDKindQuote;
        ctxt.indent = MD_LIVE_QUOTE_INDENT;
        ctxt.hang_end = t_start;
        md_live_markup(ctxt, 0, t_start, 0, n);
        md_live_inline(ctxt, t_start, n, kMDLiveItalic);
        return;
    }

    findex_t t_indent = 0;
    while (t_indent < n && md_live_char(ctxt, t_indent) == ' ')
        t_indent++;

    if (t_indent < n)
    {
        unichar_t t_first = md_live_char(ctxt, t_indent);

        // Horizontal rule: three or more of the same of - * _ and nothing
        // else. It is drawn as a line; its text shows while the caret is in it.
        if (t_first == '-' || t_first == '*' || t_first == '_')
        {
            findex_t t_marks = 0;
            bool t_only = true;
            for (findex_t i = t_indent; i < n && t_only; i++)
            {
                unichar_t t_char = md_live_char(ctxt, i);
                if (t_char == t_first)
                    t_marks++;
                else if (t_char != ' ')
                    t_only = false;
            }
            if (t_only && t_marks >= 3)
            {
                ctxt.kind = kMDKindRule;
                if (ctxt.caret < 0)
                    md_live_fill(ctxt, 0, n, kMDLiveMarkup | kMDLiveHidden);
                else
                    md_live_dim(ctxt, 0, n);
                return;
            }
        }

        // Unordered list item: the marker is drawn as a bullet unless the
        // caret is in the paragraph.
        if ((t_first == '-' || t_first == '*' || t_first == '+') &&
            t_indent + 1 < n && md_live_char(ctxt, t_indent + 1) == ' ')
        {
            if (ctxt.caret >= 0)
                md_live_dim(ctxt, t_indent, t_indent + 1);
            else
                ctxt.styles[t_indent] = kMDLiveBullet;
            ctxt.indent = MD_LIVE_LIST_INDENT;
            ctxt.hang_end = t_indent + 2;
            md_live_inline(ctxt, t_indent + 2, n, 0);
            return;
        }

        // Ordered list item: the number is ordinary text, shown as markup
        // while the caret is in the paragraph.
        if (t_first >= '0' && t_first <= '9')
        {
            findex_t t_digits = t_indent;
            while (t_digits < n && md_live_char(ctxt, t_digits) >= '0' && md_live_char(ctxt, t_digits) <= '9')
                t_digits++;
            if (t_digits + 1 < n && md_live_char(ctxt, t_digits) == '.' &&
                md_live_char(ctxt, t_digits + 1) == ' ')
            {
                if (ctxt.caret >= 0)
                    md_live_dim(ctxt, t_indent, t_digits + 1);
                ctxt.indent = MD_LIVE_LIST_INDENT;
                ctxt.hang_end = t_digits + 2;
                md_live_inline(ctxt, t_digits + 2, n, 0);
                return;
            }
        }

        // Indented code: four spaces or a tab.
        if (t_indent >= 4)
        {
            ctxt.kind = kMDKindCode;
            md_live_fill(ctxt, 0, n, kMDLiveCode);
            return;
        }
    }

    if (t_first_char == '\t')
    {
        ctxt.kind = kMDKindCode;
        md_live_fill(ctxt, 0, n, kMDLiveCode);
        return;
    }

    // Setext heading: ordinary text with a line of '=' (level 1) or '-'
    // (level 2) under it.
    if (ctxt.next_text != nil && ctxt.setext_shape == 0)
    {
        uint8_t t_under = md_live_setext_shape(ctxt.next_text);
        if (t_under != 0)
        {
            ctxt.kind = kMDKindSetext;
            ctxt.heading = t_under;
            md_live_inline(ctxt, 0, n, kMDLiveBold);
            return;
        }
    }

    md_live_inline(ctxt, 0, n, 0);
}

// A hash of everything that depends on where the caret is, to tell when a
// caret move changes how the paragraph should look.
static uint32_t md_live_reveal_hash(md_live_t& ctxt)
{
    uint32_t t_hash = 2166136261u;
    for (findex_t i = 0; i < ctxt.length; i++)
        if ((ctxt.styles[i] & (kMDLiveHidden | kMDLiveBullet | kMDLiveMarkup)) != 0)
            t_hash = (t_hash ^ ((uint32_t)i * 8 + (ctxt.styles[i] >> 4 & 7))) * 16777619u;
    if (ctxt.tiny)
        t_hash ^= 0x9e3779b9u;
    return t_hash;
}

////////////////////////////////////////////////////////////////////////////////

static bool md_live_is_table_kind(uint32_t p_kind)
{
    return p_kind == kMDKindTableHeader || p_kind == kMDKindTableDelimiter || p_kind == kMDKindTableRow;
}

// The index of the caret if it is in this paragraph of a field that has the
// keyboard focus, otherwise -1.
findex_t MCParagraph::mdcaret(void)
{
    if (parent == nil || !parent -> getstate(CS_KFOCUSED) ||
        parent -> getfocusedparagraph() != this)
        return -1;
    return focusedindex;
}

// Fill in the context a paragraph is parsed in from its neighbours. The
// caller frees ctxt.styles.
bool MCParagraph::mdparse(md_live_t& ctxt)
{
    memset(&ctxt, 0, sizeof(md_live_t));
    ctxt.text = *m_text;
    ctxt.length = gettextlength();
    ctxt.caret = mdcaret();

    MCParagraph *t_first = parent != nil ? parent -> getparagraphs() : nil;
    MCParagraph *t_prev = (t_first != nil && this != t_first) ? prev() : nil;
    MCParagraph *t_next = (t_first != nil && next() != t_first) ? next() : nil;
    if (t_prev != nil)
    {
        ctxt.in_fence = t_prev -> m_md_fence_after;
        ctxt.fence_char = t_prev -> m_md_fence_char;
        ctxt.fence_length = t_prev -> m_md_fence_length;
        ctxt.prev_kind = t_prev -> m_md_kind;
        ctxt.prev_table = t_prev -> m_md_table;
    }
    if (t_next != nil)
        ctxt.next_text = *(t_next -> m_text);

    // A code fence shows while the caret is anywhere in its block, so find
    // out whether the caret is in the fenced code after or before this
    // paragraph.
    MCParagraph *t_focused = parent != nil && parent -> getstate(CS_KFOCUSED) ? parent -> getfocusedparagraph() : nil;
    ctxt.prev_focused = t_focused != nil && t_focused == t_prev;
    unichar_t t_lead = ctxt.length != 0 ? MCStringGetCharAtIndex(ctxt.text, 0) : 0;
    if (t_focused != nil && t_focused != this && (t_lead == '`' || t_lead == '~'))
    {
        for (MCParagraph *q = t_next; q != nil; q = q -> next() != t_first ? q -> next() : nil)
        {
            if (q == t_focused)
            {
                ctxt.caret_below = true;
                break;
            }
            if (!(q -> m_md_kind == kMDKindCode && q -> m_md_fence_after))
                break;
        }
        for (MCParagraph *q = t_prev; q != nil; q = q != t_first ? q -> prev() : nil)
        {
            if (q == t_focused)
            {
                ctxt.caret_above = true;
                break;
            }
            if (!(q -> m_md_kind == kMDKindCode && q -> m_md_fence_after))
                break;
        }
    }

    // A table shows as its source while the caret is anywhere in it, so find
    // out whether the caret is in a row above or below this paragraph with
    // nothing but rows of the same table between.
    if (t_focused != nil && t_focused != this)
    {
        for (MCParagraph *q = t_prev; q != nil && md_live_is_table_kind(q -> m_md_kind); q = q != t_first ? q -> prev() : nil)
        {
            if (q == t_focused)
            {
                ctxt.table_focused = true;
                break;
            }
            if (q -> m_md_kind == kMDKindTableHeader)
                break;
        }
        for (MCParagraph *q = t_next; q != nil && !ctxt.table_focused &&
             (q -> m_md_kind == kMDKindTableDelimiter || q -> m_md_kind == kMDKindTableRow);
             q = q -> next() != t_first ? q -> next() : nil)
            if (q == t_focused)
                ctxt.table_focused = true;
    }

    if (ctxt.length != 0)
    {
        ctxt.styles = new (nothrow) uint16_t[ctxt.length];
        if (ctxt.styles == nil)
            return false;
    }
    md_live_parse(ctxt);
    return true;
}

bool MCParagraph::mdrevealchanged(void)
{
    md_live_t ctxt;
    if (!mdparse(ctxt))
        return false;
    uint32_t t_hash = md_live_reveal_hash(ctxt);
    delete[] ctxt.styles;
    return t_hash != m_md_reveal;
}

// The colour behind code: the field's background with a little of the markup
// grey mixed in, so that it reads on light and dark fields.
static MCColor md_live_code_tint(MCField *p_field, MCContextType p_type)
{
    MCColor t_grey;
    MCColorSetPixel(t_grey, MD_LIVE_MARKUP_COLOR);
    MCColor t_back;
    MCPatternRef t_pattern = nil;
    int2 t_pattern_x, t_pattern_y;
    // Ask as the field itself does when it fills its background ('hilite'
    // true), so that a field with no colour of its own gives its themed
    // background and not the one it would inherit.
    if (!p_field -> getforecolor(DI_BACK, False, True, t_back, t_pattern, t_pattern_x, t_pattern_y,
                                 p_type, p_field))
        t_back . red = t_back . green = t_back . blue = 0xFFFF;
    // A dark field needs more of the grey for the tint to show.
    uint32_t t_luma = ((uint32_t)t_back . red * 3 + (uint32_t)t_back . green * 6 + t_back . blue) / 10;
    uint32_t t_mix = t_luma < 0x8000 ? MD_LIVE_CODE_TINT_DARK : MD_LIVE_CODE_TINT_LIGHT;
    MCColor t_tint;
    t_tint . red = (uint16_t)((t_grey . red * t_mix + t_back . red * (255 - t_mix)) / 255);
    t_tint . green = (uint16_t)((t_grey . green * t_mix + t_back . green * (255 - t_mix)) / 255);
    t_tint . blue = (uint16_t)((t_grey . blue * t_mix + t_back . blue * (255 - t_mix)) / 255);
    return t_tint;
}

// The colour behind code in this field, worked out when it is drawn so that it
// follows a change of the field's colours or of the system appearance.
MCColor MCField::mdcodetint(MCContextType p_type)
{
    return md_live_code_tint(this, p_type);
}


void MCParagraph::mdrestyle(void)
{
    md_live_t ctxt;
    if (!mdparse(ctxt))
        return;
    m_md_reveal = md_live_reveal_hash(ctxt);

    MCParagraph *t_first = parent -> getparagraphs();
    MCParagraph *t_prev = this != t_first ? prev() : nil;
    MCParagraph *t_next = next() != t_first ? next() : nil;

    // What the neighbours' own styling depends on.
    bool t_changed = m_md_kind != ctxt.kind || m_md_fence_after != ctxt.fence_after ||
                     m_md_delimiter_shape != ctxt.delimiter_shape ||
                     m_md_setext_shape != ctxt.setext_shape ||
                     (ctxt.fence_after && (m_md_fence_char != ctxt.fence_char || m_md_fence_length != ctxt.fence_length));

    m_md_kind = (uint8_t)ctxt.kind;
    m_md_fence_after = ctxt.fence_after;
    m_md_fence_char = ctxt.in_fence || ctxt.fence_after ? ctxt.fence_char : 0;
    m_md_fence_length = (uint8_t)MCMin(ctxt.fence_length, 255u);
    m_md_delimiter_shape = ctxt.delimiter_shape;
    m_md_setext_shape = ctxt.setext_shape;
    m_md_revealed = ctxt.caret >= 0 || ctxt.raw_table;

    if (md_live_is_table_kind(ctxt.kind))
    {
        if (m_md_table == nil)
        {
            m_md_table = new (nothrow) MCParagraphMdTable;
            if (m_md_table != nil)
                memset(m_md_table, 0, sizeof(MCParagraphMdTable));
            t_changed = true;
        }
        if (m_md_table != nil)
        {
            if (m_md_table -> columns != ctxt.columns ||
                memcmp(m_md_table -> aligns, ctxt.aligns, sizeof(intenum_t) * ctxt.columns) != 0)
                t_changed = true;
            m_md_table -> columns = ctxt.columns;
            memcpy(m_md_table -> aligns, ctxt.aligns, sizeof(intenum_t) * ctxt.columns);
        }
    }
    else if (m_md_table != nil)
    {
        delete m_md_table;
        m_md_table = nil;
        t_changed = true;
    }

    // Rebuild the blocks, one per run of equal style. The old lines are left
    // for the layout that follows to replace.
    deleteblocks();

    MCBlock *t_spacers[MD_TABLE_MAX_COLUMNS + 1];
    uint32_t t_spacer_count = 0;
    coord_t t_cell_widths[MD_TABLE_MAX_COLUMNS];
    for (uint32_t i = 0; i < MD_TABLE_MAX_COLUMNS; i++)
        t_cell_widths[i] = 0;
    uint32_t t_cell = 0;

    coord_t t_hang = 0;
    findex_t t_start = 0;
    do
    {
        uint16_t t_style = ctxt.length != 0 ? ctxt.styles[t_start] : 0;
        // A run also ends where the content starts after a list or quote
        // marker, so that the marker can be measured.
        findex_t t_end = t_start;
        if (t_end < ctxt.length)
            t_end++;
        while (t_end < ctxt.length && ctxt.styles[t_end] == t_style && t_end != ctxt.hang_end)
            t_end++;

        MCBlock *t_block = new (nothrow) MCBlock;
        if (t_block == nil)
            break;
        t_block -> setparent(this);
        t_block -> SetRange(t_start, t_end - t_start);

        MCFieldCharacterStyle t_char_style;
        memset(&t_char_style, 0, sizeof(t_char_style));
        MCAutoStringRef t_link;
        bool t_markup = (t_style & kMDLiveMarkup) != 0;
        if (t_markup)
        {
            t_char_style . has_text_color = true;
            t_char_style . text_color = MD_LIVE_MARKUP_COLOR;
            // Markup that sits on the tint behind code (the backticks of a
            // span, a fence line) is marked by a background colour, and
            // MCBlock::draw then gives it a colour that stands out from the
            // tint.
            if ((t_style & kMDLiveCode) != 0 || ctxt.kind == kMDKindFence)
            {
                t_char_style . has_background_color = true;
                t_char_style . background_color = MD_LIVE_MARKUP_COLOR;
            }
        }
        else
        {
            uint32_t t_text_style = FA_DEFAULT_STYLE;
            if ((t_style & kMDLiveBold) != 0)
                t_text_style = FA_BOLD;
            if ((t_style & kMDLiveItalic) != 0)
                t_text_style |= FA_ITALIC;
            if ((t_style & kMDLiveLink) != 0)
            {
                t_text_style |= FA_LINK;

                // The address of the link is its linkText: it follows the
                // first "](" after this run.
                findex_t t_close = t_end;
                while (t_close < ctxt.length && MCStringGetCharAtIndex(ctxt.text, t_close) != ']')
                    t_close++;
                findex_t t_url_end = t_close + 2;
                while (t_url_end < ctxt.length && MCStringGetCharAtIndex(ctxt.text, t_url_end) != ')')
                    t_url_end++;
                if (t_url_end < ctxt.length && t_url_end > t_close + 2 &&
                    MCStringCopySubstring(ctxt.text, MCRangeMakeMinMax(t_close + 2, t_url_end), &t_link))
                {
                    t_char_style . has_link_text = true;
                    t_char_style . link_text = *t_link;
                }
            }
            if (t_text_style != FA_DEFAULT_STYLE)
            {
                t_char_style . has_text_style = true;
                t_char_style . text_style = (uint16_t)t_text_style;
            }
            if ((t_style & kMDLiveCode) != 0)
            {
                t_char_style . has_text_font = true;
                t_char_style . text_font = MCNAME(MD_LIVE_CODE_FONT);
                // A code span has the background that a code block has (the
                // block's own is drawn behind the whole paragraph). The colour
                // set here only marks the block as having one: MCBlock::draw
                // asks the field for the colour each time.
                if (ctxt.kind != kMDKindCode)
                {
                    MCColor t_tint = md_live_code_tint(parent, CONTEXT_TYPE_SCREEN);
                    t_char_style . has_background_color = true;
                    t_char_style . background_color = ((uint32_t)(t_tint . red >> 8) << 16) |
                                                      ((uint32_t)(t_tint . green >> 8) << 8) |
                                                      (uint32_t)(t_tint . blue >> 8);
                }
            }
        }
        if (ctxt.tiny)
        {
            t_char_style . has_text_size = true;
            t_char_style . text_size = 1;
        }
        else if (ctxt.heading != 0)
        {
            t_char_style . has_text_size = true;
            t_char_style . text_size = s_md_heading_sizes[ctxt.heading - 1];
        }

        t_block -> importattrs(t_char_style);
        t_block -> setmarkup(t_markup, (t_style & kMDLiveHidden) != 0);
        if ((t_style & kMDLiveBullet) != 0)
            t_block -> setmdglyph(MD_LIVE_BULLET);
        t_block -> appendto(blocks);
        if (opened)
            t_block -> open(parent -> getfontref());

        if (opened && ctxt.hang_end != 0 && t_end <= ctxt.hang_end)
            t_hang += t_block -> getwidth(nil, 0);

        // Table rows: note the cell boundaries, and measure the cells.
        if ((t_style & kMDLiveSpacer) != 0)
        {
            t_block -> setmdwidth(0);
            if (t_spacer_count <= MD_TABLE_MAX_COLUMNS)
                t_spacers[t_spacer_count++] = t_block;
        }
        else if (ctxt.cell_count != 0 && opened)
        {
            while (t_cell < ctxt.cell_count && t_start >= ctxt.cell_end[t_cell] &&
                   !(t_start == ctxt.cell_start[t_cell] && t_start == ctxt.cell_end[t_cell]))
                t_cell++;
            if (t_cell < ctxt.cell_count && t_start >= ctxt.cell_start[t_cell] && t_end <= ctxt.cell_end[t_cell])
                t_cell_widths[t_cell] += t_block -> getwidth(nil, 0);
        }

        t_start = t_end;
    }
    while (t_start < ctxt.length);

    // Table rows: work out the columns of the whole table, then give each
    // cell boundary the width that puts the next cell in its column.
    if (m_md_table != nil)
    {
        uint32_t t_columns = m_md_table -> columns;
        for (uint32_t i = 0; i < t_columns; i++)
            m_md_table -> cell_widths[i] = (ctxt.kind != kMDKindTableDelimiter && i < ctxt.cell_count) ? t_cell_widths[i] : 0;

        // Find the first and last rows of the table.
        MCParagraph *t_top = this;
        while (t_top -> m_md_kind != kMDKindTableHeader && t_top != t_first &&
               md_live_is_table_kind(t_top -> prev() -> m_md_kind))
            t_top = t_top -> prev();
        MCParagraph *t_bottom = this;
        while (t_bottom -> next() != t_first &&
               (t_bottom -> next() -> m_md_kind == kMDKindTableDelimiter ||
                t_bottom -> next() -> m_md_kind == kMDKindTableRow) &&
               t_bottom -> next() -> m_md_table != nil)
            t_bottom = t_bottom -> next();

        coord_t t_widths[MD_TABLE_MAX_COLUMNS];
        for (uint32_t i = 0; i < t_columns; i++)
            t_widths[i] = MD_LIVE_MIN_CELL_WIDTH;
        for (MCParagraph *t_row = t_top; ; t_row = t_row -> next())
        {
            if (t_row -> m_md_table != nil && t_row -> m_md_table -> columns == t_columns)
                for (uint32_t i = 0; i < t_columns; i++)
                    t_widths[i] = MCMax(t_widths[i], t_row -> m_md_table -> cell_widths[i]);
            if (t_row == t_bottom)
                break;
        }

        coord_t t_edges[MD_TABLE_MAX_COLUMNS + 1];
        t_edges[0] = 0;
        for (uint32_t i = 0; i < t_columns; i++)
            t_edges[i + 1] = t_edges[i] + ceilf(t_widths[i]) + 2 * MD_LIVE_CELL_PADDING;

        // Any other row laid out for different columns must be laid out again.
        for (MCParagraph *t_row = t_top; ; t_row = t_row -> next())
        {
            if (t_row != this && t_row -> m_md_table != nil &&
                t_row -> m_md_table -> columns == t_columns &&
                memcmp(t_row -> m_md_table -> edges, t_edges, sizeof(coord_t) * (t_columns + 1)) != 0)
            {
                t_row -> layoutchanged();
                parent -> mdcascade();
            }
            if (t_row == t_bottom)
                break;
        }
        memcpy(m_md_table -> edges, t_edges, sizeof(coord_t) * (t_columns + 1));

        coord_t t_x = 0;
        uint32_t t_lead = ctxt.leading_pipe ? 0 : 1;
        if (!ctxt.leading_pipe && ctxt.cell_count != 0)
            t_x = t_cell_widths[0];
        for (uint32_t i = 0; i < t_spacer_count; i++)
        {
            uint32_t t_column = i + t_lead;
            coord_t t_content_x;
            if (t_column < t_columns && t_column < ctxt.cell_count)
            {
                coord_t t_width = t_cell_widths[t_column];
                intenum_t t_align = m_md_table -> aligns[t_column];
                if (t_align == kMCParagraphTextAlignRight)
                    t_content_x = t_edges[t_column + 1] - MD_LIVE_CELL_PADDING - t_width;
                else if (t_align == kMCParagraphTextAlignCenter)
                    t_content_x = (t_edges[t_column] + t_edges[t_column + 1] - t_width) / 2;
                else
                    t_content_x = t_edges[t_column] + MD_LIVE_CELL_PADDING;
                t_spacers[i] -> setmdwidth(MCMax(t_content_x - t_x, (coord_t)1));
                t_x = MCMax(t_content_x, t_x + 1) + t_width;
            }
            else
            {
                // The pipe that ends the row (or cells beyond the last column).
                coord_t t_width = MCMax(t_edges[t_columns] - t_x, (coord_t)1);
                t_spacers[i] -> setmdwidth(t_width);
                t_x += t_width;
            }
        }
    }

    // Lists and blockquotes: the indent, with wrapped lines under the content.
    m_md_left = (int16_t)(ctxt.indent != 0 ? ctxt.indent + (int32_t)ceilf(t_hang) : 0);
    m_md_first = (int16_t)(ctxt.indent != 0 ? -(int32_t)ceilf(t_hang) : 0);

    delete[] ctxt.styles;

    state |= PS_LINES_NOT_SYNCHED;

    // If what the neighbours depend on has changed, they must be styled again.
    if (t_changed)
    {
        if (t_prev != nil)
            t_prev -> layoutchanged();
        if (t_next != nil)
            t_next -> layoutchanged();
        parent -> mdcascade();
    }
}

void MCParagraph::mdclear(void)
{
    inittext();
    mdfree();
    m_md_reveal = 0;
    m_md_kind = kMDKindNormal;
    m_md_fence_after = false;
    m_md_delimiter_shape = false;
    m_md_setext_shape = 0;
    m_md_left = 0;
    m_md_first = 0;
    m_md_revealed = false;
    needs_layout = true;
}

void MCParagraph::mdfree(void)
{
    delete m_md_table;
    m_md_table = nil;
}

bool MCParagraph::mdistablerow(void) const
{
    return md_live_is_table_kind(m_md_kind);
}

// The room above and below the text of a table row. The delimiter row has
// none while it is collapsed, so that it stays a thin line under the header.
int32_t MCParagraph::mdrowpadding(void) const
{
    if (m_md_kind == kMDKindTableHeader || m_md_kind == kMDKindTableRow)
        return MD_LIVE_ROW_PADDING;
    if (m_md_kind == kMDKindTableDelimiter && m_md_revealed)
        return MD_LIVE_ROW_PADDING;
    return 0;
}

// Draw what the text itself does not: the line of a rule and the grid of a
// table. p_inner is the paragraph's inner rect; p_x the left of its text.
void MCParagraph::mddraw(MCDC *dc, const MCRectangle& p_inner, int32_t p_x)
{
    if (m_md_kind != kMDKindRule && m_md_kind != kMDKindQuote && m_md_kind != kMDKindCode &&
        m_md_kind != kMDKindFence && m_md_table == nil)
        return;

    MCColor t_color;
    MCColorSetPixel(t_color, MD_LIVE_MARKUP_COLOR);
    dc -> setforeground(t_color);

    if (m_md_kind == kMDKindCode || m_md_kind == kMDKindFence)
    {
        // A tint behind a code block, fence lines included so that the block
        // is one piece. It is the field's background with a little of the
        // markup grey mixed in, so that it reads on light and dark fields.
        dc -> setforeground(md_live_code_tint(parent, dc -> gettype()));
        dc -> fillrect(MCU_make_rect(p_inner . x - 4, p_inner . y, p_inner . width + 8, p_inner . height));
    }
    else if (m_md_kind == kMDKindQuote)
    {
        // A bar down the left of a blockquote, in its indent.
        dc -> fillrect(MCU_make_rect(p_inner . x - MD_LIVE_QUOTE_INDENT + 4, p_inner . y, 3, p_inner . height));
    }
    else if (m_md_kind == kMDKindRule)
    {
        if (!m_md_revealed)
            dc -> fillrect(MCU_make_rect(p_inner . x, p_inner . y + p_inner . height / 2, p_inner . width, 1));
    }
    else
    {
        // A table showing as its source has no grid.
        if (m_md_revealed)
        {
            parent -> setforeground(dc, DI_FORE, False, True);
            return;
        }
        uint32_t t_columns = m_md_table -> columns;
        int32_t t_width = (int32_t)m_md_table -> edges[t_columns] + 1;
        if (m_md_kind == kMDKindTableHeader)
            dc -> fillrect(MCU_make_rect(p_x, p_inner . y, t_width, 1));
        dc -> fillrect(MCU_make_rect(p_x, p_inner . y + p_inner . height - 1, t_width, 1));
        // While the delimiter row is showing its text the lines would cut
        // through it.
        if (!(m_md_kind == kMDKindTableDelimiter && m_md_revealed))
            for (uint32_t i = 0; i <= t_columns; i++)
                dc -> fillrect(MCU_make_rect(p_x + (int32_t)m_md_table -> edges[i], p_inner . y, 1, p_inner . height));
    }

    parent -> setforeground(dc, DI_FORE, False, True);
}

// If this paragraph is a list item, return the marker that the next item
// would start with, and whether this item has no text after its own marker.
bool MCParagraph::mdlistmarker(MCStringRef& r_marker, bool& r_empty)
{
    // A blockquote carries on with its marker in the same way.
    if (m_md_kind == kMDKindQuote)
    {
        findex_t t_length = gettextlength();
        r_empty = true;
        for (findex_t i = 1; i < t_length && r_empty; i++)
            if (!md_live_is_space(MCStringGetCharAtIndex(*m_text, i)))
                r_empty = false;
        r_marker = MCSTR("> ");
        MCValueRetain(r_marker);
        return true;
    }

    if (m_md_kind != kMDKindNormal)
        return false;

    findex_t n = gettextlength();
    findex_t t_indent = 0;
    while (t_indent < n && MCStringGetCharAtIndex(*m_text, t_indent) == ' ')
        t_indent++;
    if (t_indent >= n)
        return false;

    MCAutoStringRef t_marker;
    if (!MCStringCreateMutable(0, &t_marker))
        return false;
    for (findex_t i = 0; i < t_indent; i++)
        /* UNCHECKED */ MCStringAppendChar(*t_marker, ' ');

    unichar_t t_first = MCStringGetCharAtIndex(*m_text, t_indent);
    findex_t t_after;
    if ((t_first == '-' || t_first == '*' || t_first == '+') &&
        t_indent + 1 < n && MCStringGetCharAtIndex(*m_text, t_indent + 1) == ' ')
    {
        // Not a rule such as "- - -".
        /* UNCHECKED */ MCStringAppendChar(*t_marker, t_first);
        t_after = t_indent + 2;
    }
    else if (t_first >= '0' && t_first <= '9')
    {
        findex_t t_digits = t_indent;
        uint32_t t_number = 0;
        while (t_digits < n && MCStringGetCharAtIndex(*m_text, t_digits) >= '0' &&
               MCStringGetCharAtIndex(*m_text, t_digits) <= '9' && t_digits - t_indent < 9)
        {
            t_number = t_number * 10 + (MCStringGetCharAtIndex(*m_text, t_digits) - '0');
            t_digits++;
        }
        if (!(t_digits + 1 < n && MCStringGetCharAtIndex(*m_text, t_digits) == '.' &&
              MCStringGetCharAtIndex(*m_text, t_digits + 1) == ' '))
            return false;
        /* UNCHECKED */ MCStringAppendFormat(*t_marker, "%u.", t_number + 1);
        t_after = t_digits + 2;
    }
    else
        return false;

    /* UNCHECKED */ MCStringAppendChar(*t_marker, ' ');

    r_empty = true;
    for (findex_t i = t_after; i < n && r_empty; i++)
        if (!md_live_is_space(MCStringGetCharAtIndex(*m_text, i)))
            r_empty = false;
    r_marker = MCValueRetain(*t_marker);
    return true;
}

// If this paragraph is a list item, return the number of spaces before its
// marker, whether the marker is a number, and that number.
bool MCParagraph::mdlistitem(findex_t& r_indent, bool& r_ordered, uint32_t& r_number)
{
    if (m_md_kind != kMDKindNormal)
        return false;

    findex_t n = gettextlength();
    findex_t t_indent = 0;
    while (t_indent < n && MCStringGetCharAtIndex(*m_text, t_indent) == ' ')
        t_indent++;
    if (t_indent + 1 >= n)
        return false;

    unichar_t t_first = MCStringGetCharAtIndex(*m_text, t_indent);
    if ((t_first == '-' || t_first == '*' || t_first == '+') &&
        MCStringGetCharAtIndex(*m_text, t_indent + 1) == ' ')
    {
        r_indent = t_indent;
        r_ordered = false;
        r_number = 0;
        return true;
    }

    findex_t t_digits = t_indent;
    uint32_t t_number = 0;
    while (t_digits < n && MCStringGetCharAtIndex(*m_text, t_digits) >= '0' &&
           MCStringGetCharAtIndex(*m_text, t_digits) <= '9' && t_digits - t_indent < 9)
    {
        t_number = t_number * 10 + (MCStringGetCharAtIndex(*m_text, t_digits) - '0');
        t_digits++;
    }
    if (t_digits == t_indent || t_digits + 1 >= n || MCStringGetCharAtIndex(*m_text, t_digits) != '.' ||
        MCStringGetCharAtIndex(*m_text, t_digits + 1) != ' ')
        return false;

    r_indent = t_indent;
    r_ordered = true;
    r_number = t_number;
    return true;
}

// Change the number of a numbered list item, keeping the caret where it was
// in the text. Returns true if the text changed.
bool MCParagraph::mdsetnumber(uint32_t p_number)
{
    findex_t t_indent;
    bool t_ordered;
    uint32_t t_number;
    if (!mdlistitem(t_indent, t_ordered, t_number) || !t_ordered || t_number == p_number)
        return false;

    findex_t t_digits = t_indent;
    while (MCStringGetCharAtIndex(*m_text, t_digits) != '.')
        t_digits++;

    MCAutoStringRef t_new;
    if (!MCStringFormat(&t_new, "%u", p_number))
        return false;
    findex_t t_new_length = (findex_t)MCStringGetLength(*t_new);

    findex_t t_caret = focusedindex;
    deletestring(t_indent, t_digits);
    focusedindex = t_indent;
    finsertnew(*t_new);
    if (t_caret >= t_digits)
        focusedindex = t_caret + t_new_length - (t_digits - t_indent);
    else if (t_caret > t_indent)
        focusedindex = t_indent + t_new_length;
    else
        focusedindex = t_caret;
    layoutchanged();
    return true;
}

// Called after the user has changed the text: put the numbers of the numbered
// list around the caret back in sequence, counting from 1; nested lists
// (deeper indents) count on their own.
void MCField::mdrenumber(void)
{
    if (!m_live_markdown || focusedparagraph == nil || paragraphs == nil)
        return;

    findex_t t_indent;
    bool t_ordered;
    uint32_t t_number;

    MCParagraph *t_top = focusedparagraph;
    if (!t_top -> mdlistitem(t_indent, t_ordered, t_number))
    {
        if (t_top -> next() == paragraphs)
            return;
        t_top = t_top -> next();
        if (!t_top -> mdlistitem(t_indent, t_ordered, t_number))
            return;
    }
    while (t_top != paragraphs && t_top -> prev() -> mdlistitem(t_indent, t_ordered, t_number))
        t_top = t_top -> prev();

    enum { kMaxDepth = 16 };
    findex_t t_level_indent[kMaxDepth];
    bool t_level_ordered[kMaxDepth];
    uint32_t t_level_next[kMaxDepth];
    uint32_t t_depth = 0;

    bool t_changed = false;
    for (MCParagraph *t_item = t_top; ; t_item = t_item -> next())
    {
        if (!t_item -> mdlistitem(t_indent, t_ordered, t_number))
            break;

        while (t_depth > 0 && t_level_indent[t_depth - 1] > t_indent)
            t_depth--;
        if (t_depth > 0 && t_level_indent[t_depth - 1] == t_indent)
        {
            if (t_ordered && t_level_ordered[t_depth - 1])
            {
                if (t_item -> mdsetnumber(t_level_next[t_depth - 1]))
                    t_changed = true;
                t_level_next[t_depth - 1]++;
            }
            else
            {
                // A numbered item after bullets starts a new list.
                if (t_ordered && t_item -> mdsetnumber(1))
                    t_changed = true;
                t_level_ordered[t_depth - 1] = t_ordered;
                t_level_next[t_depth - 1] = 2;
            }
        }
        else
        {
            // The first item of a list is always number 1.
            if (t_ordered && t_item -> mdsetnumber(1))
                t_changed = true;
            if (t_depth < kMaxDepth)
            {
                t_level_indent[t_depth] = t_indent;
                t_level_ordered[t_depth] = t_ordered;
                t_level_next[t_depth] = 2;
                t_depth++;
            }
        }

        if (t_item -> next() == paragraphs)
            break;
    }

    if (!t_changed || !opened)
        return;

    m_in_md_reveal = true;
    do_recompute(false);
    focusedy = paragraphtoy(focusedparagraph);
    m_in_md_reveal = false;
    replacecursor(True, True);
    layer_redrawall();
}

// Called when the caret has been placed, or the field has gained or lost the
// keyboard focus: lay out again any paragraph whose hidden markup has changed.
void MCField::mdupdatereveal(void)
{
    if (!m_live_markdown || !opened || paragraphs == nil || m_in_md_reveal)
        return;

    bool t_changed = false;
    MCParagraph *t_paragraph = paragraphs;
    do
    {
        if (t_paragraph -> mdrevealchanged())
        {
            t_paragraph -> layoutchanged();
            t_changed = true;
        }
        t_paragraph = t_paragraph -> next();
    }
    while (t_paragraph != paragraphs);

    if (!t_changed)
        return;

    m_in_md_reveal = true;
    do_recompute(false);
    if (focusedparagraph != nil)
        focusedy = paragraphtoy(focusedparagraph);
    m_in_md_reveal = false;
    layer_redrawall();
}

// Called after Return has split a paragraph, with the caret at the start of
// the new one. In a list the new paragraph starts with the next marker; Return
// on an item with nothing but its marker ends the list instead.
void MCField::mdcontinuelist(void)
{
    if (!m_live_markdown || focusedparagraph == nil || focusedparagraph == paragraphs)
        return;

    MCParagraph *t_item = focusedparagraph -> prev();
    MCAutoStringRef t_marker;
    bool t_empty;
    if (!t_item -> mdlistmarker(&t_marker, t_empty))
        return;

    if (t_empty && focusedparagraph -> IsEmpty())
        t_item -> deletestring(0, t_item -> gettextlength());
    else
        focusedparagraph -> finsertnew(*t_marker);

    m_in_md_reveal = true;
    do_recompute(false);
    focusedy = paragraphtoy(focusedparagraph);
    m_in_md_reveal = false;
    layer_redrawall();
}
