# More Info

## Install Scripts

Celestine Client runs these scripts for Unity Mod Manager and MelonLoader. Run by hand, they do not set Steam's launch options.

| Folder | Scripts |
|---|---|
| `macos/` | `umm.sh`, `umm-uninstall.sh`, `adofai-melonloader.sh`, `adofai-melonloader-uninstall.sh`. The `adofai-umm*.sh` files serve 2.x apps. |
| `linux/` | `adofai-umm.sh`, `adofai-melonloader.sh` and their uninstall scripts. Each takes the game folder. |
| `windows/` | `adofai-melonloader.ps1`, `adofai-melonloader-uninstall.ps1`. They find the game in any Steam library. |

The MelonLoader scripts also install UMMBridge (a fork on macOS, so that JALib mods work), which loads UMM mods from `UMMMods/`.

How `macos/umm.sh` installs Unity Mod Manager:

- **Game v2.x (Unity 2022):** patches `UnityEngine.CoreModule.dll` with UMM's `Console.exe` under Mono. On Apple Silicon it also removes the game's arm64 slice, so that the game runs under Rosetta. To restore the slice after uninstalling, verify the game files in Steam.
- **Game v3.x (Unity 6):** downloads Unity Mod Manager from [adof.ai/umm](https://adof.ai/umm) and loads it with Doorstop through `ADanceOfFireAndIce.app/umm-run.sh`, natively on Apple Silicon.

## Build from Source

```bash
# macOS: build/Celestine Client.app (universal when both backends are given)
app/macos/build.sh [--cmm-arm64 <path>] [--cmm-x64 <path>]

# Linux x64: build/Installer-linux.tar.gz (needs libgtk-3-dev libwebkit2gtk-4.1-dev)
app/linux/build.sh --amm <path>

# the backend binary passed above
cd cli && dart compile exe bin/cmm.dart -o <out>
```

To try a build as your installed app (macOS, Apple Silicon): `app/macos/dev.sh test` runs the unit tests, builds, smoke-tests, and installs it in place of the Celestine Client in Applications (the old copy is kept); `app/macos/dev.sh restore` puts the old copy back.

## Mod List

The app and `cmm` fetch [mods.json](mods.json) from this repo at launch, so editing and pushing it changes the list without a new build. Main fields of each entry:

| Field | Meaning | Default |
|---|---|---|
| `id`, `slug` | Display name, and the name used on the command line. | `slug`: `id` in lowercase |
| `url` | Download. | Required |
| `urlV2`, `urlMelon` | Download for game v2.x, and for MelonLoader. | `url` |
| `v1`, `v2`, `v3` | Available on that game version. | `v2`, `v3`: `true`; `v1`: as `v3` |
| `jalib` | Depends on JALib: needs Celestine, NeoUMM, or MelonLoader on macOS, and is never offered as an upgrade, because JALib updates its mods itself. | `false` |
| `repo`, `asset` | GitHub repo and file name pattern of `url`, used to list its releases. | None |
