#!/bin/bash
# Fetch the Vosk speech recognition library and the small English model into
# prebuilt/, where packaging/linux/build-deb.sh (and build-appimage.sh) pick
# them up:
#
#   prebuilt/lib/linux/<arch>/libvosk.so   lnx-speech.cpp dlopen()s it
#   prebuilt/vosk-model/                   VOSK_MODEL_PATH points here at run time
#
# Usage: packaging/linux/fetch-vosk.sh [arm64|x86_64]   (default: this machine)
#
# Every download is checked against the SHA-256 pinned below. The zips are
# kept in prebuilt/vosk-download (or $VOSK_DOWNLOAD_DIR) and reused while
# they still match, so CI can cache that folder.
#
# To move to another Vosk or model version, change the version and its hash
# together. libvosk's hashes are of the release zips on GitHub; their
# libvosk.so is the same file as the one in the PyPI wheel of that version.

set -euo pipefail

VOSK_VERSION="0.3.45"
VOSK_SHA256_aarch64="45e95d37755deb07568e79497d7feba8c03aee5a9e071df29961aa023fd94541"
VOSK_SHA256_x86_64="bbdc8ed85c43979f6443142889770ea95cbfbc56cffb5c5dcd73afa875c5fbb2"

MODEL_NAME="vosk-model-small-en-us-0.15"
MODEL_SHA256="30f26242c4eb449f948e42cb302dd7a686cb29a3423a8367f99ff41780942498"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DL_DIR="${VOSK_DOWNLOAD_DIR:-$REPO_ROOT/prebuilt/vosk-download}"

case "${1:-$(uname -m)}" in
    arm64|aarch64) BUILD_ARCH="arm64";  VOSK_ARCH="aarch64"; VOSK_SHA256="$VOSK_SHA256_aarch64" ;;
    x86_64|amd64)  BUILD_ARCH="x86_64"; VOSK_ARCH="x86_64";  VOSK_SHA256="$VOSK_SHA256_x86_64" ;;
    *) echo "fetch-vosk.sh: no pinned Vosk library for '${1:-$(uname -m)}'" >&2; exit 1 ;;
esac

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d ' ' -f 1
    else shasum -a 256 "$1" | cut -d ' ' -f 1; fi
}

# fetch <url> <file> <sha256>: download unless a matching copy is already there.
fetch() {
    local url="$1" file="$DL_DIR/$2" expected="$3"
    if [ -f "$file" ] && [ "$(sha256_of "$file")" = "$expected" ]; then
        echo "Using cached $2"
        return
    fi
    echo "Downloading $url"
    rm -f "$file"
    curl -fsSL --retry 3 -o "$file.part" "$url"
    local actual
    actual="$(sha256_of "$file.part")"
    if [ "$actual" != "$expected" ]; then
        rm -f "$file.part"
        echo "SHA-256 mismatch for $2" >&2
        echo "  expected $expected" >&2
        echo "  got      $actual" >&2
        exit 1
    fi
    mv "$file.part" "$file"
}

mkdir -p "$DL_DIR"
VOSK_ZIP="vosk-linux-$VOSK_ARCH-$VOSK_VERSION.zip"
fetch "https://github.com/alphacep/vosk-api/releases/download/v$VOSK_VERSION/$VOSK_ZIP" "$VOSK_ZIP" "$VOSK_SHA256"
fetch "https://alphacephei.com/vosk/models/$MODEL_NAME.zip" "$MODEL_NAME.zip" "$MODEL_SHA256"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# The library
unzip -q "$DL_DIR/$VOSK_ZIP" -d "$TMP/lib"
LIB_DEST="$REPO_ROOT/prebuilt/lib/linux/$BUILD_ARCH"
mkdir -p "$LIB_DEST"
cp "$TMP/lib/vosk-linux-$VOSK_ARCH-$VOSK_VERSION/libvosk.so" "$LIB_DEST/libvosk.so"
echo "libvosk $VOSK_VERSION -> ${LIB_DEST#$REPO_ROOT/}/libvosk.so"

# The model: the zip holds one folder named after it; its contents become
# prebuilt/vosk-model, replacing any other model there.
unzip -q "$DL_DIR/$MODEL_NAME.zip" -d "$TMP/model"
MODEL_DEST="$REPO_ROOT/prebuilt/vosk-model"
rm -rf "$MODEL_DEST"
mkdir -p "$MODEL_DEST"
cp -a "$TMP/model/$MODEL_NAME/." "$MODEL_DEST/"
echo "$MODEL_NAME -> prebuilt/vosk-model"
