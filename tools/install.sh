#!/bin/sh
# Copies the plugin into a KOReader installation.
#
#   tools/install.sh /Volumes/KOBOeReader/.adds/koreader
#   KOREADER_DIR=/mnt/us/koreader tools/install.sh
#
# Common KOReader roots:
#   Kobo    /mnt/onboard/.adds/koreader
#   Kindle  /mnt/us/koreader
#   Android /sdcard/koreader
set -e
cd "$(dirname "$0")/.."

TARGET="${1:-$KOREADER_DIR}"
if [ -z "$TARGET" ]; then
    echo "usage: $0 <path-to-koreader>   (or set KOREADER_DIR)" >&2
    exit 1
fi
if [ ! -d "$TARGET" ]; then
    echo "not a directory: $TARGET" >&2
    exit 1
fi

DEST="$TARGET/plugins/opdsdownloader.koplugin"
mkdir -p "$DEST"
cp opdsdownloader.koplugin/*.lua "$DEST/"
echo "installed to $DEST"
echo
echo "Restart KOReader, then enable it under:"
echo "  Menu > Tools > More tools > Plugin management > OPDS downloader"
