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

// Warning: X headers define True and False!

#include "lnxprefix.h"

#include "globdefs.h"
#include "objdefs.h"
#include "parsedef.h"
#include "filedefs.h"
#include "mcstring.h"
#include "util.h"
#include "globals.h"

#include <string.h>
#include "stack.h"
#include "stacklst.h"
#include "redraw.h"

#include "mctheme.h"
#include "context.h"
#include "lnxgtkthemedrawing.h"
#include "lnxtheme.h"
#include "lnximagecache.h"
#include "card.h"

#include <gdk/gdkx.h>
#include <gtk/gtk.h>
#include <gio/gio.h>   // GDBusConnection, GSettings, g_bus_get_sync

#define FIXED_THUMB_SIZE 17

typedef struct _gtkinfo
{
	int flags ;
}
MCGtkWidgetInfo;

static int4 gtktracksize = 0;

extern void gtk_init(void);

//inline functions and structures

inline void gdk_copy_rect(const GdkRectangle &src, GdkRectangle &dest)
{
	dest.x = src.x;
	dest.y = src.y;
	dest.width = src.width;
	dest.height = src.height;
}


//UTILITY FUNCTIONS
static GdkRectangle MCRectangleToGdkRectangle(const MCRectangle &rect)
{

	GdkRectangle ret;
	ret.x = rect.x;
	ret.y = rect.y;
	ret.width = rect.width;
	ret.height = rect.height;
	return ret;
}

static GtkWidgetState WThemeStateToGtkWidgetState(const MCWidgetInfo &winfo)
{
	GtkWidgetState ret;
	ret.active = (winfo.state & WTHEME_STATE_PRESSED);
	ret.focused = (winfo.state & WTHEME_STATE_HASFOCUS);
	ret.inHover = (winfo.state & WTHEME_STATE_HOVER);
	ret.disabled = (winfo.state & WTHEME_STATE_DISABLED);
	ret.isDefault = (winfo.state & WTHEME_STATE_HASDEFAULT); // only used for buttons (unused)
	ret.canDefault = winfo.type == WTHEME_TYPE_PUSHBUTTON && (winfo.state & WTHEME_STATE_HASDEFAULT); // ditto...
	ret.curpos = 0; // scrollbar only
	ret.maxpos = 0; // ditto..
	return ret;
}

static GtkWidgetState getpartandstate(const MCWidgetInfo &winfo, GtkThemeWidgetType &moztype, gint &flags)
{
	flags = 0;
	GtkWidgetState state = WThemeStateToGtkWidgetState(winfo);
	switch(winfo.type)
	{
	case WTHEME_TYPE_PUSHBUTTON:
		moztype = MOZ_GTK_BUTTON;     //MOZ_GTK_MENUITEMHIGHLIGHT;//
		break;
	case WTHEME_TYPE_CHECKBOX:
		moztype = MOZ_GTK_CHECKBUTTON;
		flags = winfo.state & WTHEME_STATE_HILITED;
		break;
	case WTHEME_TYPE_RADIOBUTTON:
		moztype = MOZ_GTK_RADIOBUTTON;
		flags = winfo.state & WTHEME_STATE_HILITED ? TRUE: FALSE;
		break;
	case WTHEME_TYPE_GROUP_FRAME:
	case WTHEME_TYPE_GROUP_FILL:
		moztype = MOZ_GTK_FRAME;
		break;
	case WTHEME_TYPE_TABPANE:
		moztype = MOZ_GTK_TABPANELS;
		break;
	case WTHEME_TYPE_TAB:
		if(winfo.attributes & WTHEME_ATT_TABFIRSTSELECTED)
			flags |= MOZ_GTK_TAB_FIRST;
		if (winfo.attributes & WTHEME_ATT_TABLEFTEDGE)
			flags |= MOZ_GTK_TAB_BEFORE_SELECTED;
		if(winfo.state & WTHEME_STATE_HILITED)
		{
			flags |= MOZ_GTK_TAB_SELECTED;
			state.active = 0;
		}
		if(winfo.attributes & WTHEME_ATT_TABPOSBOTTOM)
			flags |= MOZ_GTK_TAB_POS_BOTTOM;
		else if(winfo.attributes & WTHEME_ATT_TABPOSLEFT)
			flags |= MOZ_GTK_TAB_POS_LEFT;
		else if(winfo.attributes & WTHEME_ATT_TABPOSRIGHT)
			flags |= MOZ_GTK_TAB_POS_RIGHT;
		else
			flags |= MOZ_GTK_TAB_POS_TOP;
		moztype = MOZ_GTK_TAB;
		break;
	case WTHEME_TYPE_COMBOBUTTON:
		moztype = MOZ_GTK_DROPDOWN_ARROW;
		break;
	case WTHEME_TYPE_COMBOTEXT://comboframes draw like textfields
	case WTHEME_TYPE_TEXTFIELD:
		moztype = MOZ_GTK_ENTRY;
		break;
	case WTHEME_TYPE_TEXTFIELD_FRAME:
		moztype = MOZ_GTK_ENTRY_FRAME;
		break;
	case WTHEME_TYPE_SCROLLBAR_TRACK_VERTICAL:
		moztype = MOZ_GTK_SCROLLBAR_TRACK_VERTICAL;
		break;
	case WTHEME_TYPE_SCROLLBAR_TRACK_HORIZONTAL:
		moztype = MOZ_GTK_SCROLLBAR_TRACK_HORIZONTAL;
		break;
	case WTHEME_TYPE_SCROLLBAR_BUTTON_UP:
		flags = GTK_ARROW_UP;
		moztype = MOZ_GTK_SCROLLBAR_BUTTON;
		break;
	case WTHEME_TYPE_SCROLLBAR_BUTTON_DOWN:
		flags = GTK_ARROW_DOWN;
		moztype = MOZ_GTK_SCROLLBAR_BUTTON;
		break;
	case WTHEME_TYPE_SCROLLBAR_BUTTON_LEFT:
		flags = GTK_ARROW_LEFT;
		moztype = MOZ_GTK_SCROLLBAR_BUTTON;
		break;
	case WTHEME_TYPE_SCROLLBAR_BUTTON_RIGHT:
		flags = GTK_ARROW_RIGHT;
		moztype =MOZ_GTK_SCROLLBAR_BUTTON;
		break;
	case WTHEME_TYPE_SCROLLBAR_THUMB_VERTICAL:
		flags = GTK_ARROW_RIGHT;
		moztype = MOZ_GTK_SCROLLBAR_THUMB_VERTICAL;
		break;
	case WTHEME_TYPE_SCROLLBAR_THUMB_HORIZONTAL:
		flags = GTK_ARROW_RIGHT;
		moztype = MOZ_GTK_SCROLLBAR_THUMB_HORIZONTAL;
		break;
	case WTHEME_TYPE_SCROLLBAR_GRIPPER_HORIZONTAL:
	case WTHEME_TYPE_SCROLLBAR_GRIPPER_VERTICAL:
		flags = GTK_ARROW_RIGHT;
		moztype = MOZ_GTK_GRIPPER;
		break;
	case WTHEME_TYPE_OPTIONBUTTON:
		moztype = MOZ_GTK_OPTIONBUTTON;
		break;
	case WTHEME_TYPE_PULLDOWN:
		// GTK has no distinct pulldown-menu button widget; render as a regular button
		moztype = MOZ_GTK_BUTTON;
		break;
	case WTHEME_TYPE_TOOLTIP:
		moztype = MOZ_GTK_TOOLTIP;
		break;
	case WTHEME_TYPE_PROGRESSBAR_HORIZONTAL:
	case WTHEME_TYPE_PROGRESSBAR_VERTICAL:
		moztype = MOZ_GTK_PROGRESSBAR;
		break;
	case WTHEME_TYPE_PROGRESSBAR_CHUNK:
		// -- tperry 13-11-2025: GTK3 removed GTK_PROGRESS_* constants, use 0 for default horizontal
		flags = 0;  // Left to right is default
		moztype = MOZ_GTK_PROGRESS_CHUNK;
		break;
	case WTHEME_TYPE_PROGRESSBAR_CHUNK_VERTICAL:
		// -- tperry 13-11-2025: GTK3 removed GTK_PROGRESS_* constants, use 1 for vertical
		flags = 1;  // Vertical orientation
		moztype = MOZ_GTK_PROGRESS_CHUNK;
		break;
	case WTHEME_TYPE_LISTBOX:
		moztype = MOZ_GTK_LISTBOX;
		break;
	case WTHEME_TYPE_SMALLSCROLLBAR:
		{
			// FG-2014-07-30: [[ Bugfix 13025 ]] Linux spinboxes were inverted
			moztype = MOZ_GTK_SPINBUTTON;
			if(winfo.part == WTHEME_PART_ARROW_DEC)
			{
				flags = GTK_POS_TOP;
			}
			else if(winfo.part == WTHEME_PART_ARROW_INC)
			{
				flags = GTK_POS_BOTTOM;
			}
			else
			{
				flags = 0;
			}
		}
		break;
	case WTHEME_TYPE_MENUITEMHIGHLIGHT:
		moztype = MOZ_GTK_MENUITEMHIGHLIGHT;
		break;
	case WTHEME_TYPE_SLIDER_FILL_VERTICAL:
		moztype = MOZ_GTK_SCALE_FILL_VERTICAL;
		break;
	case WTHEME_TYPE_SLIDER_FILL_HORIZONTAL:
		moztype = MOZ_GTK_SCALE_FILL_HORIZONTAL;
		break;
	case WTHEME_TYPE_SLIDER_TRACK_VERTICAL:
		moztype = MOZ_GTK_SCALE_TRACK_VERTICAL;
		break;
	case WTHEME_TYPE_SLIDER_TRACK_HORIZONTAL:
		moztype = MOZ_GTK_SCALE_TRACK_HORIZONTAL;
		break;
	case WTHEME_TYPE_SLIDER_THUMB_VERTICAL:
		moztype = MOZ_GTK_SCALE_THUMB_VERTICAL;
		break;
	case WTHEME_TYPE_SLIDER_THUMB_HORIZONTAL:
		moztype = MOZ_GTK_SCALE_THUMB_HORIZONTAL;
		break;
	default:
		moztype = MOZ_GTK_LABEL;
	}
	return state;
}

// ── XDG Desktop Portal dark-mode connection ───────────────────────────────────
// s_portal_bus is opened once by InitPortalDarkMode().  The portal works inside
// AppImages because it uses D-Bus directly, bypassing GLib's schema registry.
// We do a *live* synchronous Read in MCplatformIsDarkMode() rather than caching
// the result: any cached bool risks being stale when a live-switch signal
// arrives and triggers a reload before all other sources have been updated.
// The SettingChanged subscription is still kept so appearance changes are
// noticed promptly (it calls reload_theme, which calls MCplatformIsDarkMode).
static GDBusConnection *s_portal_bus       = NULL;
static guint            s_portal_signal_id = 0;

// Luminance-based fallback for desktops (MATE, XFCE, …) that have no
// dark-mode API.  Set at the end of MCNativeTheme::load() from the actual GTK
// theme background colour; read by check #5 in MCplatformIsDarkMode().
static bool s_luminance_dark  = false;
static bool s_luminance_valid = false;

// Polling-based fallback trigger for desktops (MATE, XFCE, …) where neither
// the portal SettingChanged signal nor notify::gtk-theme-name fires reliably.
// A GLib timer samples moz_gtk's hidden-widget background colour every 2 s;
// if the RGB values change, reload_theme() is called.  GTK automatically
// re-styles moz_gtk's hidden widgets on any theme switch (the same mechanism
// that redraws stack windows), so this catches theme changes on ANY desktop
// regardless of how the switch was initiated — even when GtkSettings properties
// and D-Bus signals are silent.  Overhead is negligible: one GTK style query
// per tick.
static uint16_t s_polled_r           = 0;
static uint16_t s_polled_g           = 0;
static uint16_t s_polled_b           = 0;
static bool     s_polled_color_valid = false;
static guint    s_poll_id            = 0;

// GdkScreen::setting-changed subscription — fires whenever an XSETTINGS value
// changes (same event stream that triggers GTK to restyle realized windows).
// This is the exact signal path that causes stack windows to update on MATE.
static gulong   s_screen_setting_signal = 0;

// Offscreen probe window used to sample the actual GTK CSS background colour.
// moz_gtk_get_widget_color() uses the old GTK 2 RC-style API and returns
// #ffffff on GTK 3 CSS themes (Debian MATE, etc.), making all luminance-based
// dark mode checks fail.  gtk_render_background() on a GtkOffscreenWindow runs
// the full CSS pipeline and gives the colour the user actually sees.
static GtkWidget *s_probe_window = NULL;

// Forward declarations — defined later in this file.
void MCPlatformHandleSystemAppearanceChanged(void);
static gboolean reload_theme(void);

// linux-theme.cpp: destroys the hidden sample widgets whose style contexts
// supply the themed text, background and border colours (and the cached
// fonts). GTK restyles realized widgets lazily on the next frame, so without
// this the repaint that follows a theme change reads the previous theme's
// colours, and only controls repainted later (hover, click) pick up the new
// ones. Fresh widgets are styled against the current theme on creation.
void MCLinuxThemeFlushCache(void);

// ── XDG Desktop Portal callbacks and helpers ─────────────────────────────────

// Called by the GLib main loop whenever org.freedesktop.portal.Settings emits
// SettingChanged.  We only care about org.freedesktop.appearance / color-scheme;
// for everything else we return early.  reload_theme() invalidates the
// dark-mode cache, so the reload it drives does a fresh synchronous Read.
static void on_portal_setting_changed(GDBusConnection * /*connection*/,
                                       const gchar     * /*sender*/,
                                       const gchar     * /*object_path*/,
                                       const gchar     * /*interface_name*/,
                                       const gchar     * /*signal_name*/,
                                       GVariant        *parameters,
                                       gpointer         /*user_data*/)
{
	const gchar *t_ns  = NULL;
	const gchar *t_key = NULL;
	GVariant    *t_val = NULL;
	g_variant_get(parameters, "(&s&sv)", &t_ns, &t_key, &t_val);
	bool t_relevant = (g_strcmp0(t_ns,  "org.freedesktop.appearance") == 0 &&
	                   g_strcmp0(t_key, "color-scheme") == 0);
	if (t_val) g_variant_unref(t_val);
	if (t_relevant)
		reload_theme();
}

// Reads the current color-scheme from the XDG Desktop Portal via synchronous
// D-Bus call.  Returns true and sets r_dark when the portal is reachable.
static bool ReadPortalColorScheme(GDBusConnection *bus, guint32 &r_scheme)
{
	GError   *t_err   = NULL;
	GVariant *t_reply = g_dbus_connection_call_sync(
	    bus,
	    "org.freedesktop.portal.Desktop",
	    "/org/freedesktop/portal/desktop",
	    "org.freedesktop.portal.Settings",
	    "Read",
	    g_variant_new("(ss)", "org.freedesktop.appearance", "color-scheme"),
	    G_VARIANT_TYPE("(v)"),
	    G_DBUS_CALL_FLAGS_NONE,
	    1000,   // 1 s timeout — portal should always be fast
	    NULL,
	    &t_err);
	if (t_reply == NULL)
	{
		if (t_err) g_error_free(t_err);
		return false;
	}

	// Reply is (v) wrapping a variant; the inner variant is a uint32.
	GVariant *t_outer = NULL;
	g_variant_get(t_reply, "(v)", &t_outer);
	guint32 t_scheme = 0;
	if (t_outer != NULL)
	{
		GVariant *t_inner = g_variant_is_of_type(t_outer, G_VARIANT_TYPE_VARIANT)
		    ? g_variant_get_variant(t_outer)
		    : g_variant_ref(t_outer);
		if (t_inner != NULL)
		{
			if (g_variant_is_of_type(t_inner, G_VARIANT_TYPE_UINT32))
				g_variant_get(t_inner, "u", &t_scheme);
			g_variant_unref(t_inner);
		}
		g_variant_unref(t_outer);
	}
	g_variant_unref(t_reply);

	// 1 = prefer-dark, 0 = no preference, 2 = prefer-light
	r_scheme = t_scheme;
	return true;
}

