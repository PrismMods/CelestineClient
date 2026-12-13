# More Info

## macOS — Shell

```bash
# from the macos/ folder:
./adofai-umm.sh             # install
./adofai-umm-uninstall.sh   # uninstall
```

After install, launch the game via Steam and press **Ctrl+F10** for the UMM menu.

## Windows — PowerShell

Installs MelonLoader + the UMMBridge plugin (UMM mods load via UMMBridge). MelonLoader injects through a proxy `version.dll`, so there's no launch wrapper or extra dependencies to set up.

```powershell
# In PowerShell, from the windows/ folder:
.\adofai-melonloader.ps1            # install
.\adofai-melonloader-uninstall.ps1  # uninstall
```

The scripts auto-detect the game across all Steam libraries (via the registry + `libraryfolders.vdf`). MelonLoader mods go in `Mods/`, UMM mods in `UMMMods/`. Launch via Steam and press **Ctrl+F10**.

> [!Note]
> macOS and Linux (x64) have the GUI app and `cmm`. `cmmtui` opens the terminal UI and `cmmgui` opens the app. Linux offers Celestine, MelonLoader or UMM via UMM's own installer under mono (needs `mono` and `expect`). Windows ships the MelonLoader script only.

## Build from Source

```bash
# macOS: build/Celestine Client.app (universal when both backends are given)
app/macos/build.sh --amm-arm64 <path> [--amm-x64 <path>]

# Linux x64: build/Installer-linux.tar.gz (needs libgtk-3-dev libwebkit2gtk-4.1-dev)
app/linux/build.sh --amm <path>

# the backend binary passed above
cd cli && dart compile exe bin/amm.dart -o <out>
```

To try a build as your installed app (macOS, Apple Silicon): `app/macos/dev.sh test` runs the unit tests, builds, smoke-tests, and installs it in place of the Celestine Client in Applications (the old copy is kept); `app/macos/dev.sh restore` puts the old copy back.

## Version-specific Notes

- **v2.x (Unity 2022):** patches `UnityEngine.CoreModule.dll` via UMM's `Console.exe` under Mono, then on Apple Silicon strips the arm64 slice so the game runs under Rosetta (UMM's runtime is x86_64-only on this build). To fully restore the arm64 slice after uninstall, verify game files via Steam → Properties → Installed Files.

- **v3.x+ (Unity 6):** installs the official [Unity Mod Manager](https://github.com/newman55/unity-mod-manager), downloaded from [adof.ai/umm](https://adof.ai/umm) and loaded by Doorstop. Steam has to start the game through `ADanceOfFireAndIce.app/umm-run.sh`, so the installer sets that in Steam's launch options. The script starts the game natively on Apple Silicon.

## GUI Features

- **Auto-update on launch:** The app checks GitHub Releases on every launch and self-replaces if a newer version is available (no manual download required).

- **MelonLoader support:** On v3.x+ you can install [MelonLoader](https://melonwiki.xyz/) instead of UMM — it auto-installs the UMMBridge plugin (on macOS a fork of modlist.org's, so JALib mods work), sets the Steam launch options for you, and routes mods into `UMMMods/`. If UMM is already installed, the app offers to migrate (uninstall UMM, install MelonLoader, and move existing UMM mods to `UMMMods/`). Mods that ship a dedicated MelonLoader build (e.g. Quartz) use it automatically when MelonLoader is the active loader.

- **Bundled mod picker:** Selects compatible releases per game version automatically; mods without a v3-compatible release are hidden on v3.x+, and mods that dropped v2 support fall back to pinned older builds on v2.x.

## Updating the Mod List

The mod picker is driven by [mods.json](mods.json), fetched from this repo at launch — edit and push it to change the available mods **without rebuilding the app**. Each entry:

- `id` — display name.
- `url` — default download.
- `urlV2` (optional) — download used on the v2.x build.
- `urlMelon` (optional) — download used when the active loader is MelonLoader.
- `v2` / `v3` (default `true`) — availability per game build.
- `jalib` (default `false`) — depends on JALib: installable only under MelonLoader on macOS (hidden behind a banner otherwise), and never offered as an upgrade, since JALib updates its mods itself.
- `install` (optional) — special install handler key (e.g. `quartz`, which places the plugin DLL and data folder for both the MelonLoader and UMM builds).
