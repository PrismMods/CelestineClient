#!/bin/bash
# For Celestine Client 3.0 and later, which also sets Steam's launch option for it.
# 2.x apps run adofai-umm-uninstall.sh from the v2 branch, a mirror of v3.
set -e

GAME_PATH="$HOME/Library/Application Support/Steam/steamapps/common/A Dance of Fire and Ice"
APP="$GAME_PATH/ADanceOfFireAndIce.app"
MACOS_DIR="$APP/Contents/MacOS"
EXE="$MACOS_DIR/ADanceOfFireAndIce"
REAL="$MACOS_DIR/ADanceOfFireAndIce.real"

if [ ! -d "$APP" ]; then
    echo "error:ADOFAI not found at $APP" >&2
    exit 1
fi

# Source brew shellenv so subsequent tool checks see Homebrew binaries. Use
# sysctl rather than `uname -m` so we get the real hardware arch even when
# this script happens to be running under Rosetta.
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = "1" ]; then
    BREW_BIN="/opt/homebrew/bin/brew"
else
    BREW_BIN="/usr/local/bin/brew"
fi
if [ -x "$BREW_BIN" ]; then
    eval "$($BREW_BIN shellenv)"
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

# Reconcile launcher/real state from any previous launcher install.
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

MANAGED="$APP/Contents/Resources/Data/Managed"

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
    # v2.x: legacy Unity 2022 build — Console.exe Restore
    # ============================================================
    command -v mono &>/dev/null   || { echo "error:mono is required to uninstall on v2.x" >&2; exit 1; }
    command -v expect &>/dev/null || { echo "error:expect is required to uninstall on v2.x" >&2; exit 1; }
    command -v wget &>/dev/null   || { echo "error:wget is required to uninstall on v2.x" >&2; exit 1; }

    if [ ! -d "$HOME/Downloads/UnityModManagerInstaller" ]; then
        echo "Downloading UnityModManager for restore tooling..."
        wget -q -O "$HOME/Downloads/UnityModManager.zip" "https://adof.ai/umm"
        unzip -o -q "$HOME/Downloads/UnityModManager.zip" -d "$HOME/Downloads/UnityModManagerInstaller"
    fi

    CONSOLE_EXE=$(find "$HOME/Downloads/UnityModManagerInstaller" -name "Console.exe" -maxdepth 3 | head -1)
    rm -f "$(dirname "$CONSOLE_EXE")/UnityModManagerConfigLocal.xml"

    echo "Restoring UnityEngine.CoreModule.dll via UMM Console.exe..."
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
    -re "R\\. Restore" {
        expect -re "Key:"
        send "R\r"
    }
    timeout {}
}
expect {
    -re "Key:" { send "\r" }
    timeout {}
}
expect eof
EOF

    rm -rf "$HOME/Downloads/UnityModManager.zip" "$HOME/Downloads/UnityModManagerInstaller"

    echo "Note: the arm64 slice of the game binary was previously stripped. Verify integrity via Steam (Properties > Local Files) to restore it if desired."
else
    # ============================================================
    # v3.x+: official UMM, or kkorenn's copy from an older version of this app
    # ============================================================
    echo "Removing Unity Mod Manager..."
    unpatch_core
    rm -f "$APP/run.sh" "$APP/umm-run.sh" "$APP/libdoorstop.dylib"
fi

rm -rf "$MANAGED/UnityModManager"

echo "Done! Unity Mod Manager has been uninstalled."