// Opens a D-Bus session connection and subscribes to SettingChanged so live
// dark-mode changes are noticed.  The actual colour-scheme value is always read
// fresh in MCplatformIsDarkMode() via ReadPortalColorScheme() — no initial cache
// is seeded here.  Safe to call multiple times; subsequent calls are no-ops.
static void InitPortalDarkMode(void)
{
	if (s_portal_bus != NULL)
		return;   // already initialised — idempotent

	GError *t_err = NULL;
	s_portal_bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &t_err);
	if (s_portal_bus == NULL)
	{
		if (t_err) g_error_free(t_err);
		return;
	}

	// Subscribe to live changes.  The callback calls reload_theme(), which
	// calls MCplatformIsDarkMode(), which does a fresh synchronous Read.
	s_portal_signal_id = g_dbus_connection_signal_subscribe(
	    s_portal_bus,
	    NULL,                                         // any sender
	    "org.freedesktop.portal.Settings",            // interface
	    "SettingChanged",                             // signal
	    "/org/freedesktop/portal/desktop",            // object path
	    NULL,                                         // arg0 filter
	    G_DBUS_SIGNAL_FLAGS_NONE,
	    on_portal_setting_changed,
	    NULL,
	    NULL);
}

// Sample the rendered background colour of the current GTK theme.
// Unlike moz_gtk_get_widget_color() which reads the deprecated GTK 2 RC-style
// bg[] array (always #ffffff on GTK 3 CSS themes), this calls
// gtk_render_background() which runs the full CSS pipeline — the same path
// that paints stack window backgrounds.  Returns true on success; r/g/b are
// in the 0–65535 range used by MCColor.
static bool SampleGtkWindowBackground(uint16_t &r_r, uint16_t &r_g, uint16_t &r_b)
{
    if (s_probe_window == NULL)
        return false;

    GtkStyleContext *ctx = gtk_widget_get_style_context(s_probe_window);

    // Force recompute so we see the new theme, not a stale cached value.
    gtk_style_context_invalidate(ctx);

    // Render background to a 1×1 ARGB32 surface.  Fill with a mid-grey
    // sentinel first so a fully-transparent CSS background gives a
    // deterministic neutral value rather than uninitialised bytes.
    cairo_surface_t *surf =
        cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
    cairo_t *cr = cairo_create(surf);
    cairo_set_source_rgba(cr, 0.5, 0.5, 0.5, 1.0);
    cairo_paint(cr);
    gtk_render_background(ctx, cr, 0, 0, 1, 1);
    cairo_surface_flush(surf);
    cairo_destroy(cr);

    // CAIRO_FORMAT_ARGB32 stores premultiplied [B G R A] on little-endian.
    uint32_t pixel = *(uint32_t *)cairo_image_surface_get_data(surf);
    cairo_surface_destroy(surf);

    uint8_t a  = (pixel >> 24) & 0xFF;
    uint8_t rv = (pixel >> 16) & 0xFF;
    uint8_t gv = (pixel >>  8) & 0xFF;
    uint8_t bv =  pixel        & 0xFF;

    double fr, fg, fb;
    if (a == 0)
    {
        fr = fg = fb = 0.5;   // fully transparent — fall back to grey sentinel
    }
    else
    {
        // Un-premultiply, then composite over the grey sentinel.
        double fa = a / 255.0;
        fr = (rv / 255.0) / fa;
        fg = (gv / 255.0) / fa;
        fb = (bv / 255.0) / fa;
        fr = fr * fa + 0.5 * (1.0 - fa);
        fg = fg * fa + 0.5 * (1.0 - fa);
        fb = fb * fa + 0.5 * (1.0 - fa);
    }

    // Clamp and convert to 0–65535.
    auto clamp01 = [](double v){ return v < 0.0 ? 0.0 : v > 1.0 ? 1.0 : v; };
    r_r = (uint16_t)(clamp01(fr) * 65535.0 + 0.5);
    r_g = (uint16_t)(clamp01(fg) * 65535.0 + 0.5);
    r_b = (uint16_t)(clamp01(fb) * 65535.0 + 0.5);
    return true;
}

// GdkScreen::setting-changed fires whenever any XSETTINGS property changes —
// "Net/ThemeName" when MATE/XFCE switch the GTK theme, "Net/IconThemeName" for
// icons, etc.  This is precisely the event that GTK's internal machinery uses to
// restyle all realized widgets (the same mechanism that causes stack windows to
// update their appearance without any code from us).  By connecting here we hook
// into the exact same event stream and call reload_theme() at the same moment GTK
// restyles everything else.
static void on_screen_setting_changed(GdkScreen   * /*screen*/,
                                      const gchar  *setting_name,
                                      gpointer      /*data*/)
{
    // Reload only on theme or colour changes; skip font, cursor, sound, etc.
    if (g_strstr_len(setting_name, -1, "Theme")  != NULL ||
        g_strstr_len(setting_name, -1, "theme")  != NULL ||
        g_strstr_len(setting_name, -1, "Color")  != NULL ||
        g_strstr_len(setting_name, -1, "colour") != NULL)
    {
        if (MCcurtheme && MCcurtheme->getthemeid() == LF_NATIVEGTK)
            reload_theme();
    }
}

// Adapter so the GSettings "changed::<key>" signal (which passes settings +
// key + user_data) can call the no-argument reload_theme() directly.
static void on_gsettings_color_scheme_changed(GSettings * /*settings*/,
                                               const gchar * /*key*/,
                                               gpointer /*user_data*/)
{
	reload_theme();
}

// 2-second timer that detects GTK theme changes on desktops (MATE, XFCE) where
// portal and GtkSettings notify signals don't fire reliably.
// We sample the background colour from moz_gtk's hidden (unrealised) widgets
// rather than the theme name: GTK re-styles those widgets on ANY theme switch
// (same internal propagation that redraws stack windows), so we catch the
// change even when gtk-theme-name doesn't update in GtkSettings.
static gboolean theme_poll_cb(gpointer /*data*/)
{
	// Use the CSS-rendered probe rather than moz_gtk_get_widget_color(), which
	// always returns #ffffff on GTK 3 CSS themes and would never detect a change.
	uint16_t t_r = 0, t_g = 0, t_b = 0;
	if (!SampleGtkWindowBackground(t_r, t_g, t_b))
		return G_SOURCE_CONTINUE;

	if (s_polled_color_valid &&
	    (t_r != s_polled_r || t_g != s_polled_g || t_b != s_polled_b))
	{
		// Colour changed — update cached values first so a re-entrant tick
		// (if reload_theme() somehow pumps the main loop) sees the new values.
		s_polled_r = t_r;
		s_polled_g = t_g;
		s_polled_b = t_b;

		if (MCcurtheme && MCcurtheme->getthemeid() == LF_NATIVEGTK)
			reload_theme();
	}
	else if (!s_polled_color_valid)
	{
		// Initialise on first tick in case load() ran before probe was ready.
		s_polled_r           = t_r;
		s_polled_g           = t_g;
		s_polled_b           = t_b;
		s_polled_color_valid = true;
	}

	return G_SOURCE_CONTINUE;
}

// Guard against re-entrant reload_theme() calls.  Setting
// gtk-application-prefer-dark-theme in load() (below) can trigger reload_theme()
// again via the GtkSettings notify signal before the first call has finished —
// the guard makes it a no-op so the outer call completes cleanly.  File scope so
// MCplatformSetPreferredAppearance() can hold it while it sets the same property.
static bool s_reload_in_progress = false;

// ── Dark-mode answer cache ───────────────────────────────────────────────────
// MCLinuxSystemIsDarkMode() makes a synchronous D-Bus round trip to the
// settings portal (plus possible GSettings lookups).  Each one is fast, but it
// is asked constantly: every `the systemAppearance` in IDE script (revIDEColor,
// per-tool loops in the Tools palette, ...) and MCNativeTheme::
// isdarkmodeactive() while drawing buttons.  Opening one window in the IDE made
// hundreds of these calls -- ~1.5 s spent blocked on D-Bus.
//
// The answer is cached and invalidated whenever the desktop reports a change.
// Every change path (portal SettingChanged, GSettings color-scheme,
// notify::gtk-theme-name, the 2 s colour poll, preferredAppearance) funnels
// through reload_theme(), which invalidates at entry -- even when its
// re-entrancy guard turns the call into a no-op -- so the reload and the
// systemAppearanceChanged message it sends always see a fresh read.  It also
// invalidates on exit, because load() refreshes the luminance fallback mid-way.
// The short TTL is a safety net for any change that arrives without a signal.
static bool   s_dark_cache_valid = false;
static bool   s_dark_cache_value = false;
static gint64 s_dark_cache_time  = 0;
static const gint64 kDarkCacheTTL = 1000000;   // 1 s, in microseconds

static void MCLinuxInvalidateDarkModeCache(void)
{
	s_dark_cache_valid = false;
}

static gboolean reload_theme(void)
{
	MCLinuxInvalidateDarkModeCache();

	if (s_reload_in_progress)
		return TRUE;
	s_reload_in_progress = true;

	// Keep the colour poll in sync: snapshot the probe colour NOW so that
	// the 2-second timer doesn't fire a duplicate reload for the change we're
	// already handling.  load() (called below) re-seeds these again after
	// moz_gtk_invalidate_caches() has been called.
	{
		uint16_t t_r = 0, t_g = 0, t_b = 0;
		if (SampleGtkWindowBackground(t_r, t_g, t_b))
		{
			s_polled_r           = t_r;
			s_polled_g           = t_g;
			s_polled_b           = t_b;
			s_polled_color_valid = true;
		}
	}

	// Drop the cached sample widgets so the colours read during the repaint
	// below come from the new theme (see the declaration above).
	MCLinuxThemeFlushCache();

	Boolean reload = True;
	if (MCcurtheme && MCcurtheme->getthemeid() == LF_NATIVEGTK)
	{
		// We have changed themes, so remove the image cache and replace with new one
		if ( MCimagecache != NULL)
			delete MCimagecache ;
		MCimagecache = new (nothrow) MCXImageCache ;
		moz_gtk_invalidate_caches();

		MCcurtheme->unload();
		MCcurtheme->load();

		// MW-2011-08-17: [[ Redraw ]] The theme has changed so redraw everything.
		MCRedrawDirtyScreen();

		// Notify scripts that the system appearance may have changed.
		MCPlatformHandleSystemAppearanceChanged();
	}
	// load() above may have refreshed state the dark-mode check falls back on
	// (luminance, session prefer-dark), so don't let an answer computed
	// mid-reload outlive the reload.
	MCLinuxInvalidateDarkModeCache();
	s_reload_in_progress = false;
	return (TRUE);
}

// ── Linux dark-mode appearance helpers ────────────────────────────────────
// These provide the strong definitions declared as extern "C" in desktop.cpp.
// They are called from MCPlatformHandleSystemAppearanceChanged() to supply the
// three parameters sent with the systemAppearanceChanged message.

// HXT: the preferredAppearance global property (0 system, 1 light, 2 dark), set
// by MCInterfaceSetPreferredAppearance in exec-interface2.cpp through
// MCplatformSetPreferredAppearance() below.  MCplatformIsDarkMode() returns the
// override when one is set and the desktop's setting otherwise, so every
// dark-mode decision in the Linux engine follows the forced appearance.
static int s_preferred_appearance_mode = 0;

// Whether MCplatformSetPreferredAppearance() has installed application-level
// values for gtk-theme-name / gtk-application-prefer-dark-theme.  GTK ranks
// such values above XSETTINGS and the session's theme, so while they are in
// place the desktop's own theme changes no longer reach this process; they are
// undone with gtk_settings_reset_property() before every mode change.
static bool s_override_applied = false;

// Whether the probe window currently renders a dark background (ITU-R BT.709
// luminance below 0.5).  False when the probe is not available yet.
static bool MCLinuxProbeIsDark(bool &r_dark)
{
	uint16_t t_r = 0, t_g = 0, t_b = 0;
	if (!SampleGtkWindowBackground(t_r, t_g, t_b))
		return false;
	double t_lum = (0.2126 * t_r + 0.7152 * t_g + 0.0722 * t_b) / 65535.0;
	r_dark = (t_lum < 0.5);
	return true;
}

// The base (light) name of a dark theme variant: "Adwaita-dark" -> "Adwaita",
// "Yaru-dark" -> "Yaru", "Mint-Y-Dark" -> "Mint-Y". NULL when the name has no
// dark suffix. The caller frees the result.  A desktop whose theme is itself
// the dark variant (Omarchy and GNOME set Adwaita-dark, Ubuntu Yaru-dark)
// does not go light by clearing prefer-dark, because that flag only picks the
// dark variant of the named theme; forcing "light" switches to this name.
static gchar *MCLinuxLightThemeName(const gchar *p_name)
{
	if (p_name == NULL)
		return NULL;
	static const char *k_suffixes[] = { "-dark", "_dark" };
	size_t t_len = strlen(p_name);
	for (size_t i = 0; i < sizeof(k_suffixes) / sizeof(k_suffixes[0]); i++)
	{
		size_t t_slen = strlen(k_suffixes[i]);
		if (t_len > t_slen &&
		    g_ascii_strcasecmp(p_name + t_len - t_slen, k_suffixes[i]) == 0)
			return g_strndup(p_name, t_len - t_slen);
	}
	return NULL;
}

// Read by MCScreenDC::getsystemappearance() in lnxdcs.cpp.
int MCLinuxPreferredAppearanceMode(void)
{
	return s_preferred_appearance_mode;
}

// The appearance the engine draws in: the override when one is set, otherwise
// the desktop's dark-mode setting (MCLinuxSystemIsDarkMode below).
static bool MCLinuxSystemIsDarkMode(void);

extern "C" bool MCplatformIsDarkMode(void)
{
	switch (s_preferred_appearance_mode)
	{
		case 1:
			return false;
		case 2:
			return true;
		default:
			return MCLinuxSystemIsDarkMode();
	}
}

// True on desktops whose light/dark switch is the freedesktop colour scheme
// (org.gnome.desktop.interface color-scheme, mirrored by the settings portal):
// GNOME and the sessions built on it. There "default" means light. Elsewhere
// (MATE, XFCE, Hyprland, ...) the key may exist because the GNOME schemas are
// installed, but the desktop never sets it, so "default" carries no
// information and the theme-based checks below decide.
static bool MCLinuxDesktopUsesColorScheme(void)
{
	const char *t_desktop = g_getenv("XDG_CURRENT_DESKTOP");
	if (t_desktop == NULL)
		return false;
	gchar *t_lower = g_ascii_strdown(t_desktop, -1);
	bool t_gnome = g_strstr_len(t_lower, -1, "gnome") != NULL;
	g_free(t_lower);
	return t_gnome;
}

// gtk-application-prefer-dark-theme as it was before the engine first wrote
// it (see MCNativeTheme::load): the value from settings.ini or the session.
// After that first write the live property only returns the engine's own
// output, so check #3 below uses this snapshot instead.
static gboolean s_session_prefer_dark       = FALSE;
static bool     s_session_prefer_dark_valid = false;

static void MCLinuxNoteSessionPreferDark(GtkSettings *p_settings)
{
	if (s_session_prefer_dark_valid || p_settings == NULL)
		return;
	g_object_get(p_settings, "gtk-application-prefer-dark-theme", &s_session_prefer_dark, NULL);
	s_session_prefer_dark_valid = true;
}

