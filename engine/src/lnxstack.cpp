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

//
// platform-specific MCStack class functions
//
#include "lnxprefix.h"

#include <unistd.h>   // readlink, access
#include <limits.h>   // PATH_MAX
#include <stdio.h>    // snprintf

#include "globdefs.h"
#include "filedefs.h"
#include "objdefs.h"
#include "parsedef.h"


#include "dispatch.h"
#include "stack.h"
#include "card.h"
#include "group.h"
#include "image.h"
#include "field.h"
#include "stacklst.h"
#include "cardlst.h"
#include "sellst.h"
#include "handler.h"
#include "mcerror.h"
#include "param.h"
#include "util.h"
#include "debug.h"
#include "mode.h"
#include "player.h"
#include "globals.h"
#include "region.h"
#include "redraw.h"

#include "lnxdc.h"
#include "graphicscontext.h"
// -- tperry 12-11-2025: GTK3/4 native widget support
#include "lnxgtk-compat.h"
#include "lnxgtk-window.h"

#include "resolution.h"
#include "stacktile.h"
#include "graphics.h"

#include "license.h"
#include "revbuild.h"
#include "platform.h"

static uint2 calldepth;
static uint2 nwait;

////////////////////////////////////////////////////////////////////////////////
// WM_POPOVER support — native GtkPopover
//
// Architecture:
//   MCStack::realize() creates a lightweight GTK hierarchy:
//     proxy GtkWindow  (full-screen, at screen origin, override-redirect,
//                       input shape = empty so it never steals pointer events)
//     └── GtkFixed     (relative_to for the popover; coords == screen coords)
//         └── GtkPopover   (pointing_to = MCpopoveranchor set at show time)
//             └── GtkDrawingArea  (engine renders here via "draw" signal bridge)
//
//   MCStack::window is set to gtk_widget_get_window(drawing_area).
//   The engine renders into it by:
//     1. Unlock() saves the rendered GdkPixbuf in s_popover_pixbuf and calls
//        gtk_widget_queue_draw() instead of MCX11PutImage().
//     2. on_popover_da_draw() blits s_popover_pixbuf via cairo.
//
//   platform_openwindow() short-circuits for WM_POPOVER:
//     sets pointing_to = MCpopoveranchor (in screen coords == proxy coords),
//     then calls gtk_popover_popup().  GtkPopover handles its own grab and
//     outside-click dismiss.  on_popover_closed() drives wclose() when GTK
//     dismisses the popover.
//
//   MCLinuxPopoverClose() (called from lnxdcs.cpp closewindow/destroywindow)
//     tears down the GTK hierarchy and releases the pixbuf ref.
////////////////////////////////////////////////////////////////////////////////

// GTK widget handles and last-frame pixbuf for the active popover.
static GtkWidget  *s_popover_proxy      = nullptr; // transparent proxy GtkWindow (full-screen, at 0,0)
static GtkWidget  *s_popover_fixed      = nullptr; // GtkFixed child of proxy — the relative_to widget
static GtkWidget  *s_popover_widget     = nullptr; // the GtkPopover (relative_to = s_popover_fixed)
static GtkWidget  *s_popover_da         = nullptr; // GtkDrawingArea (content area)
static GdkPixbuf  *s_popover_pixbuf     = nullptr; // last rendered frame (used as "has rendered" sentinel)
// Pointer to MCStack::window for the active popover.  Taken with &window inside
// realize() (an MCStack member — protected access is legal there), then used by
// MCLinuxPopoverClose() to null the field before GTK destroys the GdkWindow,
// preventing a double-free when MCStack::destroywindow() runs later.
static GdkWindow **s_popover_window_ptr = nullptr;
// GTK "draw" signal callback: clear the proxy window to fully transparent.
// Without this, GTK's theme engine paints an opaque background, hiding
// everything beneath the full-screen proxy window.
static gboolean on_popover_proxy_draw(GtkWidget * /*widget*/, cairo_t *cr, gpointer /*data*/)
{
    cairo_set_source_rgba(cr, 0, 0, 0, 0);
    cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
    cairo_paint(cr);
    return FALSE; // let child widgets (GtkFixed, GtkPopover) draw normally
}

// "draw" signal callback for the GtkDrawingArea.
//
// Unlock() saves each rendered frame in s_popover_pixbuf and calls
// gtk_widget_queue_draw(), which schedules this callback.  We blit the pixbuf
// via the cairo_t GTK provides.  This is correct because the DA uses the
// system RGB24 visual (forced in realize() before realization), so
// gdk_cairo_set_source_pixbuf produces the same channel order as the engine's
// GdkPixbuf — no R↔B swap.
//
// GTK clears the invalidated region before calling us.  We always repaint the
// full last frame so no area stays blank regardless of what region was damaged.
//
// For the very first draw (before any Unlock() has run), onexpose() is driven
// synchronously so s_popover_pixbuf is populated before we blit.
static gboolean on_popover_da_draw(GtkWidget *widget, cairo_t *cr, gpointer /*data*/)
{
    if (s_popover_pixbuf == nullptr)
    {
        // First draw before bootstrap: drive synchronously so we have a frame
        // to blit below.  Prefer the DA's allocation; fall back to the stack
        // rect on Cinnamon/Muffin where the layout pass is deferred.
        if (MCpopoverstack != nullptr)
        {
            GtkAllocation t_alloc;
            gtk_widget_get_allocation(widget, &t_alloc);
            MCRectangle t_srect = MCpopoverstack->getrect();
            int t_w = (t_alloc.width  > 0) ? t_alloc.width  : t_srect.width;
            int t_h = (t_alloc.height > 0) ? t_alloc.height : t_srect.height;
            if (t_w > 0 && t_h > 0)
            {
                cairo_rectangle_int_t t_crect = {0, 0, t_w, t_h};
                cairo_region_t *t_region = cairo_region_create_rectangle(&t_crect);
                MCpopoverstack->onexpose((MCRegionRef)t_region);
                cairo_region_destroy(t_region);
            }
        }
    }

    // Blit the last rendered frame.  The DA uses the system RGB24 visual so
    // gdk_cairo_set_source_pixbuf produces correct colours here.
    // Unlock() saves each rendered frame in s_popover_pixbuf and calls
    // gtk_widget_queue_draw(), which brings us here.
    if (s_popover_pixbuf != nullptr)
    {
        gdk_cairo_set_source_pixbuf(cr, s_popover_pixbuf, 0, 0);
        cairo_paint(cr);
    }
    return FALSE;
}

// GtkPopover "closed" signal callback: GTK dismissed the popover, drive close.
static void on_popover_closed(GtkPopover * /*popover*/, gpointer /*data*/)
{
    if (MCpopoverstack == nullptr)
        return; // already handled (programmatic close in flight)
    // Null before wclose so closewindow() sees it as already dismissed.
    s_popover_widget = nullptr;
    MCdispatcher->wclose(MCpopoverstack->getwindowalways());
}

// Tear down the native GtkPopover hierarchy.  Called from closewindow() and
// destroywindow() in lnxdcs.cpp.  MCpopoverstack must be nulled by the caller
// first so on_popover_closed() is a no-op if GTK fires "closed" during popdown.
void MCLinuxPopoverClose(void)
{
    if (s_popover_pixbuf != nullptr)
    {
        g_object_unref(s_popover_pixbuf);
        s_popover_pixbuf = nullptr;
    }
    // If GTK hasn't dismissed yet (programmatic close), do it now.
    // s_popover_widget is nulled by on_popover_closed() before wclose() is
    // called, so a non-null value here means the popover is still visible.
    if (s_popover_widget != nullptr)
    {
        gtk_popover_popdown(GTK_POPOVER(s_popover_widget));
        s_popover_widget = nullptr;
    }
    // Null MCStack::window BEFORE gtk_widget_destroy destroys the GdkWindow.
    // We stored &window (protected) from within realize() (an MCStack member),
    // so dereferencing here is safe.  MCStack::destroywindow() checks
    // `if (window == nil) return;` and will skip gdk_window_destroy() cleanly.
    if (s_popover_window_ptr != nullptr)
    {
        *s_popover_window_ptr = nullptr;
        s_popover_window_ptr = nullptr;
    }
    if (s_popover_proxy != nullptr)
    {
        gtk_widget_destroy(s_popover_proxy);
        s_popover_proxy = nullptr;
    }
    s_popover_fixed = nullptr;
    s_popover_da    = nullptr;
}

// Returns the realized GdkWindow of the GtkPopover itself (W2 in the hierarchy),
// used by lnxdclnx.cpp to widen the "inside popover" test for dismiss logic.
GdkWindow *MCLinuxPopoverGetGdkWindow(void)
{
    if (s_popover_widget == nullptr)
        return nullptr;
    return gtk_widget_get_window(s_popover_widget);
}
// Defined in lnxdc.cpp
extern MCGFloat MCLinuxGetLogicalToScreenScale(void);

// -- tperry 12-11-2025: Helper to convert bitmap pixmap to cairo_region_t for window shapes
static cairo_region_t* pixmap_to_region(Pixmap p_pixmap, uint32_t p_width, uint32_t p_height)
{
	if (p_pixmap == 0)
		return nullptr;

	// Get the X11 display
	x11::Display* t_display = x11::gdk_x11_display_get_xdisplay(MCdpy);
	if (t_display == nullptr)
		return nullptr;

	// Create an XImage from the pixmap to read the bitmap data
	// XYPixmap is a constant (1), not a namespaced symbol
	x11::XImage* t_image = x11::XGetImage(t_display, p_pixmap, 0, 0, p_width, p_height, 1, XYPixmap);
	if (t_image == nullptr)
		return nullptr;

	// Create the cairo region
	cairo_region_t* t_region = cairo_region_create();
	if (t_region == nullptr)
	{
		// XDestroyImage is a macro, not a function
		XDestroyImage(t_image);
		return nullptr;
	}

	// Scan the bitmap and create rectangles for opaque pixels
	// We'll create one rectangle per scanline of consecutive opaque pixels for efficiency
	for (uint32_t y = 0; y < p_height; y++)
	{
		uint32_t x = 0;
		while (x < p_width)
		{
			// Skip transparent pixels
			// XGetPixel is a macro, not a function
			while (x < p_width && XGetPixel(t_image, x, y) == 0)
				x++;

			if (x >= p_width)
				break;

			// Found start of opaque region
			uint32_t start_x = x;

			// Find end of opaque region
			while (x < p_width && XGetPixel(t_image, x, y) != 0)
				x++;

			// Add rectangle for this scanline segment
			cairo_rectangle_int_t t_rect;
			t_rect.x = start_x;
			t_rect.y = y;
			t_rect.width = x - start_x;
			t_rect.height = 1;
			cairo_region_union_rectangle(t_region, &t_rect);
		}
	}

	// XDestroyImage is a macro, not a function
	XDestroyImage(t_image);

	// Optimize the region by merging adjacent rectangles vertically
	// Cairo will handle some optimization internally, but we've already done
	// horizontal merging by processing scanlines

	return t_region;
}

