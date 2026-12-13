# Celestine Client

A small native app (about 16 MB on macOS, 8 MB on Linux) that installs a mod loader and your mods for ADOFAI.

English | [한국어](README.kr.md)

A lightweight mod manager for Celestine (the default on v3.x+; MelonLoader until Celestine has a public download), [MelonLoader](https://melonwiki.xyz/) or [Unity Mod Manager](https://www.nexusmods.com/site/mods/21) (UMM) on [A Dance of Fire and Ice](https://store.steampowered.com/app/977950/A_Dance_of_Fire_and_Ice/). Handles both the legacy Unity 2022 build (v2.x) and the current Unity 6 build (v3.x+), and bundles a mod select/installer.

> [!Note]
> Mods that depend on JALib (JipperResourcePack, PACL, BetterCalibration, etc.) are supported with MelonLoader on macOS, including Apple Silicon.

## Auto-installer Download

https://github.com/sbrothers7/CelestineClient/releases/latest

- macOS: `Installer-macos.zip` (`Celestine Client.app`)
- Linux (x64): `Installer-linux.tar.gz`. Unpack it anywhere and run `adofai-mod-installer/adofai_mod_installer`; the first launch adds it to your app menu. Needs GTK 3 and WebKitGTK 4.1 (see Requirements).

## Command line (final)

```
curl -fsSL https://raw.githubusercontent.com/sbrothers7/CelestineClient/v3/cli/install.sh | bash
```

To remove final (add `-s -- --keep-config` after `bash` to keep its settings; mod loaders, mods and the GUI app stay):

```
curl -fsSL https://raw.githubusercontent.com/sbrothers7/CelestineClient/v3/cli/uninstall.sh | bash
```

| Command | What it does |
|---|---|
| `cmm install` | Install the default loader (or show what is installed) |
| `cmm install --ml` / `--native` / `--rosetta` | Install MelonLoader / UMM native / UMM Rosetta |
| `cmm install --celestine` | Install Celestine, or use the copy in the game folder while it has no public download |
| `cmm install --neoumm` | Install [NeoUMM](https://github.com/modlist-org/NeoUMM) with its own installer, downloaded from its releases |
| `cmm install --umm` | Install UMM with the classic patch (the same as `--rosetta`; Rosetta only on an Apple Silicon Mac) |
| `cmm reinstall` | Reinstall the current loader |
| `cmm reinstall --<method>` | Reinstall with another method |
| `cmm uninstall` | Remove the loader |
| `cmm default [method]` | Show or set the default loader |
| `cmm status` | Show the game, loader and mod counts |
| `cmm doctor` (`--fix`) | Check the installation (`--fix` repairs what it can) |
| `cmm list` / `-l` | List installed mods |
| `cmm search [text]` / `-s` | Search the mod list (no text lists every mod with its versions and game versions) |
| `cmm install --mod <mod>` / `mi` | Install a mod |
| `cmm mr <mod>` (`--keep`) | Remove a mod (`--keep` keeps its settings) |
| `cmm upgrade` | Upgrade all installed mods |
| `cmm upgrade <slug>` | Upgrade one mod |
| `cmm update` | Update the CLI, TUI and GUI app (in Applications, or on Linux the copy in your app menu) to the latest release |
| `cmm auto-update [on\|off]` | Show or set automatic updates (on by default: final checks once a day before a command) |

`cmmtui` opens the terminal UI (press `c` there to check for updates) and `cmmgui` opens the Celestine Client app. Add `-y` to skip confirmations. On Linux (x64), the native build supports Celestine, MelonLoader or UMM (`--umm`), which needs `mono` and `expect` (e.g. `sudo apt install mono-complete expect`).


## Report button

The Report button ("Report a problem") sends:

- your note and an optional Discord name
- the app version, your OS and CPU architecture
- the game version and folder path, the loader, and the Steam launch options
- the installed mods (including disabled ones) and any pending actions
- your last 10 recent changes (history)
- the recent `Player.log` and loader log

Before sending, it hides your home folder, your user name, and Steam IDs. You can see everything in "What will be sent" before you press Send. If sending fails, "Save report as file" keeps it as a file you can share another way.

## Good to know

- **Unofficial.** Celestine Client isn't made by or affiliated with 7th Beat Games.
- **Stability.** Mods and mod loaders can crash the game or make it unstable. After the game updates, uninstall your mod loader, then install it again once your mods support the new version.
- **Major AI use.** AI tools wrote much of this project's code, text and graphics. People direct, review and test the work.

## Requirements

- macOS 12 or newer (Apple Silicon and Intel), with a Steam install of ADOFAI at the default path (`~/Library/Application Support/Steam/steamapps/common/A Dance of Fire and Ice`)
- Linux x64 with GTK 3 and WebKitGTK 4.1 (version 2.40 or newer): `libwebkit2gtk-4.1-0` on Debian/Ubuntu, `webkit2gtk4.1` on Fedora, `webkit2gtk-4.1` on Arch

The `cmm` command installs any of `mono`, `expect`, `wget` it needs, using [Homebrew](https://brew.sh) on macOS.

[More Info](INFO.md)