// The desktop's own dark-mode setting, ignoring the preferredAppearance.
// Uncached: always queries the portal / GSettings / theme.  Callers should use
// MCLinuxSystemIsDarkMode(), which caches this (see s_dark_cache_valid).
static bool MCLinuxSystemIsDarkModeUncached(void)
{
	bool t_gnome = MCLinuxDesktopUsesColorScheme();

	// ── 1. XDG Desktop Portal — live synchronous read ─────────────────────────
	// Read fresh from the portal here.  During live switches the portal
	// SettingChanged signal, the GtkSettings XSETTINGS notify, and the GTK
	// theme-name notify arrive in non-deterministic order; each of them goes
	// through reload_theme(), which invalidates the cache in
	// MCLinuxSystemIsDarkMode() first, so whichever arrives first still gets
	// a fresh read.  A single call is < 1 ms, but callers ask hundreds of
	// times per window open, hence the cache wrapper.
	//
	// "prefer-dark" and "prefer-light" are answers on every desktop; "no
	// preference" is an answer (light) only where the colour scheme is the
	// desktop's switch (GNOME). On MATE the portal backend reads the same
	// GNOME key, which MATE never sets, so there it is no information.
	if (s_portal_bus != NULL)
	{
		guint32 t_scheme = 0;
		if (ReadPortalColorScheme(s_portal_bus, t_scheme))
		{
			if (t_scheme == 1)
				return true;
			if (t_scheme == 2 || t_gnome)
				return false;
		}
		// Portal unreachable, or no preference on a non-GNOME desktop: fall through.
	}

	// ── 2. GSettings org.gnome.desktop.interface color-scheme ─────────────────
	// Covers GNOME sessions where the portal is absent (AppImage without a
	// running portal service, or schema not compiled into the AppImage).
	// Same reading of the three values as for the portal. Falling through on
	// "default" everywhere, as this once did, reached the engine's own
	// prefer-dark output in check #3, so a GNOME session that had been dark
	// never read as light again; answering light for "default" everywhere,
	// as the next version did, made MATE read light whatever its theme.
	{
		GSettingsSchemaSource *t_src = g_settings_schema_source_get_default();
		GSettingsSchema *t_schema = t_src
		    ? g_settings_schema_source_lookup(t_src, "org.gnome.desktop.interface", TRUE)
		    : NULL;
		if (t_schema != NULL)
		{
			g_settings_schema_unref(t_schema);
			GSettings *t_iface = g_settings_new("org.gnome.desktop.interface");
			if (t_iface != NULL)
			{
				gchar *t_scheme = g_settings_get_string(t_iface, "color-scheme");
				g_object_unref(t_iface);
				if (t_scheme != NULL)
				{
					bool t_dark  = (g_strcmp0(t_scheme, "prefer-dark") == 0);
					bool t_light = (g_strcmp0(t_scheme, "prefer-light") == 0);
					g_free(t_scheme);
					if (t_dark)
						return true;
					if (t_light || t_gnome)
						return false;
				}
			}
		}
	}

	// ── 3. gtk-application-prefer-dark-theme from settings.ini / the session ──
	// A user or desktop can ask for the dark variant of the GTK theme in
	// ~/.config/gtk-3.0/settings.ini. The live GtkSettings property cannot be
	// read for this: MCNativeTheme::load() writes it from this very function
	// on every reload, so it only ever returns the engine's previous answer.
	// The value as it was before the engine's first write is used instead.
	if (s_session_prefer_dark_valid && s_session_prefer_dark)
		return true;

	// ── 4. Theme-name heuristic ───────────────────────────────────────────────
	// Distros that ship separate dark-theme packages (Yaru-dark on Ubuntu,
	// Mint-Y-Dark on Linux Mint) change the GTK theme name when dark mode is
	// enabled.  This is also the signal source on those distros — the
	// notify::gtk-theme-name handler calls reload_theme() which then reaches
	// this check with the updated name already in place.
	{
		GtkSettings *t_settings = gtk_settings_get_default();
		if (t_settings != NULL)
		{
			gchar *t_theme_name = NULL;
			g_object_get(t_settings, "gtk-theme-name", &t_theme_name, NULL);
			if (t_theme_name != NULL)
			{
				gchar *t_lower = g_ascii_strdown(t_theme_name, -1);
				g_free(t_theme_name);
				if (t_lower != NULL)
				{
					bool t_dark = g_strstr_len(t_lower, -1, "dark") != NULL;
					g_free(t_lower);
					if (t_dark)
						return true;
				}
			}
		}
	}

	// ── 5. Background colour luminance ────────────────────────────────────────
	// Final fallback for MATE, XFCE, and other desktops that have no dark-mode
	// API and whose dark themes have arbitrary names.  load() calls
	// SampleGtkWindowBackground() (gtk_render_background on a GtkOffscreenWindow)
	// after every theme change and stores the computed luminance here (ITU-R
	// BT.709 coefficients, 0–65535 per channel).  A theme whose normal
	// background luminance is < 0.5 is dark — this works for any GTK CSS theme
	// regardless of name or desktop-environment metadata.
	// s_luminance_valid is false until the first load() completes so we never
	// mistake an uninitialised value for dark mode.
	if (s_luminance_valid)
		return s_luminance_dark;

	return false;
}

static bool MCLinuxSystemIsDarkMode(void)
{
	gint64 t_now = g_get_monotonic_time();
	if (s_dark_cache_valid && t_now - s_dark_cache_time < kDarkCacheTTL)
		return s_dark_cache_value;

	s_dark_cache_value = MCLinuxSystemIsDarkModeUncached();
	s_dark_cache_time  = t_now;
	s_dark_cache_valid = true;
	return s_dark_cache_value;
}

extern "C" void MCplatformGetWindowBackgroundColor(char *p_buf, size_t p_buflen)
{
	if (MCplatformIsDarkMode())
		snprintf(p_buf, p_buflen, "#1e1e1e");
	else
		snprintf(p_buf, p_buflen, "#ffffff");
}

extern "C" void MCplatformGetLabelColor(char *p_buf, size_t p_buflen)
{
	if (MCplatformIsDarkMode())
		snprintf(p_buf, p_buflen, "#ffffff");
	else
		snprintf(p_buf, p_buflen, "#000000");
}

// Implementation of the preferredAppearance property for the Linux desktop
// engine (exec-interface2.cpp carries a weak no-op for the non-GUI targets).
// Mirrors mac-core.mm: store the override, make the toolkit draw accordingly,
// then run the appearance-changed processing immediately.
//
// GTK 3 has one switch for this: the gtk-application-prefer-dark-theme
// GtkSettings property, which selects the dark variant (gtk-dark.css) of the
// named theme.  Two kinds of desktop theme defeat it on their own:
//   - a theme that is itself the dark variant (Adwaita-dark, Yaru-dark): for
//     "light" the base theme name is used instead (MCLinuxLightThemeName);
//   - a theme with no variant for the requested appearance (Debian MATE's
//     Menta has no gtk-dark.css; BlackMATE has no light base): the probe
//     window shows the switch had no effect, and GTK's built-in Adwaita, which
//     has both variants, is used for the override instead.
// "system" resets both properties so the desktop's theme, and its later
// changes, apply again.
extern "C" void MCplatformSetPreferredAppearance(int p_mode)
{
	if (p_mode < 0 || p_mode > 2)
		p_mode = 0;
	s_preferred_appearance_mode = p_mode;

	// Headless (-ui) or not yet open: nothing to apply.  The override is still
	// honoured by MCplatformIsDarkMode() from now on, and MCNativeTheme::load()
	// sets gtk-application-prefer-dark-theme from it when the theme loads.
	if (MCscreen == nil || MCnoui)
		return;
	GtkSettings *t_settings = gtk_settings_get_default();
	if (t_settings == NULL)
		return;

	// Setting these properties fires their notify signals, which
	// MCNativeTheme::load() connects to reload_theme().  Hold the re-entrancy
	// guard while setting them and run the reload ourselves below, so it
	// happens exactly once whatever signals are connected.
	s_reload_in_progress = true;

	// Undo the previous override's application-level values first: GTK then
	// re-reads the session's theme name and prefer-dark flag (XSETTINGS,
	// settings.ini or the portal), so "system" follows the desktop again and
	// a new override starts from the desktop's current theme.
	if (s_override_applied)
	{
		gtk_settings_reset_property(t_settings, "gtk-theme-name");
		gtk_settings_reset_property(t_settings, "gtk-application-prefer-dark-theme");
		s_override_applied = false;
	}

	if (p_mode == 0)
	{
		// Re-sample the probe so the luminance fallback (check #5 in
		// MCLinuxSystemIsDarkMode) reflects the desktop's theme rather than the
		// variant that was forced, then apply the desktop's dark/light setting
		// the way MCNativeTheme::load() does.
		bool t_dark = false;
		if (MCLinuxProbeIsDark(t_dark))
		{
			s_luminance_dark  = t_dark;
			s_luminance_valid = true;
		}
		g_object_set(t_settings, "gtk-application-prefer-dark-theme",
		             MCLinuxSystemIsDarkMode() ? TRUE : FALSE, NULL);
	}
	else
	{
		bool t_want_dark = (p_mode == 2);

		gchar *t_desktop_name = NULL;
		g_object_get(t_settings, "gtk-theme-name", &t_desktop_name, NULL);
		gchar *t_light_name = t_want_dark ? NULL : MCLinuxLightThemeName(t_desktop_name);
		const gchar *t_theme_name = (t_light_name != NULL) ? t_light_name : t_desktop_name;
		if (t_theme_name != NULL)
			g_object_set(t_settings, "gtk-theme-name", t_theme_name, NULL);
		g_object_set(t_settings, "gtk-application-prefer-dark-theme",
		             t_want_dark ? TRUE : FALSE, NULL);

		// Did the toolkit produce the requested variant?  If the theme has no
		// such variant it keeps its own colours; use Adwaita for the override,
		// which GTK 3 always carries, in both variants.
		bool t_probe_dark = false;
		if (MCLinuxProbeIsDark(t_probe_dark) && t_probe_dark != t_want_dark)
			g_object_set(t_settings, "gtk-theme-name", "Adwaita", NULL);

		g_free(t_light_name);
		g_free(t_desktop_name);
		s_override_applied = true;
	}

	s_reload_in_progress = false;

	if (MCcurtheme != NULL && MCcurtheme->getthemeid() == LF_NATIVEGTK)
	{
		// Re-opens the GTK theme against the new variant, repaints everything
		// and sends systemAppearanceChanged to the open stacks.
		reload_theme();
	}
	else
	{
		// Not using the GTK theme: nothing to reload, but the themed colours,
		// the engine's own dark-mode drawing and the systemAppearance property
		// have changed.
		MCLinuxThemeFlushCache();
		MCPlatformHandleSystemAppearanceChanged();
	}
}

// Linux implementation of MCPlatformHandleSystemAppearanceChanged.
// desktop.cpp is excluded from the Linux build, so we provide the function
// here.  This mirrors the dispatch logic in desktop.cpp but omits the
// updatesystemcolors() call (desktop-dc.cpp is also excluded on Linux — GTK
// handles native widget colours itself) and the Mac HITheme cache flush.
void MCPlatformHandleSystemAppearanceChanged(void)
{
	if (MCscreen == nil)
		return;

	// Use the MCscreen getters — they query GTK style context directly and
	// work correctly on all desktops including Debian MATE (unlike the old
	// MCplatformGetWindowBackgroundColor / MCplatformGetLabelColor helpers
	// which returned #ffffff / #000000 on MATE regardless of actual theme).
	MCSystemAppearance t_appearance = kMCSystemAppearanceLight;
	MCscreen->getsystemappearance(t_appearance);

	MCStringRef t_color_str = kMCEmptyString;
	MCscreen->getsystemwindowcolor(t_color_str);

	MCStringRef t_text_color_str = kMCEmptyString;
	MCscreen->getsystemtextcolor(t_text_color_str);

	MCStringRef t_mode_str;
	switch (t_appearance)
	{
		case kMCSystemAppearanceDark:   t_mode_str = MCSTR("dark");   break;
		case kMCSystemAppearanceCustom: t_mode_str = MCSTR("custom"); break;
		default:                        t_mode_str = MCSTR("light");  break;
	}

	MCStacknode *t_stack_node = MCstacks->topnode();
	MCStacknode *t_first_node = t_stack_node;
	while (t_stack_node != NULL)
	{
		MCStack *t_stack = t_stack_node->getstack();
		if (t_stack != nil && t_stack->getcurcard() != nil)
		{
			t_stack->dirtyall();
			MCscreen->delaymessage(t_stack->getcurcard(),
			                       MCM_system_appearance_changed,
			                       t_mode_str,
			                       t_color_str,
			                       t_text_color_str);
		}
		t_stack_node = t_stack_node->next();
		if (t_stack_node == t_first_node)
			break;
	}

	MCValueRelease(t_color_str);
	MCValueRelease(t_text_color_str);

	MCRedrawDirtyScreen();
}



static int4 getscrollbarmintracksize()
{
	int sliderWidth = 0 , troughBorder = 0, stepperSize = 0, stepperSpacing = 0,
	                                     minSliderSize = 0 , focusLineWidth = 0, focusPadding = 0;
	Boolean slider = False;

	moz_gtk_get_scrollbar_metrics(&sliderWidth,
	                              &troughBorder,
	                              &stepperSize,
	                              &stepperSpacing,
	                              &minSliderSize,
	                              &focusLineWidth,
	                              &focusPadding);


	MCRectangle minrect;
	int n_steppers = (slider ? 0 : 2);
	static const int slider_length = 1;
	minrect.x = minrect.y = 0;

	minrect.width = troughBorder * 2 + sliderWidth;
	minrect.height = stepperSize * n_steppers + stepperSpacing * 2 + troughBorder * 2 + slider_length;
	int stepper_width = minrect.width;
	if(stepper_width < 1)
		stepper_width = minrect.width;
	return stepper_width;
}