// -- tperry 12-11-2025: Check if GTK3/4 native widgets are enabled
static bool use_gtk34_windows()
{
	// -- tperry 15-11-2025: DISABLED - MCGTKWindow is a prototype that uses dlopen()
	// to load system GTK, which defeats static linking. LiveCode's normal rendering
	// already uses statically-linked GTK3 for theme support via lnxgtktheme.cpp.
	// The native widget approach needs a complete rewrite to work with static GTK.
	return false;

	/* Original code - kept for reference
	static int s_use_gtk34 = -1;  // -1 = not checked, 0 = no, 1 = yes

	if (s_use_gtk34 == -1)
	{
		// -- tperry 15-11-2025: Enable GTK3/4 native widgets by default
		// Can be disabled with LIVECODE_USE_GTK34=0
		const char* env = getenv("LIVECODE_USE_GTK34");
		s_use_gtk34 = (env == nullptr || atoi(env) != 0) ? 1 : 0;

		if (s_use_gtk34)
		{
			// Initialize GTK if not already done
			if (!MCGTKCompat::IsInitialized())
			{
				if (!MCGTKCompat::Initialize())
				{
					fprintf(stderr, "Warning: Failed to initialize GTK3/4, falling back to legacy mode\n");
					s_use_gtk34 = 0;
				}
				else
				{
					fprintf(stderr, "GTK3/4 native widgets enabled (version: %s)\n",
					        MCGTKCompat::GetVersionString());
				}
			}
		}
	}

	return s_use_gtk34 == 1;
	*/
}

////////////////////////////////////////////////////////////////////////////////

extern void surface_merge_with_alpha(void *p_pixels, uint4 p_pixel_stride, void *p_alpha, uint4 p_alpha_stride, uint4 p_width, uint4 p_height);

////////////////////////////////////////////////////////////////////////////////

static MCStackUpdateCallback s_update_callback = nil;
static void *s_update_context = nil;

////////////////////////////////////////////////////////////////////////////////

MCStack *MCStack::findstackd(Window w)
{
	if (w == DNULL)
		return NULL;

	if (w == window)
		return this;
	if (substacks != NULL)
	{
		MCStack *tptr = substacks;
		do
		{
			if (w == tptr->window)
				return tptr;
			tptr = (MCStack *)tptr->next();
		}
		while (tptr != substacks);
	}
	return NULL;
}

