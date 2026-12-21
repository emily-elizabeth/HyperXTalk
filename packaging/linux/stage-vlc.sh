#!/bin/bash
# Stage a self-contained copy of VLC for Linux standalones.
#
# Usage: packaging/linux/stage-vlc.sh ENGINE DEST
#
#   ENGINE  the standalone engine (standalone-community) the standalones are
#           made from: the libraries it links are left to the user's system.
#   DEST    the folder to fill, normally Runtime/Linux/<arch>/vlc:
#             DEST/lib/         libvlc, libvlccore and the libraries they need
#             DEST/plugin-lib/  the other libraries the plugins need (FFmpeg,
#                               codecs...: most of the size)
#             DEST/plugins/     VLC's plugins
#           and in DEST/lib/licenses and DEST/plugin-lib/licenses, the
#           licence texts of those libraries and plugins (copy-licenses.sh),
#           which so travel with them into each standalone's lib/licenses
#           leaving out what the user's system provides (see below).
#
# The engine links libvlc.so.5, so every Linux standalone needs it just to
# start, and a player also needs VLC's plugins and everything they load. The
# standalone builder (revSBCopyVLCToStandalone) copies DEST/lib into every
# standalone's lib/ (found through the engine's $ORIGIN/lib RPATH) and, for
# a stack with a player, DEST/plugin-lib into lib/ too and DEST/plugins into
# vlc-plugins/plugins (where the engine points VLC_PLUGIN_PATH). With them a
# standalone runs on a system that has no VLC installed.
#
# Left to the user's system, not bundled:
#   - glibc and the C/C++ runtime
#   - the graphics and sound stacks, which are tied to the system's drivers
#     and configuration: GL/GLES/EGL/GLX, DRM/GBM, Wayland, ALSA. (libdrm is
#     on every system with working graphics: Mesa depends on it.)
#   - X11, the core xcb library (libxcb.so.1) and xkbcommon. The xcb
#     extension libraries (libxcb-keysyms, libxcb-xv...) are bundled: they're
#     separate packages many systems lack, and VLC's X11 window, which embeds
#     the video in the standalone's window, needs libxcb-keysyms.
#   - every library the engine itself links (GTK, GLib, D-Bus...): a
#     standalone can't start without those anyway
# A plugin that needs one of these the user's system lacks is skipped by
# VLC, as on any VLC install.
#
# Bundled even so (ALWAYS_BUNDLE), because something essential links them
# and many systems don't have them:
#   - the VA-API and VDPAU client libraries, which FFmpeg (libavutil) links:
#     without them FFmpeg doesn't load and nothing decodes. They load the
#     system's hardware drivers when there are any; with none, decoding is
#     done in software.
#   - libX11-xcb, which PulseAudio's client library links.
#
# Every bundled library gets RUNPATH $ORIGIN and every plugin
# $ORIGIN/../../../lib, so they find each other once copied into the
# standalone's lib/, whatever RPATH the standalone binary ends up with.
#
# Needs libvlc, its plugins (vlc-plugin-base, vlc-plugin-video-output),
# patchelf and readelf (binutils) on the build system. Fails rather than
# stage an incomplete copy.

set -Eeuo pipefail
# Say where it stopped, rather than end with only a status.
trap 'echo "stage-vlc.sh: failed at line $LINENO: $BASH_COMMAND" >&2' ERR

ENGINE="$1"
DEST="$2"

die() { echo "stage-vlc.sh: $*" >&2; exit 1; }

[ -f "$ENGINE" ] || die "engine not found: $ENGINE"
for tool in patchelf readelf ldd; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool not found (apt install patchelf binutils)"
done

MULTIARCH="$(dpkg-architecture -qDEB_HOST_MULTIARCH 2>/dev/null || gcc -print-multiarch 2>/dev/null || echo "$(uname -m)-linux-gnu")"
VLC_LIBDIR=""
for d in "/usr/lib/$MULTIARCH" /usr/lib64 /usr/lib /usr/local/lib; do
    if [ -e "$d/libvlc.so.5" ] && [ -d "$d/vlc/plugins" ]; then VLC_LIBDIR="$d"; break; fi
done
[ -n "$VLC_LIBDIR" ] || die "libvlc.so.5 and VLC's plugins not found (apt install libvlc-dev vlc-plugin-base vlc-plugin-video-output)"
echo "Staging VLC for standalones from $VLC_LIBDIR"

# Libraries the user's system provides (see above), as sonames.
HOST_SKIP='^(linux-vdso|ld-linux|libc\.so|libm\.so|libdl\.so|librt\.so|libpthread\.so|libresolv\.so|libutil\.so|libanl\.so|libmvec\.so|libstdc\+\+\.so|libgcc_s\.so|libatomic\.so|libGL\.so|libGLX|libGLU|libGLES|libEGL|libOpenGL|libGLdispatch|libglapi|libgbm|libdrm|libwayland-|libasound\.so|libX|libxcb\.so|libxkbcommon)'
# ...except these (see above), even if the engine's closure has them.
ALWAYS_BUNDLE='^(libva\.so|libva-drm\.so|libva-x11\.so|libva-wayland\.so|libvdpau\.so|libX11-xcb\.so)'