//core theme class functions
Boolean MCNativeTheme::load()
{
	static Boolean initialised = False;

	if (!MCscreen -> hasfeature(PLATFORM_FEATURE_NATIVE_THEMES))
		return false;
	
	// Initialize member variables
	m_settings = NULL;
	m_settings_signal_handler = 0;
	m_settings_prefer_dark_signal_handler = 0;
	m_gsettings = NULL;
	m_gsettings_signal_handler = 0;

	if (!initialised)
	{
		gtk_init();
		initialised = True;
	}

	// Initialise XDG Desktop Portal dark-mode detection.  This is idempotent —
	// it only opens the D-Bus connection and subscribes to SettingChanged once.
	// Must be called before MCplatformIsDarkMode() so the portal cache is warm.
	InitPortalDarkMode();

	// Create the offscreen probe window once for the app lifetime.
	// GtkOffscreenWindow is realized and participates in GTK's style machinery
	// but never appears as a real window on the user's desktop.
	if (s_probe_window == NULL)
	{
		s_probe_window = gtk_offscreen_window_new();
		gtk_widget_show(s_probe_window);  // must show for rendering to work
	}

	// ── Primary XSETTINGS hook — mirrors what stack windows do ──────────────────
	// GdkScreen::setting-changed is the signal GTK fires when any XSETTINGS
	// property changes (theme name, colour scheme, icon theme, …).  It is the
	// event source GTK uses internally to restyle all realized windows — i.e. the
	// exact mechanism that causes stack windows to repaint when the user switches
	// themes on MATE/XFCE.  We subscribe once for the app lifetime (GdkScreen
	// persists) and call reload_theme() whenever a theme/colour setting changes.
	if (s_screen_setting_signal == 0)
	{
		GdkScreen *t_screen = gdk_screen_get_default();
		if (t_screen != NULL)
			s_screen_setting_signal = g_signal_connect(
			    t_screen, "setting-changed",
			    G_CALLBACK(on_screen_setting_changed), NULL);
	}

	// ── Polling fallback timer (backstop only) ────────────────────────────────
	// Samples moz_gtk background colour every 2 s as a last resort in case
	// GdkScreen::setting-changed is somehow not dispatched.  The polled colour
	// is seeded below (after SampleGtkWindowBackground) so the first tick
	// doesn't trigger a spurious reload.
	if (s_poll_id == 0)
		s_poll_id = g_timeout_add(2000, theme_poll_cb, NULL);

	// Connect signals every time load() is called — they are disconnected by
	// unload(), so they must be reconnected here on each reload_theme() cycle.
	m_settings = gtk_settings_get_default();
	if (m_settings)
	{
		// Apply the correct dark/light variant to GTK 3 BEFORE connecting the
		// notify::gtk-application-prefer-dark-theme signal.  If we connected the
		// signal first and then set the property, the property change would fire
		// the signal and call reload_theme() recursively mid-load().  Setting it
		// first means there is no connected handler yet, so the notify is a no-op.
		// GTK 3 does not honour the portal or dconf setting on its own — it only
		// acts on this GtkSettings property, so this call is what makes the whole
		// GTK widget stack (scrollbars, menus, dialogs) render in the right colour
		// variant on Fedora and Debian GNOME 42+.
		MCLinuxNoteSessionPreferDark(m_settings);
		g_object_set(m_settings,
		             "gtk-application-prefer-dark-theme",
		             MCplatformIsDarkMode() ? TRUE : FALSE,
		             NULL);

		// gtk-theme-name fires on distros that ship separate dark-theme packages
		// (e.g. Yaru-dark on Ubuntu, Mint-Y-Dark on Linux Mint).
		m_settings_signal_handler = g_signal_connect_data(m_settings, "notify::gtk-theme-name",
		                                                   G_CALLBACK(reload_theme),
		                                                   NULL, NULL, (GConnectFlags)0);
		// gtk-application-prefer-dark-theme fires on GNOME 42+ when XSETTINGS
		// (propagated by gnome-settings-daemon from dconf) updates the property.
		// Also fires on some Ubuntu setups.
		m_settings_prefer_dark_signal_handler = g_signal_connect_data(m_settings,
		                                                               "notify::gtk-application-prefer-dark-theme",
		                                                               G_CALLBACK(reload_theme),
		                                                               NULL, NULL, (GConnectFlags)0);
	}

	// Watch org.gnome.desktop.interface color-scheme via GSettings.
	// Fedora and Debian GNOME 42+ toggle dark mode through this key rather than
	// by changing the GTK theme name, so neither GtkSettings signal above fires.
	// Guard with a schema lookup so we don't crash on KDE or older GNOME that
	// doesn't have this schema installed.
	{
		GSettingsSchemaSource *t_src = g_settings_schema_source_get_default();
		GSettingsSchema *t_schema = t_src
		    ? g_settings_schema_source_lookup(t_src, "org.gnome.desktop.interface", TRUE)
		    : NULL;
		if (t_schema != NULL)
		{
			g_settings_schema_unref(t_schema);
			m_gsettings = g_settings_new("org.gnome.desktop.interface");
			if (m_gsettings != NULL)
			{
				m_gsettings_signal_handler = g_signal_connect(
				    m_gsettings, "changed::color-scheme",
				    G_CALLBACK(on_gsettings_color_scheme_changed), NULL);
			}
		}
	}

	// Watch org.mate.desktop.interface gtk-theme via GSettings (MATE desktops).
	// On MATE, the settings daemon writes theme changes to this GSettings key.
	// The notify::gtk-theme-name GtkSettings signal may not fire on MATE because
	// mate-settings-daemon can apply theme changes through a path that doesn't
	// round-trip through the XSETTINGS GtkSettings property notification.
	// Subscribing here ensures reload_theme() is called on MATE theme switches,
	// which in turn triggers MCRedrawDirtyScreen() (IDE redraws like stack windows)
	// and MCPlatformHandleSystemAppearanceChanged() (systemAppearanceChanged fires).
	// Only subscribe if the GNOME schema wasn't found — m_gsettings is reused since
	// unload() cleans it up generically regardless of which schema it wraps.
	if (m_gsettings == NULL)
	{
		GSettingsSchemaSource *t_src = g_settings_schema_source_get_default();
		GSettingsSchema *t_schema = t_src
		    ? g_settings_schema_source_lookup(t_src, "org.mate.desktop.interface", TRUE)
		    : NULL;
		if (t_schema != NULL)
		{
			g_settings_schema_unref(t_schema);
			m_gsettings = g_settings_new("org.mate.desktop.interface");
			if (m_gsettings != NULL)
			{
				m_gsettings_signal_handler = g_signal_connect(
				    m_gsettings, "changed::gtk-theme",
				    G_CALLBACK(on_gsettings_color_scheme_changed), NULL);
			}
		}
	}
	// -- tperry 15-11-2025: GTK3 - initialize offscreen window for theme rendering
	gtkpix_offscreen = NULL;
	gtkpix = NULL;
	mNeedNewGC = true;

	if (MCscreen)
	{
		MCColor tbackcolor;
		moz_gtk_get_widget_color(GTK_STATE_NORMAL,
		                         tbackcolor.red,tbackcolor.green,tbackcolor.blue) ;
		MCscreen->background_pixel = tbackcolor;//tcolor = zcolor;

		// Update the luminance-based dark-mode indicator (check #5 in
		// MCplatformIsDarkMode) and seed the colour poll using the CSS-rendered
		// probe.  We do NOT use tbackcolor (from moz_gtk_get_widget_color) here
		// because on GTK 3 CSS themes (Debian MATE, etc.) that function returns
		// the deprecated RC-style default (#ffffff) regardless of the active theme.
		// SampleGtkWindowBackground() runs gtk_render_background() through the full
		// CSS pipeline and returns the colour the user actually sees.
		// ITU-R BT.709 perceived luminance; luminance < 0.5 → dark theme.
		{
			uint16_t t_pr = 0, t_pg = 0, t_pb = 0;
			if (SampleGtkWindowBackground(t_pr, t_pg, t_pb))
			{
				double t_lum = (0.2126 * t_pr
				              + 0.7152 * t_pg
				              + 0.0722 * t_pb) / 65535.0;
				s_luminance_dark  = (t_lum < 0.5);
				s_luminance_valid = true;

				// Also update MCscreen->background_pixel from the probe so that
				// systemWindowColor reflects the real theme colour, not the moz_gtk
				// default.  Keep tbackcolor (from moz_gtk) for MChilitecolor below
				// since GTK_STATE_SELECTED is a different query.
				MCscreen->background_pixel.red   = t_pr;
				MCscreen->background_pixel.green = t_pg;
				MCscreen->background_pixel.blue  = t_pb;

				s_polled_r           = t_pr;
				s_polled_g           = t_pg;
				s_polled_b           = t_pb;
				s_polled_color_valid = true;
			}
			else
			{
				// Probe not ready yet — fall back to moz_gtk luminance so we
				// at least have a valid flag set.
				double t_lum = (0.2126 * tbackcolor.red
				              + 0.7152 * tbackcolor.green
				              + 0.0722 * tbackcolor.blue) / 65535.0;
				s_luminance_dark  = (t_lum < 0.5);
				s_luminance_valid = true;

				s_polled_r           = tbackcolor.red;
				s_polled_g           = tbackcolor.green;
				s_polled_b           = tbackcolor.blue;
				s_polled_color_valid = true;
			}
		}

		// MW-2012-01-27: [[ Bug 9511 ]] Set the hilite color based on the current GTK theme.
		MCColor thilitecolor;
		moz_gtk_get_widget_color(GTK_STATE_SELECTED, thilitecolor.red, thilitecolor.green, thilitecolor.blue);
		MChilitecolor = thilitecolor;
	}

	return true;
}




void MCNativeTheme::unload()
{
	// Disconnect all signal handlers before cleanup.
	if (m_settings)
	{
		if (m_settings_signal_handler != 0)
		{
			g_signal_handler_disconnect(m_settings, m_settings_signal_handler);
			m_settings_signal_handler = 0;
		}
		if (m_settings_prefer_dark_signal_handler != 0)
		{
			g_signal_handler_disconnect(m_settings, m_settings_prefer_dark_signal_handler);
			m_settings_prefer_dark_signal_handler = 0;
		}
		m_settings = NULL;
	}

	// GSettings watcher (Fedora / Debian GNOME dark-mode via color-scheme key).
	if (m_gsettings != NULL)
	{
		if (m_gsettings_signal_handler != 0)
		{
			g_signal_handler_disconnect(m_gsettings, m_gsettings_signal_handler);
			m_gsettings_signal_handler = 0;
		}
		g_object_unref(m_gsettings);
		m_gsettings = NULL;
	}
		
	//unload gtk libraries at runtime and do deinit stuff
	// -- tperry 15-11-2025: GTK3 - destroy offscreen window (which also destroys the GdkWindow)
	if (gtkpix_offscreen != NULL)
	{
		gtk_widget_destroy(gtkpix_offscreen);
		gtkpix_offscreen = NULL;
		gtkpix = NULL;
	}

	//make sure that we call moz_gtk_shutdown first in case it uses gtk
	moz_gtk_shutdown();
	mNeedNewGC = true;
}

uint2 MCNativeTheme::getthemeid()
{
	return LF_NATIVEGTK; //it's a native windows theme
}

// HXT dark mode: lets buttondraw.cpp pick the dark palette for the combobox
// and the themed menu text.  Honours the preferredAppearance override.
bool MCNativeTheme::isdarkmodeactive(void)
{
	return MCplatformIsDarkMode();
}

uint2 MCNativeTheme::getthemefamilyid()
{
	return LF_WIN95; //gtk inherits from the win95 theme
}

void MCNativeTheme::getscrollbarrects(const MCWidgetInfo & winfo,
                                      const MCRectangle & srect,
                                      MCRectangle & sbincarrowrect,
                                      MCRectangle & sbdecarrowrect,

                                      MCRectangle & sbthumbrect,
                                      MCRectangle & sbinctrackrect,
                                      MCRectangle & sbdectrackrect)
{
	int sliderWidth = 0 , troughBorder = 0, stepperSize = 0, stepperSpacing = 0,
	                                     minSliderSize = 0 , focusLineWidth = 0, focusPadding = 0;
	Boolean isVertical = ((winfo.attributes & WTHEME_ATT_SBVERTICAL) != 0);
	Boolean slider = winfo.type == WTHEME_TYPE_SLIDER;

#define CLEAR_RECT(rect) do { rect.x = rect.y = rect.width = rect.height = 0; } while(0)

	CLEAR_RECT(sbincarrowrect);
	CLEAR_RECT(sbdecarrowrect);
	CLEAR_RECT(sbthumbrect);
	CLEAR_RECT(sbinctrackrect);
	CLEAR_RECT(sbdectrackrect);


	if(slider)
		moz_gtk_get_slider_metrics(&sliderWidth,
		                           &troughBorder,
		                           &stepperSize,
		                           &stepperSpacing,
		                           &minSliderSize,
		                           &focusLineWidth,
		                           &focusPadding);
	else
		moz_gtk_get_scrollbar_metrics(&sliderWidth,
		                              &troughBorder,
		                              &stepperSize,
		                              &stepperSpacing,
		                              &minSliderSize,
		                              &focusLineWidth,
		                              &focusPadding);

	if (winfo.datatype != WTHEME_DATA_SCROLLBAR)
		return;

	MCRectangle minrect;

	int n_steppers = (slider ? 0 : 2);
	static const int slider_length = 1;

	minrect.x = minrect.y = 0;

	if (isVertical)
	{
		minrect.width = troughBorder * 2 + sliderWidth;
		minrect.height = stepperSize * n_steppers + stepperSpacing * 2 + troughBorder * 2 + slider_length;
	}
	else
	{
		minrect.width = stepperSize * n_steppers + stepperSpacing * 2 + troughBorder * 2 + slider_length;
		minrect.height = troughBorder * 2 + sliderWidth;
	}


	MCWidgetScrollBarInfo *sbinfo = (MCWidgetScrollBarInfo *) winfo.data;
	uint2 trackwidth,trackheight;
	if (slider)
		sbinfo->thumbsize = 1;

	// get bounds for arrow buttons
	sbdecarrowrect.x = srect.x + troughBorder;
	sbdecarrowrect.y = srect.y + troughBorder;

	if(isVertical)
	{
		int stepper_width = minrect.width - troughBorder * 2;
		int stepper_height = 0;

		if(n_steppers > 0)
			stepper_height = MIN(stepperSize, (minrect.height / n_steppers));

		if(stepper_width < 1)
			stepper_width = minrect.width;


		sbdecarrowrect.width = sbincarrowrect.width = stepper_width;
		sbdecarrowrect.height = sbincarrowrect.height = stepper_height;
		trackwidth = stepper_width;
		trackheight = stepper_height;
		sbincarrowrect.x = sbdecarrowrect.x;
		sbincarrowrect.y = srect.y + srect.height - sbincarrowrect.height - troughBorder;

	}
	else
	{
		int stepper_height = minrect.height - troughBorder * 2;
		int stepper_width = 0;
		if(n_steppers > 0)

			stepper_width = MIN(stepperSize, (minrect.width / n_steppers));

		if(stepper_height < 1)
			stepper_height = minrect.height;

		sbdecarrowrect.width = sbincarrowrect.width = stepper_width;
		sbdecarrowrect.height = sbincarrowrect.height = stepper_height;
		trackwidth = stepper_width;
		trackheight = stepper_height;
		sbincarrowrect.x = srect.x + srect.width - sbdecarrowrect.width - troughBorder;
		sbincarrowrect.y = sbdecarrowrect.y;
	}

	{
		//get bounds for thumb 
		real8 range = sbinfo->endvalue - sbinfo->startvalue;
		if (winfo.attributes & WTHEME_ATT_SBVERTICAL)
		{
            // AL-2014-01-16: [[ Bug 11677 ]] No need to make slider thumb disappear at specific width/height ratio
			if (slider || ((sbinfo->thumbsize != 0 ) && srect.height > srect.width * 3))
			{
				sbthumbrect.x = srect.x + troughBorder;
				sbthumbrect.width = trackwidth;
				if (MCproportionalthumbs)
				{
					sbthumbrect.y = sbdecarrowrect.y + sbdecarrowrect.height;
					real8 height = srect.height - (sbdecarrowrect.height + sbincarrowrect.height) - (troughBorder * 2);
					if (range != 0.0 && fabs(sbinfo->endvalue - sbinfo->startvalue) != sbinfo->thumbsize)
					{
						// Normalised 0→1 fraction before fabs so direction is preserved
						// for reversed sliders (startValue > endValue).
						real8 t_fraction = (sbinfo->thumbpos - sbinfo->startvalue) / range;
						int2 miny = sbthumbrect.y;

						real8 offset = height * (sbinfo->thumbpos - sbinfo->startvalue);
						sbthumbrect.y += (int2) (offset / range);
						range = fabs(range);
						sbthumbrect.height = (uint2)(sbinfo->thumbsize * height / range);
						// Minimum thumb height = GTK-metric track width (sbthumbrect.width,
						// already set to trackwidth above), not srect.width.  This keeps
						// the thumb proportional to the GTK theme regardless of widget size
						// and keeps sbthumbrect strictly within the track.
						uint2 minsize = (uint2)sbthumbrect.width;
						if (sbthumbrect.height < minsize)
						{
							uint2 diff = minsize - sbthumbrect.height;
							sbthumbrect.height = minsize;
							sbthumbrect.y -= (int2)(diff * t_fraction);
							// Clamp so thumb stays strictly inside the track.
							int2 maxy = miny + (int2)height - (int2)minsize;
							if (sbthumbrect.y < miny)
								sbthumbrect.y = miny;
							if (sbthumbrect.y > maxy)
								sbthumbrect.y = maxy;
						}
					}
					else
						sbthumbrect.height = (int2) height - 1;
				}
				else

				{

					real8 height =
						sbthumbrect.height -
						(srect.width << 1) - FIXED_THUMB_SIZE;
					real8 offset =
						height * (sbinfo->thumbpos -
								  sbinfo->startvalue);
					if (range < 0)
						range += sbinfo->thumbsize;
					else
						range -= sbinfo->thumbsize;
					sbthumbrect.y = srect.y + srect.width;
					if (range != 0.0)
						sbthumbrect.y +=
							(int2) (offset / range);
					sbthumbrect.height = FIXED_THUMB_SIZE;
				}

				sbdectrackrect.x = sbinctrackrect.x = srect.x;

				sbdectrackrect.width = sbinctrackrect.width
									   = trackwidth + (troughBorder * 2);

				sbinctrackrect.y = sbthumbrect.y + sbthumbrect.height;
				sbinctrackrect.height = sbincarrowrect.y -
										(sbthumbrect.y + sbthumbrect.height);

				sbdectrackrect.y = sbdecarrowrect.y + sbdecarrowrect.height;
				sbdectrackrect.height = sbthumbrect.y -
										(sbdecarrowrect.y + sbdecarrowrect.height);
			}
			else
			{
				sbthumbrect.height = 0;
				sbinctrackrect = srect;
				sbinctrackrect.width = trackwidth;
				sbdectrackrect = sbinctrackrect;
			}

		}
		else
		{
            // AL-2014-01-16: [[ Bug 11677 ]] No need to make slider thumb disappear at specific width/height ratio
			if (slider || ((sbinfo->thumbsize != 0 ) && srect.width > srect.height * 3))
			{
				sbthumbrect.y = srect.y + troughBorder;
				sbthumbrect.height = trackheight;
				if (MCproportionalthumbs)
				{
					sbthumbrect.x = sbdecarrowrect.x + sbdecarrowrect.width;
					real8 width = srect.width - (sbdecarrowrect.width + sbincarrowrect.width) - (troughBorder * 2);
					if (range != 0.0 && fabs(sbinfo->endvalue - sbinfo->startvalue) != sbinfo->thumbsize)
					{

						// Normalised 0→1 fraction before fabs so direction is preserved
						// for reversed sliders (startValue > endValue).
						real8 t_fraction = (sbinfo->thumbpos - sbinfo->startvalue) / range;
						int2 minx = sbthumbrect.x;

						real8 offset = (width * (sbinfo->thumbpos - sbinfo->startvalue));
						sbthumbrect.x += (int2)(offset / range);
						range = fabs(range);
						sbthumbrect.width = (uint2) ((slider?0:sbinfo->thumbsize) * width / range);
						// Minimum thumb width = GTK-metric track height (sbthumbrect.height,
						// already set to trackheight above), not srect.height.
						uint2 minsize = (uint2)sbthumbrect.height;
						if (sbthumbrect.width < minsize)
						{
							uint2 diff = minsize - sbthumbrect.width;
							sbthumbrect.width = minsize;
							sbthumbrect.x -= (int2)(diff * t_fraction);
							// Clamp so thumb stays strictly inside the track.
							int2 maxx = minx + (int2)width - (int2)minsize;
							if (sbthumbrect.x < minx)
								sbthumbrect.x = minx;
							if (sbthumbrect.x > maxx)
								sbthumbrect.x = maxx;
						}

					}
					else
						sbthumbrect.width = (int2) width - 1;
				}
				else
				{
					real8 width =
						srect.width - (srect.height << 1) -
						FIXED_THUMB_SIZE;
					real8 offset =
						width * (sbinfo->thumbpos -
								 sbinfo->startvalue);
					sbthumbrect.x = srect.x + srect.height;

					if (range < 0)
						range += sbinfo->thumbsize;
					else
						range -= sbinfo->thumbsize;
					if (range != 0.0)
						sbthumbrect.x +=
							(int2) (offset / range);
					sbthumbrect.width = FIXED_THUMB_SIZE;
				}
				sbdectrackrect.y = sbinctrackrect.y = srect.y;
				sbdectrackrect.height = sbinctrackrect.height =
											trackheight + (troughBorder * 2);

				sbinctrackrect.x = sbthumbrect.x + sbthumbrect.width;
				sbinctrackrect.width = sbincarrowrect.x -
									   (sbthumbrect.x + sbthumbrect.width);

				sbdectrackrect.x = sbdecarrowrect.x + sbdecarrowrect.width;
				sbdectrackrect.width = sbthumbrect.x -
									   (sbdecarrowrect.x + sbdecarrowrect.width);

			}
			else
			{
				sbthumbrect.width = 0;
				sbinctrackrect = srect;
				sbinctrackrect.height = trackheight;
				sbdectrackrect = sbinctrackrect;
			}
		}
	}
}