void MCStack::realize()
{
	if (MCnoui)
	{
		start_externals();
		return;
	}

	if (MCModeMakeLocalWindows())
	{
		MCScreenDC *screen = (MCScreenDC *)MCscreen;

		// IM-2013-10-08: [[ FullscreenMode ]] Don't change stack rect if fullscreen
		/* CODE DELETED */

		MCRectangle t_rect;
		// IM-2014-01-29: [[ HiDPI ]] Convert logical to screen coords
		t_rect = MCscreen->logicaltoscreenrect(view_getrect());

		if (t_rect.width == 0)
			t_rect.width = MCminsize << 4;
		if (t_rect.height == 0)
			t_rect.height = MCminsize << 3;

		// -- tperry 12-11-2025: GTK3/4 native window path (disabled: use_gtk34_windows()
		// always returns false; MCGTKWindow prototype not wired up in HXT).
#if 0
		if (use_gtk34_windows())
		{
			m_gtk_window = new MCGTKWindow();
			if (m_gtk_window->Create(this, t_rect.x, t_rect.y, t_rect.width, t_rect.height))
			{
				MCAutoStringRefAsCString t_title_cstring;
				if (t_title_cstring.Lock(titlestring))
					m_gtk_window->SetTitle(*t_title_cstring);
				window = m_gtk_window->GetGdkWindow();
			}
			else
			{
				delete m_gtk_window;
				m_gtk_window = nullptr;
			}
		}
#endif

		if (getmode() == WM_POPOVER)
		{
			// Native GtkPopover path.
			//
			// This block runs UNCONDITIONALLY for WM_POPOVER, regardless of
			// whether MCStack::window is already set.  openrect() calls
			// destroywindow() when changing modes but does NOT null MCStack::window
			// afterward, so `window` may hold a stale (already-destroyed) GdkWindow
			// pointer from a prior open in a different mode.  We must create a fresh
			// GTK hierarchy and overwrite window before platform_openwindow() runs.
			//
			// Proxy window: 1×1, at screen (0,0), input pass-through.
			// Because the proxy is at the screen origin, widget coordinates
			// equal screen coordinates, so we can pass MCpopoveranchor
			// directly to gtk_popover_set_pointing_to() without translation.

			// Tear down any stale GTK hierarchy from a previous open, without
			// going through the normal wclose() path (MCpopoverstack is not yet
			// set for this new open).  Disconnect "closed" first so that
			// gtk_widget_destroy does not re-enter on_popover_closed().
			if (s_popover_widget != nullptr)
			{
				g_signal_handlers_disconnect_by_func(s_popover_widget,
					(gpointer)on_popover_closed, nullptr);
				s_popover_widget = nullptr;
			}
			if (s_popover_window_ptr != nullptr)
			{
				// Don't write through the old pointer — we're about to replace window.
				s_popover_window_ptr = nullptr;
			}
			if (s_popover_proxy != nullptr)
			{
				gtk_widget_destroy(s_popover_proxy);
				s_popover_proxy = nullptr;
			}
			s_popover_fixed = nullptr;
			s_popover_da    = nullptr;
			if (s_popover_pixbuf != nullptr)
			{
				g_object_unref(s_popover_pixbuf);
				s_popover_pixbuf = nullptr;
			}

			// Build the fresh proxy → fixed → popover → drawing-area hierarchy.
			//
			// IMPORTANT: gtk_popover_new(relative_to) requires relative_to to be a
			// child widget INSIDE a GtkWindow — passing the GtkWindow itself fails
			// GTK's strict ancestor check in _gtk_window_add_popover().
			// We therefore add a GtkFixed as the sole child of the proxy window and
			// use that as relative_to.  The proxy is sized to cover the whole screen
			// and placed at (0,0), so GtkFixed coordinates equal screen coordinates.
			// gtk_popover_set_pointing_to() can then receive MCpopoveranchor directly.
			s_popover_proxy = gtk_window_new(GTK_WINDOW_TOPLEVEL);
			// gtk_window_new() attaches to gdk_display_get_default(), but the
			// engine opened its own GDK display connection (MCdpy) via
			// gdk_display_open().  All engine cursors are created on MCdpy.
			// GDK asserts that gdk_window_get_display(window) ==
			// gdk_cursor_get_display(cursor) in gdk_window_set_cursor_internal(),
			// so W3 (DA) must live on the same GdkDisplay* as MCdpy.
			// gtk_window_set_screen() must be called before realization.
			gtk_window_set_screen(GTK_WINDOW(s_popover_proxy),
			                      gdk_display_get_default_screen(MCdpy));
			gtk_window_set_decorated(GTK_WINDOW(s_popover_proxy), FALSE);
			gtk_window_set_skip_taskbar_hint(GTK_WINDOW(s_popover_proxy), TRUE);
			gtk_window_set_skip_pager_hint  (GTK_WINDOW(s_popover_proxy), TRUE);
			gtk_window_set_accept_focus     (GTK_WINDOW(s_popover_proxy), FALSE);
			gtk_window_set_focus_on_map     (GTK_WINDOW(s_popover_proxy), FALSE);
			gtk_widget_set_app_paintable(s_popover_proxy, TRUE);
			// RGBA visual so the proxy renders fully transparent.
			GdkScreen *t_gscreen = gtk_widget_get_screen(s_popover_proxy);
			GdkVisual *t_rgba    = gdk_screen_get_rgba_visual(t_gscreen);
			if (t_rgba != nullptr)
				gtk_widget_set_visual(s_popover_proxy, t_rgba);
			// Cover the whole screen so any anchor coordinate is valid in fixed-space.
			gint t_sw = gdk_screen_get_width(t_gscreen);
			gint t_sh = gdk_screen_get_height(t_gscreen);
			gtk_window_set_default_size(GTK_WINDOW(s_popover_proxy), t_sw, t_sh);
			gtk_window_move(GTK_WINDOW(s_popover_proxy), 0, 0);

			// GtkFixed fills the proxy — this is the relative_to widget.
			// Its coordinate space == screen coordinates (proxy is at 0,0).
			s_popover_fixed = gtk_fixed_new();
			gtk_container_add(GTK_CONTAINER(s_popover_proxy), s_popover_fixed);

			// GtkPopover relative to the fixed widget (a proper child of the window).
			s_popover_widget = gtk_popover_new(s_popover_fixed);
			// modal=FALSE: disable GTK's built-in auto-dismiss handler.
			// GTK's handler fires on button-press when event->window != W2
			// (the popover's own GdkWindow), which includes the DA (W3) — so it
			// dismisses on every inside click.  We manage dismissal ourselves:
			// the full-screen proxy (override-redirect, no empty input shape)
			// intercepts all outside clicks; lnxdclnx.cpp drives wclose().
			gtk_popover_set_modal(GTK_POPOVER(s_popover_widget), FALSE);

			// Preferred position from MCpopoveredge.
			GtkPositionType t_pos = GTK_POS_BOTTOM;
			switch (MCpopoveredge)
			{
				case KMCPlatformWindowEdgeTop:   t_pos = GTK_POS_TOP;    break;
				case kMCPlatformWindowEdgeLeft:  t_pos = GTK_POS_LEFT;   break;
				case kMCPlatformWindowEdgeRight: t_pos = GTK_POS_RIGHT;  break;
				default:                         t_pos = GTK_POS_BOTTOM; break;
			}
			gtk_popover_set_position(GTK_POPOVER(s_popover_widget), t_pos);

			// GtkDrawingArea sized to the popover stack's content.
			MCRectangle t_rect = MCscreen->logicaltoscreenrect(view_getrect());
			if (t_rect.width  == 0) t_rect.width  = MCminsize << 4;
			if (t_rect.height == 0) t_rect.height = MCminsize << 3;
			s_popover_da = gtk_drawing_area_new();
			gtk_widget_set_size_request(s_popover_da, t_rect.width, t_rect.height);
			// GtkDrawingArea requests no input events by default.  Without an
			// explicit event mask, X11 delivers button press / motion / etc. to
			// the nearest ancestor (W2, the popover GdkWindow) instead of W3
			// (the DA GdkWindow).  MCdispatcher only knows about W3, so wmdown /
			// wmfocus on W2 would return nullptr and nothing would fire.  Request
			// the full set of pointer and keyboard events the engine needs.
			gtk_widget_add_events(s_popover_da,
				GDK_BUTTON_PRESS_MASK   |
				GDK_BUTTON_RELEASE_MASK |
				GDK_POINTER_MOTION_MASK |
				GDK_BUTTON_MOTION_MASK  |
				GDK_ENTER_NOTIFY_MASK   |
				GDK_LEAVE_NOTIFY_MASK   |
				GDK_KEY_PRESS_MASK      |
				GDK_KEY_RELEASE_MASK    |
				GDK_SCROLL_MASK);
			gtk_container_add(GTK_CONTAINER(s_popover_widget), s_popover_da);

			// Proxy draw: clear to transparent so it doesn't paint an opaque
			// background over the full screen (RGBA visual alone is not enough
			// without explicitly clearing the cairo surface to alpha=0).
			g_signal_connect(s_popover_proxy, "draw",   G_CALLBACK(on_popover_proxy_draw), nullptr);
			// Draw callback blits s_popover_pixbuf (saved in Unlock()).
			g_signal_connect(s_popover_da,    "draw",   G_CALLBACK(on_popover_da_draw),    nullptr);
			// Closed callback drives engine wclose() when GTK dismisses.
			g_signal_connect(s_popover_widget,"closed", G_CALLBACK(on_popover_closed),     nullptr);

			// Pre-allocate the DA to its final size BEFORE realization.
			//
			// gtk_widget_set_size_request() (above) sets the preferred-size hint
			// only — it does not update the widget's GTK allocation.  When
			// gtk_widget_realize() creates the GdkWindow it uses the allocation,
			// not the size request.  An unrealized widget's default allocation is
			// the GTK sentinel (-1×-1), which GDK clamps to 1×1, so the GdkWindow
			// is born 1×1.  gdk_window_resize() can fix this later, but only if
			// the X11 ConfigureWindow round-trip completes before the first "draw"
			// signal fires — a race that cannot be reliably won.
			//
			// Calling gtk_widget_size_allocate() here, before any realize call,
			// sets the allocation to the correct pixel size.  When the realize
			// calls below create the GdkWindow they see w×h and create it at w×h
			// from the start — no post-realize resize, no race.
			{
				GtkAllocation t_da_alloc;
				t_da_alloc.x      = 0;
				t_da_alloc.y      = 0;
				t_da_alloc.width  = (gint)t_rect.width;
				t_da_alloc.height = (gint)t_rect.height;
				gtk_widget_size_allocate(s_popover_da, &t_da_alloc);
			}

			// Force the DA to use the system (RGB24/opaque) visual, not the
			// RGBA visual inherited from GtkPopover.  MCX11PutImage on an
			// RGB24 window produces correct colours; the RGBA visual causes
			// R↔B channel swap on this system's GDK/cairo stack.
			// gtk_widget_set_visual() MUST be called before realize().
			{
				GdkScreen *t_screen = gdk_screen_get_default();
				GdkVisual *t_sys_vis = gdk_screen_get_system_visual(t_screen);
				gtk_widget_set_visual(s_popover_da, t_sys_vis);
			}

			// Realize the hierarchy to create GdkWindows (without mapping).
			gtk_widget_realize(s_popover_proxy);
			gtk_widget_realize(s_popover_fixed);
			gtk_widget_realize(s_popover_widget);
			gtk_widget_realize(s_popover_da);

			// Make the proxy override-redirect so it sits above all WM-managed
			// windows (including the main HyperXTalk window).  Without this,
			// the WM places the proxy behind existing windows and the GtkPopover
			// (a sub-window of the proxy) is never visible.
			gdk_window_set_override_redirect(gtk_widget_get_window(s_popover_proxy), TRUE);

			// The proxy covers the full screen with override-redirect, so it
			// physically intercepts all pointer events outside the popover area.
			// We rely on this to detect outside clicks — do NOT set an empty input
			// shape here; that would make the proxy pass-through and we would
			// never receive the GDK_BUTTON_PRESS events needed for dismiss logic.

			// Engine renders into the drawing area's GdkWindow.
			window = gtk_widget_get_window(s_popover_da);
			// Store &window so MCLinuxPopoverClose() can null it (protected access
			// is legal here — realize() is an MCStack member function).
			s_popover_window_ptr = &window;

			gdk_display_sync(MCdpy);
			start_externals();
			return;
		}

		if (window == nullptr)
		{
			// All other modes: raw GDK_WINDOW_TOPLEVEL.
			GdkWindowAttr gdkwa;
			guint gdk_valid_wa;
			gdk_valid_wa = GDK_WA_X|GDK_WA_Y|GDK_WA_VISUAL;
			gdkwa.x = t_rect.x;
			gdkwa.y = t_rect.y;
			gdkwa.width = t_rect.width;
			gdkwa.height = t_rect.height;
			gdkwa.wclass = GDK_INPUT_OUTPUT;
			gdkwa.window_type = GDK_WINDOW_TOPLEVEL;
			gdkwa.visual = screen->getvisual();
			// -- tperry 12-11-2025: GTK3 removed colormap from GdkWindowAttr, handled automatically
			gdkwa.event_mask = GDK_ALL_EVENTS_MASK & ~GDK_POINTER_MOTION_HINT_MASK;

			window = gdk_window_new(screen->getroot(), &gdkwa, gdk_valid_wa);
		} // if (window == nullptr)

#ifdef MODE_DEVELOPMENT
        // Set _NET_WM_ICON on the first top-level window so the taskbar,
        // alt-tab switcher, and dock show the app icon.
        // gdk_window_set_icon_list() works on GdkWindows directly (unlike
        // gtk_window_set_default_icon_from_file which requires GtkWindow).
        // Only do this once — subsequent windows inherit the icon.
        {
            static bool s_icon_set = false;
            if (!s_icon_set)
            {
                static const char k_icon_rel[] =
                    "/usr/share/icons/hicolor/256x256/apps/hyperxtalk.png";
                char t_icon[PATH_MAX] = {};

                // 1. $APPDIR set by AppImage runtime.
                const char *t_appdir = getenv("APPDIR");
                if (t_appdir)
                    snprintf(t_icon, sizeof(t_icon), "%s%s",
                             t_appdir, k_icon_rel);

                // 2. Relative to our executable.
                if (t_icon[0] == '\0' || access(t_icon, F_OK) != 0)
                {
                    char t_exe[PATH_MAX] = {};
                    ssize_t t_len = readlink("/proc/self/exe", t_exe,
                                             sizeof(t_exe) - 1);
                    if (t_len > 0)
                    {
                        t_exe[t_len] = '\0';
                        char *t_sep = strrchr(t_exe, '/');
                        if (t_sep) *t_sep = '\0';

                        snprintf(t_icon, sizeof(t_icon),
                                 "%s/..%s", t_exe, k_icon_rel);
                        if (access(t_icon, F_OK) != 0)
                            snprintf(t_icon, sizeof(t_icon),
                                     "%s/hyperxtalk.png", t_exe);
                    }
                }

                if (t_icon[0] != '\0' && access(t_icon, F_OK) == 0)
                {
                    GdkPixbuf *t_pb = gdk_pixbuf_new_from_file(t_icon, NULL);
                    if (t_pb != NULL && window != nullptr)
                    {
                        GList *t_list = g_list_append(NULL, t_pb);
                        gdk_window_set_icon_list(window, t_list);
                        g_list_free(t_list);
                        g_object_unref(t_pb);
                        s_icon_set = true;
                    }
                }
            }
        }
#endif // MODE_DEVELOPMENT

        // FG-2014-07-30: [[ Bugfix 12905 ]]
        // This is necessary otherwise the window manager might ignore the
        // position that we have specified for the new window
        view_platform_setgeom(t_rect);

        // This is necessary to be able to receive drag-and-drop events
        gdk_window_register_dnd(window);

        if (screen->get_backdrop() != DNULL)
            gdk_window_set_transient_for(window, screen->get_backdrop());

		loadwindowshape();
		// -- tperry 12-11-2025: GTK3 removed gdk_window_shape_combine_mask, use cairo_region_t
		if (m_window_shape != nil && m_window_shape -> is_sharp)
		{
			Pixmap t_pixmap = (Pixmap)m_window_shape->handle;
			cairo_region_t* t_region = pixmap_to_region(t_pixmap, m_window_shape->width, m_window_shape->height);
			if (t_region != nullptr)
			{
				gdk_window_shape_combine_region(window, t_region, 0, 0);
				cairo_region_destroy(t_region);
			}
		}

        // At least one window has been created so startup is complete
        gdk_notify_startup_complete();

        // DEBUGGING
        //gdk_window_set_debug_updates(TRUE);
        //gdk_window_invalidate_rect(window, NULL, TRUE);
        //gdk_window_process_all_updates();

		gdk_display_sync(MCdpy);
	}

	start_externals();
}

void MCStack::setmodalhints()
{
	if (mode == WM_MODAL || mode == WM_SHEET)
	{
		Window t_window = nullptr;
		if (mode == WM_SHEET)
		{
			t_window = getparentwindow();
		}

		if (nullptr == t_window && MCtopstackptr.IsValid())
		{
			t_window = MCtopstackptr->getwindow();
		}
		gdk_window_set_transient_for(window, t_window);
		gdk_window_set_modal_hint(window, TRUE);
	}
}

