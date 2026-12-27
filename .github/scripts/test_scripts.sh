#!/bin/bash
# Checks the loader scripts without touching a real game: pick_mode is
# extracted from the macOS UMM scripts, and the Linux scripts run against a
# fake game folder with stubbed uname/curl. Works on macOS and Linux.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

for f in "$ROOT"/macos/*.sh "$ROOT"/linux/*.sh; do bash -n "$f"; done

# With it dyld would load a mod's second copy of a library from the game folder.
if grep -v '^ *#' "$ROOT/macos/adofai-melonloader.sh" | grep -q DYLD_LIBRARY_PATH; then fail "adofai-melonloader.sh sets DYLD_LIBRARY_PATH"; fi

for s in umm.sh umm-uninstall.sh adofai-umm.sh adofai-umm-uninstall.sh; do
    eval "$(sed -n '/^pick_mode()/,/^}/p' "$ROOT/macos/$s")"
    [ "$(pick_mode "" 2)" = rosetta ] || fail "$s: '' 2"
    [ "$(pick_mode "" 3)" = native ] || fail "$s: '' 3"
    [ "$(pick_mode "" "")" = native ] || fail "$s: '' ''"
    [ "$(pick_mode rosetta 3)" = rosetta ] || fail "$s: rosetta 3"
    [ "$(pick_mode native 2)" = native ] || fail "$s: native 2"
    if pick_mode bogus 3 >/dev/null 2>&1; then fail "$s: bogus accepted"; fi
done

# Fixture zips and stubs.
python3 -c '
import sys, zipfile
d = sys.argv[1]
with zipfile.ZipFile(d + "/ml.zip", "w") as z:
    z.writestr("MelonLoader/x.dll", "x")
    z.writestr("MelonLoader.Bootstrap.so", "x")
with zipfile.ZipFile(d + "/compat.zip", "w") as z:
    z.writestr("Plugins/UMMBridge.dll", "x")
    z.writestr("__gamename___Data/Managed/UnityModManager/UnityModManager.dll", "x")
' "$TMP"
mkdir "$TMP/bin"
printf '#!/bin/sh\necho x86_64\n' > "$TMP/bin/uname"
# The curl stub copies a fixture zip to its -o target.
cat > "$TMP/bin/curl" <<'STUB'
#!/bin/sh
out=""; url=""
while [ $# -gt 0 ]; do
    case "$1" in -o) out="$2"; shift ;; http*) url="$1" ;; esac
    shift
done
case "$url" in
    *UMMBridge*) cp "$FIXTURES/compat.zip" "$out" ;;
    *) cp "$FIXTURES/ml.zip" "$out" ;;
esac
STUB
chmod +x "$TMP/bin/uname" "$TMP/bin/curl"
export PATH="$TMP/bin:$PATH"
export FIXTURES="$TMP"

# The native Linux layout, plus the stray Proton-named data folder a switch
# between builds can leave behind (it sorts first and must be ignored).
GAME="$TMP/game"
MANAGED="$GAME/ADanceOfFireAndIce_Data/Managed"
mkdir -p "$MANAGED" "$GAME/A Dance of Fire and Ice_Data/Managed"
touch "$GAME/ADanceOfFireAndIce_Data/globalgamemanagers" "$GAME/ADanceOfFireAndIce"
# UMM's installer backs CoreModule up as .original_.
echo orig > "$MANAGED/UnityEngine.CoreModule.dll.original_"
mkdir -p "$MANAGED/UnityModManager"
# A UMMCompat install, which UMMBridge replaces.
mkdir -p "$GAME/Plugins" "$GAME/UserLibs"
touch "$GAME/Plugins/UMMCompat.dll" "$GAME/UserLibs/UnityModManager.dll"

bash "$ROOT/linux/adofai-melonloader.sh" "$GAME" >/dev/null
grep -q 'LD_PRELOAD="MelonLoader.Bootstrap.so' "$GAME/setup_helper.sh" || fail "setup_helper.sh"
[ -x "$GAME/setup_helper.sh" ] || fail "setup_helper.sh not executable"
[ "$(cat "$GAME/MelonLoader/MelonLoader.version")" = 0.7.3 ] || fail "version marker"
[ -d "$GAME/UMMMods" ] || fail "UMMMods"
[ -f "$GAME/Plugins/UMMBridge.dll" ] || fail "UMMBridge"
[ -f "$MANAGED/UnityModManager/UnityModManager.dll" ] || fail "UMMBridge's UMM not in the game's data folder"
[ ! -e "$GAME/__gamename___Data" ] || fail "__gamename___Data left as is"
[ ! -e "$GAME/Plugins/UMMCompat.dll" ] || fail "UMMCompat left beside UMMBridge"
[ ! -e "$GAME/UserLibs/UnityModManager.dll" ] || fail "UMMCompat's UMM left in UserLibs"
[ "$(cat "$MANAGED/UnityEngine.CoreModule.dll")" = orig ] || fail "CoreModule not restored from .original_"
[ ! -e "$MANAGED/UnityEngine.CoreModule.dll.original_" ] || fail ".original_ left behind"
[ ! -e "$GAME/A Dance of Fire and Ice_Data/Managed/UnityModManager" ] || fail "UMMBridge's UMM put in the stray data folder"

# Over a MelonLoader that is there, as for an update: a failed download leaves it.
mkdir "$TMP/nonet"
printf '#!/bin/sh\nexit 22\n' > "$TMP/nonet/curl"; chmod +x "$TMP/nonet/curl"
if PATH="$TMP/nonet:$PATH" bash "$ROOT/linux/adofai-melonloader.sh" "$GAME" >/dev/null 2>&1; then fail "installed without a download"; fi
[ -f "$GAME/MelonLoader/x.dll" ] && [ -x "$GAME/setup_helper.sh" ] || fail "a failed download removed MelonLoader"

bash "$ROOT/linux/adofai-melonloader-uninstall.sh" "$GAME" >/dev/null
[ ! -e "$GAME/MelonLoader" ] || fail "MelonLoader remains"
[ ! -e "$GAME/setup_helper.sh" ] || fail "setup_helper.sh remains"
# UMMBridge's copy of UMM would otherwise read as a UMM install.
[ ! -e "$MANAGED/UnityModManager" ] || fail "UMMBridge's UMM remains after uninstall"

if bash "$ROOT/linux/adofai-melonloader.sh" >/dev/null 2>&1; then fail "no-arg install succeeded"; fi

# The Windows build under Proton: MelonLoader's Linux bootstrap can't hook it.
PROTON="$TMP/proton"
mkdir -p "$PROTON/A Dance of Fire and Ice_Data/Managed"
touch "$PROTON/A Dance of Fire and Ice_Data/globalgamemanagers" "$PROTON/A Dance of Fire and Ice.exe"
if bash "$ROOT/linux/adofai-melonloader.sh" "$PROTON" >/dev/null 2>&1; then fail "MelonLoader installed on the Proton build"; fi

# Linux UMM: UMM's Console.exe is stubbed by an expect that "installs" UMM
# into the game path the script types at it.
python3 -c '
import sys, zipfile
with zipfile.ZipFile(sys.argv[1] + "/umm.zip", "w") as z:
    z.writestr("UnityModManager/Console.exe", "x")
' "$TMP"
sed -i.orig 's|\*UMMBridge\*)|*adof.ai/umm*) cp "$FIXTURES/umm.zip" "$out" ;;\n    *UMMBridge*)|' "$TMP/bin/curl"
printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/mono"
cat > "$TMP/bin/expect" <<'STUB'
#!/bin/sh
game="$(sed -n 's/^ *send "\(.*\)\/\\r"$/\1/p' | head -1)"
mkdir -p "$game/ADanceOfFireAndIce_Data/Managed/UnityModManager"
touch "$game/ADanceOfFireAndIce_Data/Managed/UnityModManager/UnityModManager.dll"
STUB
chmod +x "$TMP/bin/mono" "$TMP/bin/expect"

mkdir "$GAME/MelonLoader"
if bash "$ROOT/linux/adofai-umm.sh" "$GAME" >/dev/null 2>&1; then fail "UMM installed over MelonLoader"; fi
rmdir "$GAME/MelonLoader"

out="$(bash "$ROOT/linux/adofai-umm.sh" "$GAME")" || fail "UMM install exited non-zero"
echo "$out" | grep -q '^ok:Unity Mod Manager installed' || fail "UMM install"
[ -f "$MANAGED/UnityModManager/UnityModManager.dll" ] || fail "UMM not in Managed"
[ -d "$GAME/Mods" ] || fail "UMM Mods folder"

for ext in .original_ .bak; do
    echo patched > "$MANAGED/UnityEngine.CoreModule.dll"
    echo orig > "$MANAGED/UnityEngine.CoreModule.dll$ext"
    mkdir -p "$MANAGED/UnityModManager"
    bash "$ROOT/linux/adofai-umm-uninstall.sh" "$GAME" >/dev/null
    [ "$(cat "$MANAGED/UnityEngine.CoreModule.dll")" = orig ] || fail "UMM uninstall didn't restore CoreModule from $ext"
    [ ! -e "$MANAGED/UnityModManager" ] || fail "UMM folder remains"
done

# macOS UMM: official files placed by the script itself, over a game that
# kkorenn's installer had patched.
if [[ "$OSTYPE" == darwin* ]]; then
    MH="$TMP/mac home"
    MG="$MH/Library/Application Support/Steam/steamapps/common/A Dance of Fire and Ice"
    MA="$MG/ADanceOfFireAndIce.app"
    MM="$MA/Contents/Resources/Data/Managed"
    mkdir -p "$MM/UnityModManager" "$MA/Contents/MacOS"
    printf '#!/bin/sh\necho "$DOORSTOP_TARGET_ASSEMBLY"\n' > "$MA/Contents/MacOS/ADanceOfFireAndIce"
    chmod +x "$MA/Contents/MacOS/ADanceOfFireAndIce"
    /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string 3.4.0" "$MA/Contents/Info.plist" >/dev/null
    core="$MM/UnityEngine.CoreModule.dll"
    echo "calls UnityModManager" > "$core"
    echo orig > "$core.original_"
    touch "$MM/UnityModManager/MonoMod.Core.dll"
    echo on > "$MM/UnityModManager/Params.xml"
    python3 -c '
import sys, zipfile
with zipfile.ZipFile(sys.argv[1] + "/umm.zip", "w") as z:
    for n in ["UnityModManager.dll", "UnityModManager.xml", "0Harmony.dll", "dnlib.dll", "libdoorstop.dylib"]:
        z.writestr("UnityModManagerInstaller/" + n, n)
    z.writestr("UnityModManagerInstaller/run.sh", "\r\n".join([
        "#!/bin/sh", "executable_name=\"\"", "target_assembly=\"Doorstop.dll\"",
        "DOORSTOP_TARGET_ASSEMBLY=\"$target_assembly\" exec \"$1\"", ""]))
' "$TMP"
    mac_umm() { HOME="$MH" bash "$ROOT/macos/$1" native; }

    mac_umm umm.sh >/dev/null || fail "macOS UMM install"
    [ "$(cat "$core")" = orig ] && [ ! -e "$core.original_" ] || fail "macOS: patched CoreModule not restored"
    [ ! -e "$MM/UnityModManager/MonoMod.Core.dll" ] || fail "macOS: kkorenn's files left"
    [ "$(cat "$MM/UnityModManager/Params.xml")" = on ] || fail "macOS: Params.xml lost"
    grep -q $'\r' "$MA/run.sh" || fail "macOS: run.sh not as released"
    target=Contents/Resources/Data/Managed/UnityModManager/UnityModManager.dll
    [ "$("$MA/umm-run.sh" "$MA/Contents/MacOS/ADanceOfFireAndIce")" = "$target" ] || fail "macOS: umm-run.sh doesn't run"
    [ "$(shasum -a 256 < "$MM/UnityModManager/Config.xml" | cut -c1-16)" = 5fcaa6cf1c01e9a7 ] || fail "macOS: Config.xml differs from UMM's own"

    # A clean DLL with an old copy beside it, as after a game update.
    echo updated > "$core"; echo stale > "$core.original_"
    mac_umm umm-uninstall.sh >/dev/null || fail "macOS UMM uninstall"
    [ "$(cat "$core")" = updated ] || fail "macOS: uninstall put an old CoreModule back"
    for f in "$MA/run.sh" "$MA/umm-run.sh" "$MA/libdoorstop.dylib" "$MM/UnityModManager"; do
        [ ! -e "$f" ] || fail "macOS: $f remains"
    done

    echo "calls UnityModManager" > "$core"
    if mac_umm umm.sh >/dev/null 2>&1; then fail "macOS: installed over a patched game without its original"; fi
fi

# CLI release: asset names must be the bare binaries, and install.sh must
# install cmm plus the cmmtui and cmmgui symlinks and add it to PATH once (curl stubbed,
# nothing downloaded, HOME sandboxed).
bash -n "$ROOT/cli/install.sh"
targets="$(sed -n '/^  cli:/,$p' "$ROOT/.github/workflows/release-gui.yml" | grep -o 'target: [a-z0-9-]*' | sed 's/target: /cmm-/' | sort | tr '\n' ' ')"
[ "$targets" = "cmm-darwin-arm64 cmm-darwin-x64 cmm-linux-x64 " ] || fail "cli targets: $targets"
for t in $targets; do
    echo "$t" | grep -Eq '^cmm-(darwin-arm64|darwin-x64|linux-x64)$' || fail "asset name $t"
    case "$t" in *.zip) fail "$t is a zip" ;; esac
done
mkdir "$TMP/bin2" "$TMP/inst" "$TMP/home" "$TMP/inst2"
touch "$TMP/inst/amm"; ln -s amm "$TMP/inst/ammtui" # an install from before the rename
printf '#!/bin/sh\nout=""\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done\nprintf "#!/bin/sh\\necho Usage: ${STUB_NAME:-cmm}\\n" > "$out"\n' > "$TMP/bin2/curl"
printf '#!/bin/sh\n[ "$1" = -s ] && echo Linux || echo x86_64\n' > "$TMP/bin2/uname"
chmod +x "$TMP/bin2/curl" "$TMP/bin2/uname"
for _ in 1 2; do
    PATH="$TMP/bin2:$PATH" HOME="$TMP/home" SHELL=/bin/bash AMM_INSTALL_DIR="$TMP/inst" \
        bash "$ROOT/cli/install.sh" >/dev/null
done
[ -x "$TMP/inst/cmm" ] || fail "cmm not installed"
# Until 3.0 is out the latest release is 2.x, which only knows the old names.
STUB_NAME=amm PATH="$TMP/bin2:$PATH" HOME="$TMP/home" SHELL=/bin/bash AMM_INSTALL_DIR="$TMP/inst2" bash "$ROOT/cli/install.sh" >/dev/null
[ -x "$TMP/inst2/amm" ] && [ -L "$TMP/inst2/ammtui" ] && [ ! -e "$TMP/inst2/cmm" ] || fail "a 2.x binary not installed as amm"
[ ! -e "$TMP/inst/amm" ] && [ ! -L "$TMP/inst/ammtui" ] || fail "install left the old amm names"
[ -L "$TMP/inst/cmmtui" ] && [ -L "$TMP/inst/cmmgui" ] || fail "cmmtui or cmmgui link"
[ "$(grep -cxF "export PATH=\"$TMP/inst:\$PATH\"" "$TMP/home/.bashrc")" = 1 ] || fail "PATH line in .bashrc"

# uninstall.sh undoes install.sh and leaves the rest of the profile alone.
# PATH is cut down so it can't find (and remove) a real cmm.
bash -n "$ROOT/cli/uninstall.sh"
UH="$TMP/uhome"; UI="$TMP/uinst"
mkdir -p "$UH/.config/amm" "$UI"
printf 'alias ll="ls -l"\n\nexport PATH="/opt/x:$PATH"\n' > "$UH/.bashrc"
cp "$UH/.bashrc" "$TMP/bashrc.orig"
echo '{}' > "$UH/.config/amm/config.json"
SANDBOX_PATH="$TMP/bin2:/usr/bin:/bin"
PATH="$SANDBOX_PATH" HOME="$UH" XDG_CONFIG_HOME="$UH/.config" ZDOTDIR="$UH" SHELL=/bin/bash AMM_INSTALL_DIR="$UI" bash "$ROOT/cli/install.sh" >/dev/null
grep -q "$UI" "$UH/.bashrc" || fail "install didn't add PATH"
touch "$UI/amm"; ln -s amm "$UI/ammtui" # old names left by an update from before the rename
PATH="$SANDBOX_PATH" HOME="$UH" XDG_CONFIG_HOME="$UH/.config" ZDOTDIR="$UH" AMM_INSTALL_DIR="$UI" bash "$ROOT/cli/uninstall.sh" --keep-config >/dev/null
for n in cmm cmmtui cmmgui amm ammtui; do [ ! -e "$UI/$n" ] && [ ! -L "$UI/$n" ] || fail "uninstall left $n"; done
cmp -s "$UH/.bashrc" "$TMP/bashrc.orig" || { diff "$TMP/bashrc.orig" "$UH/.bashrc" >&2; fail "uninstall changed .bashrc beyond the installer's lines"; }
[ -f "$UH/.config/amm/config.json" ] || fail "--keep-config removed the settings"
PATH="$SANDBOX_PATH" HOME="$UH" XDG_CONFIG_HOME="$UH/.config" ZDOTDIR="$UH" AMM_INSTALL_DIR="$UI" bash "$ROOT/cli/uninstall.sh" >/dev/null || fail "second uninstall failed"
[ ! -e "$UH/.config/amm" ] || fail "uninstall left the settings"
# A symlinked profile stays a link.
mv "$UH/.bashrc" "$UH/bashrc.real"; ln -s bashrc.real "$UH/.bashrc"
PATH="$SANDBOX_PATH" HOME="$UH" XDG_CONFIG_HOME="$UH/.config" ZDOTDIR="$UH" SHELL=/bin/bash AMM_INSTALL_DIR="$UI" bash "$ROOT/cli/install.sh" >/dev/null
PATH="$SANDBOX_PATH" HOME="$UH" XDG_CONFIG_HOME="$UH/.config" ZDOTDIR="$UH" AMM_INSTALL_DIR="$UI" bash "$ROOT/cli/uninstall.sh" >/dev/null
[ -L "$UH/.bashrc" ] || fail "uninstall replaced the profile symlink"
cmp -s "$UH/bashrc.real" "$TMP/bashrc.orig" || fail "symlinked .bashrc not restored"

# release.sh: with the index of the game's builds on this computer, the mod compat check runs first and what it
# changed is a commit of its own ahead of the release's; without the index or with --no-compat the release goes on
# without it. gh and dotnet are stubbed and origin is a bare repo here, so nothing leaves this folder.
bash -n "$ROOT/release.sh"
R="$TMP/rel"
mkdir -p "$R/bin" "$R/work/core/lib/src" "$R/work/compat" "$R/work/.github/scripts"
printf '#!/bin/sh\ncase "$1 $2" in\n"release view") case "$*" in *tagName*) echo v3.0.0.0 ;; *) exit 1 ;; esac ;;\n"repo view") echo PrismMods/CelestineClient ;;\nesac\n' > "$R/bin/gh"
printf '#!/bin/sh\n' > "$R/bin/dotnet"
chmod +x "$R/bin/gh" "$R/bin/dotnet"
cp "$ROOT/release.sh" "$R/work/"
echo "const appVersion = '3.0.0.0';" > "$R/work/core/lib/src/version.dart"
echo '{}' > "$R/work/compat/mod-compat.json"
# Stands in for the scan: counts its runs and writes the same result every time.
printf 'import os\nopen(os.environ["RAN"], "a").write("ran\\n")\nopen("compat/mod-compat.json", "w").write("{\\"checked\\": 1}\\n")\n' > "$R/work/.github/scripts/update_mods.py"
touch "$R/index"
git init -q --bare "$R/origin.git"
(cd "$R/work" && git init -q -b main && git config user.name t && git config user.email t@example.com &&
    git config commit.gpgsign false && git add -A && git commit -qm start &&
    git remote add origin "$R/origin.git" && git push -q origin main)
release() {
    (cd "$R/work" && PATH="$R/bin:$PATH" RAN="$R/ran" GAME_API="$1" bash ./release.sh --no-wait "${@:2}" >"$R/out" 2>&1) ||
        { cat "$R/out" >&2; fail "release.sh ${*:2}"; }
}
release "$R/index" 3.0.0.1
[ "$(git -C "$R/work" log --format=%s -2 | tr '\n' '|')" = "Release v3.0.0.1|compat: check new mod releases|" ] || fail "release.sh: no compat commit ahead of the release's"
[ "$(git -C "$R/work" show --name-only --format= HEAD~1)" = compat/mod-compat.json ] || fail "release.sh: the compat commit holds more than mod-compat.json"
release "$R/none" 3.0.0.2
release "$R/index" --no-compat 3.0.0.3
[ "$(wc -l < "$R/ran" | tr -d ' ')" = 1 ] || fail "release.sh: the compat check ran without the index or with --no-compat"
release "$R/index" 3.0.0.4 # the check runs, and changes nothing
[ "$(wc -l < "$R/ran" | tr -d ' ')" = 2 ] || fail "release.sh: the compat check did not run again"
[ "$(git -C "$R/work" log --format=%s | grep -c '^compat: ')" = 1 ] || fail "release.sh: a compat commit without a change"
[ "$(git -C "$R/origin.git" rev-parse main)" = "$(git -C "$R/work" rev-parse HEAD)" ] || fail "release.sh: main not pushed"
git -C "$R/origin.git" rev-parse -q --verify refs/tags/v3.0.0.4 >/dev/null || fail "release.sh: the tag not pushed"
[ "$(git -C "$R/work" show origin/main:core/lib/src/version.dart)" = "const appVersion = '3.0.0.4';" ] || fail "release.sh: appVersion"

echo "scripts ok"