void MCNativeTheme::getwidgetrect(const MCWidgetInfo &winfo,
                                  Widget_Metric wmetric,
                                  const MCRectangle &srect,
                                  MCRectangle &drect)

{
	//metric part size is to get size of a part in a widget
	//metric draw size is to get the actual size that the part will draw
	//in given a rect. Useful for fixed sized widgets (combobox, scrollbars)
	//optimum size is the default size that a part should be drawn at using the standard
	//hig guidlines. minimum size if the minimum size that a part can draw at..
	//some widgets will crash in some themes if you try to draw smaller!
	switch (wmetric)
	{
	case WTHEME_METRIC_CONTENTSIZE:
		{
			gint xthickness,ythickness;
			GtkThemeWidgetType  moztype;
			gint flags = 0 ;
			getpartandstate(winfo, moztype, flags);
			if (moz_gtk_get_widget_border(moztype, &xthickness,
			                              &ythickness) == MOZ_GTK_SUCCESS)
			{
				drect = srect;
				drect.width -= (xthickness * 2);
				drect.height -= (ythickness * 2);
				drect.x += xthickness;
				drect.y += ythickness;
			}
			return;
		}
		break;
	case WTHEME_METRIC_DRAWSIZE:
		//size that widget will draw at. needed for controls that cannot scale (scrollbars).
		if (winfo.type == WTHEME_TYPE_SCROLLBAR || winfo.type == WTHEME_TYPE_SLIDER)
		{

			bool isVertical = ((winfo.attributes & WTHEME_ATT_SBVERTICAL) != 0);
			int sliderWidth, troughBorder, stepperSize, stepperSpacing,
			minSliderSize, focusLineWidth, focusPadding;
			moz_gtk_get_scrollbar_metrics(&sliderWidth,
			                              &troughBorder,
			                              &stepperSize,
			                              &stepperSpacing,
			                              &minSliderSize,

			                              &focusLineWidth,
			                              &focusPadding);

			MCRectangle sbincarrowrect,sbdecarrowrect,sbthumbrect,sbinctrackrect,sbdectrackrect;
			getscrollbarrects(winfo, srect,
			                  sbincarrowrect,
			                  sbdecarrowrect, sbthumbrect,
			                  sbinctrackrect,
			                  sbdectrackrect);
			drect.x = srect.x;
			drect.y = srect.y;
			if(isVertical)
			{
				drect.width = sbinctrackrect.width;
				drect.height = sbincarrowrect.height +
				               sbdecarrowrect.height +

				               sbthumbrect.height +
				               sbinctrackrect.height +
				               sbdectrackrect.height +

				               (troughBorder * 2);
			}
			else
			{
				drect.width = sbincarrowrect.width +
				              sbdecarrowrect.width +
				              sbthumbrect.width +
				              sbinctrackrect.width +
				              sbdectrackrect.width +
				              (troughBorder * 2);

				drect.height = sbinctrackrect.height;
			}
			return;
		}
	case WTHEME_METRIC_PARTSIZE:

		switch (winfo.type)
		{
		case WTHEME_TYPE_SCROLLBAR:
		case WTHEME_TYPE_PROGRESSBAR:
		case WTHEME_TYPE_SLIDER:
			{
				MCRectangle sbincarrowrect, sbdecarrowrect,
				sbthumbrect, sbinctrackrect,
				sbdectrackrect;

				getscrollbarrects(winfo, srect,
				                  sbincarrowrect,
				                  sbdecarrowrect, sbthumbrect,
				                  sbinctrackrect,
				                  sbdectrackrect);
				switch (winfo.part)
				{
				case WTHEME_PART_ARROW_DEC:
					drect = sbdecarrowrect;
					break;
				case WTHEME_PART_ARROW_INC:
					drect = sbincarrowrect;
					break;
				case WTHEME_PART_TRACK_DEC:

					drect = sbdectrackrect;
					break;
				case WTHEME_PART_TRACK_INC:
					drect = sbinctrackrect;
					break;
				case WTHEME_PART_THUMB:
					drect = sbthumbrect;
					break;
				default:
					break;
				}

				return;
			}
		case WTHEME_TYPE_COMBO:
			{
				gint tcombobtnwidth = srect.width;
				gint tcombobtnheight = srect.height;
				MCRectangle combobuttonrect;
				moz_gtk_get_dropdown_arrow_size(&tcombobtnwidth,&tcombobtnheight);
				real8 theightscale 	= tcombobtnheight/tcombobtnwidth;
				uint1 comboframesize = 0;//we should query comboframe value

				tcombobtnwidth = srect.height - (comboframesize * 2);
				tcombobtnheight = (uint2)(tcombobtnwidth * theightscale);
				combobuttonrect.x = srect.x + (srect.width - tcombobtnwidth - comboframesize) ;
				combobuttonrect.y = srect.y + comboframesize;
				combobuttonrect.width = tcombobtnwidth;
				combobuttonrect.height = tcombobtnheight;
				if (winfo.part == WTHEME_PART_COMBOTEXT)
					drect = MCU_subtract_rect(srect,combobuttonrect);
				else if (winfo.part == WTHEME_PART_COMBOBUTTON)
					drect = combobuttonrect;
				return;
			}
		default:
			break;
		}
		break;
	default:
		break;
	}
	//pass through to base class or when themes inherit from each other
	//base class
	MCTheme::getwidgetrect(winfo, wmetric, srect, drect);
}

Boolean MCNativeTheme::getthemepropbool(Widget_ThemeProps themeprop)
{
	//some themes support hovering and those themes need to redraw controls
	//when mouse is over control. GTK supports this.
	if (themeprop == WTHEME_PROP_SUPPORTHOVERING)

		return True;
	if (themeprop == WTHEME_PROP_ALWAYSBUFFER)
		return True;
	return False;
}

// MW-2011-09-14: [[ Bug 9719 ]] Return the actual size of the (opaque) MCThemeDrawInfo struct.
uint32_t MCNativeTheme::getthemedrawinfosize(void)
{
	return sizeof(MCThemeDrawInfo);
}

//hit testing
Widget_Part MCNativeTheme::hittestcombobutton(const MCWidgetInfo &winfo,
        int2 mx, int2 my, const MCRectangle &drect)
{
	Widget_Part wpart = WTHEME_PART_UNDEFINED;
	const uint2 btnWidth = MCClamp(getmetric(WTHEME_METRIC_COMBOSIZE),
								   0, drect.width);
	
	uint2 t_text_width = drect.width - btnWidth;
	int2 t_btn_left = drect.x + t_text_width;
	
	MCRectangle btnRect = {	t_btn_left, drect.y,
							btnWidth, drect.height };
	MCRectangle txtRect = { drect.x, drect.y,
		                    t_text_width, drect.height };

	if(MCU_point_in_rect(btnRect, mx, my))
		wpart = WTHEME_PART_COMBOBUTTON;
	else if(MCU_point_in_rect(txtRect, mx, my))
		wpart = WTHEME_PART_COMBOTEXT;

	return wpart;
}



Widget_Part MCNativeTheme::hittestspinbutton(const MCWidgetInfo &winfo,
        int2 mx, int2 my, const MCRectangle &drect)
{
	Widget_Part wpart = WTHEME_PART_UNDEFINED;
	GdkRectangle buttonrect, arrowrect;
	MCRectangle brect;
	GdkRectangle rect = {drect.x, drect.y, drect.width, drect.height };
	spinbutton_get_rects(GTK_ARROW_UP, &rect, buttonrect, arrowrect);
	brect.x = buttonrect.x;
	brect.y = buttonrect.y;
	brect.width = buttonrect.width;

	// FG-2014-07-30: [[ Bugfix 13025 ]] Spinbox arrows were inverted
	brect.height = buttonrect.height;
	if(MCU_point_in_rect(brect, mx, my))
		wpart = WTHEME_PART_ARROW_DEC;
	if(wpart == WTHEME_PART_UNDEFINED)
	{
		spinbutton_get_rects(GTK_ARROW_DOWN, &rect, buttonrect, arrowrect);
		brect.x = buttonrect.x;
		brect.y = buttonrect.y;
		brect.width = buttonrect.width;
		brect.height = buttonrect.height;
		if(MCU_point_in_rect(brect, mx, my))
			wpart = WTHEME_PART_ARROW_INC;
	}
	return wpart;
}


Widget_Part MCNativeTheme::hittestscrollcontrols(const MCWidgetInfo &winfo,
        int2 mx, int2 my, const MCRectangle &drect)
{
	Widget_Part wpart = WTHEME_PART_UNDEFINED;

	MCRectangle sbincarrowrect, sbdecarrowrect, sbthumbrect,
	sbinctrackrect, sbdectrackrect;

	getscrollbarrects(winfo, drect, sbincarrowrect, sbdecarrowrect,
	                  sbthumbrect, sbinctrackrect, sbdectrackrect);

	if(MCU_point_in_rect(sbdecarrowrect, mx, my))
		wpart = WTHEME_PART_ARROW_DEC;
	else if(MCU_point_in_rect(sbincarrowrect, mx, my))
		wpart = WTHEME_PART_ARROW_INC;
	else if(MCU_point_in_rect(sbinctrackrect, mx, my))
		wpart = WTHEME_PART_TRACK_INC;
	else if(MCU_point_in_rect(sbdectrackrect, mx, my))
		wpart = WTHEME_PART_TRACK_DEC;
	else if(MCU_point_in_rect(sbthumbrect, mx, my))
		wpart = WTHEME_PART_THUMB;


	return wpart;
}



Widget_Part MCNativeTheme::hittest(const MCWidgetInfo &winfo,
                                   int2 mx, int2 my, const MCRectangle &drect)
{
	Widget_Part ret = WTHEME_PART_UNDEFINED;

	switch (winfo.type)
	{
	case WTHEME_TYPE_COMBOBUTTON:
		return hittestcombobutton(winfo, mx, my, drect);
		break;
	case WTHEME_TYPE_SMALLSCROLLBAR:
		return hittestspinbutton(winfo, mx, my, drect);
		break;
	case WTHEME_TYPE_SLIDER:
	case WTHEME_TYPE_SCROLLBAR:
		return hittestscrollcontrols(winfo, mx, my, drect);
		break;
	default:
		return MCU_point_in_rect(drect, mx,
		                         my) ? WTHEME_PART_ALL : WTHEME_PART_UNDEFINED;
		break;
	}

	return ret;
}


Boolean MCNativeTheme::iswidgetsupported(Widget_Type wtype)
{
	//return whether widget part is supported
	Boolean ret = False;

	switch(wtype)
	{
	case WTHEME_TYPE_UNDEFINED:
	case WTHEME_TYPE_CHECKBOX:
	case WTHEME_TYPE_PUSHBUTTON:
	case WTHEME_TYPE_RADIOBUTTON:
	case WTHEME_TYPE_OPTIONBUTTON:
	case WTHEME_TYPE_COMBO:
	case WTHEME_TYPE_COMBOBUTTON:
	case WTHEME_TYPE_COMBOTEXT:
	case WTHEME_TYPE_COMBOFRAME:
	case WTHEME_TYPE_PULLDOWN:
	case WTHEME_TYPE_TABPANE:
	case WTHEME_TYPE_TAB:
	case WTHEME_TYPE_TEXTFIELD:
	case WTHEME_TYPE_TEXTFIELD_FRAME:
	case WTHEME_TYPE_SCROLLBAR:
	case WTHEME_TYPE_SCROLLBAR_TRACK_VERTICAL:

	case WTHEME_TYPE_SCROLLBAR_TRACK_HORIZONTAL:
	case WTHEME_TYPE_SCROLLBAR_BUTTON_UP:
	case WTHEME_TYPE_SCROLLBAR_BUTTON_DOWN:
	case WTHEME_TYPE_SCROLLBAR_BUTTON_LEFT:
	case WTHEME_TYPE_SCROLLBAR_BUTTON_RIGHT:
	case WTHEME_TYPE_SCROLLBAR_THUMB_VERTICAL:
	case WTHEME_TYPE_SCROLLBAR_THUMB_HORIZONTAL:
		// "pane separators"
	case WTHEME_TYPE_SCROLLBAR_GRIPPER_VERTICAL:
	case WTHEME_TYPE_SCROLLBAR_GRIPPER_HORIZONTAL:
	case WTHEME_TYPE_LISTBOX:
	case WTHEME_TYPE_LISTBOX_LISTITEM:
	case WTHEME_TYPE_TREEVIEW:
	case WTHEME_TYPE_SMALLSCROLLBAR:
	case WTHEME_TYPE_MENUITEMHIGHLIGHT:
	case WTHEME_TYPE_SLIDER_TRACK_VERTICAL:
	case WTHEME_TYPE_PROGRESSBAR:
	case WTHEME_TYPE_SLIDER:
	case WTHEME_TYPE_PROGRESSBAR_HORIZONTAL:
	case WTHEME_TYPE_PROGRESSBAR_VERTICAL:
	case WTHEME_TYPE_PROGRESSBAR_CHUNK:
	case WTHEME_TYPE_PROGRESSBAR_CHUNK_VERTICAL:
	case WTHEME_TYPE_TOOLTIP:
		ret = True;
		break;
	default:
		ret = False;
	}

	return ret;
}

