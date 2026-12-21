#!/bin/bash
# Check that Linux standalones built from a HyperXTalk .deb run on a system
# with no VLC or FFmpeg installed. Run as root in a clean container of the
# distribution the package was built for, BEFORE installing the .deb (which
# depends on the system's libvlc):
#
#   packaging/linux/check-standalone-player.sh path/to/hyperxtalk_<v>_<arch>.deb [VIDEO]
#
# Installs what the engine needs except VLC, plus a virtual X display and
# libdrm (on every system with working graphics, as Mesa depends on it, and
# left to the system by stage-vlc.sh), and makes sure no libvlc, FFmpeg,
# VA-API or VDPAU library is on the system. Then lays out standalones
# from the package's Runtime/Linux/<arch> the way the standalone builder
# does (revSBCopyVLCToStandalone, revSaveAsLinuxStandalone) and runs them:
#
#   1. a stack without a player: the engine plus vlc/lib only. It must start.
#   2. a stack with a player: plus vlc/plugin-lib and vlc/plugins. It must
#      play VIDEO (default: testdata/h264-4s.mp4, H.264, so FFmpeg decodes
#      it), and every VLC and FFmpeg library and plugin it loads must be the
#      standalone's own.
#   3. the same after the bundled patchelf sets the RPATH, as the builder
#      does on a deployed standalone.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DEB="$(realpath "$1")"
VIDEO="$(realpath "${2:-$SCRIPT_DIR/testdata/h264-4s.mp4}")"
WORK="$(mktemp -d)"
export DEBIAN_FRONTEND=noninteractive

case "$(dpkg --print-architecture)" in
    amd64) RUNTIME_ARCH="x86-64" ;;
    arm64) RUNTIME_ARCH="arm64" ;;
    *)     RUNTIME_ARCH="$(uname -m)" ;;
esac

fail() { echo "::error::$*"; exit 1; }

# show_output DIR: a standalone's stdout (less the memory map), the end of
# its stderr, and the engine's VLC log (vlc-player.cpp writes it to
# /tmp/vlc-debug.log on Linux, with VLC's own warnings and errors).
show_output() {
    echo "--- stdout"
    sed '/^maps:/,$d' "$1/out"
    echo "--- stderr (last 80 lines)"
    tail -80 "$1/err"
    echo "--- VLC log (last 150 lines)"
    if [ -f "$1/vlc-debug.log" ]; then tail -150 "$1/vlc-debug.log"; else echo "(none)"; fi
    echo "---"
}

echo "::group::Install the engine's dependencies, without VLC"
# The package's Depends (first of each set of alternatives, no versions),
# less VLC: what a user's system has for a standalone to start at all.
DEPS="$(dpkg-deb -f "$DEB" Depends | tr ',' '\n' | sed 's/|.*//; s/(.*)//; s/ //g' |
        grep -v '^$' | grep -v '^libvlc' | sort -u)"
echo "$DEPS" | sed 's/^/  /'
apt-get update
# shellcheck disable=SC2086
apt-get install -y --no-install-recommends $DEPS xvfb xauth libdrm2
echo "::endgroup::"

if dpkg -s libvlc5 >/dev/null 2>&1 || ldconfig -p | grep -Eq 'libvlc(core)?\.so|libav(codec|util)\.so|libva\.so|libvdpau\.so'; then
    ldconfig -p | grep -E 'libvlc|libav(codec|util)|libva\.so|libvdpau' || true
    fail "VLC, FFmpeg, VA-API or VDPAU is installed, so this can't show that standalones work without them"
fi
echo "No libvlc, FFmpeg, VA-API or VDPAU on the system."

dpkg-deb -x "$DEB" "$WORK/deb"
RT="$WORK/deb/opt/hyperxtalk/Runtime/Linux/$RUNTIME_ARCH"
[ -x "$RT/Standalone" ] || fail "no Runtime/Linux/$RUNTIME_ARCH/Standalone in the package"
[ -d "$RT/vlc/lib" ] && [ -d "$RT/vlc/plugin-lib" ] && [ -d "$RT/vlc/plugins" ] ||
    fail "no self-contained VLC (Runtime/Linux/$RUNTIME_ARCH/vlc) in the package"
