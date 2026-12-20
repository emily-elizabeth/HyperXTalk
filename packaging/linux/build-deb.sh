#!/bin/bash
# Build a Debian package (.deb) for HyperXTalk from a completed Linux build.
#
# Usage:  ./packaging/linux/build-deb.sh [OUT_DIR] [DEST_DIR]
#
# OUT_DIR   the build's output directory (contains HyperXTalk, standalone-community,
#           the externals, lc-compile, modules/ and packaged_extensions/).
#           Defaults to build-linux-<arch>/hyperxtalk/out/Release.
# DEST_DIR  where the finished .deb is written.  Defaults to OUT_DIR/..
#
# Builds for the architecture of the machine it runs on (dpkg --print-architecture):
#   arm64 -> hyperxtalk_<version>_arm64.deb, standalone engine in Runtime/Linux/arm64
#   amd64 -> hyperxtalk_<version>_amd64.deb, standalone engine in Runtime/Linux/x86-64
# Run it on the distribution you are packaging for: dependency package names
# (from dpkg-shlibdeps) differ between Ubuntu, Debian and Raspberry Pi OS.
# Requires: dpkg-deb, dpkg-shlibdeps (package dpkg-dev), python3-pil or ImageMagick,
# patchelf and readelf (binutils), and VLC with its plugins (libvlc-dev,
# vlc-plugin-base, vlc-plugin-video-output) for stage-vlc.sh.
#
# This is what CI releases for x86_64 and arm64; build-appimage.sh still
# makes an AppImage for local use. Unlike the AppImage, the .deb
# does NOT bundle WebKit, VLC or their dependencies.  It declares them as
# package dependencies and uses the system copies, which is the normal way
# for a Debian package and avoids the AppImage's WebKit binary patching.
#
# Installed layout:
#   /opt/hyperxtalk/                 engine + IDE tree (the engine finds Toolset/,
#                                    Runtime/, Externals/ etc. next to itself, so
#                                    the tree is kept in one piece)
#   /usr/bin/hyperxtalk              launcher script
#   /usr/share/applications/hyperxtalk.desktop
#   /usr/share/icons/hicolor/*/apps/hyperxtalk.png

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

DEB_ARCH="$(dpkg --print-architecture)"
case "$DEB_ARCH" in
    amd64) BUILD_ARCH="x86_64";  RUNTIME_ARCH="x86-64" ;;
    arm64) BUILD_ARCH="arm64";   RUNTIME_ARCH="arm64" ;;
    *)     BUILD_ARCH="$(uname -m)"; RUNTIME_ARCH="$(uname -m)" ;;
esac
MULTIARCH="$(dpkg-architecture -qDEB_HOST_MULTIARCH 2>/dev/null || gcc -print-multiarch 2>/dev/null || echo "$(uname -m)-linux-gnu")"

OUT_DIR="${1:-$REPO_ROOT/build-linux-$BUILD_ARCH/hyperxtalk/out/Release}"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
DEST_DIR="${2:-$(dirname "$OUT_DIR")}"
mkdir -p "$DEST_DIR"
DEST_DIR="$(cd "$DEST_DIR" && pwd)"

for f in HyperXTalk standalone-community; do
    if [ ! -x "$OUT_DIR/$f" ]; then
        echo "ERROR: $OUT_DIR/$f not found — build first." >&2
        exit 1
    fi
done
for tool in dpkg-deb dpkg-shlibdeps; do
    command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: $tool not found (apt install dpkg-dev)." >&2; exit 1; }
done
command -v rsync >/dev/null 2>&1 || { echo "ERROR: rsync not found (apt install rsync)." >&2; exit 1; }

# Version from the version file (format: KEY = VALUE)
VERSION="$(grep '^BUILD_SHORT_VERSION' "$REPO_ROOT/version" | sed 's/.*= *//')"
VERSION="${VERSION:-0.0.0}"
PKG_NAME="hyperxtalk"
DEB_FILE="$DEST_DIR/${PKG_NAME}_${VERSION}_${DEB_ARCH}.deb"

