#!/bin/bash
# Builds build/FINAL.app.
#   build.sh --amm-arm64 <final binary> [--amm-x64 <final binary>]
# Without --amm-x64 the bundled backend is arm64 only (local development; CI passes both).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
arm= x64=
while [ $# -gt 0 ]; do
  case $1 in
    --amm-arm64) arm=$2; shift 2 ;;
    --amm-x64) x64=$2; shift 2 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done
[ -n "$arm" ] || { echo "usage: build.sh --amm-arm64 <path> [--amm-x64 <path>]" >&2; exit 2; }

version=$(sed -n "s/^const appVersion = '\(.*\)';/\1/p" "$root/core/lib/src/version.dart")
app=$root/build/FINAL.app
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"

for a in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$a-apple-macos12" -o "$tmp/FINAL-$a" "$here/FINAL.swift"
done
lipo -create "$tmp/FINAL-arm64" "$tmp/FINAL-x86_64" -output "$app/Contents/MacOS/FINAL"

# Helpers/, not MacOS/: APFS is case-insensitive, so MacOS/final would be MacOS/FINAL.
if [ -n "$x64" ]; then
  lipo -create "$arm" "$x64" -output "$app/Contents/Helpers/final"
else
  cp "$arm" "$app/Contents/Helpers/final"
fi
chmod +x "$app/Contents/Helpers/final"

cp -R "$root/app/web" "$app/Contents/Resources/web"
rm -f "$app/Contents/Resources/web/mock.js"
sed "s/@VERSION@/$version/g" "$here/Info.plist.in" > "$app/Contents/Info.plist"

set="$tmp/AppIcon.iconset"; mkdir "$set"
for s in 16 32 128 256 512; do
  sips -z $s $s "$root/icon.png" --out "$set/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$root/icon.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set" -o "$app/Contents/Resources/AppIcon.icns"

codesign --force -s - "$app/Contents/Helpers/final"   # lipo output is unsigned; Helpers/ is not covered by --deep
codesign --force --deep -s - "$app"
echo "built $app ($version)"