int4 MCNativeTheme::getmetric(Widget_Metric wmetric)
{
	//get metric for widget type without state info
	int4 ret = 0;
	switch(wmetric)
	{
	case WTHEME_METRIC_TABSTARTOFFSET:
		return 0; //offset from x to tab pane to x of first tab
		break;
	case WTHEME_METRIC_TABNONSELECTEDOFFSET:
		ret = 1;
		break;
	case WTHEME_METRIC_TABOVERLAP:
		ret = -1; // hardcoded
		break;
	case WTHEME_METRIC_TABRIGHTMARGIN:
	case WTHEME_METRIC_TABLEFTMARGIN:
		ret = 12;
		break;
	case WTHEME_METRIC_MINIMUMSIZE:
	case WTHEME_METRIC_OPTIMUMSIZE:
	case WTHEME_METRIC_DRAWSIZE:
	case WTHEME_METRIC_PARTSIZE:
		ret = 0;
		break;
	case WTHEME_METRIC_TRACKSIZE:
		if ( gtktracksize == 0 )
        {
            if (gtktracksize == 0)
                gtktracksize = getscrollbarmintracksize();
        }
		return gtktracksize;
		break;
	case WTHEME_METRIC_CHECKBUTTON_INDICATORSIZE:
        moz_gtk_checkbox_get_metrics(&ret, 0);
		break;
        case WTHEME_METRIC_CHECKBUTTON_INDICATORSPACING:
        moz_gtk_checkbox_get_metrics(0, &ret);
		break;
        case WTHEME_METRIC_RADIOBUTTON_INDICATORSIZE:
        moz_gtk_radiobutton_get_metrics(&ret, 0);
		break;
        case WTHEME_METRIC_RADIOBUTTON_INDICATORSPACING:
        moz_gtk_radiobutton_get_metrics(0, &ret);
		break;
	case WTHEME_METRIC_OPTIONBUTTONARROWSIZE:
		// -- 2026-11-05 [issue 566]: reserve the arrow area so the label is not
		// drawn under the disclosure arrow
		moz_gtk_get_optionbutton_arrow_size(&ret);
		break;
	default:
		break;
	}

	return ret;
}


int4 MCNativeTheme::getwidgetmetric(const MCWidgetInfo & winfo,
                                    Widget_Metric wmetric)
{

	//get metric for widget type with state info
	return 0;
}

Boolean MCNativeTheme::drawprogressbar(MCDC *dc, const MCWidgetInfo &winfo, const MCRectangle &drect)
{
	Boolean vertical = winfo.attributes & WTHEME_ATT_SBVERTICAL ? True : False;
	if (winfo.datatype != WTHEME_DATA_SCROLLBAR)
		return False;
	uint4 pbpartdefaultstate = winfo.state & WTHEME_STATE_DISABLED
	                           ? WTHEME_STATE_DISABLED
	                           : WTHEME_STATE_CLEAR;
	MCWidgetScrollBarInfo *sbinfo = (MCWidgetScrollBarInfo *)winfo.data;
	MCWidgetInfo twinfo = winfo;
	// -- tperry 16-11-2025: Use progressbar for trough (now works with gtk_widget_draw)
	twinfo.type = winfo.attributes & WTHEME_ATT_SBVERTICAL
	              ? WTHEME_TYPE_PROGRESSBAR_VERTICAL
	              : WTHEME_TYPE_PROGRESSBAR_HORIZONTAL;
	twinfo.state = pbpartdefaultstate;
	drawwidget(dc, twinfo, drect);
	MCRectangle progressbarrect;

	getwidgetrect(twinfo,WTHEME_METRIC_CONTENTSIZE,drect,progressbarrect);
	uint1 bordersize = drect.width - progressbarrect.width;
	if(vertical)
	{
		progressbarrect.height = drect.height;
	}
	else
	{
		progressbarrect.width = drect.width;
	}
	if (progressbarrect.width && progressbarrect.height)
	{
		int2 endpos = 0;
		if (winfo.attributes & WTHEME_ATT_SBVERTICAL)
		{
			endpos = (int2)(sbinfo->thumbpos
			                / (sbinfo->endvalue - sbinfo->startvalue)
			                * (real8)progressbarrect.height) + progressbarrect.y;
			uint2 ty = (progressbarrect.y+progressbarrect.height) - (endpos - progressbarrect.y);
			progressbarrect.height =  endpos - progressbarrect.y - bordersize;
			
			//TS-2007-08-10 Added to stop underflow if progress bar's current value = 0 
			if ( (endpos - progressbarrect.y - bordersize)  < 0 ) 
				progressbarrect . height = 0 ;
			progressbarrect.y = ty;
		}
		else
		{
			endpos = (int2)(sbinfo->thumbpos / (sbinfo->endvalue - sbinfo->startvalue)
			                * (real8)progressbarrect.width) + progressbarrect.x;
			progressbarrect.width =  endpos - progressbarrect.x - bordersize;
			
			//TS-2007-08-10 Added to stop underflow if progress bar's current value = 0 
			if ( ( endpos - progressbarrect.x - bordersize ) < 0 ) 
				progressbarrect . width = 0 ;
		}
		// -- tperry 16-11-2025: Use progressbar chunk for filled portion (now works with gtk_widget_draw)
		twinfo.type = winfo.attributes & WTHEME_ATT_SBVERTICAL
		              ? WTHEME_TYPE_PROGRESSBAR_CHUNK_VERTICAL
		              : WTHEME_TYPE_PROGRESSBAR_CHUNK;
		twinfo.state = pbpartdefaultstate;

		drawwidget(dc, twinfo, progressbarrect);
	}
	return True;
}


void MCNativeTheme::drawSlider(MCDC *dc, const MCWidgetInfo &winfo,
                               const MCRectangle &drect)
{
	if (winfo.datatype != WTHEME_DATA_SCROLLBAR &&
	        winfo.type != WTHEME_TYPE_SMALLSCROLLBAR)
		return;

	MCWidgetInfo twinfo = winfo;
	MCRectangle sbincarrowrect, sbdecarrowrect, sbthumbrect,
	sbinctrackrect, sbdectrackrect;
	MCRectangle rangerect;
	getscrollbarrects(winfo, drect,
	                  sbincarrowrect, sbdecarrowrect,
	                  sbthumbrect,
	                  sbinctrackrect, sbdectrackrect);
	getwidgetrect(winfo, WTHEME_METRIC_DRAWSIZE, drect, rangerect);
	uint4 sbpartdefaultstate = winfo.state & WTHEME_STATE_DISABLED ? WTHEME_STATE_DISABLED : WTHEME_STATE_CLEAR;

	// For a reversed slider (startvalue > endvalue), swap dec/inc so the
	// accent fill always covers the low-value side of the track.
	if (winfo.data != nil)
	{
		MCWidgetScrollBarInfo *t_sb = (MCWidgetScrollBarInfo *)winfo.data;
		if (t_sb->startvalue > t_sb->endvalue)
		{
			MCRectangle t_tmp = sbdectrackrect;
			sbdectrackrect = sbinctrackrect;
			sbinctrackrect = t_tmp;
		}
	}

	memset(&twinfo, 0, sizeof(MCWidgetInfo));
	// HXT themes: the parts are painted for the same object as the whole
	twinfo.whichobject = winfo.whichobject;
	bool t_vertical = (winfo.attributes & WTHEME_ATT_SBVERTICAL) != 0;
	bool t_disabled = (winfo.state & WTHEME_STATE_DISABLED) != 0;

	// Draw the full GTK trough (neutral colour).
	twinfo.type  = t_vertical ? WTHEME_TYPE_SLIDER_TRACK_VERTICAL
	                           : WTHEME_TYPE_SLIDER_TRACK_HORIZONTAL;
	twinfo.state = sbpartdefaultstate;
	if (winfo.part == WTHEME_PART_TRACK_DEC)
		twinfo.state = winfo.state;
	drawwidget(dc, twinfo, rangerect);

	// Draw the GTK accent fill on the low-value side of the track.
	if (!t_disabled && sbdectrackrect.width > 0 && sbdectrackrect.height > 0)
	{
		twinfo.type  = t_vertical ? WTHEME_TYPE_SLIDER_FILL_VERTICAL
		                           : WTHEME_TYPE_SLIDER_FILL_HORIZONTAL;
		twinfo.state = sbpartdefaultstate;
		drawwidget(dc, twinfo, sbdectrackrect);
	}

	// Draw the GTK thumb on top.
	if (sbthumbrect.height && sbthumbrect.width)
	{
		twinfo.type  = t_vertical ? WTHEME_TYPE_SLIDER_THUMB_VERTICAL
		                           : WTHEME_TYPE_SLIDER_THUMB_HORIZONTAL;
		twinfo.state = sbpartdefaultstate;
		if (winfo.part == WTHEME_PART_THUMB)
			twinfo.state = winfo.state;
		drawwidget(dc, twinfo, sbthumbrect);
	}

}


void MCNativeTheme::drawScrollbar(MCDC *dc, const MCWidgetInfo &winfo,
                                  const MCRectangle &drect)
{
	if (winfo.datatype != WTHEME_DATA_SCROLLBAR &&
	        winfo.type != WTHEME_TYPE_SMALLSCROLLBAR)
		return;

	//draw arrows
	MCWidgetInfo twinfo = winfo;
	MCRectangle sbincarrowrect, sbdecarrowrect, sbthumbrect,
	sbinctrackrect, sbdectrackrect;
	MCRectangle rangerect;
	int sliderWidth, troughBorder, stepperSize, stepperSpacing,
	minSliderSize, focusLineWidth, focusPadding;

	moz_gtk_get_scrollbar_metrics(&sliderWidth,
	                              &troughBorder,
	                              &stepperSize,
	                              &stepperSpacing,
	                              &minSliderSize,
	                              &focusLineWidth,
	                              &focusPadding);


	getscrollbarrects(winfo, drect,
	                  sbincarrowrect, sbdecarrowrect,
	                  sbthumbrect,
	                  sbinctrackrect, sbdectrackrect);


	getwidgetrect(winfo, WTHEME_METRIC_DRAWSIZE, drect, rangerect);

	uint4 sbpartdefaultstate = winfo.state & WTHEME_STATE_DISABLED ? WTHEME_STATE_DISABLED : WTHEME_STATE_CLEAR;
	memset(&twinfo, 0, sizeof(MCWidgetInfo));	//clear widget info
	// HXT themes: the parts are painted for the same object as the whole
	twinfo.whichobject = winfo.whichobject;

	// Crux needs the track to be the same size as the actual scroll bar, so we
	// paint that first.
	twinfo.type = winfo.attributes & WTHEME_ATT_SBVERTICAL
	              ? WTHEME_TYPE_SCROLLBAR_TRACK_VERTICAL
	              : WTHEME_TYPE_SCROLLBAR_TRACK_HORIZONTAL;
	twinfo.state = sbpartdefaultstate;
	if (winfo.part == WTHEME_PART_TRACK_DEC)
		twinfo.state = winfo.state;

	drawwidget(dc, twinfo, rangerect);



	twinfo.type = winfo.attributes & WTHEME_ATT_SBVERTICAL
	              ? WTHEME_TYPE_SCROLLBAR_BUTTON_UP
	              : WTHEME_TYPE_SCROLLBAR_BUTTON_LEFT;
	twinfo.state = sbpartdefaultstate;
	if (winfo.part == WTHEME_PART_ARROW_DEC)
		twinfo.state = winfo.state;

	drawwidget(dc, twinfo, sbdecarrowrect);

	twinfo.type = winfo.attributes & WTHEME_ATT_SBVERTICAL
	              ? WTHEME_TYPE_SCROLLBAR_BUTTON_DOWN
	              : WTHEME_TYPE_SCROLLBAR_BUTTON_RIGHT;
	twinfo.state = sbpartdefaultstate;
	if (winfo.part == WTHEME_PART_ARROW_INC)
		twinfo.state = winfo.state;

	drawwidget(dc, twinfo, sbincarrowrect);

	//TS - 2007-10-25 - theme adjustments
	if ( winfo.attributes & WTHEME_ATT_SBVERTICAL )
		sbthumbrect.height ++  ;
	else 
		sbthumbrect.width ++ ;
	
	
	if (sbthumbrect.height && sbthumbrect.width)
	{
		//draw thumb
		twinfo.type = winfo.attributes & WTHEME_ATT_SBVERTICAL
		              ? WTHEME_TYPE_SCROLLBAR_THUMB_VERTICAL
		              : WTHEME_TYPE_SCROLLBAR_THUMB_HORIZONTAL;
		twinfo.state = sbpartdefaultstate;
		if (winfo.part == WTHEME_PART_THUMB)
			twinfo.state = winfo.state;

		drawwidget(dc, twinfo, sbthumbrect);

	}
}


// -- tperry 15-11-2025: GTK3 - updated to take GdkWindow* instead of cairo_surface_t*
void MCNativeTheme::make_theme_info(MCThemeDrawInfo& ret, GtkThemeWidgetType widget, 
									 GdkWindow * drawable,
                     				 GdkRectangle * rect, 
									 GdkRectangle * cliprect,
                     				 GtkWidgetState state, 
									 gint flags,
									 MCRectangle crect )

{
	ret . pm = drawable;
	ret . moztype = widget ;
	ret . cliprect = *cliprect;
	ret . drect = *rect;
	ret . state = state ;
	ret . flags = flags ;
	ret . crect = crect ;
}


// -- tperry 15-11-2025: GTK3 - use GdkWindow* from offscreen window
void MCNativeTheme::drawTab(MCDC *t_dc, 
							const MCWidgetInfo &winfo,
                            const MCRectangle &drect, GdkWindow *tpix)
{
	int flags = 0;
	GdkRectangle rect, cliprect;
	GtkWidgetState state = WThemeStateToGtkWidgetState(winfo);
	rect = MCRectangleToGdkRectangle(drect);

	cliprect = MCRectangleToGdkRectangle(drect);
	rect.x = cliprect.x = 0;
	rect.y = cliprect.y = 0;
	if(winfo.attributes & WTHEME_ATT_TABFIRSTSELECTED)
		flags |= MOZ_GTK_TAB_FIRST;

	//if(winfo.attributes & WTHEME_ATT_TABBEFORESELECTED)
	if (winfo.attributes & WTHEME_ATT_TABLEFTEDGE)
		flags |= MOZ_GTK_TAB_BEFORE_SELECTED;
	if(winfo.state & WTHEME_STATE_HILITED)
	{
		flags |= MOZ_GTK_TAB_SELECTED;
		state.active = 0;
	}
	if(winfo.attributes & WTHEME_ATT_TABPOSBOTTOM)
		flags |= MOZ_GTK_TAB_POS_BOTTOM;
	else if(winfo.attributes & WTHEME_ATT_TABPOSLEFT)
		flags |= MOZ_GTK_TAB_POS_LEFT;
	else if(winfo.attributes & WTHEME_ATT_TABPOSRIGHT)
		flags |= MOZ_GTK_TAB_POS_RIGHT;
	else
		flags |= MOZ_GTK_TAB_POS_TOP;
	
	moz_gtk_widget_paint(MOZ_GTK_TAB,

	                     tpix,
	                     &rect,
	                     &cliprect,
	                     &state,
	                     flags);
}







