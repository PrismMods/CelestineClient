#!/bin/bash
#
# install.sh — install cmm, the Celestine mod manager CLI (and the cmmtui and cmmgui aliases).
#
#   curl -fsSL https://raw.githubusercontent.com/PrismMods/CelestineClient/main/cli/install.sh | bash
#
# Downloads the latest release binary for this OS/CPU into ~/.local/bin
# (override with AMM_INSTALL_DIR) and puts that folder on PATH via the
# zsh/bash profile. No sudo. Rerun it, or run `cmm update`, to update.
set -euo pipefail

case "$(uname -s)" in
    Darwin) os=darwin ;;
    Linux) os=linux ;;
    *) echo "error: cmm supports macOS and Linux only." >&2; exit 1 ;;
esac

if [ "$os" = darwin ]; then
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]; then arch=arm64; else arch=x64; fi
else
    if [ "$(uname -m)" = x86_64 ]; then arch=x64; else
        echo "error: cmm on Linux is x64 only for now." >&2; exit 1
    fi
fi

dir="${AMM_INSTALL_DIR:-$HOME/.local/bin}"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
base=https://github.com/PrismMods/CelestineClient/releases/latest/download
# Releases before 3.0 only have amm binaries.
curl -fsL "$base/cmm-$os-$arch" -o "$tmp" || curl -fL "$base/amm-$os-$arch" -o "$tmp"
chmod +x "$tmp"
mkdir -p "$dir"
# 2.x only answers to its old names.
case "$("$tmp" help 2>/dev/null | head -1)" in *cmm*) name=cmm ;; *) name=amm ;; esac
mv "$tmp" "$dir/$name"
ln -sf "$name" "$dir/${name}tui"
if [ "$name" = cmm ]; then
    ln -sf cmm "$dir/cmmgui"
    # The old names, from before the renames.
    rm -f "$dir/amm" "$dir/ammtui" "$dir/final" "$dir/finaltui" "$dir/finalgui"
fi

echo "Installed $name to $dir"
case ":$PATH:" in
    *":$dir:"*) exit 0 ;;
esac

# Not on PATH yet: add it to the login shell's profile, once.
line="export PATH=\"$dir:\$PATH\""
case "${SHELL##*/}" in
    zsh) rc="${ZDOTDIR:-$HOME}/.zshrc" ;;
    # macOS terminals start login shells, which skip .bashrc.
    bash) if [ "$os" = darwin ]; then rc="$HOME/.bash_profile"; else rc="$HOME/.bashrc"; fi ;;
    *) echo "Add this to your shell profile: $line"; exit 0 ;;
esac
grep -qsxF "$line" "$rc" || printf '\n# Added by the amm installer\n%s\n' "$line" >> "$rc"
echo "Added $dir to PATH in $rc. Open a new terminal to use $name."
