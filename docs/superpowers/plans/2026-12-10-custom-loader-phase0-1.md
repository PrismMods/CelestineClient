# Custom loader — Phase 0 (spike) and Phase 1 (core) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Prove the patching stack works natively on Apple Silicon (Phase 0). Then build the loader's core: Doorstop bootstrap, mod discovery for all three manifest kinds, load order, `load-report.json`, the native mod API with per-mod HarmonyX, and the declarative in-game settings menu (Phase 1).

**Architecture:** Doorstop 4.6.0 starts `{Name}.Core.dll` before the game's code runs. The core finds mods in `<game>/Mods/` and orders them. It loads native mods only; UMM and ML mods are found and reported as `unsupported` until Phases 2–3. Everything that doesn't need the game is a plain library tested under Mono on the host. Only the bootstrap and the IMGUI drawing need the game.

**Tech Stack:**
- C# 12, loader assemblies on `netstandard2.1`
- .NET SDK 11.0.100 (Homebrew) for building
- Mono 6.14.1 arm64 (Homebrew) to run tests
- HarmonyX 2.10.2 + MonoMod.RuntimeDetour 22.7.31.1
- Mono.Cecil (read-only, for ML attributes)
- Newtonsoft.Json 13 (the game's own copy at runtime)
- Unity Doorstop 4.6.0
- NUnitLite test exe

**Spec:** `docs/superpowers/specs/2026-12-10-custom-loader-design.md` in the Celestine Client repo.

## Global Constraints

- **Name.** `{Name}` / `{name}` stand for the owner's chosen name (PascalCase / lowercase). Before Task 1, replace every token in this plan with it. Until then, Phase 0 uses `spike`.
- **Repo.** A new git repo at `/Users/preluminance/Coding/{name}`, next to UMMBridge.
- **Game.** ADOFAI on Unity 6000.3.25f1 with a Mono backend. The macOS app is universal (x86_64 + arm64). Its managed assemblies are in `ADanceOfFireAndIce.app/Contents/Resources/Data/Managed/`.
  - The owner's game root: `$HOME/Library/Application Support/Steam/steamapps/common/A Dance of Fire and Ice`. The path contains spaces.
- **Pinned versions.**
  - HarmonyX 2.10.2, MonoMod.RuntimeDetour 22.7.31.1, Doorstop 4.6.0 (the Doorstop binaries ship unmodified).
  - If Phase 0 finds that a different MonoMod build is needed, use that build. Its record is in `docs/spike-findings.md`.
- **Layout in the game root.**
  - `{name}/` holds the core DLLs, `Settings/`, `Logs/` and `load-report.json`.
  - `Mods/` holds the mods. `UserLibs/` holds shared libraries.
- **Licences.**
  - Never use code from NeoUMM (AGPL).
  - Code under MIT or Apache-2.0 may be reused, and each reuse gets a line in `THIRD_PARTY_NOTICES.md`.
- **Tests** run under Mono, never CoreCLR: `mono tests/{Name}.Tests/bin/Debug/net472/{Name}.Tests.exe`. MonoMod 22 doesn't support CoreCLR 11.
  - The game's Mono can't run in CI. In-game checks are manual, on the owner's Apple Silicon Mac. x64 is checked by launching the same app under `arch -x86_64`.
- **Performance.** The loader adds no per-frame work, except one `Update` hotkey check and `OnGUI` while the menu is open.
- **Commits.** No Co-Authored-By trailer, no AI attribution, never a bare `git stash`.

## Review Focus

1. **A game path with spaces or non-ASCII characters** (every Mac path has "Application Support"; Korean usernames). Expect the run script, the Doorstop config and every path join to work. Tested in Task 7 (run-script quoting) and Task 2 (discovery under such a path).
2. **A mod that throws in its constructor or `OnLoad`.** Expect that mod to be `failed`, with the exception's message in the report, and every other mod to still load. Tested in Task 5.
3. **A corrupt or half-written settings file.** Expect defaults, a warning in the log, and the bad file kept as `<id>.json.bad`. Never a crash. Tested in Task 6.
4. **Two mods with the same id.** Expect neither to load, both reported `failed` with "duplicate id", and everything else to still load. Tested in Task 3.
5. **The game crashes while the report is being written.** Expect Celestine Client never to read half a file: the report is written atomically, and the previous report survives. Tested in Task 4.

---

## Phase 0

### Task 0: Spike — patching on Apple Silicon, startup hook, baseline (throwaway)

This is throwaway code. It gets no tests and no review loop. Its only output that is kept is `docs/spike-findings.md`.

**Files:**
- Create: `/Users/preluminance/Coding/{name}/spike/` (git-ignored)
- Create: `/Users/preluminance/Coding/{name}/docs/spike-findings.md`
- Create: `/Users/preluminance/Coding/{name}/.gitignore`

**Interfaces:**
- Produces: `docs/spike-findings.md`, with these exact headings, which later tasks read:
  - `## MonoMod build`
  - `## Startup hook`
  - `## Target framework`
  - `## Doorstop macOS`
  - `## Baseline startup`

- [ ] **Step 1: Toolchain.**
  - Build a `netstandard2.1` class library and a `net472` NUnitLite exe that references it, with `dotnet build`. Add `Microsoft.NETFramework.ReferenceAssemblies` to the exe.
  - Run: `mono spike/Tests/bin/Debug/net472/Tests.exe`
  - Expected: NUnitLite prints `Test Count: 1, Passed: 1`.
- [ ] **Step 2: HarmonyX on host Mono arm64.**
  - In the exe, add NuGet HarmonyX 2.10.2 and MonoMod.RuntimeDetour 22.7.31.1. Postfix a non-inlined static method so it returns 2 instead of 1, then unpatch it.
  - Expected: it passes on `mono` (arm64), and under `arch -x86_64 mono` if an x64 Mono is installed. Record either way.
- [ ] **Step 3: Compare the MonoMod builds.**
  - Compare `shasum -a 256` of the NuGet `MonoMod.RuntimeDetour.dll` with `<game>/MelonLoader/net472/MonoMod.RuntimeDetour.dll`.
  - Record both hashes, and whether they are equal, under `## MonoMod build`.
- [ ] **Step 4: Doorstop in the game, macOS arm64.**
  - **Before touching anything, ask the owner.** This step changes the Steam launch option. It must not touch ML's files or the existing `libdoorstop.dylib` in the game root.
  - Unpack Doorstop 4.6.0's macOS release into `<game>/spike/`.
  - Point its run script at `spike/Spike.dll`. That assembly holds `Doorstop.Entrypoint.Start()`, which writes `spike/Logs/spike.log` and then tries the two startup hooks:
    - **(a)** On `AppDomain.AssemblyLoad` of `Assembly-CSharp`, HarmonyX-postfix the game controller's `Awake` (or its base class's earliest Awake if the controller isn't created at the menu). The postfix logs a line.
    - **(b)** A Cecil patch of `UnityEngine.CoreModule` before it loads, BepInEx 5 style.
  - Owner sets the Steam launch option to `"<absolute path to spike/run.sh>" %command%` and launches.
  - Expected: `spike.log` shows `Start`, then the postfix line.
  - Record under `## Startup hook` which of (a) and (b) worked, and the first point where Unity APIs (`Application.version`, `SceneManager`) are safe to call.
  - **Afterwards:** restore the launch option to ML's script, and delete `<game>/spike/`.
- [ ] **Step 5: x64 run.** Repeat Step 4 with the launch option wrapped in `arch -x86_64`. Record the result.
- [ ] **Step 6: Baseline.**
  - With ML + UMMBridge and the owner's current mods, take three launches. For each, measure from the first `Latest.log` line to the line that marks the main menu (pick a line both setups print, and record which one).
  - Record the median under `## Baseline startup`.
- [ ] **Step 7: Decide and commit the findings.** Stop rule: if no MonoMod build detours on arm64, stop here and report to the owner (per the spec).
  - Otherwise, record under `## Target framework` whether `netstandard2.1` loaded in the game.
  - `git init` the repo, then `git add .gitignore docs/spike-findings.md`.
  - `git commit -m "Record Phase 0 spike findings"`

---

## Phase 1

### Task 1: Solution, build and test harness

**Files:**
- Create: `{Name}.sln`
- Create: `src/{Name}.Core/{Name}.Core.csproj` (`netstandard2.1`, LangVersion 12, Nullable enable)
- Create: `tests/{Name}.Tests/{Name}.Tests.csproj` (`net472` exe with NUnitLite, referencing Core)
- Create: `build.sh`, which runs `dotnet build -c Debug` and then the Mono test command, and exits non-zero on any failure.
- Create: `THIRD_PARTY_NOTICES.md`, `LICENSE` (the owner's choice; leave a placeholder and ask)
- Create: `src/{Name}.Core/LoaderInfo.cs`

**Interfaces:**
- Produces:
  - `public static class LoaderInfo { public const string Name = "{Name}"; public const string Folder = "{name}"; public static readonly Version Version; }`
  - `public sealed class GamePaths { GamePaths(string gameRoot); string Root, LoaderDir, ModsDir, UserLibsDir, SettingsDir, LogsDir, ReportPath; }`
  - `public interface ILog { void Info(string m); void Warn(string m); void Error(string m, Exception? e = null); }` in `src/{Name}.Core/Api/ILog.cs`. Tests use a `ListLog` that records lines.
- Game references:
  - The Unity and game DLLs are referenced from `$(GameManaged)`, which defaults to the owner's game path, with `Private=false`.
  - Newtonsoft.Json comes from the game's copy at runtime, and from NuGet 13.0.x in tests.

- [ ] **Step 1:** Write the test `GamePaths_joins_under_root`. With root `"/tmp/A Dance 얼불춤"`, assert that `ModsDir == "/tmp/A Dance 얼불춤/Mods"` and `ReportPath == "/tmp/A Dance 얼불춤/{name}/load-report.json"`.
- [ ] **Step 2:** Run `./build.sh`. Expected: it fails, because `GamePaths` doesn't exist yet.
- [ ] **Step 3:** Implement `GamePaths` with `Path.Combine`.
- [ ] **Step 4:** Run `./build.sh`. Expected: `Passed: 1`.
- [ ] **Step 5:** Commit: "Set up the solution, build script and test harness".

### Task 2: Mod discovery for all three kinds

**Files:**
- Create: `src/{Name}.Core/Discovery/ModCandidate.cs`
- Create: `src/{Name}.Core/Discovery/Discovery.cs`
- Create: `src/{Name}.Core/Discovery/NativeManifest.cs`
- Create: `src/{Name}.Core/Discovery/UmmInfo.cs`
- Create: `src/{Name}.Core/Discovery/MelonInfoReader.cs`
- Test: `tests/{Name}.Tests/DiscoveryTests.cs`, plus fixtures under `tests/{Name}.Tests/Fixtures/`. The ML fixture is a tiny DLL built by the test project, carrying `[assembly: MelonInfo(...)]` from a stub attribute in a stub `MelonLoader` namespace.

**Interfaces:**
- Produces:
  - `enum ModKind { Native, Umm, Melon }`
  - `sealed record ModCandidate(string Id, string Name, string Version, string? Author, ModKind Kind, string Path, IReadOnlyList<Dependency> Requires, IReadOnlyList<string> LoadAfter, int Priority, string? Problem)`
  - `sealed record Dependency(string Id, VersionRange Range)`
  - `static IReadOnlyList<ModCandidate> Discovery.Scan(GamePaths paths, ILog log)`
- How each kind is read:
  - **Native** `mod.json`: fields `id` (required), `name`, `version` (required, semver), `author`, `gameVersion`, `requires` (object: id → range), `loadAfter` (string[]), `entry` (`{ "assembly": "X.dll", "type": "Ns.Type" }`).
  - **UMM** `Info.json`: `Id`, `DisplayName`, `Version`, `Author`, `Requirements` (each `"Id"` or `"Id-1.2.3"`, meaning `>=1.2.3`), `LoadAfter`, `AssemblyName`, `EntryMethod`.
  - **ML**: a top-level `Mods/*.dll` read with Cecil, without loading it. `MelonInfoAttribute` args are (type, name, version, author[, link]). Id = name. `MelonAdditionalDependencies` → requires with `*`. `MelonPriority` → Priority.
- `VersionRange` (in `Discovery/VersionRange.cs`):
  - It parses `*`, `>=a.b.c`, `>a.b.c`, `<=a.b.c`, `<a.b.c` and `=a.b.c`, with space-separated parts ANDed.
  - Versions compare as semver, ignoring build metadata. A version that isn't semver (UMM uses `1.0.0.2`) compares by numeric parts, with missing parts counting as 0.

- [ ] **Step 1: Write the failing tests:**
  - `Native_manifest_is_read`: all fields, including requires `{"core": ">=1.2.0 <2.0.0"}`.
  - `Umm_info_is_read`: `Requirements ["JALib-1.0.2", "Other"]` → ranges `>=1.0.2` and `*`.
  - `Melon_dll_is_read_without_loading`: assert the fixture's assembly is not in `AppDomain.CurrentDomain.GetAssemblies()` afterwards.
  - `Folder_with_both_manifests_is_native_with_warning`.
  - `Unreadable_manifest_becomes_candidate_with_problem`: bad JSON → `Problem` set, not an exception.
  - `Scan_works_under_path_with_spaces_and_hangul` (Review Focus 1).
  - `VersionRange` cases: `"1.0.0.2"` satisfies `>=1.0.0`; `"2.0.0"` fails `<2.0.0`; `"1.2.0-beta.1"` fails `>=1.2.0`.
- [ ] **Step 2:** Run `./build.sh`. Expected: the new tests fail to compile or fail.
- [ ] **Step 3:** Implement the files above. Read JSON with Newtonsoft `JObject` so unknown fields are ignored.
- [ ] **Step 4:** Run `./build.sh`. Expected: all pass.
- [ ] **Step 5:** Commit: "Discover native, UMM and ML mods".

### Task 3: Load order

**Files:**
- Create: `src/{Name}.Core/Loading/LoadOrder.cs`
- Test: `tests/{Name}.Tests/LoadOrderTests.cs`

**Interfaces:**
- Consumes: `ModCandidate`, `Dependency`, `VersionRange` (Task 2).
- Produces:
  - `sealed record Planned(ModCandidate Mod, string? SkipReason)`
  - `static IReadOnlyList<Planned> LoadOrder.Plan(IReadOnlyList<ModCandidate> mods)`, which returns every input once: the loadable ones in load order first, then the skipped ones with a reason.
- **Order:** topological by requires and loadAfter. `loadAfter` on a missing mod is ignored. Ties go by higher `Priority` first, then by id (ordinal, case-insensitive) so the result is deterministic.
- **Skip reasons, exact strings:**
  - `"duplicate id"`
  - `"missing dependency <id>"`
  - `"needs <id> <range>, found <version>"`
  - `"dependency cycle: a -> b -> a"`
  - `"needs <id>, which was skipped"`
  - `Problem` passes through as the reason.

- [ ] **Step 1: Write the failing tests:**
  - `Dependencies_load_first`
  - `LoadAfter_orders_without_requiring`
  - `Ties_break_by_priority_then_id`
  - `Duplicate_ids_skip_both_and_others_load` (Review Focus 4)
  - `Missing_dependency_skips_and_cascades`
  - `Version_mismatch_reason`
  - `Cycle_reports_path_and_skips_members_only`
  - `Ids_compare_case_insensitively`
- [ ] **Step 2:** Run `./build.sh`. Expected: they fail.
- [ ] **Step 3:** Implement Kahn's algorithm over a case-insensitive id map. Find cycles among the leftovers with a DFS to report the path.
- [ ] **Step 4:** Run `./build.sh`. Expected: they pass.
- [ ] **Step 5:** Commit: "Order mods by dependencies and load-after".

### Task 4: Load report

**Files:**
- Create: `src/{Name}.Core/Loading/LoadReport.cs`
- Test: `tests/{Name}.Tests/LoadReportTests.cs`

**Interfaces:**
- Produces:
  - `enum ModState { Loaded, Failed, Skipped, Unsupported }`, serialized lowercase
  - `sealed class LoadReport { void Add(ModCandidate m, ModState s, string? error); void WriteAtomically(string path); }`
- JSON shape, exactly:

  ```json
  {"loader":"<LoaderInfo.Version>","written":"<ISO-8601 UTC>",
   "mods":[{"id":"","name":"","kind":"native|umm|melon","version":"","state":"loaded|failed|skipped|unsupported","error":null,"path":""}]}
  ```

- Atomic write: write `<path>.tmp`, flush it to disk, then replace `<path>`. Use `File.Replace` when the target exists, `File.Move` otherwise.

- [ ] **Step 1: Write the failing tests:**
  - `Report_matches_schema`: parse it back, assert every key and the lowercase enums.
  - `Write_is_atomic_previous_survives_failed_write` (Review Focus 5): make the tmp path a directory so the write throws, then assert the old report is unchanged and readable.
  - `Error_text_is_kept_verbatim_including_newlines`.
- [ ] **Step 2:** Run `./build.sh`. Expected: they fail.
- [ ] **Step 3:** Implement with Newtonsoft `JsonTextWriter`.
- [ ] **Step 4:** Run `./build.sh`. Expected: they pass.
- [ ] **Step 5:** Commit: "Write load-report.json atomically".

### Task 5: Native mod API and per-mod Harmony

**Files:**
- Create: `src/{Name}.Core/Api/Mod.cs`
- Create: `src/{Name}.Core/Api/ModContext.cs`
- Create: `src/{Name}.Core/Loading/NativeLoader.cs`
- Create: `src/{Name}.Core/Logging/FileLog.cs`
- Test: `tests/{Name}.Tests/NativeLoaderTests.cs`, plus a fixture mod project `tests/Fixtures.Mods/` (netstandard2.1) that builds three mod DLLs:
  - `Good`: postfixes a fixture method on load
  - `ThrowsInCtor`
  - `ThrowsInOnLoad`

**Interfaces:**
- Consumes: `Planned`, `LoadReport`.
- Produces:
  - **`Mod`**: `public abstract class Mod` with
    - `public virtual void OnLoad(ModContext ctx)`
    - `public virtual bool CanToggle => false`
    - `public virtual void OnEnable()`
    - `public virtual void OnDisable()`
    - `public virtual void OnUnload()`
  - **`ModContext`**: `public sealed class ModContext` with
    - `string Id`, `string Folder`, `ILog Log`
    - `HarmonyLib.Harmony Harmony`, whose id is `"{name}.mod.<id>"`
    - `T Settings<T>() where T : class, new()`, provided by Task 6. Until then it throws `NotSupportedException`.
  - **`NativeLoader`**:
    - `static IReadOnlyList<LoadedMod> LoadAll(IReadOnlyList<Planned> plan, GamePaths paths, string? gameVersion, LoadReport report, ILog log)`
    - A native mod whose `gameVersion` range the game version doesn't satisfy is `Skipped` with `"needs game <range>, found <version>"`. A null `gameVersion` skips this check.
    - It loads native mods only. It marks UMM and ML mods `Unsupported` with error `"needs the UMM layer (phase 2)"` or `"needs the ML layer (phase 3)"`.
  - **`LoadedMod`**: `sealed class LoadedMod { Mod Instance; ModContext Context; bool Enabled; void Enable(); void Disable(); }`
    - `Disable()` calls `OnDisable()` and then `Context.Harmony.UnpatchSelf()`.
    - `Enable()` calls `OnEnable()`. The mod re-patches in `OnEnable`.
    - Neither method does anything when `CanToggle` is false.
- Log format: `FileLog` writes `Logs/latest.log` as `[HH:mm:ss.fff] [LEVEL] [source] message`. It rotates the previous file to `Logs/previous.log` at start.

- [ ] **Step 1: Write the failing tests:**
  - `Good_mod_loads_and_its_postfix_applies`
  - `Ctor_throw_marks_failed_others_load` (Review Focus 2)
  - `OnLoad_throw_marks_failed_and_unpatches_partial_patches`
  - `Dependent_of_failed_mod_is_skipped`
  - `Disable_unpatches_only_that_mod`: two mods postfix the same method; disable one; the other's postfix still applies.
  - `Umm_and_melon_candidates_are_unsupported`
  - `Game_version_outside_range_skips`
- [ ] **Step 2:** Run `./build.sh`. Expected: they fail.
- [ ] **Step 3:** Implement:
  - `Assembly.LoadFrom` the entry assembly; resolve `entry.type`, which must derive from `Mod`; construct it with `Activator.CreateInstance`.
  - Wrap each mod's ctor and `OnLoad` in try/catch. On failure, call `UnpatchSelf()` and report `Failed` with `e.ToString()`.
  - If a mod failed, skip its dependents with `"needs <id>, which failed"`.
- [ ] **Step 4:** Run `./build.sh`. Expected: they pass.
- [ ] **Step 5:** Commit: "Load native mods with per-mod Harmony".

### Task 6: Declarative settings model and store

**Files:**
- Create: `src/{Name}.Core/Settings/Attributes.cs`
- Create: `src/{Name}.Core/Settings/SettingsModel.cs`
- Create: `src/{Name}.Core/Settings/SettingsStore.cs`
- Modify: `src/{Name}.Core/Api/ModContext.cs`, where `Settings<T>()` delegates to the store.
- Test: `tests/{Name}.Tests/SettingsTests.cs`

**Interfaces:**
- **Attributes** (on public fields or properties, all with `Label` and optional `Tooltip`):
  - `ToggleAttribute`
  - `SliderAttribute(float min, float max, float step)`, for float and int
  - `KeybindAttribute`, for `UnityEngine.KeyCode` stored by name
  - `DropdownAttribute`, for enums
  - `TextAttribute(int maxLength = 256)`
  - `ColorAttribute`, for `UnityEngine.Color` stored as `#RRGGBBAA`
- **`SettingsModel`**: `static IReadOnlyList<SettingField> SettingsModel.Of(Type t)`, in declaration order. Each `SettingField` carries `Name`, `Label`, `Tooltip`, `Kind`, `Min`, `Max`, `Step`, `Options`, `Get(object)` and `Set(object, object)`.
- **`SettingsStore`** (one per mod):
  - `T Load<T>(string id)`, reading `Settings/<id>.json`
  - `void Save(string id, object settings)`, with an atomic write as in Task 4
  - `event Action<string, object> Changed`
- **Loading rules:**
  - A missing file means defaults.
  - Unknown keys are ignored.
  - A wrong-typed value is replaced by its default, with a warning.
  - A slider value is clamped to [min, max] and snapped to step.
  - A corrupt file means defaults, a warning, and the file renamed to `<id>.json.bad`.

- [ ] **Step 1: Write the failing tests:**
  - `Model_lists_fields_in_declaration_order_with_kinds`
  - `Roundtrip_all_six_kinds`
  - `Missing_file_gives_defaults`
  - `Corrupt_file_gives_defaults_and_keeps_bad_copy` (Review Focus 3): write `{"a":`, load, assert the defaults, assert `<id>.json.bad` exists, assert one warning logged.
  - `Slider_clamps_and_snaps`
  - `Unknown_enum_name_falls_back_to_default`
- [ ] **Step 2:** Run `./build.sh`. Expected: they fail.
- [ ] **Step 3:** Implement with Newtonsoft `JObject`, writing values by field name. Unity types come from the game reference. Tests use the same `UnityEngine.CoreModule.dll` with `Private=true`, for its plain structs only; tests must not call any Unity runtime API.
  - If loading `UnityEngine.CoreModule` under host Mono fails, move `Color` and `KeyCode` behind `ISettingCodec` so tests use stand-in types, and note it in the commit message.
- [ ] **Step 4:** Run `./build.sh`. Expected: they pass.
- [ ] **Step 5:** Commit: "Declare mod settings and store them as JSON".

### Task 7: Bootstrap, in-game menu and packaging

**Files:**
- Create: `src/{Name}.Core/Bootstrap/Entrypoint.cs`, which holds `namespace Doorstop { public static class Entrypoint { public static void Start() } }`
- Create: `src/{Name}.Core/Bootstrap/Startup.cs`
- Create: `src/{Name}.Core/Menu/MenuModel.cs`
- Create: `src/{Name}.Core/Menu/MenuBehaviour.cs`
- Create: `pack.sh`
- Create: `pack/macos/run.sh`, `pack/linux/run.sh`, `pack/windows/doorstop_config.ini`
- Test: `tests/{Name}.Tests/MenuModelTests.cs`, `tests/pack_test.sh`

**Interfaces:**
- Consumes: everything above, plus the `## Startup hook` and `## Doorstop macOS` sections of `docs/spike-findings.md`.
- **Startup sequence.** `Start()`:
  1. Builds `GamePaths` from the game root (the folder that holds the `.app`, or the exe's folder).
  2. Opens `FileLog`.
  3. Installs the startup hook recorded in the spike findings.
  4. Returns.

  When the hook fires: Discovery → `LoadOrder.Plan` → `NativeLoader.LoadAll` (with `Application.version`) → write the report → create a `DontDestroyOnLoad` GameObject with `MenuBehaviour`.

  Nothing in `Start()` may throw out to Doorstop. Wrap it all, log the error, and return.
- **`MenuModel`:** `static IReadOnlyList<MenuRow> MenuModel.Build(IReadOnlyList<LoadedMod> mods, LoadReport report)`. Each row carries:
  - name, version and state
  - `CanToggleNow` (= Loaded && CanToggle)
  - the settings fields (from Task 6)
  - `HasCustomSection`, true when the mod overrides `public virtual void OnCustomGUI()` on `Mod` (add this to `Mod` in this task)
- **`MenuBehaviour`:**
  - The menu opens and closes on Ctrl+F10. The hotkey is configurable in `Settings/{name}.json` (`menuKey`, by KeyCode name).
  - It draws with IMGUI in the flat dark look: no rounded corners, no shadows, no animation.
  - Every mod gets a row. Failed, skipped and unsupported mods show their error in muted text, with no controls.
  - Settings save on change, and the session toggle only shows when `CanToggleNow`.
- **`pack.sh <os>`** writes `dist/{name}-<os>.zip`, which holds `{name}/{Name}.Core.dll`, `0Harmony.dll`, the MonoMod DLLs, the Mono.Cecil DLLs, `THIRD_PARTY_NOTICES.md`, and per OS:
  - **Windows:** Doorstop's `winhttp.dll` + `doorstop_config.ini`, with `target_assembly={name}\{Name}.Core.dll`.
  - **macOS:** `libdoorstop.dylib` + `run.sh`.
  - **Linux:** `libdoorstop.so` + `run.sh`.
- **`run.sh`** finds its own folder with `cd "$(dirname "${BASH_SOURCE[0]}")" && pwd`, quotes every path, and execs the game binary with the Doorstop env vars. On macOS it uses the binary named by `CFBundleExecutable`, the same way as `melonloader-launch.sh`.

- [ ] **Step 1: Write the failing tests:**
  - `Rows_for_every_state`, `Toggle_only_when_loaded_and_toggleable`, `Custom_section_detected_by_override` (C#).
  - `tests/pack_test.sh` (Review Focus 1): it unpacks the macOS zip into `"/tmp/{name} test/A Dance 얼불춤/"`, replaces the game binary with a stub script that prints its env and argv, and runs `run.sh`. It asserts `DOORSTOP_TARGET_ASSEMBLY` (or the 4.6 equivalent) ends with `{name}/{Name}.Core.dll` and that argv arrives intact.
- [ ] **Step 2:** Run `./build.sh && tests/pack_test.sh`. Expected: they fail.
- [ ] **Step 3:** Implement the files above.
- [ ] **Step 4:** Run `./build.sh && ./pack.sh macos && tests/pack_test.sh`. Expected: everything passes.
- [ ] **Step 5:** Commit: "Bootstrap from Doorstop, draw the settings menu, package per OS".

### Task 8: Sample mod and in-game check

**Files:**
- Create: `samples/SampleMod/`, holding `mod.json` and a netstandard2.1 project. It has one setting of each of the six kinds, `CanToggle = true`, a Harmony postfix that logs once per scene load, and a custom section with one label.
- Create: `docs/in-game-check.md`, the manual checklist with its results.

**Interfaces:**
- Consumes: the whole Phase 1 core.

- [ ] **Step 1:** Build the sample, then copy it and an unpacked `dist/{name}-macos.zip` into the owner's game. **Ask the owner first:** this switches the Steam launch option away from ML, and it must be restored afterwards.
- [ ] **Step 2: Native arm64 launch.** Check each of these and record pass or fail in `docs/in-game-check.md`:
  - `load-report.json` lists SampleMod as `loaded`, and the owner's ML and UMM mods as `unsupported`.
  - The postfix logs.
  - Ctrl+F10 opens the menu.
  - All six controls change and persist across a restart.
  - The session toggle unpatches (the log line stops), and the mod is enabled again on the next launch.
  - The custom section draws.
  - Startup time against the baseline.
- [ ] **Step 3:** Run the same launch under `arch -x86_64`.
- [ ] **Step 4:** Restore the owner's launch option and remove the loader files from the game.
- [ ] **Step 5:** Commit: "Add the sample mod and record the in-game check".