// IM-2013-10-08: [[ FullscreenMode ]] Separate out window sizing hints
void MCStack::setsizehints(void)
{
	if (!opened || MCnoui || window == DNULL)
		return;

	if (opened)
	{
		// IM-2013-08-12: [[ ResIndependence ]] Use device coordinates when setting WM hints
		GdkGeometry t_geo;
        gint t_flags = 0;
		if (flags & F_RESIZABLE)
		{
			// IM-2013-10-18: [[ FullscreenMode ]] Assume min/max sizes in view coords
			// for resizable stacks - transform to device coords
			MCRectangle t_minrect, t_maxrect;
			t_minrect = MCRectangleMake(0, 0, minwidth, minheight);
			t_maxrect = MCRectangleMake(0, 0, maxwidth, maxheight);

			// IM-2014-01-29: [[ HiDPI ]] Convert logical to screen coords
			t_minrect = MCscreen->logicaltoscreenrect(t_minrect);
			t_maxrect = MCscreen->logicaltoscreenrect(t_maxrect);

            t_geo.min_width = t_minrect.width;
            t_geo.max_width = t_maxrect.width;
            t_geo.min_height = t_minrect.height;
            t_geo.max_height = t_maxrect.height;
            t_flags |= GDK_HINT_MIN_SIZE|GDK_HINT_MAX_SIZE;
		}
		else
		{
			// IM-2014-01-29: [[ HiDPI ]] Convert logical to screen coords
			MCRectangle t_device_rect;
			t_device_rect = MCscreen->logicaltoscreenrect(view_getrect());

			t_geo.min_width = t_geo.max_width = t_device_rect.width;
            t_geo.min_height = t_geo.max_height = t_device_rect.height;
            t_flags |= GDK_HINT_MIN_SIZE|GDK_HINT_MAX_SIZE;
		}

        t_geo.win_gravity = GDK_GRAVITY_STATIC;
        t_flags |= GDK_HINT_WIN_GRAVITY;

        gdk_window_set_geometry_hints(window, &t_geo, GdkWindowHints(t_flags));
	}
}

void MCStack::sethints()
{
	if (!opened || MCnoui || window == DNULL)
		return;

    // For native GtkPopover, GTK manages all window-manager hints internally.
    // The drawing area's GdkWindow is a child window; calling X11 toplevel-only
    // functions (type hint, override-redirect, group) on it is invalid and can
    // trigger X errors that destroy the widget hierarchy.
    if (getmode() == WM_POPOVER && s_popover_da != nullptr)
        return;

    // Choose the appropriate type hint for the window
    GdkWindowTypeHint t_type_hint = GDK_WINDOW_TYPE_HINT_NORMAL;

    // XFCE workaround: Treat palette windows as modeless on XFCE
    // XFCE has severe focus management issues with UTILITY windows
    Window_mode t_effective_mode = mode;
    const char *desktop = getenv("XDG_CURRENT_DESKTOP");
    bool is_xfce = (desktop && (strstr(desktop, "XFCE") || strstr(desktop, "xfce")));
    if (is_xfce && mode == WM_PALETTE)
        t_effective_mode = WM_MODELESS;

    switch (t_effective_mode)
    {
        case WM_CLOSED:
        case WM_TOP_LEVEL:
        case WM_TOP_LEVEL_LOCKED:
        case WM_MODELESS:
            break;

        case WM_PALETTE:
            t_type_hint = GDK_WINDOW_TYPE_HINT_UTILITY;
            break;

        case WM_MODAL:
        case WM_SHEET:
            t_type_hint = GDK_WINDOW_TYPE_HINT_DIALOG;
            break;

        case WM_PULLDOWN:
            t_type_hint = GDK_WINDOW_TYPE_HINT_DROPDOWN_MENU;
            break;

        case WM_POPUP:
        case WM_OPTION:
        case WM_CASCADE:
            t_type_hint = GDK_WINDOW_TYPE_HINT_POPUP_MENU;
            break;

        case WM_POPOVER:
            // DROPDOWN_MENU is the hint compositors (picom, mutter, kwin) use
            // to decide whether to apply a drop-shadow to override-redirect
            // windows.  UTILITY is typically not shadowed when override-redirect.
            t_type_hint = GDK_WINDOW_TYPE_HINT_DROPDOWN_MENU;
            break;

        case WM_COMBO:
            t_type_hint = GDK_WINDOW_TYPE_HINT_COMBO;
            break;

        case WM_ICONIC:
            break;

        case WM_DRAWER:
            t_type_hint = GDK_WINDOW_TYPE_HINT_DIALOG;
            break;

        case WM_TOOLTIP:
            t_type_hint = GDK_WINDOW_TYPE_HINT_TOOLTIP;
            break;
    }

    gdk_window_set_type_hint(window, t_type_hint);

    // HXT: [[ ShowInTaskbar ]] Every time the window is opened.
    updateshowintaskbar();

    // XFCE workaround: Set additional hints for palette windows to prevent focus issues
    if (is_xfce && mode == WM_PALETTE)
    {
        // Tell XFCE not to give focus to palette windows
        gdk_window_set_accept_focus(window, FALSE);
        gdk_window_set_focus_on_map(window, FALSE);
    }

    // Palette windows must always float above the main stack and above any
    // native browser layers (which live in separate GTK_WINDOW_TOPLEVEL
    // windows in Mutter's NORMAL layer).
    //
    // Under XWayland + Mutter, gdk_window_restack() is ignored for managed
    // windows, so client-requested Z-order changes have no effect.  The only
    // reliable mechanism is _NET_WM_STATE_ABOVE, which places the window in
    // Mutter's TOP layer (above all NORMAL/UTILITY windows).  This matches
    // macOS/Windows palette behaviour where tool panels float above all
    // application content windows.
    if (mode == WM_PALETTE)
        gdk_window_set_keep_above(window, TRUE);

    // All popup/menu modes (including WM_POPOVER) use override-redirect so the
    // WM does not intercept positioning or add decorations.
    if (mode >= WM_PULLDOWN && mode <= WM_LICENSE)
    {
        gdk_window_set_override_redirect(window, TRUE);
    }
    else
    {
        gdk_window_set_override_redirect(window, FALSE);
    }

    // TODO: initial input focus and initial window state
	//whints.input = MCpointerfocus;
	//whints.initial_state = flags & F_START_UP_ICONIC ? IconicState:NormalState;

    gdk_window_set_group(window, ((MCScreenDC*)MCscreen)->GetNullWindow());

    // GDK does not provide an easy way to change the WM class properties after
    // window creation time. As a result, we have to do it manually.
    x11::XClassHint chints;

	// Use the name of the home stack as the application name for standalones
	// and the HyperXTalk name and version for the IDE
    MCAutoStringRef t_app_name;
    MCAutoStringRefAsCString t_app_name_cstr;
	int t_env = MCModeGetEnvironmentType();
	if (t_env == kMCModeEnvironmentTypeEditor
		|| t_env == kMCModeEnvironmentTypeInstaller
		|| t_env == kMCModeEnvironmentTypeServer)
	{

        MCAutoStringRef t_edition_name;
        if (MCStringCreateMutable(0, &t_app_name) &&
            MCEditionStringFromLicenseClass(MClicenseparameters.license_class, &t_edition_name))
		{
			bool t_success = true;
			if (t_env == kMCModeEnvironmentTypeEditor)
				// Use a stable, version-independent class name so StartupWMClass
				// in the .desktop file never needs updating between releases.
				t_success = MCStringAppendFormat(*t_app_name, "%s", MCapplicationstring);
			else
				t_success = MCStringAppendFormat(*t_app_name, "%s%@_%@_%s", MCapplicationstring, *t_edition_name, MCModeGetEnvironment(), MC_BUILD_ENGINE_SHORT_VERSION);

			if (t_success)
			{
				t_success = MCStringFindAndReplaceChar(*t_app_name, '.', '_', kMCStringOptionCompareExact)
					&& MCStringFindAndReplaceChar(*t_app_name, '-', '_', kMCStringOptionCompareExact);
			}

			if (!t_success)
				t_app_name.Reset();
		}
	}
	else
	{
		t_app_name = MCNameGetString(MCdispatcher->gethome()->getname());
	}

    if (t_app_name_cstr.Lock(*t_app_name))
	{
		chints.res_name = (char*)*t_app_name_cstr;
		chints.res_class = (char*)*t_app_name_cstr;
    	// -- tperry 12-11-2025: GTK3 removed gdk_x11_drawable_get_xid, use gdk_x11_window_get_xid
    	x11::XSetClassHint(x11::gdk_x11_display_get_xdisplay(MCdpy), x11::gdk_x11_window_get_xid(window), &chints);
	}

    // TODO: is this just another way of ensuring on-top-ness?
	//if (mode >= WM_PALETTE)
	//{
	//	uint4 data = 5;
	//	XChangeProperty(MCdpy, window, MClayeratom, XA_CARDINAL, 32,
	//	                PropModeReplace, (unsigned char *)&data, 1);
	//}

    // What decorations and modifications should the window have?
    gint t_decorations = 0;
    gint t_functions = 0;
	if (flags & F_RESIZABLE) // && mode != WM_PALETTE)
	{
        t_decorations = GDK_DECOR_RESIZEH | GDK_DECOR_MAXIMIZE | GDK_DECOR_TITLE;
        t_functions = GDK_FUNC_RESIZE | GDK_FUNC_MOVE | GDK_FUNC_MAXIMIZE | GDK_FUNC_CLOSE;
	}
	else
	{
		t_decorations = GDK_DECOR_TITLE | GDK_DECOR_BORDER;
        t_functions = GDK_FUNC_MOVE | GDK_FUNC_MINIMIZE | GDK_FUNC_CLOSE;
	}

    // TODO: input modality hints
    // (According to the GDK documentation, most WMs ignore the Motif hints anyway)
	switch (t_effective_mode)
	{
        case WM_TOP_LEVEL:
        case WM_TOP_LEVEL_LOCKED:
        case WM_MODELESS:
        case WM_PALETTE:
        case WM_DRAWER:
            t_decorations |= GDK_DECOR_MENU;
            if (t_effective_mode != WM_PALETTE && view_getrect().width > DECORATION_MINIMIZE_WIDTH)
            {
                t_decorations |= GDK_DECOR_MINIMIZE;
                t_functions |= GDK_FUNC_MINIMIZE;
            }

            //mwmhints.input_mode = MWM_INPUT_MODELESS;
            break;
        case WM_LICENSE:
            t_functions = 0;
            //mwmhints.input_mode = MWM_INPUT_SYSTEM_MODAL;
            break;
        default:
            //mwmhints.input_mode = MWM_INPUT_FULL_APPLICATION_MODAL;
            break;
	}

	if (flags & F_DECORATIONS)
	{
        // Set all of the decorations manually
        t_decorations = 0;
        t_functions = 0;

		if ( ( decorations & ( WD_TITLE | WD_MENU | WD_MINIMIZE | WD_MAXIMIZE | WD_CLOSE ) )  && flags & F_RESIZABLE ) //&& mode != WM_PALETTE)
		{
			t_decorations |= GDK_DECOR_RESIZEH;
            t_functions |= GDK_FUNC_RESIZE;
		}

		if (decorations & WD_TITLE)
		{
			t_decorations |= GDK_DECOR_TITLE | GDK_DECOR_BORDER;
		}

		if (decorations & WD_MENU)
		{
			t_decorations |= GDK_DECOR_MENU;
		}

		if (decorations & WD_MINIMIZE)
		{
			t_decorations |= GDK_DECOR_MINIMIZE;
            t_functions |= GDK_FUNC_MINIMIZE;
		}

		if (decorations & WD_MAXIMIZE)
		{
			t_decorations |= GDK_DECOR_MAXIMIZE;
            t_functions |= GDK_FUNC_MAXIMIZE;
		}

		//TS-2007-08-20 Added handler for WD_CLOSE
		if (decorations & WD_CLOSE)
		{
			t_functions |= GDK_FUNC_CLOSE;
		}

		if ( decorations != 0 )
			t_functions |= GDK_FUNC_MOVE;

		//TS
		if ( decorations & WD_SHAPE )
		{
			t_decorations = 0;
		}

	}

    // TODO: test if this comment is still true
	// Gnome gets confused with these set
	//if (flags & F_DECORATIONS)
    //
    // For WM_POPOVER use GDK_DECOR_BORDER (border-only, no title).
    // _MOTIF_WM_HINTS.decorations=0 tells compositors "no frame, no shadow",
    // killing the drop shadow.  A non-zero value keeps shadows active.
    // With _NET_WM_WINDOW_TYPE_UTILITY, modern WMs (Mutter, KWin, Openbox)
    // render no visible border anyway, so this is effectively borderless.
    if (mode == WM_POPOVER)
    {
        gdk_window_set_decorations(window, GDK_DECOR_BORDER);
    }
    else
    {
        gdk_window_set_decorations(window, GdkWMDecoration(t_decorations));
        gdk_window_set_functions(window, GdkWMFunction(t_functions));
    }

	//TS 2007-11-08 : Adding in additional hint _NET_WM_STATE == _NET_WM_STATE_ABOVE if we have set WD_UTILITY (i.e. systemwindow == true)
	if (decorations & WD_UTILITY)
	{
		gdk_window_set_keep_above(window, TRUE);
	}

	// XFCE workaround: Don't restack palette windows on XFCE to avoid focus juggling
	bool skip_restack = false;
	if (mode == WM_PALETTE)
	{
		const char *desktop = getenv("XDG_CURRENT_DESKTOP");
		if (desktop && (strstr(desktop, "XFCE") || strstr(desktop, "xfce")))
			skip_restack = true;
	}

	if (!skip_restack)
		MCstacks->restack(this);
}