# needed_of FILE: the sonames FILE links (DT_NEEDED)
needed_of() { { readelf -d "$1" 2>/dev/null || true; } | sed -n 's/.*(NEEDED).*\[\(.*\)\]$/\1/p'; }

# resolve_in FILE SONAME: sets RESOLVED to where the loader finds SONAME for
# FILE, or to empty if it doesn't. ldd runs once per file (its output is
# kept), and nothing in the pipeline stops reading early: under pipefail a
# reader that quits first kills ldd with SIGPIPE and fails the script.
declare -A LDD_OUT=()
RESOLVED=""
resolve_in() {
    local file="$1" name="$2"
    if [ -z "${LDD_OUT[$file]+set}" ]; then
        LDD_OUT[$file]="$(ldd "$file" 2>/dev/null || true)"
    fi
    RESOLVED="$(awk -v n="$name" '$1 == n && $2 == "=>" && $3 != "not" { p = $3 } END { print p }' \
                <<< "${LDD_OUT[$file]}")"
}

# Everything the engine loads without VLC: on the user's system by definition.
declare -A FROM_HOST=()
queue=("$ENGINE")
while [ "${#queue[@]}" -gt 0 ]; do
    f="${queue[0]}"; queue=("${queue[@]:1}")
    while IFS= read -r n; do
        case "$n" in libvlc.so*|libvlccore.so*) continue ;; esac
        [ -n "${FROM_HOST[$n]:-}" ] && continue
        FROM_HOST[$n]=1
        resolve_in "$f" "$n"
        if [ -n "$RESOLVED" ]; then queue+=("$RESOLVED"); fi
    done < <(needed_of "$f")
done

rm -rf "$DEST"
mkdir -p "$DEST/lib" "$DEST/plugin-lib" "$DEST/plugins"

declare -A BUNDLED=()
MISSING=""
# bundle_deps FILE INTO: copy what FILE needs, recursively, into the folder
# INTO, unless already copied. On a library that can't be found, sets
# MISSING and returns 1.
bundle_deps() {
    local queue=("$1") into="$2" f n p
    while [ "${#queue[@]}" -gt 0 ]; do
        f="${queue[0]}"; queue=("${queue[@]:1}")
        while IFS= read -r n; do
            [ -n "${BUNDLED[$n]:-}" ] && continue
            if ! [[ "$n" =~ $ALWAYS_BUNDLE ]]; then
                [[ "$n" =~ $HOST_SKIP ]] && continue
                [ -n "${FROM_HOST[$n]:-}" ] && continue
            fi
            resolve_in "$f" "$n"
            p="$RESOLVED"
            if [ -z "$p" ]; then MISSING="$n (needed by $(basename "$f"))"; return 1; fi
            cp -L "$p" "$into/$n"
            BUNDLED[$n]="$p"
            queue+=("$p")
        done < <(needed_of "$f")
    done
}

# libvlc itself and what it needs (libvlccore...)
cp -L "$VLC_LIBDIR/libvlc.so.5" "$DEST/lib/libvlc.so.5"
BUNDLED[libvlc.so.5]="$VLC_LIBDIR/libvlc.so.5"
bundle_deps "$VLC_LIBDIR/libvlc.so.5" "$DEST/lib" || die "can't bundle libvlc: $MISSING not found"

