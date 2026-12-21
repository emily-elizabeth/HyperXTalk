#!/bin/bash
# Copy the licence texts of bundled libraries next to them.
#
# Usage: packaging/linux/copy-licenses.sh OUTDIR < FILES
#
#   OUTDIR  the folder to fill, e.g. Runtime/Linux/<arch>/vlc/lib/licenses
#   FILES   on stdin, one per line: the libraries and plugins that were
#           bundled, as file names or paths (only the name is used)
#
# The libraries we bundle (VLC, FFmpeg and what they link) are copied
# unmodified from this system's packages. Each Debian or Ubuntu package
# carries the copyright notices and licences of what it holds in
# /usr/share/doc/<package>/copyright, so for every file this finds the
# package that owns a file of that name and copies its copyright file to
# OUTDIR/<package>.copyright, with a README.txt that says what they are.
#
# On a system without dpkg there is nothing to look them up in: it says so
# and copies nothing. On a system with dpkg, finding none at all is an error.

set -euo pipefail

OUT="$1"

if ! command -v dpkg-query >/dev/null 2>&1; then
    echo "copy-licenses.sh: no dpkg on this system: no licence texts copied into $OUT" >&2
    exit 0
fi

mapfile -t names < <(sed 's|.*/||' | grep -v '^$' | sort -u)
[ "${#names[@]}" -gt 0 ] || { echo "copy-licenses.sh: no files given for $OUT" >&2; exit 1; }

# One search for all of them. dpkg-query prints "pkg[:arch][, pkg...]: path"
# for each match, and fails if any name has no owner (a library we built
# ourselves, say), which is not an error here.
patterns=()
for n in "${names[@]}"; do patterns+=("*/$n"); done
mapfile -t packages < <({ dpkg-query -S "${patterns[@]}" 2>/dev/null || true; } |
                        grep -v '^diversion ' | sed 's/: .*//' | tr ',' '\n' |
                        sed 's/^ *//; s/:.*//' | grep -v '^$' | sort -u)

mkdir -p "$OUT"
copied=0
missing=""
for pkg in "${packages[@]}"; do
    if [ -e "/usr/share/doc/$pkg/copyright" ]; then
        cp -L "/usr/share/doc/$pkg/copyright" "$OUT/$pkg.copyright"
        chmod 644 "$OUT/$pkg.copyright"
        copied=$((copied + 1))
    else
        missing="$missing $pkg"
    fi
done
[ -z "$missing" ] || echo "copy-licenses.sh: WARNING: no copyright file for:$missing" >&2
[ "$copied" -gt 0 ] || { echo "copy-licenses.sh: no licence texts found for $OUT" >&2; exit 1; }

DISTRO="this system"
if [ -r /etc/os-release ]; then
    DISTRO="$(. /etc/os-release && echo "${PRETTY_NAME:-$NAME}")"
fi
cat > "$OUT/README.txt" <<EOF
Third-party libraries
=====================

The libraries next to this folder (VLC, FFmpeg and the libraries they use)
are unmodified copies from the packages of $DISTRO.
They are not part of HyperXTalk and keep their own licences, mostly the
GNU LGPL and the GNU GPL.

Each <package>.copyright file here is that package's copyright file
(/usr/share/doc/<package>/copyright): the copyright notices and licence
terms of what the package holds. The source code of each package is
available from the distribution, under the same package name.
EOF

echo "  licences: $copied packages -> ${OUT}"
