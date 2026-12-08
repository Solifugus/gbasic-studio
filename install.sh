#!/usr/bin/env bash
# Install gBASIC Studio.
#
#   ./install.sh                      into /usr/local (needs write access there)
#   PREFIX=~/.local ./install.sh      for this user only
#   DESTDIR=/tmp/pkg ./install.sh     staged, for a package build
#   ./install.sh --uninstall          remove what an install put there
#
# What goes where:
#   $PREFIX/share/gbasic-studio/      Studio itself: app/, lib/, share/, viewers/,
#                                     the `studio` launcher, LICENSE, NOTICE, docs
#   $PREFIX/bin/gbasic-studio         a link to that launcher
#   $PREFIX/share/applications/       the desktop entry
#   $PREFIX/share/icons/hicolor/      the icon, every size
#
# Studio runs on an installed gBASIC (0.12.0 or later, see CHANGELOG.md): the
# launcher finds `gbasic` on PATH and asks it where its stdlib is. Nothing here
# compiles; Studio is gBASIC source.
set -eu

PREFIX="${PREFIX:-/usr/local}"
DESTDIR="${DESTDIR:-}"
root="$DESTDIR$PREFIX"
here="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
dest="$root/share/gbasic-studio"

# The files this installs outside its own directory, so --uninstall removes
# exactly those and nothing else.
outside() {
    printf '%s\n' "$root/bin/gbasic-studio" \
                  "$root/share/applications/org.gbasic.Studio.desktop"
    for d in "$here"/share/icons/hicolor/*/; do
        printf '%s\n' "$root/share/icons/hicolor/$(basename "$d")/apps/org.gbasic.Studio.png"
    done
}

if [ "${1:-}" = "--uninstall" ]; then
    outside | while read -r f; do rm -f "$f"; done
    rm -rf "$dest"
    printf 'removed gBASIC Studio from %s\n' "$root"
    exit 0
fi
if [ "$#" -gt 0 ]; then
    printf 'usage: ./install.sh [--uninstall]   (PREFIX and DESTDIR from the environment)\n' >&2
    exit 2
fi

# A fresh copy each time: files that left Studio must not linger in an install.
rm -rf "$dest"
mkdir -p "$dest" "$root/bin" "$root/share/applications"
for item in app lib share viewers studio studio.cmd LICENSE NOTICE TRADEMARKS.md README.md CHANGELOG.md; do
    if [ -e "$here/$item" ]; then
        cp -R "$here/$item" "$dest/"
    fi
done
ln -sf "../share/gbasic-studio/studio" "$root/bin/gbasic-studio"
cp "$here/share/applications/org.gbasic.Studio.desktop" "$root/share/applications/"
for d in "$here"/share/icons/hicolor/*/; do
    size="$(basename "$d")"
    mkdir -p "$root/share/icons/hicolor/$size/apps"
    cp "$d/apps/org.gbasic.Studio.png" "$root/share/icons/hicolor/$size/apps/"
done

# Refresh the desktop's caches when this is a real install, not a staged one.
if [ -z "$DESTDIR" ]; then
    command -v update-desktop-database >/dev/null 2>&1 && \
        update-desktop-database -q "$root/share/applications" 2>/dev/null || true
    command -v gtk-update-icon-cache >/dev/null 2>&1 && \
        gtk-update-icon-cache -q -t "$root/share/icons/hicolor" 2>/dev/null || true
fi
printf 'installed gBASIC Studio %s into %s -- run: gbasic-studio\n' \
    "$(sed -n 's/.*function studio_version()//; /return "/{s/.*return "\(.*\)".*/\1/p;q}' "$here/lib/studio_model.bas")" "$root"