WORK_DIR="$(dirname "$OUT_DIR")/deb-staging"
PKGROOT="$WORK_DIR/root"
rm -rf "$WORK_DIR"
mkdir -p "$PKGROOT/DEBIAN" \
         "$PKGROOT/usr/bin" \
         "$PKGROOT/usr/share/applications" \
         "$PKGROOT/usr/share/doc/$PKG_NAME"

INSTALL_PREFIX="/opt/hyperxtalk"
APPBIN="$PKGROOT$INSTALL_PREFIX"
IDE_DIR="$REPO_ROOT/ide"
mkdir -p "$APPBIN"

echo "Packaging HyperXTalk $VERSION for $DEB_ARCH"
echo "  from: $OUT_DIR"

strip_debug() { strip --strip-debug "$1" 2>/dev/null || true; }

# --- Main binary ---
cp "$OUT_DIR/HyperXTalk" "$APPBIN/"
strip_debug "$APPBIN/HyperXTalk"

# --- IDE content (Toolset, Resources, Documentation, Plugins, etc.) ---
for subdir in Toolset Resources Documentation Plugins Externals Ext; do
    if [ -d "$IDE_DIR/$subdir" ]; then
        cp -a "$IDE_DIR/$subdir" "$APPBIN/"
    fi
done

# --- edition.txt — marks this as an installed (non-dev) build ---
# revEnvironmentIsInstalled() checks for Toolset/edition.txt; without it the
# IDE runs in dev mode and can't find revdocsparser.
echo "community" > "$APPBIN/Toolset/edition.txt"

# --- ide-support files → Toolset/libraries ---
if [ -d "$REPO_ROOT/ide-support" ]; then
    mkdir -p "$APPBIN/Toolset/libraries"
    for f in "$REPO_ROOT/ide-support"/*.livecodescript; do
        [ -f "$f" ] && cp "$f" "$APPBIN/Toolset/libraries/"
    done
fi

# --- Externals and support libraries ---
# Support libraries sit next to the engine; loadable externals go in
# Externals/, database drivers in Externals/Database Drivers/.
#
# Skipped:
#   server-*                   server engine externals (not part of the IDE)
#   inih.so, tz.so, yyjson.so  LCB extension libraries; each extension already
#                              carries its own copy in packaged_extensions/*/code/
SUPPORT_LIBS="libExternal.so revsecurity.so revpdfprinter.so"
EXT_LIB_SKIP="inih.so tz.so yyjson.so"

