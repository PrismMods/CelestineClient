#!/bin/bash
# For Celestine Client 3.0 and later, which also sets Steam's launch option for it.
# 2.x apps run adofai-umm.sh from the v2 branch, a mirror of v3.
set -e

GAME_PATH="$HOME/Library/Application Support/Steam/steamapps/common/A Dance of Fire and Ice"
APP="$GAME_PATH/ADanceOfFireAndIce.app"
MACOS_DIR="$APP/Contents/MacOS"
EXE="$MACOS_DIR/ADanceOfFireAndIce"
REAL="$MACOS_DIR/ADanceOfFireAndIce.real"

if [ ! -d "$APP" ]; then
    echo "ADOFAI not found at $APP" >&2
    exit 1
fi

GAME_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist" 2>/dev/null)
GAME_MAJOR="${GAME_VERSION%%.*}"

# $1: method argument (rosetta|native|empty), $2: game major version.
# No argument keeps the old behavior: v2 -> rosetta, anything else -> native.
pick_mode() {
    case "$1" in
        rosetta|native) echo "$1" ;;
        "") if [ "$2" = "2" ]; then echo rosetta; else echo native; fi ;;
        *) echo "error:Unknown method '$1' (expected rosetta or native)." >&2; return 1 ;;
    esac
}
MODE="$(pick_mode "${1:-}" "$GAME_MAJOR")"
echo "Detected ADOFAI version: ${GAME_VERSION:-unknown}"

if [ -f "$REAL" ]; then
    EXE_SIZE=$(stat -f%z "$EXE" 2>/dev/null || echo 0)
    if [ "$EXE_SIZE" -lt 30000 ]; then
        echo "Restoring real binary from previous launcher install..."
        rm -f "$EXE"
        mv "$REAL" "$EXE"
    else
        echo "Removing stale .real from previous install..."
        rm -f "$REAL"
    fi
fi

# kkorenn's installer, which this app used before, patches this DLL and keeps
# the original beside it. After a game update the DLL is clean again and that
# copy is out of date, so it is only put back over a patched one.
unpatch_core() {
    local core="$MANAGED/UnityEngine.CoreModule.dll"
    if grep -qa UnityModManager "$core" 2>/dev/null; then
        if [ ! -f "$core.original_" ]; then
            echo "error:The game is patched and its original UnityEngine.CoreModule.dll is missing. Verify game files in Steam, then try again." >&2
            exit 1
        fi
        echo "Restoring UnityEngine.CoreModule.dll from .original_"
        mv -f "$core.original_" "$core"
    fi
    rm -f "$core.original_"
}

if [ "$MODE" = "rosetta" ]; then
    # ============================================================
    # v2.x: legacy Unity 2022 build — Console.exe + arm64 strip
    # ============================================================
    # Use sysctl rather than `uname -m` so we get the real hardware arch even when
    # this script happens to be running under Rosetta.
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = "1" ]; then
        BREW_BIN="/opt/homebrew/bin/brew"
    else
        BREW_BIN="/usr/local/bin/brew"
    fi

    # When spawned from a .app (no login shell), brew isn't on PATH. Source the
    # arch-appropriate shellenv before deciding brew is missing.
    if [ -x "$BREW_BIN" ]; then
        eval "$($BREW_BIN shellenv)"
    fi

    if ! command -v brew &>/dev/null; then
        echo "Homebrew not found — installing (you may be prompted for your password)..."

        BREW_INSTALLER="/tmp/homebrew-install.sh"
        if ! curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$BREW_INSTALLER"; then
            echo "error:Failed to download Homebrew installer (network?). Install manually from https://brew.sh and re-run." >&2
            exit 1
        fi

        # set -e is on; the installer can fail (cancelled sudo, etc.) and we still
        # want to surface a clear error rather than aborting silently.
        set +e
        NONINTERACTIVE=1 /bin/bash "$BREW_INSTALLER"
        BREW_INSTALL_EXIT=$?
        set -e
        rm -f "$BREW_INSTALLER"
        if [ "$BREW_INSTALL_EXIT" -ne 0 ]; then
            echo "error:Homebrew installer exited with code $BREW_INSTALL_EXIT." >&2
        fi

        if [ -x "$BREW_BIN" ]; then
            eval "$($BREW_BIN shellenv)"
        fi
    fi

    if ! command -v brew &>/dev/null; then
        echo "error:Homebrew install failed. Install manually from https://brew.sh and re-run." >&2
        exit 1
    fi

    echo "Using brew at: $(command -v brew)"

    command -v mono &>/dev/null || brew install mono
    command -v expect &>/dev/null || brew install expect
    command -v wget &>/dev/null || brew install wget

    echo "Downloading UnityModManager..."
    wget -q -O "$HOME/Downloads/UnityModManager.zip" "https://adof.ai/umm"
    rm -rf "$HOME/Downloads/UnityModManagerInstaller"
    unzip -o -q "$HOME/Downloads/UnityModManager.zip" -d "$HOME/Downloads/UnityModManagerInstaller"

    CONSOLE_EXE=$(find "$HOME/Downloads/UnityModManagerInstaller" -name "Console.exe" -maxdepth 3 | head -1)
    rm -f "$(dirname "$CONSOLE_EXE")/UnityModManagerConfigLocal.xml"

    echo "Patching UnityEngine.CoreModule.dll via UMM Console.exe..."
    expect <<EOF
