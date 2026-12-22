#!/bin/sh
# Builds glass.dylib (the macOS glass behind the usage card, see glass.m) on this Mac. Needs Apple's Command Line Tools (xcode-select --install).
# Exit 3: no compiler. glass.hash records which sources the library came from.
# usage: glass.sh [--if-stale] [out-dir]   (out-dir: where it goes; default this folder)
set -e
D=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
stale=
if [ "$1" = "--if-stale" ]; then stale=1; shift; fi
O=${1:-$D}
hash=$(cat "$D/glass.m" "$D/glass.sh" | shasum -a 256 | cut -d' ' -f1)
# --if-stale: nothing to do when the library was built from these sources
if [ -n "$stale" ] && [ -f "$O/glass.dylib" ] && [ "$(cat "$O/glass.hash" 2>/dev/null)" = "$hash" ]; then exit 0; fi
# xcode-select -p fails quietly without the tools; /usr/bin/clang would pop an installer
xcode-select -p >/dev/null 2>&1 && [ -x /usr/bin/clang ] || { echo "no clang" >&2; exit 3; }
# Built to a new file and moved over the old one: the running app may have it loaded.
/usr/bin/clang -dynamiclib -fobjc-arc -O2 -mmacosx-version-min=13.0 -arch arm64 -arch x86_64 \
  -framework Cocoa -Wl,-U,_lua_pushinteger -Wl,-U,_lua_tonumberx -o "$O/glass.tmp" "$D/glass.m" 2>"$O/glass.log" \
  || { grep -E "error:" "$O/glass.log" >&2; rm -f "$O/glass.tmp"; exit 1; }
mv "$O/glass.tmp" "$O/glass.dylib"
printf '%s\n' "$hash" >"$O/glass.hash"
