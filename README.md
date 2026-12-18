# Celestine Client

English | [한국어](README.kr.md)

Celestine Client is a small mod manager for [A Dance of Fire and Ice](https://store.steampowered.com/app/977950/A_Dance_of_Fire_and_Ice/) (ADOFAI). It installs a mod loader ([Celestine](https://github.com/PrismMods/Celestine), [MelonLoader](https://melonwiki.xyz/), [Unity Mod Manager](https://www.nexusmods.com/site/mods/21) or [NeoUMM](https://github.com/modlist-org/NeoUMM)) and manages your mods. It works with game versions 2.x and 3.x. The app is about 16 MB on macOS and 8 MB on Linux.

On macOS and Linux, Celestine is the default loader for game v3.x and later.

> [!Note]
> Windows support is in progress. No Windows build is available yet.

> [!Note]
> Mods that depend on JALib, such as JipperResourcePack, PACL and BetterCalibration, work with Celestine and MelonLoader on macOS, including Apple Silicon.

## Features

| Feature | Description |
|---|---|
| Starting the game | Start ADOFAI from the Home tab, which also shows loader problems and updates. It works without Steam too, but then there is no Workshop browsing, achievements or cloud saves. |
| Mod loaders | Installs Celestine, MelonLoader, Unity Mod Manager or NeoUMM. You can switch later, and your mods move to the folder the new loader reads. |
| Finding mods | Mods from modlist.org, TUF and our own `mods.json` in one list, with search, categories and sorting. |
| Installing and removing mods | Picks the file for your game version. You can turn off or remove several mods at once. A mod that is off keeps its files and settings. |
| Updates | Update one mod or all of them. You can also go back to an older version or try a beta. |
| Game versions | Shows whether a mod works with your game version, and which version or Steam branch it needs otherwise. The Instances tab switches the game between Steam branches (alpha and AWC ones too, when your Steam account has them) and, on macOS, older public releases. Steam downloads them with the account it is signed in to, so there is nothing to sign in to and no phone needed. Nothing of the game is hosted by us. On macOS, downloaded releases stay installed for reuse, each with its own profiles of mods, archived mods, loader files and their settings. Saves stay shared. Choose Edit to manage an instance's mods and loader, and Copy profile to save a named copy. Close the game and finish pending changes before switching. Steam may restart to update its launch options. |
| Undo | Lists your recent changes so you can undo them. Permanently deleted mods cannot be restored. |
| Changes while playing | If the game is open, changes wait until it closes. The app can also restart the game for you. |
| Fixing problems | Finds missing loader files, duplicate mods, mods made for another loader and similar problems, and fixes what it can. Also lists mods that failed to load last time. |
| Problem reports | Sends logs and setup details to the developers, without personal information. |
| Settings | Language, light or dark theme, animation speed, and hiding the app while you play. With Celestine, also the loading screen and whether its menu opens on startup. |
| App, terminal and command line | All three manage the same mods and loaders. The app is in English and Korean. |
| Platforms | macOS 12 or later (Apple Silicon and Intel) and Linux x64. Tested mainly on a Mac; Linux has had a first round of testing on Arch Linux. |

## Celestine

[Celestine](https://github.com/PrismMods/Celestine) is our own mod loader for ADOFAI, available for macOS and Linux.

- Runs Unity Mod Manager and MelonLoader mods side by side, from one `Mods` folder.
- Has an in-game menu (Ctrl + F10) with every mod and its settings. You can turn mods on or off there.
- Shows which mod is loading while the game starts.
- If the game crashes while a mod starts, turns that mod off. Also shows why a mod failed to load.
- Runs natively on Apple Silicon.

## Loader comparison

| | Celestine | MelonLoader | Unity Mod Manager | BepInEx 5 | NeoUMM |
|---|:-:|:-:|:-:|:-:|:-:|
| Available to download | macOS, Linux | ✓ | ✓ | ✓ | ✓ |
| Works with other Unity games | X | ✓ | ✓ | ✓ | ✓ |
| Loads UMM mods | ✓ | Plugin | ✓ | Plugin | ✓ |
| Loads MelonLoader mods | ✓ | ✓ | X | Plugin | ✓ |
| Loads BepInEx plugins | X | X | X | ✓ | ✓ |
| In-game mod menu | ✓ | Plugin | ✓ | Plugin | ✓ |
| Turn mods on or off in game | ✓ | X | ✓ | X | ✓ |
| Reload mods without restarting | ✓ | ? | ✓ | Plugin | ✓ |
| Shows mod updates in game | ✓ | ? | ✓ | ? | ✓ |
| Install mods in game | X | X | X | X | ✓ |
| Error tracing and recommended actions | ✓ | ? | X | ? | X |
| Restart the game from the menu | ✓ | X | X | X | X |
| Workshop levels without Steam | ✓ | X | X | X | X |
| Native on Apple Silicon | ✓ | Next version | 0.34.0 or later | 5.4.23.6 or later | ✓ |

- X: not supported. ?: unconfirmed.
- Plugin: needs a separate plugin. Some are old: the one that loads UMM mods in BepInEx is from 2019, and the one for MelonLoader mods supports MelonLoader 0.5.7.
- Reloading only works for mods that allow it.
- MelonLoader 0.7.3 has no Apple Silicon build. Its changelog lists support for 0.7.4.
- NeoUMM's menu lists BepInEx plugins without their settings.

Checked in December 2026 against each project's code, releases and documentation.

## Download

https://github.com/PrismMods/CelestineClient/releases/latest

- **macOS:** `Installer-macos-apple-silicon.zip` for a Mac with Apple Silicon (M1 or later), `Installer-macos-intel.zip` for one with an Intel processor. **Apple menu > About This Mac** shows which: **Chip** means Apple Silicon, **Processor** means Intel. Each holds `Celestine Client.app`.
- **Linux (x64):** `Installer-linux.tar.gz`. Extract it to any folder and run `adofai-mod-installer/adofai_mod_installer`. The first launch adds the app to your application menu. GTK 3 and WebKitGTK 4.1 are required (see [Requirements](#requirements)).

## Command line

Install the `cmm` command:

```
curl -fsSL https://raw.githubusercontent.com/PrismMods/CelestineClient/main/cli/install.sh | bash
```

Uninstall it (append `-s -- --keep-config` after `bash` to keep its settings; mod loaders, mods and the app are not removed):

```
curl -fsSL https://raw.githubusercontent.com/PrismMods/CelestineClient/main/cli/uninstall.sh | bash
```

| Command | What it does |
|---|---|
| `cmm install` | Install the default loader (or show what is installed) |
| `cmm install --ml` / `--native` / `--rosetta` | Install MelonLoader / UMM native / UMM Rosetta |
| `cmm install --celestine` | Install Celestine (macOS and Linux) |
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
| `cmm restore <name>` | Turn a mod removed with `--keep` back on |
| `cmm upgrade` | Upgrade all installed mods |
| `cmm upgrade <slug>` | Upgrade one mod |
| `cmm history` | List the changes that can be undone |
| `cmm revert <number>` | Undo a change from that list, and the changes after it |
| `cmm pending` | Show the changes waiting for the game to close |
| `cmm pending apply` (`--wait` / `--restart`) | Apply them (`--wait` waits for the game to close, `--restart` restarts it) |
| `cmm pending clear` | Discard them |
| `cmm quit` | Quit the game |
| `cmm failed` | List the mods that failed to load at the last launch |
| `cmm report` (`--note <text>`) | Send a problem report |
| `cmm update` | Update the CLI, TUI and GUI app (in Applications, or on Linux the copy in your app menu) to the latest release |
| `cmm auto-update [on\|off]` | Show or set automatic updates (on by default: `cmm` checks once a day before a command) |

`cmmtui` opens the terminal UI (press `c` to check for updates), and `cmmgui` opens the app. Add `-y` to skip confirmations. On Linux (x64), Celestine, MelonLoader, NeoUMM and UMM (`--umm`) are supported; UMM requires `mono` and `expect` (for example, `sudo apt install mono-complete expect`).

## Problem reports

The **Report a problem** button sends:

- your note and, optionally, your Discord name
- the app version, operating system and CPU architecture
- the game version and folder path, the loader, and the Steam launch options
- the installed mods, including disabled ones, and any pending changes
- your 10 most recent changes
- the recent `Player.log` and loader log

Your home folder, user name and Steam IDs are removed before sending. **What will be sent** shows the full report before you press **Send**. If sending fails, **Save report as file** saves it so you can share it another way.

## Notes

- **Unofficial project.** Celestine Client is not made by or affiliated with 7th Beat Games.
- **Stability.** Mods and mod loaders may crash the game or make it unstable. After a game update, uninstall the mod loader and reinstall it once your mods support the new version. If you run into problems, try playing without mods, reinstall the mod loader, or contact the mod's developers.
- **Major AI use.** AI tools wrote much of this project's code, text and graphics. People direct, review and test the work.

## Requirements

- macOS 12 or later (Apple Silicon or Intel), with ADOFAI installed through Steam. The app looks in every Steam library; if it does not find the game, you can choose the game folder there.
- Linux x64 with GTK 3 and WebKitGTK 4.1 (version 2.40 or later): `libwebkit2gtk-4.1-0` on Debian and Ubuntu, `webkit2gtk4.1` on Fedora, `webkit2gtk-4.1` on Arch

Celestine Client has been tested mainly on a Mac. On Linux it has had a first round of testing on Arch Linux (x64).

The `cmm` command installs `mono`, `expect` and `wget` as needed, using [Homebrew](https://brew.sh) on macOS.

[More information](INFO.md)
