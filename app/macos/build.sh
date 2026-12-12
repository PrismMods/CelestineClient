#!/bin/bash
# Builds "build/Celestine Client.app".
#   build.sh --amm-arm64 <final binary> [--amm-x64 <final binary>] [--celestine <celestine-macos.zip>]
# The backends ship as thin Helpers/final-arm64 and Helpers/final-x86_64 (never lipo a Dart exe:
# it breaks the appended snapshot). Without --amm-x64 only the arm64 one ships (local development;
# CI passes both). --celestine puts the mod loader in the app, for installs without a public
# release or a network.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
arm= x64= celestine=
while [ $# -gt 0 ]; do
  case $1 in
    --amm-arm64) arm=$2; shift 2 ;;
    --amm-x64) x64=$2; shift 2 ;;
    --celestine) celestine=$2; shift 2 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done
[ -n "$arm" ] || { echo "usage: build.sh --amm-arm64 <path> [--amm-x64 <path>] [--celestine <zip>]" >&2; exit 2; }

version=$(sed -n "s/^const appVersion = '\(.*\)';/\1/p" "$root/core/lib/src/version.dart")
app="$root/build/Celestine Client.app"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"

for a in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$a-apple-macos12" -o "$tmp/CelestineClient-$a" "$here/CelestineClient.swift"
done
lipo -create "$tmp/CelestineClient-arm64" "$tmp/CelestineClient-x86_64" -output "$app/Contents/MacOS/CelestineClient"

# Helpers/, not MacOS/: the backends aren't the app's executable. Their name stays final-*, which
# older updaters and the Linux bundle know.
cp "$arm" "$app/Contents/Helpers/final-arm64"
[ -z "$x64" ] || cp "$x64" "$app/Contents/Helpers/final-x86_64"
chmod +x "$app"/Contents/Helpers/final-*

cp -R "$root/app/web" "$app/Contents/Resources/web"
rm -f "$app/Contents/Resources/web/mock.js"
[ -z "$celestine" ] || cp "$celestine" "$app/Contents/Resources/celestine-macos.zip"
sed "s/@VERSION@/$version/g" "$here/Info.plist.in" > "$app/Contents/Info.plist"

set="$tmp/AppIcon.iconset"; mkdir "$set"
for s in 16 32 128 256 512; do
  sips -z $s $s "$root/icon.png" --out "$set/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$root/icon.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set" -o "$app/Contents/Resources/AppIcon.icns"

for h in "$app"/Contents/Helpers/final-*; do codesign --force -s - "$h"; done   # Helpers/ is not covered by --deep
codesign --force --deep -s - "$app"
echo "built $app ($version)"
