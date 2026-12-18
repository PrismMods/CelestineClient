#!/bin/bash
# Builds "build/Celestine Client.app".
#   build.sh [--cmm-arm64 <cmm binary>] [--cmm-x64 <cmm binary>]
# The backends ship as thin Helpers/cmm-arm64 and Helpers/cmm-x86_64 (never lipo a Dart exe:
# it breaks the appended snapshot). The window is built for the same Macs as the backends given:
# releases build one app for Apple Silicon and one for Intel, as both backends would pass 18 MB.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
arm= x64=
while [ $# -gt 0 ]; do
  case $1 in
    --cmm-arm64) arm=$2; shift 2 ;;
    --cmm-x64) x64=$2; shift 2 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done
[ -n "$arm$x64" ] || { echo "usage: build.sh [--cmm-arm64 <path>] [--cmm-x64 <path>]" >&2; exit 2; }

version=$(sed -n "s/^const appVersion = '\(.*\)';/\1/p" "$root/core/lib/src/version.dart")
app="$root/build/Celestine Client.app"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"

# An Intel-only window on Apple Silicon runs under Rosetta and finds its Intel backend.
archs=(${arm:+arm64} ${x64:+x86_64})
for a in "${archs[@]}"; do
  swiftc -O -swift-version 5 -target "$a-apple-macos12" -o "$tmp/CelestineClient-$a" "$here/CelestineClient.swift"
done
lipo -create "${archs[@]/#/$tmp/CelestineClient-}" -output "$app/Contents/MacOS/CelestineClient"

# Helpers/, not MacOS/: the backends aren't the app's executable.
[ -z "$arm" ] || cp "$arm" "$app/Contents/Helpers/cmm-arm64"
[ -z "$x64" ] || cp "$x64" "$app/Contents/Helpers/cmm-x86_64"
chmod +x "$app"/Contents/Helpers/cmm-*

cp -R "$root/app/web" "$app/Contents/Resources/web"
# Celestine's branch library (Celestine native/celestine_branch.c; refresh this copy when that changes): the launch
# file inserts it while a downloaded game build is in place.
cp "$here/libcelestine_branch.dylib" "$app/Contents/Resources/"
rm -f "$app/Contents/Resources/web/mock.js"
sed "s/@VERSION@/$version/g" "$here/Info.plist.in" > "$app/Contents/Info.plist"

set="$tmp/AppIcon.iconset"; mkdir "$set"
for s in 16 32 128 256 512; do
  sips -z $s $s "$root/icon.png" --out "$set/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$root/icon.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set" -o "$app/Contents/Resources/AppIcon.icns"

for h in "$app"/Contents/Helpers/cmm-*; do codesign --force -s - "$h"; done   # Helpers/ is not covered by --deep
codesign --force --deep -s - "$app"
echo "built $app ($version)"