# copy_externals <dest_root> <support_dir>
copy_externals() {
    local dest="$1" support="$2" so name
    mkdir -p "$dest/Database Drivers" "$support"
    for so in "$OUT_DIR"/*.so; do
        [ -f "$so" ] || continue
        name="$(basename "$so")"
        case " $EXT_LIB_SKIP " in *" $name "*) continue ;; esac
        case " $SUPPORT_LIBS " in *" $name "*) cp "$so" "$support/"; strip_debug "$support/$name"; continue ;; esac
        case "$name" in
            server-*) continue ;;
            dbmysql.so|dbodbc.so|dbpostgresql.so|dbsqlite.so)
                cp "$so" "$dest/Database Drivers/"; strip_debug "$dest/Database Drivers/$name" ;;
            *)
                cp "$so" "$dest/"; strip_debug "$dest/$name" ;;
        esac
    done
    if [ -d "$OUT_DIR/Externals" ] && [ -n "$(ls -A "$OUT_DIR/Externals")" ]; then
        cp -a "$OUT_DIR/Externals/"* "$dest/"
    fi
}

copy_externals "$APPBIN/Externals" "$APPBIN"

# --- Runtime/Linux/<arch> — standalone builder engine and support files ---
# revEnvironmentRuntimePath() is <tools dir>/Runtime, i.e. /opt/hyperxtalk/Runtime.
#
# The engine must be standalone-community (built with mode_standalone.cpp),
# which contains the .project ELF section the deploy engine needs.  Do NOT run
# patchelf on it: that adds a PT_LOAD segment after .project and the deploy
# engine rejects the result with "bad section order".
RUNTIME_LNX="$APPBIN/Runtime/Linux/$RUNTIME_ARCH"
mkdir -p "$RUNTIME_LNX"
cp "$OUT_DIR/standalone-community" "$RUNTIME_LNX/Standalone"
strip_debug "$RUNTIME_LNX/Standalone"
copy_externals "$RUNTIME_LNX/Externals" "$RUNTIME_LNX/Support"

# Externals discovery files, read by the standalone builder
# (revEnvironmentRuntimePath()/Linux/<arch>/Externals/Externals.txt) to find
# the library file for each external.  Same "Name,file" format as the Mac and
# Windows lists; only externals that were actually built are listed.
write_externals_lists() {
    local ext="$1" entry
    : > "$ext/Externals.txt"
    for entry in "Speech,revspeech.so" "XML,revxml.so" "Revolution Zip,revzip.so" "Database,revdb.so"; do
        [ -f "$ext/${entry#*,}" ] && printf '%s\n' "$entry" >> "$ext/Externals.txt"
    done
    : > "$ext/Database Drivers/Database Drivers.txt"
    for entry in "MySQL,dbmysql.so" "ODBC,dbodbc.so" "PostgreSQL,dbpostgresql.so" "SQLite,dbsqlite.so"; do
        [ -f "$ext/Database Drivers/${entry#*,}" ] && printf '%s\n' "$entry" >> "$ext/Database Drivers/Database Drivers.txt"
    done
}
write_externals_lists "$RUNTIME_LNX/Externals"

# --- Runtime/Linux/<arch>/vlc — a self-contained VLC for standalones ---
# The engine links libvlc, so a standalone needs it to start, and a player
# needs VLC's plugins and FFmpeg. stage-vlc.sh copies them from this system
# (with what they need that the user's system doesn't provide), so the
# standalone builder can put them in each standalone; see stage-vlc.sh.
# Being in the runtime, it is also published to ide/Runtime below, so IDEs
# on other machines include it in the Linux standalones they build.
"$SCRIPT_DIR/stage-vlc.sh" "$OUT_DIR/standalone-community" "$RUNTIME_LNX/vlc"

# patchelf, which the standalone builder runs on each deployed Linux
# standalone to set its RPATH to $ORIGIN/lib (revSaveAsLinuxStandalone looks
# for it in the install folder before the PATH). Bundled, like the AppImage,
# so every install builds standalones the same way.
command -v patchelf >/dev/null 2>&1 || { echo "ERROR: patchelf not found (apt install patchelf)." >&2; exit 1; }
cp "$(command -v patchelf)" "$APPBIN/patchelf"
chmod 755 "$APPBIN/patchelf"

# --- Runtimes shared between build machines ---
# ide/Runtime is synced between the Mac, Windows, ThinkPad and Pi with
# Syncthing (it is not tracked in git).  Publish this machine's Linux runtime
# there so the other IDEs can cross-build for it, then bundle every other
# platform's runtime so this IDE can cross-build Mac/Windows/other-Linux
# standalones.
SHARED_RT="$IDE_DIR/Runtime"
RT_EXCLUDES=(--exclude '.stfolder' --exclude '.stignore' --exclude '.stversions' --exclude '.DS_Store'
             --exclude 'Thumbs.db' --exclude 'desktop.ini' --exclude '*.sync-conflict-*')
mkdir -p "$SHARED_RT/Linux/$RUNTIME_ARCH"
rsync -a --delete "${RT_EXCLUDES[@]}" "$RUNTIME_LNX/" "$SHARED_RT/Linux/$RUNTIME_ARCH/"
echo "  published Runtime/Linux/$RUNTIME_ARCH to ide/Runtime"
rsync -a "${RT_EXCLUDES[@]}" --exclude "/Linux/$RUNTIME_ARCH/" "$SHARED_RT/" "$APPBIN/Runtime/"
for rt in "Mac OS X/arm64" "Windows/x86-64" "Linux/x86-64" "Linux/arm64"; do
    if [ -e "$APPBIN/Runtime/$rt/Standalone" ] || [ -d "$APPBIN/Runtime/$rt/Standalone.app" ]; then
        echo "  bundled runtime: $rt"
    else
        echo "  WARNING: no $rt runtime in ide/Runtime -- this IDE can't build $rt standalones."
    fi
done

# --- Packaged extensions (widgets and libraries) ---
# When installed, the IDE looks in "Extensions" rather than "packaged_extensions".
if [ -d "$OUT_DIR/packaged_extensions" ]; then
    mkdir -p "$APPBIN/Extensions"
    cp -a "$OUT_DIR/packaged_extensions/"* "$APPBIN/Extensions/"
fi

# --- LCI modules ---
if [ -d "$OUT_DIR/modules" ]; then
    cp -a "$OUT_DIR/modules" "$APPBIN/"
fi

# --- Toolchain (LCB compiler, runner, and modules) ---
mkdir -p "$APPBIN/Toolchain"
for tool in lc-compile lc-run lc-compile-ffi-java; do
    if [ -f "$OUT_DIR/$tool" ]; then
        cp "$OUT_DIR/$tool" "$APPBIN/Toolchain/"
        strip_debug "$APPBIN/Toolchain/$tool"
        chmod 755 "$APPBIN/Toolchain/$tool"
    fi
done
if [ -d "$OUT_DIR/modules" ]; then
    cp -a "$OUT_DIR/modules" "$APPBIN/Toolchain/"
fi

# --- Vosk speech recognition (optional) ---
# lnx-speech.cpp dlopen()s libvosk.so by name.  Debian has no libvosk package,
# so bundle it (and a model) when one is available on the build machine;
# otherwise the package is built without speech recognition.
# packaging/linux/fetch-vosk.sh puts both where this looks. With
# REQUIRE_VOSK=1 (as CI sets it) a missing library or model is an error.
VOSK_LIB=""
for candidate in \
    "$REPO_ROOT/prebuilt/lib/linux/$BUILD_ARCH/libvosk.so" \
    "$REPO_ROOT/prebuilt/lib/linux/$(uname -m)/libvosk.so"; do
    [ -f "$candidate" ] && { VOSK_LIB="$candidate"; break; }
done
if [ -z "$VOSK_LIB" ]; then
    VOSK_LIB="$(python3 -c \
        "import vosk, os; p=os.path.join(os.path.dirname(vosk.__file__),'libvosk.so'); print(p if os.path.isfile(p) else '')" \
        2>/dev/null || true)"
fi
if [ -z "$VOSK_LIB" ]; then
    VOSK_LIB="$(find "/usr/lib/$MULTIARCH" /usr/lib /usr/local/lib -maxdepth 2 \
        \( -name 'libvosk.so' -o -name 'libvosk.so.0' \) 2>/dev/null | head -1 || true)"
fi

HAVE_VOSK=0
if [ -n "$VOSK_LIB" ] && [ -f "$VOSK_LIB" ]; then
    echo "Bundling Vosk library: $VOSK_LIB"
    mkdir -p "$APPBIN/lib"
    cp "$VOSK_LIB" "$APPBIN/lib/libvosk.so"
    strip_debug "$APPBIN/lib/libvosk.so"
    HAVE_VOSK=1

    VOSK_MODEL_SRC=""
    for candidate in "$REPO_ROOT/prebuilt/vosk-model" "$HOME/.local/share/vosk/model"; do
        if [ -f "$candidate/conf/model.conf" ] || [ -f "$candidate/am/final.mdl" ]; then
            VOSK_MODEL_SRC="$candidate"; break
        fi
    done
    if [ -n "$VOSK_MODEL_SRC" ]; then
        echo "Bundling Vosk model from: $VOSK_MODEL_SRC"
        mkdir -p "$APPBIN/vosk-model"
        cp -a "$VOSK_MODEL_SRC/." "$APPBIN/vosk-model/"
    elif [ "${REQUIRE_VOSK:-0}" = "1" ]; then
        echo "ERROR: REQUIRE_VOSK=1 but no Vosk model found — run packaging/linux/fetch-vosk.sh" >&2
        exit 1
    else
        echo "WARNING: no Vosk model found (prebuilt/vosk-model or ~/.local/share/vosk/model)."
        echo "  Users will need to set VOSK_MODEL_PATH.  Run packaging/linux/fetch-vosk.sh to fetch one into prebuilt/."
    fi
elif [ "${REQUIRE_VOSK:-0}" = "1" ]; then
    echo "ERROR: REQUIRE_VOSK=1 but libvosk.so not found — run packaging/linux/fetch-vosk.sh" >&2
    exit 1
else
    echo "WARNING: libvosk.so not found — package will be built without speech recognition."
    echo "  To include it: run packaging/linux/fetch-vosk.sh, or place libvosk.so in prebuilt/lib/linux/$BUILD_ARCH/"
fi

# --- Launcher ---
cat > "$PKGROOT/usr/bin/hyperxtalk" <<LAUNCHER
#!/bin/sh
# Launcher for HyperXTalk (installed by the $PKG_NAME package).
HXT_HOME="$INSTALL_PREFIX"

# Bundled libvosk lives in \$HXT_HOME/lib.
export LD_LIBRARY_PATH="\$HXT_HOME/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"

# Point to the bundled Vosk model unless the user has already set one.
if [ -z "\$VOSK_MODEL_PATH" ] && [ -d "\$HXT_HOME/vosk-model" ]; then
    export VOSK_MODEL_PATH="\$HXT_HOME/vosk-model"
fi

# The engine draws through X11; on Wayland sessions it runs under XWayland,
# and embedded WebKit views must use the same backend.
export GDK_BACKEND=x11

exec "\$HXT_HOME/HyperXTalk" "\$@"
LAUNCHER
chmod 755 "$PKGROOT/usr/bin/hyperxtalk"

# --- Desktop file ---
cat > "$PKGROOT/usr/share/applications/hyperxtalk.desktop" <<'DESKTOP'
[Desktop Entry]
Version=1.0
Type=Application
Name=HyperXTalk
Comment=IDE for creating cross-platform applications
Icon=hyperxtalk
Exec=hyperxtalk %U
Terminal=false
Categories=Development;IDE;
StartupWMClass=hyperxtalk
DESKTOP

# --- AppStream metainfo (description + screenshot for software centres) ---
mkdir -p "$PKGROOT/usr/share/metainfo"
RELEASE_DATE="$(date -u ${SOURCE_DATE_EPOCH:+-d @$SOURCE_DATE_EPOCH} +%Y-%m-%d)"
cat > "$PKGROOT/usr/share/metainfo/com.hyperxtalk.HyperXTalk.metainfo.xml" <<METAINFO
<?xml version="1.0" encoding="UTF-8"?>
<component type="desktop-application">
  <id>com.hyperxtalk.HyperXTalk</id>
  <name>HyperXTalk</name>
  <summary>Cross-platform x-talk development environment</summary>
  <metadata_license>CC0-1.0</metadata_license>
  <project_license>GPL-3.0-only</project_license>
  <developer id="com.hyperxtalk">
    <name>Emily-Elizabeth Howard</name>
  </developer>
  <description>
    <p>
      HyperXTalk is an English-like scripting language and IDE for building
      desktop applications.
    </p>
  </description>
  <launchable type="desktop-id">hyperxtalk.desktop</launchable>
  <url type="homepage">https://hyperxtalk.com</url>
  <categories>
    <category>Development</category>
    <category>IDE</category>
  </categories>
  <screenshots>
    <screenshot type="default">
      <caption>The HyperXTalk IDE with the script editor, project browser and property inspector</caption>
      <image>https://hyperxtalk.com/hyperxtalk-ide.png</image>
    </screenshot>
  </screenshots>
  <releases>
    <release version="$VERSION" date="$RELEASE_DATE"/>
  </releases>
  <content_rating type="oars-1.1"/>
</component>
METAINFO

# --- Icons ---
ICON_SRC="$REPO_ROOT/Installer/application-1024.png"
ICON_ROOT="$PKGROOT/usr/share/icons/hicolor"
if python3 -c "import PIL" 2>/dev/null; then
    python3 - "$ICON_SRC" "$ICON_ROOT" <<'PYEOF'
import os, sys
from PIL import Image
src, root = sys.argv[1], sys.argv[2]
img = Image.open(src).convert("RGBA")
for size in (16, 32, 48, 64, 128, 256, 512):
    d = os.path.join(root, f"{size}x{size}", "apps")
    os.makedirs(d, exist_ok=True)
    img.resize((size, size), Image.LANCZOS).save(os.path.join(d, "hyperxtalk.png"))
PYEOF
elif command -v convert >/dev/null 2>&1; then
    for size in 16 32 48 64 128 256 512; do
        mkdir -p "$ICON_ROOT/${size}x${size}/apps"
        convert "$ICON_SRC" -resize "${size}x${size}" "$ICON_ROOT/${size}x${size}/apps/hyperxtalk.png"
    done
else
    echo "ERROR: need python3-pil or ImageMagick to generate icons." >&2
    exit 1
fi

# --- Documentation / copyright ---
cp "$REPO_ROOT/LICENSE" "$PKGROOT/usr/share/doc/$PKG_NAME/copyright"

# --- Permissions ---
# Directories 755, files 644, then restore the execute bit on ELF executables
# and scripts that had it in the build/IDE tree.
find "$PKGROOT" -type d -exec chmod 755 {} +
find "$PKGROOT" -type f ! -perm -u+x -exec chmod 644 {} +
find "$PKGROOT" -type f -perm -u+x -exec chmod 755 {} +

# --- Dependencies ---
# dpkg-shlibdeps reads the ELF NEEDED entries of everything we ship and maps
# them to the system packages that provide them.  It needs a debian/control
# in its working directory, so give it a minimal one.
SHLIB_DIR="$WORK_DIR/shlibdeps"
mkdir -p "$SHLIB_DIR/debian"
printf 'Source: %s\n\nPackage: %s\nArchitecture: any\n' "$PKG_NAME" "$PKG_NAME" > "$SHLIB_DIR/debian/control"

# The ELF e_machine field (2 bytes at offset 18) identifies the architecture.
elf_machine() { od -An -tx1 -j18 -N2 "$1" | tr -d ' \n'; }
HOST_MACHINE="$(elf_machine "$APPBIN/HyperXTalk")"

mapfile -d '' ELF_FILES < <(find "$APPBIN" -type f \( -perm -u+x -o -name '*.so' -o -name '*.so.*' \) -print0 |
    while IFS= read -r -d '' f; do
        # Other platforms' runtimes are payload for cross-building, not
        # something this package runs -- keep them out of dependency scanning.
        # The standalones' private VLC isn't something this package runs either.
        case "$f" in "$APPBIN/Runtime/"*) case "$f" in "$RUNTIME_LNX/vlc/"*) continue ;; "$RUNTIME_LNX/"*) ;; *) continue ;; esac ;; esac
        head -c 4 "$f" | grep -q $'\x7fELF' || continue
        # Extensions may carry a library per architecture (code/x86_64-linux,
        # code/arm64-linux).  Only this architecture's copy is ever loaded,
        # and dpkg-shlibdeps fails on one it can't resolve.
        [ "$(elf_machine "$f")" = "$HOST_MACHINE" ] || continue
        printf '%s\0' "$f"
    done)

PRIVATE_LIB_DIRS=()
while IFS= read -r d; do PRIVATE_LIB_DIRS+=("-l$d"); done < <(
    printf '%s\n' "${ELF_FILES[@]}" | grep '\.so' | xargs -r -n1 dirname | sort -u)

# Database drivers are optional externals: their client libraries (MySQL,
# PostgreSQL, ODBC) become Recommends rather than hard Depends.
CORE_ELF=(); DBDRV_ELF=()
for f in "${ELF_FILES[@]}"; do
    case "$f" in */"Database Drivers"/*) DBDRV_ELF+=("$f") ;; *) CORE_ELF+=("$f") ;; esac
done

run_shlibdeps() {
    (cd "$SHLIB_DIR" && dpkg-shlibdeps -O --ignore-missing-info \
        "${PRIVATE_LIB_DIRS[@]}" "$@" 2>>"$WORK_DIR/shlibdeps.log" |
        sed -n 's/^shlibs:Depends=//p')
}
: > "$WORK_DIR/shlibdeps.log"
SHLIBS_DEPENDS="$(run_shlibdeps "${CORE_ELF[@]}")"
if [ -z "$SHLIBS_DEPENDS" ]; then
    echo "ERROR: dpkg-shlibdeps produced no dependencies — see $WORK_DIR/shlibdeps.log" >&2
    exit 1
fi
DBDRV_RECOMMENDS=""
if [ "${#DBDRV_ELF[@]}" -gt 0 ]; then
    # Keep only the packages not already in Depends.
    DBDRV_RECOMMENDS="$(run_shlibdeps "${DBDRV_ELF[@]}" | tr ',' '\n' | sed 's/^ *//' |
        while IFS= read -r dep; do
            pkg="${dep%% *}"
            printf '%s\n' "$SHLIBS_DEPENDS" | tr ',' '\n' | sed 's/^ *//;s/ .*//' | grep -qx "$pkg" || echo "$dep"
        done | paste -sd, | sed 's/,/, /g')"