set timeout 30
set env(TERM) dumb
spawn mono "$CONSOLE_EXE"
expect -re "change sel"
send "y\r"
after 500
expect {
    -re "Enter a number" {
        send "1\r"
        exp_continue
    }
    -re "Enter the full path" {
        send "$GAME_PATH/\r"
        exp_continue
    }
    -re "D\\. Delete" {
        expect -re "Key:"
        send "R\r"
        expect -re "I\\. Install"
        expect -re "Key:"
        send "I\r"
    }
    -re "I\\. Install" {
        expect -re "Key:"
        send "I\r"
    }
}
expect {
    -re "Do you want to change it" { send "\r"; exp_continue }
    -re "Key:" { send "\r" }
    timeout { send "\r" }
}
expect eof
EOF

    if [ "$(uname -m)" = "arm64" ] && lipo -info "$EXE" 2>/dev/null | grep -q "arm64"; then
        echo "Apple Silicon detected — stripping arm64 slice from game binary..."
        lipo -remove arm64 "$EXE" -output "$EXE.tmp"
        mv "$EXE.tmp" "$EXE"
        chmod +x "$EXE"
    fi

    rm -rf "$HOME/Downloads/UnityModManager.zip" "$HOME/Downloads/UnityModManagerInstaller"
else
    # ============================================================
    # v3.x+: official UMM, loaded by Doorstop. Places the files UMM's own
    # Console.exe would, so it needs no mono.
    # ============================================================
    MANAGED="$APP/Contents/Resources/Data/Managed"
    UMM="$MANAGED/UnityModManager"
    URL="https://adof.ai/umm"
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT

    echo "Downloading UnityModManager..."
    if ! curl -fLsS -o "$WORK/umm.zip" "$URL"; then
        echo "error:Failed to download Unity Mod Manager from $URL" >&2
        exit 1
    fi
    ditto -x -k "$WORK/umm.zip" "$WORK/umm"
    SRC="$(dirname "$(find "$WORK/umm" -name UnityModManager.dll | head -1)")"
    for f in UnityModManager.dll UnityModManager.xml 0Harmony.dll dnlib.dll libdoorstop.dylib run.sh; do
        if [ ! -f "$SRC/$f" ]; then
            echo "error:$f not found in the Unity Mod Manager download." >&2
            exit 1
        fi
    done

    unpatch_core
    echo "Installing Unity Mod Manager..."
    # Params.xml holds which mods are on.
    mkdir -p "$UMM" "$GAME_PATH/Mods"
    find "$UMM" -mindepth 1 -maxdepth 1 ! -name Params.xml -exec rm -rf {} +
    for f in UnityModManager.dll UnityModManager.xml 0Harmony.dll dnlib.dll; do
        cp "$SRC/$f" "$UMM/$f"
    done
    cp "$SRC/libdoorstop.dylib" "$APP/libdoorstop.dylib"
    # As Console.exe writes it for this game, down to the missing last newline.
    printf '%s' '<?xml version="1.0" encoding="utf-8"?>
<Config xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema" Name="A Dance of Fire and Ice">
  <Folder>ADOFAI</Folder>
  <ModsDirectory>Mods</ModsDirectory>
  <ModInfo>Info.json</ModInfo>
  <GameExe>A Dance of Fire and Ice.exe</GameExe>
  <EntryPoint>[UnityEngine.CoreModule.dll]UnityEngine.MonoBehaviour.cctor:Before</EntryPoint>
  <StartingPoint>[Assembly-CSharp.dll]ADOStartup.Startup:Before</StartingPoint>
  <UIStartingPoint>[Assembly-CSharp.dll]ADOStartup.Startup:After</UIStartingPoint>
  <MinimalManagerVersion>0.22.14</MinimalManagerVersion>
  <Comment>Required minimum game version 2.7.0</Comment>
</Config>' > "$UMM/Config.xml"
    sed -e 's|^executable_name=""|executable_name="Contents/MacOS/ADanceOfFireAndIce"|' \
        -e 's|^target_assembly="Doorstop.dll"|target_assembly="Contents/Resources/Data/Managed/UnityModManager/UnityModManager.dll"|' \
        "$SRC/run.sh" > "$APP/run.sh"
    # UMM 0.34 ships run.sh with Windows line endings, which macOS won't run.
    # AWC's helper checks UMM's files, so run.sh stays as released and Steam
    # starts this copy.
    tr -d '\r' < "$APP/run.sh" > "$APP/umm-run.sh"
    chmod +x "$APP/run.sh" "$APP/umm-run.sh"
    xattr -d com.apple.quarantine "$APP/libdoorstop.dylib" 2>/dev/null || true
fi

echo "Done! Launch the game via Steam and press Ctrl+F10 for the UMM menu."