Boolean MCNativeTheme::drawwidget(MCDC *dc, const MCWidgetInfo & winfo,
                                  const MCRectangle & drect)
{
	MCThemeDrawInfo di ;

	MCDC * t_dc = dc ;	
	Boolean ret = False;
	
	static MCRectangle gtkpixrect = {0,0,0,0};

	GdkRectangle rect;
	GdkRectangle cliprect;

	MCRectangle trect = drect;
	MCRectangle crect = drect;

	if (winfo.type == WTHEME_TYPE_TAB)
		crect.height--; //make sure tab doesn't draw over tab pane
	

	
	rect = MCRectangleToGdkRectangle(trect);
	cliprect = MCRectangleToGdkRectangle(crect);
	rect.x = cliprect.x = 0;
	rect.y = cliprect.y = 0;

	if (rect.width <= 0 || rect.height <= 0)
		return False;

	// HXT colour themes: GTK draws in the system's colours, which do not suit
	// an object whose stack has a colour theme, so such a control is painted
	// in the theme's colours instead. Controls made of parts (scrollbar,
	// slider, progress bar, combo box) carry on below and come back here for
	// each part.
	if (winfo.type != WTHEME_TYPE_SLIDER && winfo.type != WTHEME_TYPE_SCROLLBAR &&
	    winfo.type != WTHEME_TYPE_PROGRESSBAR && winfo.type != WTHEME_TYPE_COMBO)
	{
		MCThemedControlPalette t_pal;
		if (MCThemeGetThemedControlPalette(winfo.whichobject, t_pal))
		{
			MCRectangle t_paint_rect = crect;
			if (winfo.type == WTHEME_TYPE_CHECKBOX || winfo.type == WTHEME_TYPE_RADIOBUTTON)
			{
				// The rect is the indicator plus its spacing, the full height
				// of the button: paint a square indicator in the middle of it.
				uint2 t_size = t_paint_rect.width < t_paint_rect.height ? t_paint_rect.width : t_paint_rect.height;
				if (t_size > 16)
					t_size = 16;
				t_paint_rect.x += (t_paint_rect.width - t_size) / 2;
				t_paint_rect.y += (t_paint_rect.height - t_size) / 2;
				t_paint_rect.width = t_paint_rect.height = t_size;
			}
			if (MCThemeDrawThemedControl(dc, winfo, t_paint_rect, t_pal))
				return True;
		}
	}
	
	// -- tperry 15-11-2025: GTK3 - create/resize offscreen window as needed
	if (gtkpix_offscreen == NULL || gtkpixrect.width != rect.width || gtkpixrect.height != rect.height)
	{
		// Destroy old offscreen window if it exists
		if (gtkpix_offscreen != NULL)
		{
			gtk_widget_destroy(gtkpix_offscreen);
		}
		
		// Create new offscreen window with the required size
		gtkpix_offscreen = gtk_offscreen_window_new();
		gtk_window_resize(GTK_WINDOW(gtkpix_offscreen), rect.width, rect.height);
		gtk_widget_realize(gtkpix_offscreen);
		gtkpix = gtk_widget_get_window(gtkpix_offscreen);
		
		if (!gtkpix)
		{
			gtk_widget_destroy(gtkpix_offscreen);
			gtkpix_offscreen = NULL;
			return False;
		}
		
		gtkpixrect.width = rect.width;
		gtkpixrect.height = rect.height;
	}
	GtkThemeWidgetType  moztype;
	gint flags = 0;
	GtkWidgetState state = getpartandstate(winfo, moztype, flags);

	switch(winfo.type)
	{
	case WTHEME_TYPE_TABPANE:
		state.curpos = 0;
		if(winfo.attributes & WTHEME_ATT_TABPOSBOTTOM
		        || winfo.attributes & WTHEME_ATT_TABPOSTOP)
			state.maxpos = rect.width;
		else if(winfo.attributes & WTHEME_ATT_TABPOSLEFT
		        || winfo.attributes & WTHEME_ATT_TABPOSRIGHT)
			state.maxpos = rect.height;
		else
			state.maxpos = rect.width; // XXX therefore default tabpos is top

		if(winfo.datatype == WTHEME_DATA_TABPANE)
		{

			MCWidgetTabPaneInfo *inf = (MCWidgetTabPaneInfo*)winfo.data;

			state.curpos = inf->gap_start - 1;
			state.maxpos = inf->gap_length + 2;

		}
		
		make_theme_info ( di, moztype, gtkpix, &rect, &cliprect, state, flags, crect);
		t_dc -> drawtheme ( THEME_DRAW_TYPE_GTK, &di ) ;
		
		ret = True;
		break;
		
		
	case WTHEME_TYPE_COMBO:
		{
			MCWidgetInfo twinfo = winfo;
			MCRectangle comboentryrect,combobuttonrect;
			//draw text box
			twinfo.part = WTHEME_PART_COMBOTEXT;
			getwidgetrect(twinfo, WTHEME_METRIC_PARTSIZE,drect,comboentryrect);
			twinfo.part = WTHEME_PART_COMBOBUTTON;
			getwidgetrect(twinfo, WTHEME_METRIC_PARTSIZE,drect,combobuttonrect);
			twinfo.type = WTHEME_TYPE_TEXTFIELD_FRAME;
			drawwidget(dc, twinfo, comboentryrect);
			twinfo.type = WTHEME_TYPE_COMBOBUTTON;
			drawwidget(dc, twinfo, combobuttonrect);
			return True;
		}
		
	
	
#define B_WIDTH 3
		
	case WTHEME_TYPE_TEXTFIELD_FRAME:
	{
		GtkWidgetState t_old_state;
		t_old_state = state;

		// crect is the target rectangle for the whole control
		// cliprect and rect are essentially the same
		
		GdkRectangle t_bounds;
		MCRectangle t_dst_bounds;
		MCRectangle t_clip;
		
		// First render the top and bottom borders. We render a control 8 pixels
		// high, but clipped to the border width.

		t_bounds . x = 0;
		t_bounds . y = 0;
		t_bounds . width = rect . width;
		t_bounds . height = 8;

		MCU_set_rect(t_dst_bounds, crect . x, crect . y, crect . width, 8);
		MCU_set_rect(t_clip, crect . x, crect . y, crect . width, B_WIDTH);
		make_theme_info(di, moztype, gtkpix, &t_bounds, &t_bounds, state, flags, t_dst_bounds);
		
		dc->save();
		dc->cliprect(t_clip);

		dc -> drawtheme(THEME_DRAW_TYPE_GTK, &di);
		
		dc->restore();
		
		MCU_set_rect(t_dst_bounds, crect . x, crect . y + crect . height - 8, crect . width, 8);
		MCU_set_rect(t_clip, crect . x, crect . y + crect . height - B_WIDTH, crect . width, B_WIDTH);
		make_theme_info(di, moztype, gtkpix, &t_bounds, &t_bounds, state, flags, t_dst_bounds);
		
		dc->save();
		dc->cliprect(t_clip);
		
		dc -> drawtheme(THEME_DRAW_TYPE_GTK, &di);
		
		dc->restore();
		
		// Now render the left and right borders. We render a control 8 pixels
		// wide, but clipped to the border width

		t_bounds . x = 0;
		t_bounds . y = 0;
		t_bounds . width = 8;
		t_bounds . height = rect . height;

		MCU_set_rect(t_dst_bounds, crect . x, crect . y, 8, crect . height);
		MCU_set_rect(t_clip, crect . x, crect . y + B_WIDTH, B_WIDTH, crect . height - 2 * B_WIDTH);
		make_theme_info(di, moztype, gtkpix, &t_bounds, &t_bounds, state, flags, t_dst_bounds);
		
		dc->save();
		dc->cliprect(t_clip);

		dc -> drawtheme(THEME_DRAW_TYPE_GTK, &di);
		
		dc->restore();
		
		MCU_set_rect(t_dst_bounds, crect . x + crect . width - 8, crect . y, 8, crect . height);
		MCU_set_rect(t_clip, crect . x + crect . width - B_WIDTH, crect . y + B_WIDTH, B_WIDTH, crect . height - 2 * B_WIDTH);
		make_theme_info(di, moztype, gtkpix, &t_bounds, &t_bounds, state, flags, t_dst_bounds);
		
		dc->save();
		dc->cliprect(t_clip);
		
		dc -> drawtheme(THEME_DRAW_TYPE_GTK, &di);

		dc->restore();
	}
	break ;

		
	case WTHEME_TYPE_SLIDER:
		drawSlider(dc, winfo, drect);
		return True;
		break;
		
		
	case WTHEME_TYPE_SCROLLBAR:
		drawScrollbar(dc, winfo, drect);
		return True;
		break;
		
		
	case WTHEME_TYPE_PROGRESSBAR:
		ret = drawprogressbar(dc, winfo, drect);
		return ret;
		break;
		
		
	case WTHEME_TYPE_GROUP_FRAME:
		
		make_theme_info ( di, moztype, gtkpix, &rect, &cliprect, state, flags, crect);
		t_dc -> drawtheme ( THEME_DRAW_TYPE_GTK, &di ) ;
		ret = True;
		
	break;
		
		
	default:

		make_theme_info ( di, moztype, gtkpix, &rect, &cliprect, state, flags, crect);
		t_dc -> drawtheme ( THEME_DRAW_TYPE_GTK, &di ) ;
		ret = True;
	}
	
	return ret;
}

MCTheme *MCThemeCreateNative(void)
{
	return new MCNativeTheme;
}

////////////////////////////////////////////////////////////////////////////////

#include "lnxdc.h"
static GdkPixbuf* calc_alpha_from_pixbufs(GdkPixbuf *p_pb_black, GdkPixbuf *p_pb_white)
{
	guchar* t_black_ptr;
	guchar* t_white_ptr;
	int t_black_stride;
	int t_white_stride;
    int t_black_channels;
    int t_white_channels;
	
	int t_w, t_h;
	
	t_w = gdk_pixbuf_get_width(p_pb_black);
    t_h = gdk_pixbuf_get_height(p_pb_black);
    
    t_black_stride = gdk_pixbuf_get_rowstride(p_pb_black);
    t_white_stride = gdk_pixbuf_get_rowstride(p_pb_white);
    
    t_black_channels = gdk_pixbuf_get_n_channels(p_pb_black);
    t_white_channels = gdk_pixbuf_get_n_channels(p_pb_white);
	
	/*
		Formula for calculating the alpha of the source, by 
		rendering it twice - once against black, the second time
		agaist white.
	
			Dc' = Sc.Sa + (1 - Sa) * Dc

			composite against black (Dc == 0):
			Dc'b = Sc.Sa => Dc'b <= Sa

			composite against white (Dc == 1.0)
			Dc'w = Sc.Sa + (1 - Sa)

			Sa = 1 - (Dc'w - Dc'b)
			Sc.Sa = Dc'b
	
			As Sc=Dc'b all we need to actually do is recalculate the alpha byte for the black image.
	*/
	
	uint8_t rb, rw;
	uint8_t na;
	int x, y;
	
	for ( y = 0 ; y < t_h; y ++ )
	{
		for ( x = 0 ; x < t_w ; x++ )
		{	
			t_white_ptr = gdk_pixbuf_get_pixels(p_pb_white) + (t_white_stride * y) + (t_white_channels * x);
            t_black_ptr = gdk_pixbuf_get_pixels(p_pb_black) + (t_black_stride * y) + (t_black_channels * x);

			rb = *(t_black_ptr);
			rw = *(t_white_ptr);
			
			na = uint8_t(255 - rw + rb);
			*(t_black_ptr + 3) = na;
		}
	}
	
	g_object_unref(p_pb_white);
	
	return p_pb_black;
}
	
// -- tperry 13-11-2025: GTK3 - rewrite to use Cairo instead of GdkGC/GdkDrawable
static void fill_cairo_surface(cairo_surface_t *p_surface, int p_red, int p_green, int p_blue, int p_width, int p_height)
{
	cairo_t *cr = cairo_create(p_surface);
	
	// Convert 16-bit color values to 0.0-1.0 range
	cairo_set_source_rgb(cr, p_red / 65535.0, p_green / 65535.0, p_blue / 65535.0);
	cairo_rectangle(cr, 0, 0, p_width, p_height);
	cairo_fill(cr);
	
	cairo_destroy(cr);
}