void MCStack::destroywindowshape()
{
	if (m_window_shape == nil)
		return;

	// Delete the data ptr (might be null).
	delete[] m_window_shape -> data;

	// If the mask is sharp, then 'handle' is a Pixmap used to set the window
	// shape. Otherwise it is nil.
	// -- tperry 12-11-2025: GTK3 removed GdkPixmap, use X11 Pixmap (unsigned long) directly
	if (m_window_shape -> is_sharp)
	{
		Pixmap t_pixmap;
		t_pixmap = (Pixmap)m_window_shape -> handle;
		if (t_pixmap != 0)
			((MCScreenDC*)MCscreen) -> freepixmap(t_pixmap);
	}

	delete m_window_shape;
	m_window_shape = nil;
}

bool MCStack::view_platform_dirtyviewonresize() const
{
	return false;
}

// IM-2014-01-29: [[ HiDPI ]] Placeholder method for Linux HiDPI support
MCRectangle MCStack::view_platform_getwindowrect(void) const
{
	return view_device_getwindowrect();
}

MCRectangle MCStack::view_device_getwindowrect(void) const
{
    GdkRectangle t_frame;
    gdk_window_get_frame_extents(window, &t_frame);
    MCRectangle t_frame_rect;
    t_frame_rect = MCRectangleMake(t_frame . x, t_frame . y, t_frame . width, t_frame . height);

    if (MClockscreen != 0)
    {
        MCRectangle t_content_rect, t_diff_rect;
        MCscreen->platform_getwindowgeometry(window, t_content_rect);
        // the content rect of a window should always be contained (or equal) to the frame rect
        // so compute these 4 margins and then apply them to the rect of the stack
        t_diff_rect.x = rect.x - (t_content_rect.x - t_frame_rect.x);
        t_diff_rect.y = rect.y - (t_content_rect.y - t_frame_rect.y);
        t_diff_rect.width = rect.width + (t_frame_rect.width - t_content_rect.width);
        t_diff_rect.height = rect.height + (t_frame_rect.height - t_content_rect.height);
        return t_diff_rect;
    }

    return t_frame_rect;
}

// IM-2014-01-29: [[ HiDPI ]] Placeholder method for Linux HiDPI support
MCRectangle MCStack::view_platform_setgeom(const MCRectangle &p_rect)
{
	return view_device_setgeom(p_rect, minwidth, minheight, maxwidth, maxheight);
}

// IM-2013-08-12: [[ ResIndependence ]] factor out device-specific window-sizing code
// set window rect to p_rect, returns old window rect
// IM-2014-01-29: [[ HiDPI ]] Parameterize min/max width/height
MCRectangle MCStack::view_device_setgeom(const MCRectangle &p_rect,
	uint32_t p_minwidth, uint32_t p_minheight,
	uint32_t p_maxwidth, uint32_t p_maxheight)
{
	// Get the position of the window in root coordinates
    gint t_root_x, t_root_y;
    gdk_window_get_origin(window, &t_root_x, &t_root_y);

    // Get the dimensions of the window
    gint t_width, t_height;
    t_width = gdk_window_get_width(window);
    t_height = gdk_window_get_height(window);

    MCRectangle t_old_rect;
    t_old_rect = MCU_make_rect(t_root_x, t_root_y, t_width, t_height);

    // For WM_POPOVER with native GtkPopover, the drawing area's GdkWindow is
    // a child managed entirely by GTK.  gdk_window_move_resize() with screen
    // coordinates would misplace it within the popover interior.  GTK handles
    // positioning via gtk_popover_set_pointing_to() in platform_openwindow().
    if (getmode() == WM_POPOVER && s_popover_da != nullptr)
        return t_old_rect;

    // Menus, popups, popovers, and tooltips are all self-positioned — either
    // because they're override-redirect (WM never sees them) or because the
    // engine computes the exact anchor-relative position.  Bypass F_WM_PLACE
    // for all of these so gdk_window_move() is always called.
    bool t_self_positioned = (mode >= WM_PULLDOWN && mode <= WM_LICENSE);

    if (t_self_positioned || !(flags & F_WM_PLACE) || state & CS_BEEN_MOVED)
    {
        GdkGeometry t_geom;
        t_geom.win_gravity = GDK_GRAVITY_STATIC;

        gint t_hints = GDK_HINT_MIN_SIZE|GDK_HINT_MAX_SIZE|GDK_HINT_WIN_GRAVITY;

        if (flags & F_RESIZABLE)
        {
            t_geom.min_width = p_minwidth;
            t_geom.max_width = p_maxwidth;
            t_geom.min_height = p_minheight;
            t_geom.max_height = p_maxheight;
        }
        else
        {
            t_geom.min_width = t_geom.max_width = p_rect.width;
            t_geom.min_height = t_geom.max_height = p_rect.height;
        }

        // By setting these "user" flags, we tell the window manager that we
        // know best and it should not attempt to remove or resize the window
        // according to its preferences.
        if (t_self_positioned || !(flags & F_WM_PLACE) || (state & CS_BEEN_MOVED))
            t_hints |= GDK_HINT_USER_POS;
        t_hints |= GDK_HINT_USER_SIZE;

        gdk_window_set_geometry_hints(window, &t_geom, GdkWindowHints(t_hints));
        //gdk_window_move_resize(window, p_rect.x, p_rect.y, p_rect.width, p_rect.height);
    }

    if ((t_self_positioned || !(flags & F_WM_PLACE) || state & CS_BEEN_MOVED) && (t_root_x != p_rect.x || t_root_y != p_rect.y))
    {
        if (t_width != p_rect.width || t_height != p_rect.height)
            gdk_window_move_resize(window, p_rect.x, p_rect.y, p_rect.width, p_rect.height);
        else
            gdk_window_move(window, p_rect.x, p_rect.y);
    }
    else
    {
        if (t_width != p_rect.width || t_height != p_rect.height)
            gdk_window_resize(window, p_rect.width, p_rect.height);
    }

    // Set the fullscreen-ness of the window appropriately
    // Use the window manager to set to full screen.
    if (getextendedstate(ECS_FULLSCREEN))
        gdk_window_fullscreen(window);
    else
        gdk_window_unfullscreen(window);

	return t_old_rect;
}

void MCStack::setgeom()
{
	if (!opened)
		return;

	if (window == DNULL)
	{
		state &= ~CS_NEED_RESIZE;
		// MW-2011-08-18: [[ Redraw ]] Update to use redraw.
		MCRedrawLockScreen();
		resize(rect . width, rect . height);
		MCRedrawUnlockScreen();
		mode_setgeom();
		return;
	}

	// IM-2013-10-04: [[ FullscreenMode ]] Use view methods to get / set the stack viewport
	MCRectangle t_old_rect;
	t_old_rect = view_getstackviewport();

	rect = view_setstackviewport(rect);

	state &= ~CS_NEED_RESIZE;

	// IM-2013-10-04: [[ FullscreenMode ]] Return values from view methods are
	// in stack coords so don't need to transform
	if (t_old_rect.x != rect.x || t_old_rect.y != rect.y || t_old_rect.width != rect.width || t_old_rect.height != rect.height)
		resize(t_old_rect.width, t_old_rect.height);

	state &= ~CS_ISOPENING;
}