# The licence texts of the bundled libraries go with them (copy-licenses.sh).
for d in lib plugin-lib; do
    compgen -G "$RT/vlc/$d/licenses/*.copyright" >/dev/null && [ -s "$RT/vlc/$d/licenses/README.txt" ] ||
        fail "no licence texts in Runtime/Linux/$RUNTIME_ARCH/vlc/$d/licenses"
done
echo "Licence texts: $(ls "$RT/vlc/lib/licenses" "$RT/vlc/plugin-lib/licenses" | grep -c '\.copyright$') package copyright files."

# make_app DIR WITH_PLAYER: a standalone's layout, as the builder makes it.
make_app() {
    local app="$1" with_player="$2"
    mkdir -p "$app/lib"
    cp "$RT/Standalone" "$app/App"
    cp -a "$RT/vlc/lib/." "$app/lib/"
    if [ "$with_player" = 1 ]; then
        cp -a "$RT/vlc/plugin-lib/." "$app/lib/"
        mkdir -p "$app/vlc-plugins/plugins"
        cp -a "$RT/vlc/plugins/." "$app/vlc-plugins/plugins/"
        rm -f "$app/vlc-plugins/plugins/plugins.dat"
    fi
}

# run_app DIR SCRIPT: run the standalone on SCRIPT under a virtual display;
# its output in DIR/out and DIR/err.
run_app() {
    local app="$1" script="$2" status=0
    rm -f /tmp/vlc-debug.log
    HXT_TEST_MEDIA="$VIDEO" xvfb-run -a -s "-screen 0 1280x1024x24" \
        timeout 120 "$app/App" "$script" >"$app/out" 2>"$app/err" || status=$?
    if [ -f /tmp/vlc-debug.log ]; then cp /tmp/vlc-debug.log "$app/vlc-debug.log"; fi
    if [ "$status" != 0 ]; then
        show_output "$app"
        fail "$(basename "$app"): the standalone exited with status $status"
    fi
}

cat > "$WORK/start.livecodescript" <<'EOF'
script "StartCheck"
on startup
   write "started: " & the version & " " & the platform & " " & the processor & return to stdout
   quit 0
end startup
EOF

# Everything happens inside startup: a standalone whose only stack is this
# windowless script can quit once startup returns, before a message sent
# "in <time>" arrives. Each step is reported, and a script error is written
# out rather than lost.
cat > "$WORK/player.livecodescript" <<'EOF'
script "PlayerCheck"
on startup
   try
      runPlayerCheck
   catch tError
      write "error: " & tError & return to stdout
      quit 1
   end try
   quit 0
end startup

command reportProgress pWhat
   write "progress: " & pWhat & return to stdout
end reportProgress

command runPlayerCheck
   local tMaps
   reportProgress "create and open a stack"
   create stack "PlayerCheckWindow"
   set the rect of stack "PlayerCheckWindow" to 100,100,420,340
   open stack "PlayerCheckWindow"
   reportProgress "create a player"
   create player "Video" in card 1 of stack "PlayerCheckWindow"
   set the rect of player "Video" of card 1 of stack "PlayerCheckWindow" to 0,0,160,120
   reportProgress "set its filename to" && $HXT_TEST_MEDIA
   set the filename of player "Video" of card 1 of stack "PlayerCheckWindow" to $HXT_TEST_MEDIA
   reportProgress "start it, and wait for it to play (up to 8 seconds)"
   start player "Video" of card 1 of stack "PlayerCheckWindow"
   repeat 32 times
      wait 250 milliseconds with messages
      if the currentTime of player "Video" of card 1 of stack "PlayerCheckWindow" > 500 then exit repeat
   end repeat
   write "paused=" & the paused of player "Video" of card 1 of stack "PlayerCheckWindow" & return to stdout
   write "duration=" & the duration of player "Video" of card 1 of stack "PlayerCheckWindow" & return to stdout
   write "currentTime=" & the currentTime of player "Video" of card 1 of stack "PlayerCheckWindow" & return to stdout
   -- What this process has loaded, to show where VLC and FFmpeg came from.
   reportProgress "read /proc/" & the processID & "/maps"
   put shell("cat /proc/" & the processID & "/maps") into tMaps
   write "maps:" & return & tMaps & return to stdout
