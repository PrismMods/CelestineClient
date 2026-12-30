# Celestine Client

English | [한국어](README.kr.md)

Celestine Client is a mod manager for [A Dance of Fire and Ice](https://store.steampowered.com/app/977950/A_Dance_of_Fire_and_Ice/) (ADOFAI). It installs a mod loader ([Celestine](https://github.com/PrismMods/Celestine), [MelonLoader](https://melonwiki.xyz/), [Unity Mod Manager](https://www.nexusmods.com/site/mods/21) or [NeoUMM](https://github.com/modlist-org/NeoUMM)), manages your mods and starts the game, as an app, a terminal menu or the `cmm` command.

**Documentation: [prismmods.github.io/celestine/docs](https://prismmods.github.io/celestine/docs/)**

It works with game versions 2.x and 3.x, on macOS 12 or later (Apple Silicon and Intel) and Linux x64. Testing takes place mainly on macOS; on Linux, a first round of testing on Arch Linux is complete. A Windows build is not available yet.

## Install

Download from the [latest release](https://github.com/PrismMods/CelestineClient/releases/latest) and follow the [install guide](https://prismmods.github.io/celestine/docs/install/). For the `cmm` command, see [Install the Command Line](https://prismmods.github.io/celestine/docs/install/#install-the-command-line) and the [command reference](https://prismmods.github.io/celestine/docs/cli/).

## Loader Comparison

| | Celestine | MelonLoader | Unity Mod Manager | BepInEx 5 | NeoUMM |
|---|:-:|:-:|:-:|:-:|:-:|
| Available to download | macOS, Linux | ✓ | ✓ | ✓ | ✓ |
| Works with other Unity games | X | ✓ | ✓ | ✓ | ✓ |
| Loads UMM mods | ✓ | Plugin | ✓ | Plugin | ✓ |
| Loads MelonLoader mods | ✓ | ✓ | [MelonCompat](https://github.com/PrismMods/MelonCompat) | Plugin | ✓ |
| Loads BepInEx plugins | X | X | X | ✓ | ✓ |
| In-game mod menu | ✓ | Plugin | ✓ | Plugin | ✓ |
| Turn mods on or off in game | ✓ | X | ✓ | X | ✓ |
| Reload mods without restarting | ✓ | ? | ✓ | Plugin | ✓ |
| Shows mod updates in game | ✓ | ? | ✓ | ? | ✓ |
| Install mods in game | X | X | X | X | ✓ |
| Error tracing and recommended actions | ✓ | ? | X | ? | X |
| Restart the game from the menu | ✓ | X | X | X | X |
| Workshop levels without Steam | ✓ | X | X | X | X |
| Native on Apple Silicon | ✓ | v0.7.4 or later | v0.34.0 or later | v5.4.23.6 or later | ✓ |

- X: not supported. ?: unconfirmed.
- Plugin: needs a separate plugin. Some are outdated: the plugin that loads UMM mods in BepInEx dates from 2019, and the one for MelonLoader mods supports MelonLoader 0.5.7.
- Reloading only works for mods that allow it.
- MelonLoader 0.7.3 has no Apple Silicon build. Its changelog lists support for 0.7.4.
- NeoUMM's menu lists BepInEx plugins without their settings.

This comparison was checked in December 2026 against each project's code, releases and documentation.

## Build from Source

See [INFO.md](INFO.md).

## Notes

- **Unofficial project.** Celestine Client is not made by or affiliated with 7th Beat Games.
- **Stability.** Mods and mod loaders may crash the game or make it unstable. After a game update, uninstall the mod loader and reinstall it once your mods support the new version. If a problem occurs, try playing without mods, reinstall the mod loader, or contact the mod's developers.
- **Major AI use.** AI tools wrote much of this project's code, text and graphics. People direct, review and test the work.