void MCStack::start_externals()
{
    loadexternals();
}

void MCStack::stop_externals()
{
    destroywindowshape();
    unloadexternals();
}

void MCStack::platform_openwindow(Boolean override)
{
	if (MCModeMakeLocalWindows())
	{
		if (getmode() == WM_POPOVER)
		{
			// Native GtkPopover path.  Track the active popover, set the
			// pointing_to rect, then let GTK show and grab.

			// The GTK hierarchy may not have been created yet.  createwindow()
			// short-circuits with "if (window != nil) return true" when the stack
			// has a stale window pointer from a previous open in a different mode,
			// meaning realize() is never called.  Build the hierarchy on demand here
			// if it is missing — realize() is idempotent for WM_POPOVER (it tears
			// down stale state before rebuilding).
			if (s_popover_widget == nullptr || s_popover_proxy == nullptr)
			{
				realize();
				// If realize() still could not create the hierarchy, bail.
				if (s_popover_widget == nullptr || s_popover_proxy == nullptr)
					return;
			}

			MCpopoverstack = this;

			// The proxy GtkWindow is at screen (0,0), so widget coords are
			// screen coords — pass MCpopoveranchor directly.
			GdkRectangle t_anchor;
			t_anchor.x      = MCpopoveranchor.x;
			t_anchor.y      = MCpopoveranchor.y;
			t_anchor.width  = (MCpopoveranchor.width  > 0) ? MCpopoveranchor.width  : 1;
			t_anchor.height = (MCpopoveranchor.height > 0) ? MCpopoveranchor.height : 1;
			gtk_popover_set_pointing_to(GTK_POPOVER(s_popover_widget), &t_anchor);

			// Map the proxy and show the popover.
			// gtk_popover_popup() maps the popover.  With modal=FALSE, GTK does
			// NOT install a grab or auto-dismiss handler.  Outside-click dismiss
			// is driven by lnxdclnx.cpp: the full-screen proxy (override-redirect,
			// no empty input shape) intercepts all outside clicks, which our
			// GDK_BUTTON_PRESS handler detects via a GdkWindow parent-chain walk.
			//
			// gtk_widget_show_all(proxy) only iterates the proxy's normal widget
			// tree (proxy→GtkFixed).  GtkPopover is registered as a popup of the
			// proxy window, not as a container child, so show_all does NOT recurse
			// into the popover or its children.  gtk_popover_popup() internally
			// calls gtk_widget_show(popover) — non-recursive — so the
			// GtkDrawingArea inside the popover also stays VISIBLE=false.
			// A widget whose VISIBLE flag is false is never mapped and never
			// receives GTK "draw" signals, giving a permanently blank content area.
			//
			// Fix: explicitly show the DA (and any other children) before popup so
			// they are marked visible and get mapped when the popover maps its
			// GdkWindow.
			gtk_widget_show_all(s_popover_proxy);
			gtk_widget_show(s_popover_da);   // must be visible before popover maps

			// Force the DA to have its correct allocation BEFORE gtk_popover_popup().
			//
			// gtk_popover_popup() can emit "draw" signals internally (e.g. during
			// the window-map event processing).  If the DA's GTK allocation is still
			// the uninitialised sentinel (-1×-1) at that point, the cairo context
			// passed to on_popover_da_draw is clipped to an empty region, so
			// cairo_paint() composites nothing — blank content area.
			//
			// Calling gtk_widget_size_allocate() here, before popup, guarantees that
			// any draw fired inside gtk_popover_popup() already has a valid clip.
			// On systems where GTK's layout pass runs before the draw (Ubuntu/Mutter)
			// the allocation is overwritten with the same value on the next layout
			// cycle — safe and harmless.
			// Pre-size the DA's GdkWindow BEFORE gtk_popover_popup().
			//
			// The GdkWindow for the DA was created during MCStack::realize() when
			// the widget's allocation was still the GTK sentinel (1×1).  It
			// persists between opens; GTK only resizes it during its own layout
			// pass, which runs AFTER the first "draw" signal fires.
			//
			// gtk_popover_popup() maps the popover and can fire a synchronous
			// "draw" on the DA immediately.  If the GdkWindow is still 1×1 at
			// that point, the cairo context delivered to on_popover_da_draw is
			// clipped to a 1×1 region — cairo_paint() composites at most one
			// pixel, leaving the content area blank even though s_popover_pixbuf
			// is already populated.
			//
			// Calling gtk_widget_size_allocate() updates GTK's logical allocation
			// (used by the layout pass) but does NOT resize an already-created
			// GdkWindow.  gdk_window_resize() does: it sends X11 ConfigureWindow
			// directly, bypassing the layout pass, so the GdkWindow is w×h
			// before the first draw fires inside gtk_popover_popup().
			//
			// Both calls are safe on an unrealised widget: the DA was realized
			// in MCStack::realize() so gtk_widget_get_window() is non-null, and
			// gdk_window_resize() works on hidden windows.
			{
				GtkAllocation t_da_alloc;
				t_da_alloc.x      = 0;
				t_da_alloc.y      = 0;
				t_da_alloc.width  = rect.width;
				t_da_alloc.height = rect.height;
				gtk_widget_size_allocate(s_popover_da, &t_da_alloc);
			}
			if (rect.width > 0 && rect.height > 0)
			{
				GdkWindow *t_da_win = gtk_widget_get_window(s_popover_da);
				if (t_da_win != nullptr)
				{
					gdk_window_resize(t_da_win, rect.width, rect.height);
					// gdk_window_resize() sends X11 ConfigureWindow but the
					// request is asynchronous: the X11 server may not have
					// processed it by the time gtk_popover_popup() maps the
					// window and fires the first "draw" signal.  If the X11
					// window is still the old size at draw time, the cairo
					// surface is the old size too — cairo_paint() clips to
					// a partial or 1×1 region and the content appears blank.
					//
					// gdk_display_sync() flushes pending requests AND waits
					// for the X11 server to acknowledge them all (XSync), so
					// after this call the ConfigureWindow is guaranteed to
					// have been processed and the X11 window IS rect.w×rect.h
					// before gtk_popover_popup() maps it.
					gdk_display_sync(gdk_display_get_default());
				}
			}

			gtk_popover_popup(GTK_POPOVER(s_popover_widget));

			// Establish the correct X11 stacking order:
			//   W2 (popover) > W1 (proxy) > main HyperXTalk window
			//
			// gtk_popover_popup() may generate FocusIn/FocusOut or ConfigureNotify
			// events that let the main window sneak above the proxy.  Re-raise the
			// proxy first to push it above the main window, then raise the popover
			// above the proxy so pointer events in the popover area go to W2/W3
			// (not to the full-screen proxy).  Without this second raise, the proxy
			// intercepts all clicks — including inside-popover ones — because it
			// sits on top of W2 in the stacking order.
			gdk_window_raise(gtk_widget_get_window(s_popover_proxy));
			gdk_window_raise(gtk_widget_get_window(s_popover_widget));
			gdk_display_flush(MCdpy);

			// Bootstrap: render the first frame now that the popover is fully
			// mapped and the stack is in its "shown" state.
			//
			// Rendering before show/popup could produce a blank pixbuf because
			// LiveCode controls may treat themselves as invisible until their
			// parent stack is shown.  Rendering here — after gtk_popover_popup()
			// and the X11 flush — guarantees the stack is open and controls draw
			// correctly.  s_popover_pixbuf is set by Unlock(), which also calls
			// gtk_widget_queue_draw(); the explicit queue_draw below is a second
			// belt-and-suspenders trigger.
			//
			// Queue draw on the whole GtkPopover (s_popover_widget), not just
			// the DA (s_popover_da).  This forces a full repaint of W2's cairo
			// surface including the DA's area, giving the compositor a fresh
			// snapshot that includes W3's newly painted content.  Without this,
			// the compositor may cache a stale blank frame of W2 taken before
			// W3 painted, leaving the content area visually empty even though
			// cursor hit-testing (which uses X11 events, not the compositor
			// snapshot) works correctly.
			{
				cairo_rectangle_int_t t_crect = {0, 0, rect.width, rect.height};
				cairo_region_t *t_region = cairo_region_create_rectangle(&t_crect);
				onexpose((MCRegionRef)t_region);
				cairo_region_destroy(t_region);
			}
			if (s_popover_widget != nullptr)
				gtk_widget_queue_draw(s_popover_widget);
			return;
		}

		// MW-2010-11-29: Make sure we reset the geometry on the window before
		//   it gets mapped - otherwise we will get upward drift due to StaticGravity
		//   being used.
		setgeom();
		MCscreen -> openwindow(window, override);
		setmodalhints();
	}
}

void MCStack::setopacity(unsigned char p_level)
{
	// If the stack is not ours to open, then we do nothing ('runtime' mode/remoteable
	// window).
	if (!MCModeMakeLocalWindows())
		return;

	gdouble t_opacity;
	t_opacity = gdouble(p_level) / 255.0;

    if (p_level == 255)
        gdk_window_set_opacity(window, 1.0);
    else
        gdk_window_set_opacity(window, t_opacity);
}

void MCStack::updatemodifiedmark(void)
{
}

// MERG-2014-06-02: [[ IgnoreMouseEvents ]] Stub for ignoreMouseEvents.
void MCStack::updateignoremouseevents(void)
{
}

// HXT: [[ ShowInTaskbar ]] Sets _NET_WM_STATE_SKIP_TASKBAR (and SKIP_PAGER,
// so the window stays out of workspace pagers and switchers too). GDK writes
// the state before the window is mapped and asks the window manager to change
// it once it is, so this works on an open window as well as at open time.
// Whether the button really goes is up to the taskbar: most honour it.
void MCStack::updateshowintaskbar(void)
{
    if (window == nullptr)
        return;

    // A popover's window is a child window inside a GtkPopover, which never
    // has a taskbar button: the hints only apply to toplevel windows.
    if (getmode() == WM_POPOVER)
        return;

    gboolean t_skip = m_show_in_taskbar ? FALSE : TRUE;
    gdk_window_set_skip_taskbar_hint(window, t_skip);
    gdk_window_set_skip_pager_hint(window, t_skip);
}

