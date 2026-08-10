#!/bin/sh
# Runs every spec under spec/. Plain lua/luajit only - no KOReader build needed.
set -e
cd "$(dirname "$0")/.."

LUA="${LUA:-lua}"
command -v "$LUA" >/dev/null 2>&1 || LUA=luajit

status=0
for spec in spec/*_spec.lua; do
    "$LUA" "$spec" || status=1
done
exit $status
