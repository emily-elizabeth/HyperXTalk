#!/bin/bash
# Check a HyperXTalk .deb the way a user gets it. Run as root in a clean
# container of the distribution the package was built for:
#
#   packaging/linux/check-deb.sh path/to/hyperxtalk_<version>_<arch>.deb
#
#   1. apt installs it, so the Depends that dpkg-shlibdeps generated must
#      resolve (Recommends are installed too, as apt does by default).
#   2. Every program and library it installed is checked with ldd for a
#      library that is neither shipped nor depended on. (The standalones'
#      private VLC in Runtime/Linux/<arch>/vlc isn't run by the package;
#      check-standalone-player.sh tests it.)
#   3. The installed standalone engine is started once, headless, and runs
#      a script.
#   4. The bundled libvosk is loaded and opens the bundled model, as
#      lnx-speech.cpp does with dlopen() (which ldd can't see).

set -euo pipefail

DEB="$1"
case "$DEB" in /*|./*) ;; *) DEB="./$DEB" ;; esac   # apt needs a path, not a name
PREFIX=/opt/hyperxtalk
export DEBIAN_FRONTEND=noninteractive

case "$(dpkg --print-architecture)" in
    amd64) RUNTIME_ARCH="x86-64" ;;
    arm64) RUNTIME_ARCH="arm64" ;;
    *)     RUNTIME_ARCH="$(uname -m)" ;;
esac
STANDALONE="$PREFIX/Runtime/Linux/$RUNTIME_ARCH/Standalone"

echo "::group::Install $DEB"
apt-get update
dpkg-deb -I "$DEB"
apt-get install -y "$DEB"
echo "::endgroup::"

echo "::group::Check the installed libraries"
# The private libraries' folders go on the library path, as dpkg-shlibdeps
# was given them by build-deb.sh.
cd "$PREFIX"
elfs="$(find . -type f \( -perm -u+x -o -name '*.so' -o -name '*.so.*' \) ! -path './Runtime/*' -print
        find "./Runtime/Linux/$RUNTIME_ARCH" -path "./Runtime/Linux/$RUNTIME_ARCH/vlc" -prune -o -type f -print)"
libpath="$(printf '%s\n' "$elfs" | grep '\.so' | xargs -r -d '\n' -n1 dirname | sort -u |
           sed "s|^\.|$PREFIX|" | paste -sd:)"
status=0
while IFS= read -r f; do
    head -c 4 "$f" | grep -q 'ELF' || continue
    missing="$(LD_LIBRARY_PATH="$libpath" ldd "$f" 2>/dev/null | grep 'not found' || true)"
    if [ -n "$missing" ]; then
        echo "::error::$f: $(echo $missing)"
        status=1
    fi
done <<< "$elfs"
cd - >/dev/null
[ "$status" = 0 ] && echo "No missing libraries."
echo "::endgroup::"
[ "$status" = 0 ] || exit 1

echo "::group::Start the installed engine headless"
SMOKE="$(mktemp --suffix=.livecodescript)"
cat > "$SMOKE" <<'EOF'
script "smoke"
on startup
   write "smoke: " & the version & " " & the platform & " " & the processor & return to stdout
   quit 0
end startup
EOF
out="$(env -u DISPLAY -u WAYLAND_DISPLAY timeout 60 "$STANDALONE" -ui "$SMOKE")"
echo "$out"
case "$out" in
    *"smoke: "*) ;;
    *) echo "::error::the installed engine did not run the script"; exit 1 ;;
esac
echo "::endgroup::"

echo "::group::Check speech recognition (libvosk and its model)"
apt-get install -y --no-install-recommends python3
python3 - <<EOF
import ctypes
lib = ctypes.CDLL('$PREFIX/lib/libvosk.so')
lib.vosk_set_log_level(-1)
lib.vosk_model_new.restype = ctypes.c_void_p
model = lib.vosk_model_new(b'$PREFIX/vosk-model')
if not model:
    raise SystemExit('::error::libvosk could not open $PREFIX/vosk-model')
lib.vosk_model_free(ctypes.c_void_p(model))
print('libvosk loaded and opened the bundled model')
EOF
echo "::endgroup::"