void MCStack::redrawicon(void)
{
}

void MCStack::enablewindow(bool p_enable)
{
	gint t_event_mask;

    if (p_enable)
    {
        t_event_mask = GDK_ALL_EVENTS_MASK & ~GDK_POINTER_MOTION_HINT_MASK;
    }
    else
    {
        t_event_mask = GDK_EXPOSURE_MASK | GDK_STRUCTURE_MASK | GDK_PROPERTY_CHANGE_MASK;
    }

	gdk_window_set_events(window, GdkEventMask(t_event_mask));
}

void MCStack::applyscroll(void)
{
}

void MCStack::clearscroll(void)
{
}

// MERG-2015-10-12: [[ DocumentFilename ]] Stub for documentFilename.
void MCStack::updatedocumentfilename(void)
{
}

////////////////////////////////////////////////////////////////////////////////

void MCBitmapClearRegion(MCBitmap *p_image, int32_t p_x, int32_t p_y, uint32_t p_width, uint32_t p_height)
{
	uint8_t *t_dst_row = (uint8_t*)gdk_pixbuf_get_pixels(p_image) + p_y * gdk_pixbuf_get_rowstride(p_image) + p_x * sizeof(uint32_t);
    for (uint32_t y = 0; y < p_height; y++)
    {
        MCMemoryClear(t_dst_row, p_width * sizeof(uint32_t));
        t_dst_row += gdk_pixbuf_get_rowstride(p_image);
    }
}

////////////////////////////////////////////////////////////////////////////////

static inline MCRectangle MCGRectangleToMCRectangle(const MCGRectangle &p_rect)
{
	return MCU_make_rect(p_rect.origin.x, p_rect.origin.y, p_rect.size.width, p_rect.size.height);
}

////////////////////////////////////////////////////////////////////////////////

// -- tperry 15-11-2025: GTK3 modern API - use cairo_region and window drawing
void MCX11PutImage(GdkDisplay *p_dpy, GdkWindow* d, cairo_region_t* p_clip_region, GdkPixbuf *source, int2 sx, int2 sy,
                          int2 dx, int2 dy, uint2 w, uint2 h)
{
	if (d == nil)
		return;

    // GTK 3.22+ deprecated gdk_cairo_create() - use gdk_window_begin_draw_frame() approach
    // For compatibility with GTK 3.24+, we use the drawing context API
    GdkDrawingContext *t_drawing_context = NULL;
    cairo_t *t_cr = NULL;

    // Begin a draw frame to get a cairo context
    t_drawing_context = gdk_window_begin_draw_frame(d, p_clip_region);

    if (t_drawing_context != NULL)
    {
        t_cr = gdk_drawing_context_get_cairo_context(t_drawing_context);
    }

    if (t_cr != NULL)
    {
        // Set operator to SOURCE to replace (not blend) existing content
        cairo_set_operator(t_cr, CAIRO_OPERATOR_SOURCE);

        // Set the source pixbuf at the destination position
        gdk_cairo_set_source_pixbuf(t_cr, source, dx-sx, dy-sy);

        // At a display scale above 1 cairo enlarges the buffer.  Its default
        // smooth filter blends the edge pixels of each blit with nothing,
        // leaving a see-through outline around every partial redraw.
        cairo_pattern_set_filter(cairo_get_source(t_cr), CAIRO_FILTER_NEAREST);

        // Paint the pixbuf
        cairo_paint(t_cr);
    }

    // End the draw frame
    if (t_drawing_context != NULL)
    {
        gdk_window_end_draw_frame(d, t_drawing_context);
    }
}

// Fast-path blit: paint an already-converted cairo image surface into the
// window.  Same draw-frame dance as MCX11PutImage, minus the per-frame
// gdk_cairo_set_source_pixbuf() conversion (which allocates a fresh surface
// and runs a premultiply loop over every pixel).
static void MCX11PutSurface(GdkWindow *d, cairo_region_t *p_clip_region,
                            cairo_surface_t *p_surface, int2 dx, int2 dy)
{
    if (d == nil || p_surface == nil ||
        cairo_surface_status(p_surface) != CAIRO_STATUS_SUCCESS)
        return;

    GdkDrawingContext *t_drawing_context = gdk_window_begin_draw_frame(d, p_clip_region);
    if (t_drawing_context == NULL)
        return;

    cairo_t *t_cr = gdk_drawing_context_get_cairo_context(t_drawing_context);
    if (t_cr != NULL)
    {
        cairo_set_operator(t_cr, CAIRO_OPERATOR_SOURCE);
        cairo_set_source_surface(t_cr, p_surface, dx, dy);
        // No smoothing when enlarging: see MCX11PutImage.
        cairo_pattern_set_filter(cairo_get_source(t_cr), CAIRO_FILTER_NEAREST);
        cairo_paint(t_cr);
    }

    gdk_window_end_draw_frame(d, t_drawing_context);
}

// The engine renders in kMCGPixelFormatNative, which is RGBA byte order on
// Linux; cairo's RGB24/ARGB32 are BGRA in memory on little-endian.  Swap R and
// B in place.  One AND/OR/shift per pixel, no allocation, no premultiply --
// stack windows are opaque, so the alpha byte is ignored (CAIRO_FORMAT_RGB24).
#if defined(__GNUC__) && !defined(__clang__)
__attribute__((optimize("tree-vectorize")))
#endif
static void hxt_swap_red_blue(uint8_t *p_pixels, int p_stride, int p_width, int p_height)
{
    for (int y = 0; y < p_height; y++)
    {
        uint32_t *t_row = (uint32_t *)(p_pixels + (size_t)y * p_stride);
        for (int x = 0; x < p_width; x++)
        {
            uint32_t v = t_row[x];
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
            t_row[x] = (v & 0x00FF00FFu) | ((v >> 16) & 0xFF00u) | ((v & 0xFF00u) << 16);
#else
            t_row[x] = (v & 0xFF00FF00u) | ((v >> 16) & 0xFFu) | ((v & 0xFFu) << 16);
#endif
        }
    }
}

// Reusable frame buffer for the fast path in MCLinuxStackSurface.  Rendering
// is synchronous on Linux, so one buffer normally suffices; if a second
// surface is locked while it is in use (shouldn't happen) we fall back to a
// one-off malloc.  The buffer only grows, to the largest update seen.
static uint8_t *s_frame_buffer        = nullptr;
static size_t   s_frame_buffer_size   = 0;
static bool     s_frame_buffer_in_use = false;

// -- tperry 12-11-2025: GTK3 uses cairo_region_t instead of GdkRegion
bool MCLinuxMCGRegionToRegion(MCGRegionRef p_region, cairo_region_t* &r_region);
void MCLinuxRegionDestroy(cairo_region_t* p_region);

//////////

// MM-2014-07-31: [[ ThreadedRendering ]] Updated to use the new stack surface API.
class MCLinuxStackSurface: public MCStackSurface
{
	MCStack *m_stack;
	MCGRegionRef m_region;

	MCBitmap *m_bitmap;          // slow path only (popover / alpha-masked windows)
	uint8_t *m_pixels;           // render target (fast path buffer or pixbuf data)
	bool m_owns_pixels;          // fast path: m_pixels was malloc'd, not s_frame_buffer
	bool m_fast;                 // true = render into cairo-compatible buffer
	bool m_locked;
	MCGIntegerRectangle m_area;
    MCGRaster m_raster;

public:
	MCLinuxStackSurface(MCStack *p_stack, MCGRegionRef p_region)
	{
		m_stack = p_stack;
		m_region = p_region;
		m_bitmap = nil;
		m_pixels = nullptr;
		m_owns_pixels = false;
		m_fast = false;
		m_locked = false;
    }

	// Fast path (normal opaque windows): render straight into a reusable
	// buffer laid out for cairo, swap R/B in place on Unlock, and blit it with
	// cairo_set_source_surface.  Previously every update allocated a new
	// GdkPixbuf, then gdk_cairo_set_source_pixbuf allocated a second surface
	// and ran a per-pixel premultiply/convert loop before painting.
	//
	// Slow path (unchanged behaviour): popovers, which hand the pixbuf to the
	// GtkDrawingArea draw handler, and windows with a non-sharp alpha mask,
	// whose alpha must survive to the blit.
	bool Lock(void)
	{
		if (m_locked)
			return false;

		MCGIntegerRectangle t_actual_area;
		t_actual_area = MCGRegionGetBounds(m_region);
		if (MCGIntegerRectangleIsEmpty(t_actual_area))
			return false;

		uint32_t t_width = t_actual_area.size.width;
		uint32_t t_height = t_actual_area.size.height;

		MCWindowShape *t_mask = m_stack -> getwindowshape();
		m_fast = !(m_stack->getmode() == WM_POPOVER && s_popover_da != nullptr) &&
		         !(t_mask != nil && !t_mask -> is_sharp);

		m_pixels = nullptr;
		m_owns_pixels = false;

		if (m_fast)
		{
			int t_stride = cairo_format_stride_for_width(CAIRO_FORMAT_RGB24, t_width);
			if (t_stride <= 0)
				return false;
			size_t t_needed = (size_t)t_stride * t_height;

			if (!s_frame_buffer_in_use)
			{
				if (s_frame_buffer_size < t_needed)
				{
					free(s_frame_buffer);
					s_frame_buffer = (uint8_t *)malloc(t_needed);
					s_frame_buffer_size = (s_frame_buffer != nullptr) ? t_needed : 0;
				}
				if (s_frame_buffer != nullptr)
				{
					m_pixels = s_frame_buffer;
					s_frame_buffer_in_use = true;
				}
			}

			if (m_pixels == nullptr)
			{
				m_pixels = (uint8_t *)malloc(t_needed);
				m_owns_pixels = true;
			}

			if (m_pixels == nullptr)
				return false;

			m_raster . stride = t_stride;
		}
		else
		{
			m_bitmap = ((MCScreenDC*)MCscreen)->createimage(32, t_width, t_height, false, 0x00);
			if (m_bitmap == nil)
				return false;

			m_pixels = gdk_pixbuf_get_pixels(m_bitmap);
			m_raster . stride = gdk_pixbuf_get_rowstride(m_bitmap);
		}

		m_raster . format = kMCGRasterFormat_ARGB;
		m_raster . width = t_width;
		m_raster . height = t_height;
		m_raster . pixels = m_pixels;
		m_area = t_actual_area;
		m_locked = true;

		return true;
	}

