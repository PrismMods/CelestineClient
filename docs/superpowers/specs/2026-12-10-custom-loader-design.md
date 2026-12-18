# Custom ADOFAI mod loader — design

Status: draft for owner review · 2026-12-10 · working name: **the loader** (real name open, see Open questions)

## Why

The owner doesn't like MelonLoader (ML) or Unity Mod Manager (UMM), mainly because of how they break on macOS and Linux. Mods are built against one Harmony flavour or version, and the Harmony a given loader bundles doesn't always match, so patches fail or collide. UMMBridge (`~/Coding/UMMBridge`, about 3,000 lines of C#) shows how much glue this takes today:
- UMM bundles 0Harmony 2.3.6 with its own MonoMod, while ML uses HarmonyX with a different MonoMod.
- Two MonoMod runtimes can't both detour one method.
- MonoMod.Core 2.3.x has no arm64 backend, so UMM's Harmony can't patch the native Apple Silicon game at all.

The owner wants one loader they control that makes as many mods as possible work, without costing much performance.

## What it is

One mod loader for ADOFAI that:
1. **Runs existing mods unchanged.** UMM mods and ML mods load on Windows, macOS (native arm64, and x64) and Linux.
2. **Has its own API** for new mods, which gives authors two things that UMM + JALib don't:
   - **Harmony that just works.** Authors write ordinary HarmonyX code (`PatchAll`, prefix, postfix, transpiler, finalizer). The loader guarantees it behaves the same on every OS, even alongside UMM and ML mods patching the same methods.
   - **A declarative in-game settings menu.** A mod declares a settings class; the loader draws it, saves it and handles the hotkey.

## Goals

- Every mod in Celestine Client's catalog (mods.json, modlist.org, installable TUF entries) that loads under UMM or ML today loads under the loader, on every OS that mod supports today. Where the platform allows it, it also loads on OSes it doesn't support today.
- One patching runtime for every mod. No "two detours on one prologue" cases between mods.
- No per-frame cost from the loader itself. Mods' own callbacks are the only per-frame work.
- Startup no slower than ML + UMMBridge today, measured on the same machine with the same mods.
- Celestine Client installs, removes and reports on the loader the way it handles ML and UMM today.

## Non-goals

- What JALib does: auto-update, translations, networking, feature toggles. Celestine Client already handles updates.
- IL2CPP games, or games other than ADOFAI.
- A mod store or downloader inside the game.
- Running ML or UMM themselves underneath.

## Anti-goals (a failure even if it works)

- A mod that works on UMM or ML today breaks on the loader.
- Authors have to learn a new patching API to get cross-platform patching.
- The loader adds noticeable stutter or load time.
- Code from NeoUMM (AGPL), in any form. Code under permissive licences (MIT, Apache-2.0: MonoMod, HarmonyX, ML) may be reused with attribution; UMM's and ML's public APIs are reimplemented from their documented or observed shape. *(Builder-check call.)*

## Constraints

- **Game:** ADOFAI is Unity on Mono (not IL2CPP). Target game v3 first. Game v2 support is the builder's call after phase 1 (see Left to the builder).
- **Platforms:** Windows x64; macOS arm64 native and x64; Linux x64.
- **Libraries and licences:**

  | Library | Licence | Use |
  |---|---|---|
  | Unity Doorstop 4.6 | LGPL-2.1 | Ship its unmodified binaries next to ours |
  | HarmonyX | MIT | |
  | MonoMod | MIT | |
  | Mono.Cecil | MIT | |

- **Apple Silicon:**
  - Doorstop 4.6 supports native arm64 macOS and writes to JIT memory (MAP_JIT) correctly.
  - MonoMod's README only promises detours on x86/x64. The ML fork the owner uses (kkorenn/MelonLoader) does run HarmonyX on the arm64 game, so a working arm64 detour backend exists.
  - Phase 0 confirms which MonoMod build to ship.
- **The game can't run in CI.** Logic that doesn't need the game (rewriting, registry, manifests, settings serialization, load order) must be unit-testable on plain Mono or .NET. In-game checks are manual, per OS.

## Approaches considered

1. **Own loader on Unity Doorstop (picked).** Doorstop injects our bootstrap. Everything above injection is ours, and UMMBridge's rewriting and registry design is ported in.
   - Full control, only what ADOFAI needs, our own name and folders.
   - Most work, and arm64 detour problems are ours to fix.
2. **On BepInEx 5, hidden (rejected).** BepInEx already gives injection, HarmonyX, logging and plugin loading on all three OSes, and the loader would be a BepInEx distribution plus plugins. Much less work, but:
   - another loader still sits underneath, which is what the owner wants to get away from;
   - it brings a `BepInEx/` folder and its own config format;
   - authors could just target BepInEx directly.
3. **Fork ML or UMM (dropped).** It keeps exactly the parts the owner dislikes. UMM's bundled Harmony is the root of the arm64 problem.

## How it works

### 1. Injection and bootstrap
- Doorstop starts the loader's entry assembly before the game's code runs:
  - Windows: Doorstop's `winhttp.dll` proxy, no launch option.
  - macOS and Linux: Doorstop's run script (`DYLD_INSERT_LIBRARIES` / `LD_PRELOAD`), set as the Steam launch option the way Celestine Client sets ML's today.
- Everything lives in one folder in the game root, `<name>/`:
  - core DLLs
  - `Cache/`
  - `Settings/`
  - `Logs/`
  - `load-report.json`

### 2. One patching runtime
- **One detour engine:** MonoMod.RuntimeDetour, the build HarmonyX uses, with a working arm64 backend.
- **HarmonyX** is the Harmony that native and ML mods get.
- **UMM-built mods** reference 0Harmony 2.x. Port UMMBridge's design without ML underneath:
  - Rewrite their reference to a renamed 0Harmony 2.3 (`0Harmony_UMM`).
  - Redirect its two detour sites (`PatchTools.DetourMethod`, `AccessTools.Identifiable`) to the one engine.
  - Route each method to exactly one runtime, mirroring 0Harmony_UMM's patch record onto HarmonyX.
  - Bridge transpilers at the boundary.

  This keeps 0Harmony 2.3's internals that JALib relies on, and it is what makes them work on arm64.
- **Rewriting** happens with Cecil when an assembly loads, and the result is cached in `Cache/`, keyed by a hash of the input bytes and the loader version. Unchanged mods cost nothing after the first launch.
- **Harmony 1** (`Harmony12`) mods: support only if a current catalog mod needs it (the phase 2 inventory decides).

### 3. Mods folder and discovery
One `Mods/` folder in the game root. The shape of an entry decides its kind:

| Entry | Kind |
|---|---|
| Folder with `mod.json` (native manifest) | Native |
| Folder with `Info.json` | UMM |
| `.dll` at `Mods/` top level with a `MelonInfo` attribute | ML |

`UserLibs/` holds shared libraries (ML's convention). Turning a mod off for good is Celestine Client's job, as today: it's moved out to Celestine Client's archive, so the loader keeps no "disabled" flag. When Celestine Client switches someone from UMM, mods UMM had disabled go straight to that archive. *(Builder-check call.)*

### 4. Load order and the load report
- Dependencies and load-after come from each manifest kind:
  - native: `requires`, `loadAfter`
  - UMM: `Requirements`, `LoadAfter`
  - ML: `MelonAdditionalDependencies`, priority
- These are merged into one topological order.
- A missing dependency, a cycle or an exception in a mod's load means:
  - that mod (and the mods that need it) don't load;
  - every other mod still loads.
- After loading, the loader writes `load-report.json`: each mod's id, kind, version, state, and error (if any). Celestine Client's failed-mods alert reads this file instead of parsing ML's log.

### 5. Native mod API
- **Manifest `mod.json`:**
  - `id`, `name`, `version`, `author`
  - `gameVersion` (range)
  - `requires` (id → version range)
  - `loadAfter`
  - `entry` (assembly + type)
- **Entry type** gets:
  - `OnLoad(ModContext)`
  - `OnEnable()` / `OnDisable()`, which toggle at runtime where the mod allows it; the loader unpatches the mod's Harmony patches on disable
  - `OnUnload()`
- **`ModContext`** provides:
  - a logger
  - the mod's folder
  - a HarmonyX instance named after the mod
  - its settings object
- Per-frame work uses Unity's own MonoBehaviours. The loader doesn't relay Update.

### 6. Settings menu (declarative)
- **Declaring settings:** a mod declares a settings class. Fields carry attributes, with labels and tooltips:
  - `Toggle`
  - `Slider(min, max, step)`
  - `Keybind`
  - `Dropdown` (enum)
  - `Text`
  - `Color`
- **Drawing and saving:**
  - The loader draws the menu with IMGUI.
  - It saves `Settings/<id>.json` on change and calls the mod's change callback.
  - Each mod also gets one **custom section**, an IMGUI callback for anything the attributes can't express.
- **Menu:** one in-game menu lists every mod (native, UMM and ML) with its settings.
- **In-game on/off** is for this session only and appears only for mods that can switch live: native mods with `OnEnable`/`OnDisable`, UMM mods with `OnToggle`. It resets on the next launch; turning a mod off for good happens in Celestine Client. ML mods and UMM mods without `OnToggle` show no switch. *(Builder-check call.)*
  - Hotkey: Ctrl+F10 by default (same as UMM), configurable.
  - Look: flat and dark, matching Celestine Client. No rounded corners, shadows or animation.
- **UMM mods:**
  - Their `OnGUI`/`OnSaveGUI` render in their custom section.
  - Their `ModSettings` keep saving where UMM saves them, so existing settings carry over.
- **ML mods:**
  - Their `MelonPreferences` entries become generated controls.
  - Values are stored where ML stores them today, so existing settings carry over.
- **Outside the game:** settings are plain JSON, so Celestine Client can later show and edit them outside the game (not in scope now).

### 7. UMM compatibility layer
- A `UnityModManager.dll` facade (namespace `UnityModManagerNet`) reimplements the public API that UMM mods actually call:
  - `UnityModManager`, `ModEntry` and its events
  - `ModInfo`
  - `ModSettings` save/load
  - `UI` helpers
  - `Logger`
  - `modEntries` / `FindMod`
  - game version
- How the surface is chosen: phase 2 starts with an **IL inventory**. A small tool lists every UMM, ML and Harmony member referenced by every catalog mod's DLLs. The facade covers that list, not all of UMM.
- Mods that hard-code a `"Mods"` path keep working, because the folder is still `Mods/`.

### 8. ML compatibility layer
- A `MelonLoader.dll` facade reimplements the members the inventory finds:
  - `MelonMod` / `MelonPlugin` lifecycle, including scene callbacks
  - `MelonLogger`
  - `MelonPreferences`
  - `MelonCoroutines`
  - `MelonInfo` / `MelonGame` attributes
  - the `HarmonyInstance` auto-`PatchAll`
  - `MelonUtils` paths
- ML mods get HarmonyX, which is what they were built against.

### 9. Celestine Client integration
- A third loader kind next to ML and UMM:
  - install and uninstall
  - set the launch option
  - switch from ML or UMM, which moves `UMMMods/` and ML's `Mods/` into the one `Mods/` layout
- Celestine Client reads `load-report.json` for the failed-mods alert.
- `neededLoader` treats this loader as satisfying both "needs UMM" and "needs MelonLoader".

## Phases (each gets its own plan)

0. **Spike (throwaway):** Doorstop plus about a hundred lines that load HarmonyX and postfix one ADOFAI method.
   - Run it on native arm64 macOS, Linux and Windows.
   - Record which MonoMod build detours on arm64, and its licence. Permissive-licensed code is used with attribution. If no reusable arm64 backend exists and one would have to be written, stop and bring that back to the owner before phase 1: it changes the size of the project. *(Builder-check call.)*
   - Measure the startup baseline for ML + UMMBridge.
1. **Core:** bootstrap, the one patching runtime (HarmonyX side), the mods folder, load order, `load-report.json`, the native API and the settings menu, plus one sample native mod with every settings control.
2. **UMM layer:** IL inventory, then the 0Harmony_UMM port and the `UnityModManager.dll` facade.
   - Exit when every UMM catalog mod loads.
   - JALib is in (owner, 2026-12-10). The 0Harmony_UMM port keeps UMMBridge's two known gaps for now:
     - JALib's own patch types (Replace, Override, Remove) are skipped on methods HarmonyX owns.
     - An ML or native mod patching a method JALib claimed at startup gets "one wins".

     Both exist under ML + UMMBridge today, so nothing regresses. Closing them later means routing HarmonyX patches into 0Harmony_UMM's table when it owns a method; that's possible because no ML sits underneath. It's a later phase, not phase 2.
   - JALib mods in the catalog today: JipperResourcePack, PACL2, BetterCalibration.
3. **ML layer:** the `MelonLoader.dll` facade. Exit when every ML catalog mod loads.
4. **Celestine Client integration.**

## Testing

- **Unit tests** (plain .NET / Mono, no game):
  - Cecil rewriting
  - the 0Harmony_UMM ↔ HarmonyX registry mirror
  - load ordering, including cycles and missing dependencies
  - manifest parsing for all three kinds
  - settings JSON round-trip
  - the cache key
- **Harmony behaviour tests:** patch a dummy assembly from two "mods" (one 0Harmony 2.3, one HarmonyX) and assert that the patches stack and unpatch cleanly. Run them on x64 and arm64.
- **In game, per OS:** the catalog sweep (every catalog mod, launched and checked in `load-report.json`) and the startup time against the phase 0 baseline. A sweep script installs a batch of mods, launches the game, waits for `load-report.json` and saves it, so testers without the builder's setup can run it and send results back. *(Builder-check call.)*

## Left to the builder

- Repository layout:
  - My call: a new repo next to UMMBridge, C#, an SDK-style project targeting the profile ADOFAI's Mono supports (check the game's `mscorlib`).
- Exact C# names, attribute names and the IMGUI widget code.
- Where the Doorstop config lives, and the per-OS run-script details.
- Cache eviction.
- Log format beyond `load-report.json`.
- Game v2 support after phase 1, if the spike shows it costs little.

## Open questions (owner)

- The loader's name: it sets the folder name, the namespaces and the manifest filename.
- Test machines: which of Apple Silicon Mac, Intel Mac, Linux and Windows can the owner or testers run? Each phase is signed off only on the OSes someone can run. Until this is answered, the owner's Apple Silicon Mac is the gate.