end runPlayerCheck
EOF

# check_player DIR: it played, and loaded VLC and FFmpeg from the standalone.
check_player() {
    local app="$1" name duration current loaded outside
    name="$(basename "$app")"
    duration="$(sed -n 's/^duration=\([0-9]*\).*/\1/p' "$app/out")"
    current="$(sed -n 's/^currentTime=\([0-9]*\).*/\1/p' "$app/out")"
    echo "$name: duration=$duration currentTime=$current"
    if [ ! -s "$app/out" ]; then
        show_output "$app"
        fail "$name: the standalone wrote nothing: the check script probably didn't compile"
    fi
    grep -q '^maps:' "$app/out" || { show_output "$app"; fail "$name: the check script didn't finish"; }
    loaded="$(sed -n '/^maps:/,$p' "$app/out" | awk '{print $6}' |
              grep -E '/(libvlc|libvlccore|libav[a-z]*|libsw[a-z]*)\.so|_plugin\.so$' | sort -u || true)"
    outside="$(printf '%s\n' "$loaded" | grep -v "^$app/" | grep -v '^$' || true)"
    # libvlc, the FFmpeg decoder, and VLC's X11 window, which embeds the
    # video in the standalone's own window.
    for want in "$app/lib/libvlc.so.5" "$app/lib/libvlccore.so.9" \
                "$app/vlc-plugins/plugins/codec/libavcodec_plugin.so" \
                "$app/vlc-plugins/plugins/video_output/libxcb_window_plugin.so"; do
        grep -Fqx "$want" <<< "$loaded" || {
            show_output "$app"; fail "$name: $want was not loaded"; }
    done
    grep -q "^$app/lib/libavcodec\.so\." <<< "$loaded" || {
        show_output "$app"; fail "$name: the standalone's FFmpeg (libavcodec) was not loaded"; }
    [ -z "$outside" ] || fail "$name: loaded from outside the standalone: $(echo $outside)"
    if [ -z "$duration" ] || [ "$duration" -le 0 ] || [ -z "$current" ] || [ "$current" -le 0 ]; then
        show_output "$app"; fail "$name: the video didn't play"
    fi
    if grep -Eqi "no suitable decoder|codec .* (is )?not supported" "$app/err"; then
        grep -Ei "decoder|codec" "$app/err" | head; fail "$name: VLC couldn't decode the video"
    fi
    echo "$name: played, with $(printf '%s\n' "$loaded" | wc -l) VLC/FFmpeg files, all its own"
}

echo "::group::1. A standalone without a player"
make_app "$WORK/NoPlayer" 0
run_app "$WORK/NoPlayer" "$WORK/start.livecodescript"
grep -q '^started: ' "$WORK/NoPlayer/out" || { show_output "$WORK/NoPlayer"; fail "NoPlayer: the standalone didn't run its script"; }
cat "$WORK/NoPlayer/out"
[ -s "$WORK/NoPlayer/lib/licenses/README.txt" ] || fail "NoPlayer: no lib/licenses in the standalone"
echo "NoPlayer: started with $(du -sh "$WORK/NoPlayer/lib" | cut -f1) of VLC in lib/"
echo "::endgroup::"

echo "::group::2. A standalone with a player"
make_app "$WORK/Player" 1
run_app "$WORK/Player" "$WORK/player.livecodescript"
check_player "$WORK/Player"
echo "::endgroup::"

echo "::group::3. The same, after the bundled patchelf (as the builder does)"
make_app "$WORK/PlayerPatched" 1
"$WORK/deb/opt/hyperxtalk/patchelf" --set-rpath '$ORIGIN/lib' "$WORK/PlayerPatched/App"
run_app "$WORK/PlayerPatched" "$WORK/player.livecodescript"
check_player "$WORK/PlayerPatched"
echo "::endgroup::"

echo "Standalones run without VLC installed."
