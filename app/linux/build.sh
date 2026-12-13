#!/bin/bash
# Builds build/adofai-mod-installer/ and build/Installer-linux.tar.gz.
#   build.sh --amm <final binary for linux-x64>
# Needs gcc, pkg-config, and the GTK 3 and WebKitGTK 4.1 headers.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
amm=
while [ $# -gt 0 ]; do
  case $1 in
    --amm) amm=$2; shift 2 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done
[ -n "$amm" ] || { echo "usage: build.sh --amm <path>" >&2; exit 2; }
pkg-config --exists gtk+-3.0 webkit2gtk-4.1 || {
  echo "build.sh needs the GTK 3 and WebKitGTK 4.1 headers (Debian/Ubuntu: libgtk-3-dev libwebkit2gtk-4.1-dev)" >&2
  exit 1
}

version=$(sed -n "s/^const appVersion = '\(.*\)';/\1/p" "$root/core/lib/src/version.dart")
[ -n "$version" ] || { echo "no appVersion in core/lib/src/version.dart" >&2; exit 1; }
out=$root/build/adofai-mod-installer
rm -rf "$out"
mkdir -p "$out/data/flutter_assets"

# pkg-config's output is meant to split into words.
# shellcheck disable=SC2046
gcc -O2 -Wall -Wextra -Wno-unused-parameter -o "$out/adofai_mod_installer" "$here/launcher.c" \
  $(pkg-config --cflags --libs gtk+-3.0) -ldl
# shellcheck disable=SC2046
gcc -O2 -Wall -Wextra -Wno-unused-parameter -o "$out/final-window" "$here/window.c" \
  $(pkg-config --cflags --libs gtk+-3.0 webkit2gtk-4.1)
strip "$out/adofai_mod_installer" "$out/final-window"

cp "$amm" "$out/final"
chmod +x "$out/final"
cp -R "$root/app/web" "$out/web"
rm -f "$out/web/mock.js"
cp "$root/icon.png" "$out/icon.png"
# The 2.1.x updaters read the installed version here.
printf '{"version":"%s"}' "$version" > "$out/data/flutter_assets/version.json"

tar -czf "$root/build/Installer-linux.tar.gz" -C "$root/build" adofai-mod-installer
echo "built $root/build/Installer-linux.tar.gz ($version)"
