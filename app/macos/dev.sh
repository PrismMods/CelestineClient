#!/bin/bash
# Build Celestine Client and try it as the installed app (macOS, Apple Silicon).
#
#   app/macos/dev.sh test      dart analyze + unit tests (core, cli), then deploy
#   app/macos/dev.sh deploy    build, smoke-test, install in place of the Celestine Client in Applications, open it
#   app/macos/dev.sh restore   put back the copy that was installed before the first deploy
#   app/macos/dev.sh status
#
# The first deploy moves the installed copy (found by bundle id in /Applications or ~/Applications) to
# ~/Library/Application Support/FINAL-dev/ and the test build goes in beside it as Celestine Client.app (Spotlight finds
# it by bundle id; a Dock icon for an old name needs re-adding); restore moves the old copy back. Test builds run with FINAL_NO_AUTO_UPDATE=1
# (LSEnvironment), so they never offer to replace themselves with a release. Quit Celestine Client before each command.
# The backup folder and FINAL_DEV_* keep their old names, so a deploy made before the rename still restores.
# Overrides: FINAL_DEV_APPS=<folders to look in, colon-separated>, FINAL_DEV_STATE=<backup folder>.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
state=${FINAL_DEV_STATE:-"$HOME/Library/Application Support/FINAL-dev"}
IFS=: read -r -a apps <<<"${FINAL_DEV_APPS:-/Applications:$HOME/Applications}"
bid=com.sbrothers.adofaiModInstaller
out=$root/build/dev
app="$root/build/Celestine Client.app"

die() { echo "dev: $*" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true; }
is_test_build() { [ "$(plist "$1" LSEnvironment:FINAL_NO_AUTO_UPDATE)" = 1 ]; }
running() { [ "$(osascript -e "application id \"$bid\" is running" 2>/dev/null)" = true ]; }
need_closed() { if running; then die "Celestine Client is running; quit it first"; fi; }

# The installed app, else where a first one goes.
target() {
    if [ -f "$state/path" ]; then cat "$state/path"; return; fi
    local d a
    for d in "${apps[@]}"; do
        for a in "$d"/*.app; do
            if [ -d "$a" ] && [ "$(plist "$a" CFBundleIdentifier)" = "$bid" ]; then echo "$a"; return; fi
        done
    done
    echo "${apps[0]}/Celestine Client.app"
}

cmd_test() {
    local p
    for p in core cli; do
        echo "== $p: analyze and test"
        (cd "$root/$p" && dart pub get >/dev/null && dart analyze && dart test --reporter=failures-only) ||
            die "$p failed"
    done
    cmd_deploy
}

cmd_deploy() {
    [ "$(uname -m)" = arm64 ] || die "this script builds the arm64 app only"
    need_closed
    mkdir -p "$out"
    echo "== building"
    (cd "$root/cli" && dart pub get >/dev/null && dart compile exe -DCMM_LOCAL_COMPAT=true bin/cmm.dart -o "$out/final-arm64" >/dev/null)
    "$root/app/macos/build.sh" --amm-arm64 "$out/final-arm64" | tail -1
    cp "$root/compat/mod-compat.json" "$app/Contents/Resources/mod-compat.json"
    /usr/libexec/PlistBuddy -c 'Add :LSEnvironment dict' -c 'Add :LSEnvironment:FINAL_NO_AUTO_UPDATE string 1' \
        "$app/Contents/Info.plist"
    codesign --force --deep -s - "$app" 2>/dev/null || die "could not re-sign $app"

    echo "== smoke test (a window opens for a moment)"
    "$app/Contents/MacOS/CelestineClient" --smoke 2>/dev/null || die "smoke test failed: the window and backend did not talk"

    local dest; dest=$(target)
    if [ ! -f "$state/path" ]; then
        mkdir -p "$state"
        if [ -d "$dest" ] && is_test_build "$dest"; then
            die "$dest is already a test build but no backup is recorded in $state; delete it or reinstall Celestine Client"
        fi
        echo "$dest" >"$state/path"
        if [ -d "$dest" ]; then
            echo "moving the installed $(basename "$dest") ($(plist "$dest" CFBundleShortVersionString)) to $state/"
            mv "$dest" "$state/$(basename "$dest")"
        fi
    fi
    # Test builds go in as Celestine Client.app; a test build left under an older name goes.
    local inst; inst=$(installed)
    local old
    for old in "$dest" "$(dirname "$inst")/CelestineClient.app" "$(dirname "$inst")/FINAL.app"; do
        if [ "$old" != "$inst" ] && [ -d "$old" ] && is_test_build "$old"; then rm -rf "$old"; fi
    done
    if [ -d "$inst" ]; then
        is_test_build "$inst" || die "refusing to replace $inst: it is not a test build (a release was installed over it? run restore)"
        rm -rf "$inst"
    fi
    ditto "$app" "$inst"
    # A bundle deleted and copied anew is unknown to Launchpad until LaunchServices registers it again.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$inst"
    local rev; rev=$(git -C "$root" rev-parse --short HEAD); git -C "$root" diff --quiet HEAD || rev="$rev+changes"
    echo "installed test build $rev at $inst"
    open "$inst"
}

# Where the test build goes: Celestine Client.app beside the installed copy.
installed() { echo "$(dirname "$(target)")/Celestine Client.app"; }

cmd_restore() {
    need_closed
    [ -f "$state/path" ] || die "nothing to restore: no deploy recorded in $state"
    local dest backup inst d; dest=$(cat "$state/path"); backup="$state/$(basename "$dest")"; inst=$(installed)
    for d in "$inst" "$dest"; do
        if [ -d "$d" ]; then
            is_test_build "$d" || die "refusing to remove $d: it is not a test build. If a release was installed over it, delete $state by hand"
            rm -rf "$d"
        fi
    done
    if [ -d "$backup" ]; then
        mv "$backup" "$dest"
        echo "restored $dest ($(plist "$dest" CFBundleShortVersionString))"
    else
        echo "removed the test build; there was no Celestine Client installed before"
    fi
    rm -f "$state/path"; rmdir "$state" 2>/dev/null || true
}

cmd_status() {
    local dest; dest=$(target)
    if [ -f "$state/path" ] || [ ! -d "$dest" ]; then dest=$(installed); fi
    if [ -d "$dest" ]; then
        local kind=release; is_test_build "$dest" && kind="test build"
        echo "installed: $dest ($(plist "$dest" CFBundleShortVersionString), $kind)"
    else echo "installed: none (a deploy goes to $dest)"; fi
    if [ -f "$state/path" ]; then
        local b; b="$state/$(basename "$(target)")"
        if [ -d "$b" ]; then echo "backup: $b ($(plist "$b" CFBundleShortVersionString))"; else echo "backup: none (nothing was installed before)"; fi
    fi
    if running; then echo "Celestine Client: running"; else echo "Celestine Client: not running"; fi
}

case "${1:-}" in
    test) cmd_test ;;
    deploy) cmd_deploy ;;
    restore) cmd_restore ;;
    status) cmd_status ;;
    *) sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