fi
SHLIB_WARNINGS="$(grep 'warning' "$WORK_DIR/shlibdeps.log" |
    grep -v 'unnecessarily linked\|not used by\|diversions involved' || true)"
if [ -n "$SHLIB_WARNINGS" ]; then
    echo "dpkg-shlibdeps warnings (see $WORK_DIR/shlibdeps.log):"
    printf '%s\n' "$SHLIB_WARNINGS" | sed 's/^/  /' | head -20
fi

# dlopen()ed at runtime, so dpkg-shlibdeps can't see them:
#   - WebKitGTK for the browser widget (libbrowser_webkitgtk.cpp)
#   - VLC plugins for the player (libvlc itself is linked): vlc-plugin-base
#     for codecs/demuxers/audio output, vlc-plugin-video-output to draw video
#   - PulseAudio simple API for speech recognition input
RECOMMENDS="libwebkit2gtk-4.1-0 | libwebkit2gtk-4.0-37, vlc-plugin-base, vlc-plugin-video-output, libpulse0${DBDRV_RECOMMENDS:+, $DBDRV_RECOMMENDS}"

INSTALLED_SIZE="$(du -sk --exclude=DEBIAN "$PKGROOT" | cut -f1)"

cat > "$PKGROOT/DEBIAN/control" <<CONTROL
Package: $PKG_NAME
Version: $VERSION
Architecture: $DEB_ARCH
Maintainer: Emily-Elizabeth Howard <emily-elizabeth.howard@outlook.com>
Installed-Size: $INSTALLED_SIZE
Depends: $SHLIBS_DEPENDS
Recommends: $RECOMMENDS
Section: devel
Priority: optional
Homepage: https://hyperxtalk.com
Description: Cross-platform x-talk development environment
 HyperXTalk is an English-like scripting language and IDE for building
 desktop applications.
 .
 This package contains the IDE, the LiveCode Builder toolchain and the
 standalone engine for building Linux $RUNTIME_ARCH applications.
CONTROL

cat > "$PKGROOT/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e
if [ "$1" = "configure" ]; then
    command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q /usr/share/applications || true
    command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
POSTINST
cp "$PKGROOT/DEBIAN/postinst" "$PKGROOT/DEBIAN/postrm"
sed -i 's/= "configure"/= "remove" ] || [ "$1" = "purge"/' "$PKGROOT/DEBIAN/postrm"
chmod 755 "$PKGROOT/DEBIAN/postinst" "$PKGROOT/DEBIAN/postrm"

# --- Build ---
dpkg-deb --root-owner-group -Zxz --build "$PKGROOT" "$DEB_FILE"

echo ""
echo "Built: $DEB_FILE ($(du -h "$DEB_FILE" | cut -f1))"
echo "Install with:  sudo apt install $DEB_FILE"
[ "$HAVE_VOSK" = 1 ] || echo "Note: built without speech recognition (libvosk not found)."
