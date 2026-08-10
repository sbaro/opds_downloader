#!/bin/sh
# Byte-compiles every plugin file. Catches syntax errors without a device,
# which matters because a plugin that fails to parse is silently skipped by
# KOReader's PluginLoader (it only logs a warning).
set -e
cd "$(dirname "$0")/.."

status=0
for f in opdsdownloader.koplugin/*.lua; do
    if luajit -bl "$f" /dev/null >/dev/null 2>&1; then
        echo "ok   $f"
    else
        echo "FAIL $f"
        luajit -bl "$f" /dev/null 2>&1 | head -3
        status=1
    fi
done
exit $status