# The plugins, less the groups an embedded player never loads (user
# interfaces, Lua scripts, visualisations, remote control, network service
# discovery, streaming output, video walls), and what they need.
SKIPPED_GROUPS="gui lua visualization control services_discovery stream_out video_splitter"
for group in "$VLC_LIBDIR/vlc/plugins"/*/; do
    group="$(basename "$group")"
    case " $SKIPPED_GROUPS " in *" $group "*) continue ;; esac
    cp -a "$VLC_LIBDIR/vlc/plugins/$group" "$DEST/plugins/"
done
rm -f "$DEST/plugins/plugins.dat"   # the build system's plugin cache, with its paths
# Video outputs that draw on a terminal, the console framebuffer or a
# network LED panel. If the X11 window failed, VLC would fall back to them,
# take over the terminal and can end the process: never in an embedded player.
for vout in libaa_plugin.so libcaca_plugin.so libfb_plugin.so libflaschen_plugin.so; do
    rm -f "$DEST/plugins/video_output/$vout"
done

dropped=0
while IFS= read -r -d '' plugin; do
    if ! bundle_deps "$plugin" "$DEST/plugin-lib"; then
        # Its library isn't on the build system either, so it can't load anywhere.
        echo "  skipping plugin ${plugin#$DEST/plugins/}: $MISSING not found"
        rm -f "$plugin"
        dropped=$((dropped + 1))
    fi
done < <(find "$DEST/plugins" -name '*.so' -print0 | sort -z)

# Make the copies find each other.
while IFS= read -r -d '' f; do
    patchelf --set-rpath '$ORIGIN' "$f"
done < <(find "$DEST/lib" "$DEST/plugin-lib" -type f -print0)
while IFS= read -r -d '' f; do
    patchelf --set-rpath '$ORIGIN/../../../lib' "$f"
done < <(find "$DEST/plugins" -name '*.so' -print0)

# What a player needs to open and show a typical file: fail rather than
# ship without it.
for required in \
    lib/libvlc.so.5 lib/libvlccore.so.9 \
    plugins/access/libfilesystem_plugin.so \
    plugins/demux/libmp4_plugin.so \
    plugins/codec/libavcodec_plugin.so \
    plugins/video_output/libxcb_x11_plugin.so \
    plugins/video_output/libxcb_window_plugin.so \
    plugins/audio_output/libpulse_plugin.so; do
    [ -f "$DEST/$required" ] || die "$required is missing from the staged VLC"
done
compgen -G "$DEST/plugin-lib/libavcodec.so.*" >/dev/null || die "FFmpeg (libavcodec) is missing from the staged VLC"

# Those plugins must also load on a user's system: everything they and the
# libraries they pull in link has to be bundled, the engine's own (which
# the user's system has, or the standalone wouldn't start), or the base
# system (glibc, the C++ runtime, libdrm). A library that's merely "left to
# the system" (GL, ALSA...) doesn't count here: a user's system may lack it.
BASE_SYSTEM='^(linux-vdso|ld-linux|libc\.so|libm\.so|libdl\.so|librt\.so|libpthread\.so|libresolv\.so|libutil\.so|libmvec\.so|libgcc_s\.so|libstdc\+\+\.so|libatomic\.so|libdrm\.so)'
declare -A CHECKED=()
missing_for_required=""
check_loadable() {
    local queue=("$1") f n
    while [ "${#queue[@]}" -gt 0 ]; do
        f="${queue[0]}"; queue=("${queue[@]:1}")
        while IFS= read -r n; do
            [ -n "${CHECKED[$n]:-}" ] && continue
            CHECKED[$n]=1
            if [ -e "$DEST/lib/$n" ]; then queue+=("$DEST/lib/$n"); continue; fi
            if [ -e "$DEST/plugin-lib/$n" ]; then queue+=("$DEST/plugin-lib/$n"); continue; fi
            [ -n "${FROM_HOST[$n]:-}" ] && continue
            [[ "$n" =~ $BASE_SYSTEM ]] && continue
            missing_for_required="$missing_for_required $n($(basename "$1"))"
        done < <(needed_of "$f")
    done
}
for required in \
    plugins/access/libfilesystem_plugin.so plugins/demux/libmp4_plugin.so \
    plugins/codec/libavcodec_plugin.so plugins/video_output/libxcb_x11_plugin.so \
    plugins/video_output/libxcb_window_plugin.so plugins/audio_output/libpulse_plugin.so; do
    CHECKED=()
    check_loadable "$DEST/$required"
done
[ -z "$missing_for_required" ] ||
    die "plugins a player needs link libraries a user's system may not have:$missing_for_required"

# Every library in lib/ and plugin-lib/ must find what it links either in
# the bundle or among the libraries left to the user's system (HOST_SKIP,
# or the engine's own). Anything else would be missing on a user's system.
unaccounted=""
while IFS= read -r -d '' f; do
    while IFS= read -r n; do
        [ -e "$DEST/lib/$n" ] || [ -e "$DEST/plugin-lib/$n" ] && continue
        [[ "$n" =~ $HOST_SKIP ]] && continue
        [ -n "${FROM_HOST[$n]:-}" ] && continue
        unaccounted="$unaccounted $n($(basename "$f"))"
    done < <(needed_of "$f")
done < <(find "$DEST/lib" "$DEST/plugin-lib" -type f -print0)
[ -z "$unaccounted" ] || die "bundled libraries need libraries that are neither bundled nor left to the system:$unaccounted"

# The licence texts of what was bundled, from this system's packages. Last,
# so that the loops above see only libraries in lib/ and plugin-lib/.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
find "$DEST/lib" -maxdepth 1 -type f | "$SCRIPT_DIR/copy-licenses.sh" "$DEST/lib/licenses"
{ find "$DEST/plugin-lib" -maxdepth 1 -type f; find "$DEST/plugins" -name '*.so'; } |
    "$SCRIPT_DIR/copy-licenses.sh" "$DEST/plugin-lib/licenses"

echo "  lib: $(find "$DEST/lib" -maxdepth 1 -type f | wc -l) libraries, $(du -sh "$DEST/lib" | cut -f1)"
echo "  plugin-lib: $(find "$DEST/plugin-lib" -maxdepth 1 -type f | wc -l) libraries, $(du -sh "$DEST/plugin-lib" | cut -f1)"
echo "  plugins: $(find "$DEST/plugins" -name '*.so' | wc -l) ($dropped skipped), $(du -sh "$DEST/plugins" | cut -f1)"