// -- tperry 15-11-2025: GTK3 direct rendering - render directly to cairo surface
// This bypasses the GdkWindow/offscreen window issues entirely
static GdkPixbuf* drawtheme_gtk3_direct(MCThemeDrawInfo &p_info)
{
	cairo_surface_t *surface = NULL;
	int widget_width, widget_height;
	
	// Render based on widget type
	if (p_info.moztype == MOZ_GTK_BUTTON)
	{
		GtkReliefStyle relief = (GtkReliefStyle)p_info.flags;
		surface = moz_gtk_button_paint_to_surface(
			&p_info.drect, &p_info.state, relief, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_DROPDOWN_ARROW)
	{
		surface = moz_gtk_dropdown_arrow_paint_to_surface(
			&p_info.drect, &p_info.state, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_OPTIONBUTTON)
	{
		surface = moz_gtk_optionbutton_paint_to_surface(
			&p_info.drect, &p_info.state, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_CHECKBUTTON || p_info.moztype == MOZ_GTK_RADIOBUTTON)
	{
		gboolean isradio = (p_info.moztype == MOZ_GTK_RADIOBUTTON);
		gboolean selected = (gboolean)p_info.flags;
		surface = moz_gtk_toggle_paint_to_surface(
			&p_info.drect, &p_info.state, selected, isradio, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_PROGRESSBAR)
	{
		surface = moz_gtk_progressbar_paint_to_surface(
			&p_info.drect, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_PROGRESS_CHUNK)
	{
		surface = moz_gtk_progress_chunk_paint_to_surface(
			&p_info.drect, p_info.flags, &widget_width, &widget_height);
	}
	// Scale tracks and thumbs now use gtk_widget_draw() with a real visible window
	else if (p_info.moztype == MOZ_GTK_SCALE_TRACK_HORIZONTAL || 
	         p_info.moztype == MOZ_GTK_SCALE_TRACK_VERTICAL)
	{
		surface = moz_gtk_scale_track_paint_to_surface(
			p_info.moztype, &p_info.drect, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_SCALE_THUMB_HORIZONTAL ||
	         p_info.moztype == MOZ_GTK_SCALE_THUMB_VERTICAL)
	{
		surface = moz_gtk_scale_thumb_paint_to_surface(
			p_info.moztype, &p_info.drect, &p_info.state, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_SCALE_FILL_HORIZONTAL ||
	         p_info.moztype == MOZ_GTK_SCALE_FILL_VERTICAL)
	{
		surface = moz_gtk_scale_fill_paint_to_surface(
			p_info.moztype, &p_info.drect, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_SCROLLBAR_THUMB_HORIZONTAL || 
	         p_info.moztype == MOZ_GTK_SCROLLBAR_THUMB_VERTICAL)
	{
		surface = moz_gtk_scrollbar_thumb_paint_to_surface(
			p_info.moztype, &p_info.drect, &p_info.state, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_SCROLLBAR_TRACK_HORIZONTAL || 
	         p_info.moztype == MOZ_GTK_SCROLLBAR_TRACK_VERTICAL)
	{
		surface = moz_gtk_scrollbar_trough_paint_to_surface(
			p_info.moztype, &p_info.drect, &p_info.state, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_TABPANELS)
	{
		surface = moz_gtk_tabpanels_paint_to_surface(
			&p_info.drect, p_info.state.curpos, p_info.state.maxpos, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_TAB)
	{
		surface = moz_gtk_tab_paint_to_surface(
			&p_info.drect, &p_info.state, p_info.flags, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_SPINBUTTON)
	{
		surface = moz_gtk_spinbutton_paint_to_surface(
			&p_info.drect, &p_info.state, p_info.flags, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_MENUITEMHIGHLIGHT)
	{
		surface = moz_gtk_menuitem_paint_to_surface(
			&p_info.drect, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_TOOLBAR)
	{
		surface = moz_gtk_toolbar_paint_to_surface(
			&p_info.drect, &p_info.state, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_FRAME)
	{
		surface = moz_gtk_frame_paint_to_surface(
			&p_info.drect, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_TOOLTIP)
	{
		surface = moz_gtk_tooltip_paint_to_surface(
			&p_info.drect, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_ENTRY_FRAME)
	{
		surface = moz_gtk_entry_frame_paint_to_surface(
			&p_info.drect, &p_info.state, &widget_width, &widget_height);
	}
	else if (p_info.moztype == MOZ_GTK_ENTRY)
	{
		surface = moz_gtk_entry_paint_to_surface(
			&p_info.drect, &p_info.state, &widget_width, &widget_height);
	}
	else
	{
		return NULL;  // Widget type not supported yet
	}
	
	if (!surface)
		return NULL;
	
	// If the requested size matches the widget size, convert directly
	if (widget_width == p_info.drect.width && widget_height == p_info.drect.height)
	{
		GdkPixbuf *pixbuf_rgba = gdk_pixbuf_get_from_surface(surface, 0, 0, widget_width, widget_height);
		cairo_surface_destroy(surface);
		
		if (!pixbuf_rgba)
			return NULL;
		
		// Convert RGBA unpremultiplied to ARGB premultiplied
		GdkPixbuf *pixbuf_argb = gdk_pixbuf_new(GDK_COLORSPACE_RGB, TRUE, 8, widget_width, widget_height);
		if (!pixbuf_argb)
		{
			g_object_unref(pixbuf_rgba);
			return NULL;
		}
		
		guchar *src = gdk_pixbuf_get_pixels(pixbuf_rgba);
		guchar *dst = gdk_pixbuf_get_pixels(pixbuf_argb);
		int src_stride = gdk_pixbuf_get_rowstride(pixbuf_rgba);
		int dst_stride = gdk_pixbuf_get_rowstride(pixbuf_argb);
		
		for (int y = 0; y < widget_height; y++)
		{
			guchar *src_row = src + y * src_stride;
			guchar *dst_row = dst + y * dst_stride;
			for (int x = 0; x < widget_width; x++)
			{
				// GdkPixbuf is RGBA
				guchar r = src_row[x * 4 + 0];
				guchar g = src_row[x * 4 + 1];
				guchar b = src_row[x * 4 + 2];
				guchar a = src_row[x * 4 + 3];
				
				// Premultiply RGB by alpha
				uint32_t r_premult = (r * a + 127) / 255;
				uint32_t g_premult = (g * a + 127) / 255;
				uint32_t b_premult = (b * a + 127) / 255;
				
				// LiveCode expects ARGB byte order (but actually BGRA on little-endian)
				// So we write: R, G, B, A (wait, that's just RGBA!)
				dst_row[x * 4 + 0] = (guchar)r_premult;
				dst_row[x * 4 + 1] = (guchar)g_premult;
				dst_row[x * 4 + 2] = (guchar)b_premult;
				dst_row[x * 4 + 3] = a;
			}
		}
		
		g_object_unref(pixbuf_rgba);
		return pixbuf_argb;
	}
	
	// Otherwise, create a new surface at the requested size and center the widget
	cairo_surface_t *scaled_surface = cairo_image_surface_create(
		CAIRO_FORMAT_ARGB32, p_info.drect.width, p_info.drect.height);
	cairo_t *cr = cairo_create(scaled_surface);
	
	// Clear to transparent
	cairo_set_operator(cr, CAIRO_OPERATOR_CLEAR);
	cairo_paint(cr);
	cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
	
	// Center the widget in the requested rectangle
	int x_offset = (p_info.drect.width - widget_width) / 2;
	int y_offset = (p_info.drect.height - widget_height) / 2;
	
	cairo_set_source_surface(cr, surface, x_offset, y_offset);
	cairo_paint(cr);
	cairo_destroy(cr);
	cairo_surface_destroy(surface);
	
	// Convert to pixbuf
	// Note: gdk_pixbuf_get_from_surface converts cairo's premultiplied BGRA to unpremultiplied RGBA
	// LiveCode expects premultiplied ARGB, so we need to convert
	GdkPixbuf *pixbuf_rgba = gdk_pixbuf_get_from_surface(scaled_surface, 0, 0, 
	                                                      p_info.drect.width, p_info.drect.height);
	cairo_surface_destroy(scaled_surface);
	
	if (!pixbuf_rgba)
		return NULL;
	
	// Convert RGBA unpremultiplied to ARGB premultiplied
	int width = gdk_pixbuf_get_width(pixbuf_rgba);
	int height = gdk_pixbuf_get_height(pixbuf_rgba);
	GdkPixbuf *pixbuf_argb = gdk_pixbuf_new(GDK_COLORSPACE_RGB, TRUE, 8, width, height);
	
	if (!pixbuf_argb)
	{
		g_object_unref(pixbuf_rgba);
		return NULL;
	}
	
	guchar *src = gdk_pixbuf_get_pixels(pixbuf_rgba);
	guchar *dst = gdk_pixbuf_get_pixels(pixbuf_argb);
	int src_stride = gdk_pixbuf_get_rowstride(pixbuf_rgba);
	int dst_stride = gdk_pixbuf_get_rowstride(pixbuf_argb);
	
	for (int y = 0; y < height; y++)
	{
		guchar *src_row = src + y * src_stride;
		guchar *dst_row = dst + y * dst_stride;
		for (int x = 0; x < width; x++)
		{
			// GdkPixbuf is RGBA
			guchar r = src_row[x * 4 + 0];
			guchar g = src_row[x * 4 + 1];
			guchar b = src_row[x * 4 + 2];
			guchar a = src_row[x * 4 + 3];
			
			// Premultiply RGB by alpha
			uint32_t r_premult = (r * a + 127) / 255;
			uint32_t g_premult = (g * a + 127) / 255;
			uint32_t b_premult = (b * a + 127) / 255;
			
			// LiveCode expects ARGB byte order (but actually BGRA on little-endian)
			// So we write: R, G, B, A (wait, that's just RGBA!)
			dst_row[x * 4 + 0] = (guchar)r_premult;
			dst_row[x * 4 + 1] = (guchar)g_premult;
			dst_row[x * 4 + 2] = (guchar)b_premult;
			dst_row[x * 4 + 3] = a;
		}
	}
	
	g_object_unref(pixbuf_rgba);
	return pixbuf_argb;
}

// -- tperry 15-11-2025: GTK3 - rewrite to use GtkOffscreenWindow for proper GTK3 rendering
static GdkPixbuf* drawtheme_calc_alpha (MCThemeDrawInfo &p_info)
{
	GdkPixbuf *t_pb_black;
    GdkPixbuf *t_pb_white;
    
	uint4	t_w ;
	uint4	t_h ;	
		
	t_w = p_info.drect.width ;
	t_h = p_info.drect.height ;

	// Create two offscreen windows for rendering with black and white backgrounds
	GtkWidget *t_offscreen_black = gtk_offscreen_window_new();
	GtkWidget *t_offscreen_white = gtk_offscreen_window_new();
	
	if (!t_offscreen_black || !t_offscreen_white)
	{
		if (t_offscreen_black) gtk_widget_destroy(t_offscreen_black);
		if (t_offscreen_white) gtk_widget_destroy(t_offscreen_white);
		return NULL;
	}
	
	// Set the size of the offscreen windows
	gtk_window_resize(GTK_WINDOW(t_offscreen_black), t_w, t_h);
	gtk_window_resize(GTK_WINDOW(t_offscreen_white), t_w, t_h);
	
	// Realize the windows to create their GdkWindows
	gtk_widget_realize(t_offscreen_black);
	gtk_widget_realize(t_offscreen_white);
	
	GdkWindow *t_gdk_black = gtk_widget_get_window(t_offscreen_black);
	GdkWindow *t_gdk_white = gtk_widget_get_window(t_offscreen_white);
	
	if (!t_gdk_black || !t_gdk_white)
	{
		gtk_widget_destroy(t_offscreen_black);
		gtk_widget_destroy(t_offscreen_white);
		return NULL;
	}
	
	// Fill backgrounds - black and white
	// -- tperry 15-11-2025: Use wrapper to avoid deprecated gdk_cairo_create
	cairo_t *cr_black = moz_gdk_create_cairo_context(t_gdk_black);
	cairo_set_source_rgb(cr_black, 0.0, 0.0, 0.0);
	cairo_paint(cr_black);
	cairo_destroy(cr_black);
	
	cairo_t *cr_white = moz_gdk_create_cairo_context(t_gdk_white);
	cairo_set_source_rgb(cr_white, 1.0, 1.0, 1.0);
	cairo_paint(cr_white);
	cairo_destroy(cr_white);
	
	// Render the widget onto both backgrounds
	MCThemeDrawInfo t_info;
	
	t_info = p_info;
	moz_gtk_widget_paint(p_info.moztype, t_gdk_white, &t_info.drect, &t_info.cliprect, &t_info.state, t_info.flags);
	
	t_info = p_info;
	moz_gtk_widget_paint(p_info.moztype, t_gdk_black, &t_info.drect, &t_info.cliprect, &t_info.state, t_info.flags);
	
	// Get the rendered surfaces from the offscreen windows
	cairo_surface_t *t_surf_black = gtk_offscreen_window_get_surface(GTK_OFFSCREEN_WINDOW(t_offscreen_black));
	cairo_surface_t *t_surf_white = gtk_offscreen_window_get_surface(GTK_OFFSCREEN_WINDOW(t_offscreen_white));
	
	if (!t_surf_black || !t_surf_white)
	{
		gtk_widget_destroy(t_offscreen_black);
		gtk_widget_destroy(t_offscreen_white);
		return NULL;
	}
	
	// Convert the cairo surfaces into pixbufs
	t_pb_black = gdk_pixbuf_get_from_surface(t_surf_black, 0, 0, t_w, t_h);
	if (t_pb_black == NULL)
	{
		gtk_widget_destroy(t_offscreen_black);
		gtk_widget_destroy(t_offscreen_white);
		return NULL;
	}
	
	t_pb_white = gdk_pixbuf_get_from_surface(t_surf_white, 0, 0, t_w, t_h);
	if (t_pb_white == NULL)
	{
		g_object_unref(t_pb_black);
		gtk_widget_destroy(t_offscreen_black);
		gtk_widget_destroy(t_offscreen_white);
		return NULL;
	}
	
	// -- tperry 15-11-2025: For GTK3 checkboxes/radio buttons, skip alpha calculation
	// GTK3 already provides proper RGBA, the alpha calculation destroys the colors
	if (p_info.moztype == MOZ_GTK_CHECKBUTTON || p_info.moztype == MOZ_GTK_RADIOBUTTON)
	{
		// Just return the white-background pixbuf, free the black one
		g_object_unref(t_pb_black);
		gtk_widget_destroy(t_offscreen_black);
		gtk_widget_destroy(t_offscreen_white);
		return t_pb_white;
	}
	else
	{
		// Calculate the alpha from these two bitmaps --- the t_pb_black image now has full ARGB
		// Note that this also frees the t_pb_white pixbuf
		calc_alpha_from_pixbufs(t_pb_black, t_pb_white);
		
		// Clean up offscreen windows
		gtk_widget_destroy(t_offscreen_black);
		gtk_widget_destroy(t_offscreen_white);
			
		return t_pb_black;
	}
}

bool MCThemeDraw(MCGContextRef p_context, MCThemeDrawType p_type, MCThemeDrawInfo *p_info)
{
	MCXImageCacheNode *cache_node = NULL ;
	GdkPixbuf* t_argb_image ;
	bool t_cached ;
    
	if ( ( p_info -> moztype != MOZ_GTK_CHECKBUTTON ) && ( p_info -> moztype != MOZ_GTK_RADIOBUTTON ) )
		cache_node = MCimagecache -> find_cached_image ( p_info -> drect.width, p_info -> drect.height, p_info -> moztype, &p_info -> state, p_info -> flags ) ;
	
	if ( cache_node != NULL ) 
	{
		t_argb_image = MCimagecache -> get_from_cache( cache_node ) ;
		t_cached = true ;
    }
	else
	{
		// -- tperry 15-11-2025: Use direct surface rendering for supported widgets
		// Try direct rendering first, fall back to legacy alpha calculation
		// Note: Scales now use direct rendering with gtk_widget_draw() in a real visible window
		if (p_info->moztype == MOZ_GTK_BUTTON ||
		    p_info->moztype == MOZ_GTK_DROPDOWN_ARROW ||
		    p_info->moztype == MOZ_GTK_OPTIONBUTTON ||
		    p_info->moztype == MOZ_GTK_CHECKBUTTON || 
		    p_info->moztype == MOZ_GTK_RADIOBUTTON ||
		    p_info->moztype == MOZ_GTK_PROGRESSBAR ||
		    p_info->moztype == MOZ_GTK_PROGRESS_CHUNK ||
		    p_info->moztype == MOZ_GTK_SCALE_TRACK_HORIZONTAL ||
		    p_info->moztype == MOZ_GTK_SCALE_TRACK_VERTICAL ||
		    p_info->moztype == MOZ_GTK_SCALE_THUMB_HORIZONTAL ||
		    p_info->moztype == MOZ_GTK_SCALE_THUMB_VERTICAL ||
		    p_info->moztype == MOZ_GTK_SCALE_FILL_HORIZONTAL ||
		    p_info->moztype == MOZ_GTK_SCALE_FILL_VERTICAL ||
		    p_info->moztype == MOZ_GTK_SCROLLBAR_THUMB_HORIZONTAL ||
		    p_info->moztype == MOZ_GTK_SCROLLBAR_THUMB_VERTICAL ||
		    p_info->moztype == MOZ_GTK_SCROLLBAR_TRACK_HORIZONTAL ||
		    p_info->moztype == MOZ_GTK_SCROLLBAR_TRACK_VERTICAL ||
		    p_info->moztype == MOZ_GTK_TABPANELS ||
		    p_info->moztype == MOZ_GTK_TAB ||
		    p_info->moztype == MOZ_GTK_MENUITEMHIGHLIGHT ||
		    p_info->moztype == MOZ_GTK_TOOLBAR ||
		    p_info->moztype == MOZ_GTK_FRAME ||
		    p_info->moztype == MOZ_GTK_TOOLTIP ||
		    p_info->moztype == MOZ_GTK_ENTRY_FRAME ||
		    p_info->moztype == MOZ_GTK_ENTRY ||
		    p_info->moztype == MOZ_GTK_SPINBUTTON)
		{
			t_argb_image = drawtheme_gtk3_direct(*p_info);
		}
		else
		{
			t_argb_image = drawtheme_calc_alpha (*p_info) ;
		}
        if (t_argb_image == NULL)
            return false;
        t_cached = MCimagecache -> add_to_cache (t_argb_image, *p_info) ;
    }

    MCGRaster t_raster;
	t_raster.width = gdk_pixbuf_get_width(t_argb_image);
	t_raster.height = gdk_pixbuf_get_height(t_argb_image);
	t_raster.stride = gdk_pixbuf_get_rowstride(t_argb_image);
	t_raster.pixels = gdk_pixbuf_get_pixels(t_argb_image);
	
	t_raster.format = kMCGRasterFormat_ARGB;
	
	MCGRectangle t_dest;
	t_dest.origin.x = p_info->crect.x;
	t_dest.origin.y = p_info->crect.y;
	t_dest.size.width = p_info->crect.width;
	t_dest.size.height = p_info->crect.height;

	// MM-2013-12-16: [[ Bug 11567 ]] Use bilinear filter when drawing theme elements.
    // MM-2014-01-27: [[ UpdateImageFilters ]] Updated to use new libgraphics image filter types (was bilinear).
	MCGContextDrawPixels(p_context, t_raster, t_dest, kMCGImageFilterMedium);
	
    if (!t_cached)
        g_object_unref(t_argb_image);
    
	return true;
}

////////////////////////////////////////////////////////////////////////////////