	void Unlock(void)
	{
		Unlock(true);
	}

	void Unlock(bool p_update)
	{
		if (!m_locked)
			return;

		if (p_update && m_fast)
		{
			hxt_swap_red_blue(m_pixels, m_raster.stride, m_area.size.width, m_area.size.height);

			cairo_surface_t *t_surface =
				cairo_image_surface_create_for_data(m_pixels, CAIRO_FORMAT_RGB24,
				                                    m_area.size.width, m_area.size.height,
				                                    m_raster.stride);

			cairo_region_t* t_region;
			t_region = nil;
			/* UNCHECKED */ MCLinuxMCGRegionToRegion(m_region, t_region);

			MCX11PutSurface(m_stack->getwindow(), t_region, t_surface, m_area.origin.x, m_area.origin.y);

			MCLinuxRegionDestroy(t_region);
			cairo_surface_destroy(t_surface);
		}
		else if (p_update)
		{
			MCWindowShape *t_mask;
			t_mask = m_stack -> getwindowshape();
			if (t_mask != nil && !t_mask -> is_sharp)
			{
				if (m_area.origin.x + (int32_t) m_area.size.width > (int32_t) t_mask->width)
					MCBitmapClearRegion(m_bitmap, t_mask->width, 0, m_area.origin.x + m_area.size.width - t_mask->width, m_area.size.height);
				if (m_area.origin.y + (int32_t) m_area.size.height > (int32_t) t_mask->height)
					MCBitmapClearRegion(m_bitmap, 0, t_mask->height, m_area.size.width, m_area.origin.y + m_area.size.height - t_mask->height);

				uint32_t t_width = 0;
				uint32_t t_height = 0;
				if (t_mask->width > m_area.origin.x)
					t_width = MCMin((uint32_t)(t_mask->width - m_area.origin.x), m_area.size.width);
				if (t_mask->height > m_area.origin.y)
					t_height = MCMin((uint32_t)(t_mask->height - m_area.origin.y), m_area.size.height);

				void *t_src_ptr;
				t_src_ptr = t_mask -> data + m_area.origin.y * t_mask -> stride + m_area.origin.x;
				surface_merge_with_alpha(m_raster.pixels, m_raster.stride, t_src_ptr, t_mask -> stride, t_width, t_height);
			}

		if (m_stack->getmode() == WM_POPOVER && s_popover_da != nullptr)
		{
			// Save the rendered frame and ask GTK to redraw the DA.
			// on_popover_da_draw() blits s_popover_pixbuf via the cairo_t
			// that GTK provides, which is correct now that the DA uses the
			// system RGB24 visual (set in realize() before realization).
			// We do NOT call MCX11PutImage here: painting via both the GTK
			// draw-signal cr and gdk_window_begin_draw_frame on the same
			// window causes conflicts that erase content on some compositors.
			if (s_popover_pixbuf != nullptr)
				g_object_unref(s_popover_pixbuf);
			g_object_ref(m_bitmap);
			s_popover_pixbuf = m_bitmap;
			gtk_widget_queue_draw(s_popover_da);
		}
		else
		{
			cairo_region_t* t_region;
			t_region = nil;

			/* UNCHECKED */ MCLinuxMCGRegionToRegion(m_region, t_region);

			MCX11PutImage(((MCScreenDC*)MCscreen)->getDisplay(), m_stack->getwindow(), t_region, m_bitmap, 0, 0, m_area.origin.x, m_area.origin.y, m_area.size.width, m_area.size.height);

			MCLinuxRegionDestroy(t_region);
		}
		}

		if (m_bitmap != nil)
			((MCScreenDC*)MCscreen)->destroyimage(m_bitmap);
		m_bitmap = nil;

		if (m_fast && m_pixels != nullptr)
		{
			if (m_owns_pixels)
				free(m_pixels);
			else
				s_frame_buffer_in_use = false;
		}
		m_pixels = nullptr;
		m_owns_pixels = false;
		m_locked = false;
	}

	bool LockGraphics(MCGIntegerRectangle p_area, MCGContextRef& r_context, MCGRaster &r_raster)
	{
		MCGRaster t_raster;
		MCGIntegerRectangle t_locked_area;
		if (LockPixels(p_area, t_raster, t_locked_area))
		{
            MCGContextRef t_context;
			if (MCGContextCreateWithRaster(t_raster, t_context))
			{
				// Set origin
				MCGContextTranslateCTM(t_context, -t_locked_area . origin.x, -t_locked_area . origin.y);

				// Set clipping rect
                MCGContextClipToRegion(t_context, m_region);
				MCGContextClipToRect(t_context, MCGIntegerRectangleToMCGRectangle(t_locked_area));

				r_context = t_context;
                r_raster = t_raster;

				return true;
			}

			UnlockPixels(t_locked_area, t_raster);
		}

		return false;
	}

	void UnlockGraphics(MCGIntegerRectangle p_area, MCGContextRef p_context, MCGRaster &p_raster)
	{
		if (p_context == nil)
			return;

		MCGContextRelease(p_context);
		UnlockPixels(p_area, p_raster);
	}

	bool LockPixels(MCGIntegerRectangle p_area, MCGRaster &r_raster, MCGIntegerRectangle &r_locked_area)
	{
		if (!m_locked)
			return false;

        MCGIntegerRectangle t_bounds;
        t_bounds = MCGRegionGetBounds(m_region);

        MCGIntegerRectangle t_actual_area;
        t_actual_area = MCGIntegerRectangleIntersection(p_area, MCGRegionGetBounds(m_region));

        if (MCGIntegerRectangleIsEmpty(t_actual_area))
            return false;

        uint8_t *t_bits;
        t_bits = (uint8_t*) m_raster . pixels + (t_actual_area . origin . y - t_bounds . origin . y) * m_raster.stride + (t_actual_area . origin . x - t_bounds . origin . x) * sizeof(uint32_t);
        r_raster . width = t_actual_area . size . width ;
        r_raster . height = t_actual_area . size . height;
        r_raster . stride = m_raster . stride;
        r_raster . format = kMCGRasterFormat_xRGB;
        r_raster . pixels = t_bits;

		r_locked_area = t_actual_area;

        return true;
	}

	void UnlockPixels(MCGIntegerRectangle p_area, MCGRaster &p_raster)
	{

	}

	bool LockTarget(MCStackSurfaceTargetType p_type, void*& r_context)
	{
		return false;
	}

	void UnlockTarget(void)
	{
	}

	bool Composite(MCGRectangle p_dst_rect, MCGImageRef p_src, MCGRectangle p_src_rect, MCGFloat p_alpha, MCGBlendMode p_blend)
	{
		bool t_success = true;

        MCGIntegerRectangle t_bounds;
        MCGContextRef t_context = nil;
        MCGRaster t_raster;
		if (t_success)
        {
            t_bounds = MCGRectangleGetBounds(p_dst_rect);
            t_success = LockGraphics(t_bounds, t_context, t_raster);
        }

		if (t_success)
		{
            // MW-2013-11-08: [[ Bug ]] Make sure we set the blend/alpha on the context.
			MCGContextSetBlendMode(t_context, p_blend);
			MCGContextSetOpacity(t_context, p_alpha);

            // MM-2014-01-27: [[ UpdateImageFilters ]] Updated to use new libgraphics image filter types (was nearest).
			MCGContextDrawRectOfImage(t_context, p_src, p_src_rect, p_dst_rect, kMCGImageFilterNone);
		}

		UnlockGraphics(t_bounds, t_context, t_raster);

		return t_success;
	}
};

// IM-2014-01-29: [[ HiDPI ]] Placeholder method for Linux HiDPI support
void MCStack::view_platform_updatewindow(MCRegionRef p_region)
{
	view_device_updatewindow(p_region);
}

static bool filter_expose(GdkEvent *p_event, void *p_window)
{
    return p_event->any.window == p_window && (p_event->type == GDK_EXPOSE || p_event->type == GDK_DAMAGE);
}

void MCStack::view_device_updatewindow(MCRegionRef p_region)
{
	MCRegionRef t_update_region;
	t_update_region = nil;

    GdkEvent *t_event;
    while (((MCScreenDC*)MCscreen)->GetFilteredEvent(filter_expose, t_event, window))
    {
        if (t_update_region == nil)
            MCRegionCreate(t_update_region);

        MCRegionIncludeRect(t_update_region, MCU_make_rect(t_event->expose.area.x, t_event->expose.area.y, t_event->expose.area.width, t_event->expose.area.height));
    }

	if (t_update_region != nil)
		MCRegionAddRegion(t_update_region, p_region);
	else
		t_update_region = p_region;

	onexpose(t_update_region);

	if (t_update_region != p_region)
		MCRegionDestroy(t_update_region);
}

void MCStack::view_platform_updatewindowwithcallback(MCRegionRef p_region, MCStackUpdateCallback p_callback, void *p_context)
{
	s_update_callback = p_callback;
	s_update_context = p_context;
	view_platform_updatewindow(p_region);
	s_update_callback = nil;
	s_update_context = nil;
}

void MCStack::onexpose(MCRegionRef p_region)
{
    // TODO [[ HiDPI ]]: set view_setbackingscale(MCLinuxGetLogicalToScreenScale())
    // here once MCLinuxStackSurface creates surfaces at physical pixel dimensions.
    // Currently the surface is created at logical pixel size and blitted via
    // MCX11PutImage, bypassing GDK's scaling layer.  Setting backing scale > 1
    // causes the tilecache to render at Nx but the output raster stays 1x,
    // garbling the display.  XWayland already handles logical→physical scaling
    // at the compositor level so no additional scale is needed in this path.

    MCLinuxStackSurface t_surface(this, (MCGRegionRef)p_region);
    if (t_surface.Lock())
    {
        if (s_update_callback == nil)
            view_surface_redrawwindow(&t_surface, (MCGRegionRef)p_region);
        else
            s_update_callback(&t_surface, p_region, s_update_context);

        t_surface.Unlock();
    }
}

////////////////////////////////////////////////////////////////////////////////

bool MCStack::configure_window_buffer()
{
	return true;
}

void MCStack::release_window_buffer()
{
}

////////////////////////////////////////////////////////////////////////////////
