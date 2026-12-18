# Game-Version Solver and Update Dots Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** For each catalog mod, work out which game builds it fits. Tell the player when theirs doesn't fit and what to do (switch branch, or wait). Show update dots in Celestine.

**Architecture:**
- An owner-run .NET tool indexes every game member per Steam build into `game-api.json.gz` (Celestine Client repo).
- Celestine Client's catalog CI scans each mod release against that index and writes `mod-compat.json`.
- The Celestine Client app reads `mod-compat.json` and the installed build from Steam's appmanifest, shows the advice, and writes `<game>/celestine/updates.json`.
- Celestine reads that file offline for blue dots and a game-version hint.

**Tech Stack:**
- C# net8.0 console with Mono.Cecil 0.11.4 (index + scan).
- Python 3 (`update_mods.py`, CI on ubuntu-latest).
- Dart (Celestine Client core/cli backend, `dart test`) and JS (`app/web`).
- C# netstandard (Celestine.Core, NUnit via `./build.sh`).

**Spec:** `/Users/preluminance/Coding/UMMInstall/docs/superpowers/specs/2026-12-12-game-version-solver-design.md`

## Where each task's work lands

| Tasks | Repo / branch | Worktree |
|---|---|---|
| 1–5 (tool, index, CI) | Celestine Client, new branch `game-compat` from `v2` | `/Users/preluminance/Coding/UMMInstall/.claude/worktrees/game-compat` |
| 6–7 (app) | Celestine Client, branch `main` | `/Users/preluminance/Coding/UMMInstall/.claude/worktrees/main` |
| 8 (Celestine) | Celestine, new branch `update-dots` from `main` | Celestine checkout |

Task 6 consumes the `mod-compat.json` format from Task 3 and needs only its fixture, not the merged branch. Task 8 consumes only the `updates.json` format pinned below.

## Global Constraints

- Celestine makes no network requests. It only reads `<game>/celestine/updates.json` and never writes it.
- Never store or commit game files (DLLs, `globalgamemanagers`). Only member signatures go in the index. Downloaded builds live outside every repo (default `~/GameBuilds/adofai/<buildid>/`).
- The Steam login is typed by the owner into DepotDownloader. No script stores, reads or passes it.
- CI needs no Steam login.
- Steam app id `977950`.
- A game version is a Steam build: build id, plus labels `version` (e.g. `3.4.0`), `release` (`Releases.releaseNumber`, e.g. `150`) and `branch` (`public`, `alpha`, `beta`, …).
- Shown as `3.4.0 r150 (alpha)`.
- Recommendation rule: the newest indexed build where every checked member exists, preferring `public` over a beta branch on a tie.
- Pointer rule:
  - the installed build fits → say nothing;
  - else the current build of a branch fits → "Switch the game to the {branch} branch";
  - else → "Made for {build}. Wait for a mod update."
  - Never suggest a switch the player can't make.
- A hand-written `"game": {"recommended": "<buildid>"}` on a mods.json entry wins over the computed recommendation.
- Advice is given only when the installed mod version equals a scanned version. Otherwise say nothing.
- Never NeoUMM code; don't copy UMM or ML source. Downloaded mods and builds are untrusted data: read with Cecil, never load or run.
- Commits: explicit `git add <paths>`, no Co-Authored-By or AI trailer, never push, never bare `git stash`.

### Pinned formats (shared by several tasks)

**Member signature (Cecil names):**
- type `T:{TypeDefinition.FullName}`
- method `M:{DeclaringType.FullName}::{Name}({param ParameterType.FullName, comma-joined, no spaces})`
- field `F:{DeclaringType.FullName}::{Name}`
- Properties and events appear through their accessor methods. Nested types keep Cecil's `/`.

**`game-api.json.gz`** (gzip JSON, Celestine Client repo root `compat/`):

```json
{ "builds": [ { "id": "16010530", "manifest": "123…", "version": "3.4.0", "release": 150, "branch": "alpha", "date": "2026-11-30" } ],
  "branches": { "public": "15800211", "alpha": "16010530" },
  "members": { "M:scrMarginTracker::AddHit(System.Single)": [[0, 7], [9, 12]] } }
```

- `builds` are in date order.
- Ranges are inclusive index pairs into `builds`.
- `branches` maps each branch to its current build id.

**`mod-compat.json`** (Celestine Client repo `compat/`, small, fetched by the app):

```json
{ "builds": [ …same entries as game-api.json.gz… ], "branches": { … },
  "mods": { "TUFHelper": { "default": { "3.2.0": { "fits": [[3, 12]], "recommended": "15800211",
                                                    "checked": 412, "unchecked": 3, "missing": [] } } } } }
```

- Variants: `default` (`url`), `v2` (`urlV2`), `melon` (`urlMelon`).
- `recommended` is null when nothing fits.
- `missing` lists the members absent from the newest build, only when nothing fits; at most 20.

**`<game>/celestine/updates.json`** (written by Celestine Client, read by Celestine):

```json
{ "checked": "2026-12-12T21:00:00Z",
  "mods": { "XPerfect": { "update": "3.1.0" },
            "TUFHelper": { "game": "3.3.2 r140", "branch": "public", "switch": true } } }
```

- Keys are mod ids as in `celestine/load-report.json`, matched case-insensitively.
- `update` is present only when a newer release fits this game and loader.
- `game` is present only when the installed build is outside the mod's fit.
- `switch` is true when `branch`'s current build fits.
- Celestine Client deletes the file when it would be empty.

## Review Focus

1. **A missing, half-written, stale or garbled `updates.json`** gives no dots and no hint, and the menu still opens. Test: `UpdateFileTests` in Task 8.
2. **The installed build is newer than the index**, because the game updated after the last index run. Give no advice rather than "Wait for a mod update". Test: `adviceFor_unknownInstalledBuild_isNone` in Task 6.
3. **A mod whose game access is all unresolvable reflection** (`checked == 0`) gets no recommendation and no warning, never "fits everything". Test: `Check_OnlyUnresolvableReflection_NoRecommendation` in Task 3.
4. **A release asset that isn't a .NET DLL** (a zip with no DLL, a native library, a corrupt file) is reported for that mod, and CI goes on with the others. Test: `test_scan_bad_asset_is_skipped` in Task 5.
5. **Mod id case differs** between the catalog and Celestine's load report (`xperfect` vs `XPerfect`): the advice still lands on the right row. Tests: `UpdateFile_KeysCaseInsensitive` (Task 8) and `updatesFile_usesLoadReportIds` (Task 6).

---

### Task 1: Spike — can Steam still serve an old build? (owner-assisted)

**Files:**
- Create: `compat/SPIKE.md` (findings only; on `game-compat`)

**Interfaces:**
- Produces: the depot id to use, the exact DepotDownloader command shape, and whether old manifests download. Task 4 consumes these.

- [ ] **Step 1: Create the `game-compat` worktree from `v2`** (`git worktree add .claude/worktrees/game-compat -b game-compat v2`).
- [ ] **Step 2: Pick one old manifest.** From SteamDB's manifest history for app 977950's main depot, take one public-branch manifest at least 3 months old. Write the depot id, manifest id and date into `compat/SPIKE.md`.
- [ ] **Step 3: Owner runs DepotDownloader.** Ask the owner to install DepotDownloader (their download) and run it, typing their own login:

```bash
DepotDownloader -app 977950 -depot <DEPOT> -manifest <MANIFEST> -username <their name> -filelist <file listing Assembly-CSharp.dll path> -dir ~/GameBuilds/adofai/spike
```

Expected: `~/GameBuilds/adofai/spike/**/Assembly-CSharp.dll` exists. If Steam refuses the manifest, record the exact error in SPIKE.md and stop the plan. Report to the owner; the spec's Risks section applies.
- [ ] **Step 4: Confirm it's really old.** Use Cecil (any quick script) to read `Releases.releaseNumber` from the spiked DLL and from the installed game's DLL. Expected: two different numbers. Record both in SPIKE.md, plus where the version string lives (`globalgamemanagers` bundleVersion, or the manifest list).
- [ ] **Step 5: Commit** `compat/SPIKE.md`: "compat: spike, old ADOFAI builds download by manifest".

### Task 2: Game API index tool (`index` command)

**Files:**
- Create: `tools/GameCompat/GameCompat.csproj` (net8.0 Exe, Mono.Cecil 0.11.4), `tools/GameCompat/Program.cs` (command dispatch), `tools/GameCompat/Index.cs`, `tools/GameCompat/Signatures.cs`
- Create: `tools/GameCompat.Tests/GameCompat.Tests.csproj` (NUnit), `tools/GameCompat.Tests/IndexTests.cs`, `tools/GameCompat.Tests/Fixtures/V1/Game.cs`, `Fixtures/V2/Game.cs` (each compiled into its own `Assembly-CSharp.dll` by the test project, as two small projects)

**Interfaces:**
- Produces:
  - `static IEnumerable<string> Signatures.Of(AssemblyDefinition a)` (pinned format);
  - `static GameIndex Index.Build(IReadOnlyList<(BuildInfo Info, string ManagedDir)> builds)`;
  - `void GameIndex.Save(string path)` (gzip) and `static GameIndex GameIndex.Load(string path)`;
  - `record BuildInfo(string Id, string Manifest, string Version, int Release, string Branch, string Date)`;
  - `GameIndex { IReadOnlyList<BuildInfo> Builds; IReadOnlyDictionary<string,string> Branches; bool Has(string member, int buildIndex); }`.
- CLI: `GameCompat index <builds.tsv> <out.json.gz>`, where each TSV line is `buildid\tmanifest\tversion\trelease\tbranch\tdate\tmanagedDir`, plus a `branches` line `#branch\t<name>\t<buildid>`.
- Indexed assemblies: every `*.dll` in the managed dir whose name is `Assembly-CSharp*`, `UnityEngine*`, or not one of `System*`, `Mono*`, `mscorlib`, `netstandard`, `Unity.*`.

- [ ] **Step 1: Write the failing tests** in `IndexTests.cs`:

```csharp
[Test] public void Signatures_MethodOverloadsDiffer() =>
    Assert.That(Signatures.Of(V1), Does.Contain("M:scrMarginTracker::AddHit(System.Single)")
        .And.Contain("M:scrMarginTracker::AddHit(System.Single,System.Boolean)"));
[Test] public void Signatures_PrivateFieldAndNestedType() =>
    Assert.That(Signatures.Of(V2), Does.Contain("F:scrMarginTracker::progressiveXAcc").And.Contain("T:scrController/State"));
[Test] public void Index_RangesFollowBuildOrder()
{
    var idx = Index.Build(new[] { (B("1", "public"), V1Dir), (B("2", "alpha"), V2Dir) });
    Assert.That(idx.Has("F:scrMarginTracker::progressiveXAcc", 0), Is.False);
    Assert.That(idx.Has("F:scrMarginTracker::progressiveXAcc", 1), Is.True);
    Assert.That(idx.Has("M:scrMarginTracker::AddHit(System.Single)", 0) && idx.Has("M:scrMarginTracker::AddHit(System.Single)", 1));
}
[Test] public void Index_SaveLoadRoundTrips() { /* Save to temp .json.gz, Load, same Builds, Branches, Has() answers */ }
[Test] public void Index_SkipsFrameworkAssemblies() { /* a System.Foo.dll in the dir contributes no members */ }
```

Fixtures: V1 has `scrMarginTracker.AddHit(float)`, `AddHit(float,bool)` and `scrController.State`. V2 adds the private field `progressiveXAcc`.
- [ ] **Step 2: Run** `dotnet test tools/GameCompat.Tests`. Expected: FAIL (types don't exist).
- [ ] **Step 3: Implement** `Signatures.Of`, `Index.Build`, `GameIndex.Save/Load/Has` and the `index` CLI command. Store ranges, not per-build lists.
- [ ] **Step 4: Run** `dotnet test tools/GameCompat.Tests`. Expected: all pass.
- [ ] **Step 5: Commit** "compat: GameCompat index command: game members per Steam build".

### Task 3: Mod scan and solver (`check` command)

**Files:**
- Create: `tools/GameCompat/Scan.cs`, `tools/GameCompat/Solve.cs`
- Modify: `tools/GameCompat/Program.cs` (the `check` command)
- Test: `tools/GameCompat.Tests/CheckTests.cs`, plus fixture mod projects `Fixtures/ModUsesNew/`, `Fixtures/ModReflectOnly/`, `Fixtures/ModHarmonyAttr/`
- Create: `compat/fixtures/mod-compat.sample.json` (for Task 6)

**Interfaces:**
- Consumes: `GameIndex`, `Signatures` (Task 2).
- Produces:
  - `static ModUse Scan.Mod(IEnumerable<string> dllPaths, GameIndex idx)` → `ModUse { ISet<string> Members; int Unchecked; }`;
  - `static CompatResult Solve.For(ModUse use, GameIndex idx, string? overrideRecommended)` → `CompatResult { List<int[]> Fits; string? Recommended; int Checked; int Unchecked; List<string> Missing; }`;
  - CLI `GameCompat check <game-api.json.gz> <modDir> [--recommended <buildid>]` prints one CompatResult as JSON (the per-version object of the pinned `mod-compat.json`).
- What counts as a use:
  - member references into indexed assemblies (calls, field access, type refs);
  - `[HarmonyPatch(typeof(T), "Name", …)]` targets;
  - constant-string lookups: `AccessTools.Method/Field/Property("T:Name")`, `AccessTools.Method(typeof(T), "Name")` and `Type.GetMethod/GetField("Name")` on a `ldtoken T`, resolved to the index's members by type and name (any overload counts).
  - A lookup the scan can't resolve to a constant increments `Unchecked`.
- Memberrefs whose declaring type isn't in the index (mod's own, BCL) are ignored.

- [ ] **Step 1: Write the failing tests** in `CheckTests.cs` (index from Task 2's V1/V2 fixtures):

```csharp
[Test] public void Check_UsesNewField_FitsOnlyV2() {
    var r = Solve.For(Scan.Mod(Dll("ModUsesNew"), Idx), Idx, null);
    Assert.That(r.Fits, Is.EqualTo(new[] { new[] { 1, 1 } })); Assert.That(r.Recommended, Is.EqualTo("2")); }
[Test] public void Check_HarmonyAttributeTargetCounts() =>
    Assert.That(Scan.Mod(Dll("ModHarmonyAttr"), Idx).Members, Does.Contain("M:scrMarginTracker::AddHit(System.Single)"));
[Test] public void Check_OnlyUnresolvableReflection_NoRecommendation() {   // Review Focus 3
    var r = Solve.For(Scan.Mod(Dll("ModReflectOnly"), Idx), Idx, null);
    Assert.That(r.Checked, Is.EqualTo(0)); Assert.That(r.Unchecked, Is.GreaterThan(0)); Assert.That(r.Recommended, Is.Null); }
[Test] public void Check_NothingFits_ListsMissingFromNewest() { /* use a member only in V1 plus one only in V2 removed later → Fits empty, Missing names the V1-only member */ }
[Test] public void Check_PrefersPublicOnTie() { /* two newest builds both fit, newest is alpha, previous public at same version → Recommended is the public build id */ }
[Test] public void Check_OverrideWins() => Assert.That(Solve.For(UseV1, Idx, "1").Recommended, Is.EqualTo("1"));
```

- [ ] **Step 2: Run** `dotnet test tools/GameCompat.Tests`. Expected: the new tests FAIL.
- [ ] **Step 3: Implement** `Scan.Mod`, `Solve.For` and the `check` command. "Tie" means same `version` and `release`; pick the `public` one.
- [ ] **Step 4: Run** `dotnet test tools/GameCompat.Tests`. Expected: all pass.
- [ ] **Step 5: Write** `compat/fixtures/mod-compat.sample.json`. Use the pinned format, with 4 builds (two public, two alpha), `branches` {public: build 2, alpha: build 4}, and three mods covering fits-installed, fits-other-branch-current and fits-nothing-current.
- [ ] **Step 6: Commit** "compat: GameCompat check: what game members a mod uses, and which builds have them all".

### Task 4: Fetch every build and build the real index (owner-assisted)

**Files:**
- Create: `compat/fetch-builds.sh`, `compat/builds.tsv` (manifest list: manifest, branch, date, version — owner-reviewed), `compat/game-api.json.gz` (generated), `compat/README.md` (how to refresh)

**Interfaces:**
- Consumes: Task 1's depot id and command shape; Task 2's `index` command.
- Produces: `compat/game-api.json.gz` (pinned format), committed.

- [ ] **Step 1: Write** `compat/fetch-builds.sh <builds.tsv> <outRoot>`:
  - For each line, it runs DepotDownloader with `-filelist` limited to the managed DLLs and `globalgamemanagers`, into `<outRoot>/<manifest>/`. It skips manifests already downloaded.
  - It passes `-username` from `$STEAM_USER` and never a password; DepotDownloader prompts the owner and remembers the login itself.
  - It then reads the build id from the manifest list and `release` via `GameCompat release <dll>` (add this tiny command: prints `Releases.releaseNumber`).
  - It writes the `index` input TSV and runs `GameCompat index`.
  - Check: `bash -n compat/fetch-builds.sh` passes and `shellcheck` is clean if installed.
- [ ] **Step 2: Draft `compat/builds.tsv`** from SteamDB's manifest history for the depot: every public manifest, plus the current manifest of each beta branch, with dates and version labels. Ask the owner to review it before downloading.
- [ ] **Step 3: Owner runs** `STEAM_USER=<name> compat/fetch-builds.sh compat/builds.tsv ~/GameBuilds/adofai`. Expected: `compat/game-api.json.gz` exists, and its `builds` count equals the TSV line count.
- [ ] **Step 4: Sanity check.** `GameCompat check compat/game-api.json.gz <installed Course Mod copy>`, read-only and outside any repo. Expected: `progressiveXAcc` is in `missing`, or the fits exclude the installed alpha build. Record it in `compat/README.md`.
- [ ] **Step 5: Commit** `compat/fetch-builds.sh compat/builds.tsv compat/game-api.json.gz compat/README.md tools/GameCompat/*`: "compat: index of ADOFAI's game members across Steam builds".

### Task 5: CI writes `mod-compat.json`

**Files:**
- Modify: `.github/scripts/update_mods.py` (scan after bump; `compat` and `backfill` commands; selftest cases), `.github/workflows/mods.yml` (`actions/setup-dotnet@v4` with `8.0.x`, build GameCompat, commit `compat/mod-compat.json` alongside `mods.json`)
- Create: `compat/mod-compat.json` (generated by backfill)

**Interfaces:**
- Consumes:
  - `GameCompat check` (Task 3), run as `dotnet tools/GameCompat/bin/Release/net8.0/GameCompat.dll check …`;
  - `compat/game-api.json.gz` (Task 4).
- Produces:
  - `update_mods.py compat <mods.json> <game-api.json.gz> <mod-compat.json>`: scans every (mod, variant, version) not already in `mod-compat.json`.
  - `update` runs the same scan for bumped entries.
  - `backfill` = `compat` over everything.
  - It downloads each asset into a fresh temp dir with the same rules as `tools/fetch-catalog.sh` (https only, unzip into its own folder, never execute).
  - It honours an entry's `"game": {"recommended": …}` override.
  - `validate()` accepts the optional `game` key.

- [ ] **Step 1: Write the failing selftest cases** in `selftest()`, using fakes for download and for the GameCompat runner:
  - `test_compat_scans_new_versions_only`: an existing `mod-compat.json` entry for TUFHelper 3.2.0 is not rescanned; a new 3.3.0 is.
  - `test_scan_bad_asset_is_skipped` (Review Focus 4): the fake runner raises for one mod. The others still get results, and the failure lands in the broken-links report.
  - `test_override_passed_through`: an entry with `"game":{"recommended":"15800211"}` calls the runner with `--recommended 15800211`.
  - `test_validate_accepts_game_key`.
- [ ] **Step 2: Run** `python3 .github/scripts/update_mods.py selftest`. Expected: FAIL on the new cases.
- [ ] **Step 3: Implement** `compat`, `backfill` and the post-bump scan. Edit the workflow: install .NET 8, `dotnet build -c Release tools/GameCompat`, and commit `compat/mod-compat.json` in the same commit as `mods.json`. The commit message stays "mods.json: bump to latest releases".
- [ ] **Step 4: Run** `python3 .github/scripts/update_mods.py selftest`. Expected: "selftest ok".
- [ ] **Step 5: Backfill locally:** `python3 .github/scripts/update_mods.py backfill mods.json compat/game-api.json.gz compat/mod-compat.json`. Expected: every mods.json entry and variant with a version has a result. Spot-check that AdofaiTweaks gets a non-null `recommended`.
- [ ] **Step 6: Commit** the script, workflow and `compat/mod-compat.json`: "mods.json CI: scan each release for the game builds it fits".

### Task 6: Celestine Client core — installed build, advice, `updates.json`

**Files:**
- Create: `core/lib/src/compat.dart`, `core/lib/src/platform/app_manifest.dart`, `core/lib/src/updates_file.dart`
- Modify: `core/lib/src/mod_registry.dart` (fetch `compat/mod-compat.json` next to mods.json, same base URL and cache rules); `cli/lib/src/backend/queries.dart` (the `catalog` and Installed queries carry each mod's advice; write `updates.json` after the Installed query computes upgrades)
- Test: `core/test/compat_test.dart`, `core/test/app_manifest_test.dart`, `core/test/updates_file_test.dart`; copy `compat/fixtures/mod-compat.sample.json` from `game-compat` into `core/test/fixtures/`

**Interfaces:**
- Consumes: the pinned `mod-compat.json` and `updates.json` formats; `ModOps.upgrades` (`core/lib/src/mod_ops.dart:504`); `GamePaths`.
- Produces:
  - `class InstalledBuild { final String buildId; final String branch; }` and `Future<InstalledBuild?> AppManifest.read(String gamePath)`. It reads `steamapps/appmanifest_977950.acf` two levels above the game dir: `buildid`, and `UserConfig.BetaKey`, where empty or missing means `public`.
  - `class Build { id, version, release, branch, date }` and `class CompatResult { List<(int,int)> fits; String? recommended; int checked, unchecked; List<String> missing; }`.
  - `class ModCompat { List<Build> builds; Map<String,String> branches; CompatResult? result(String modId, String variant, String version); }` (parsed file).
  - `sealed class Advice`: `Fits`, `SwitchBranch(String branch, String buildLabel)`, `WaitForUpdate(String buildLabel)`, `NoAdvice`; and `Advice adviceFor(ModCompat c, CompatResult r, InstalledBuild b)`.
  - `String buildLabel(Build b)` returns `"3.4.0 r150 (alpha)"`.
  - `Future<void> UpdatesFile.write(String gamePath, Map<String, ({String? update, Advice advice})> byLoadReportId)` deletes the file when nothing is listed.

- [ ] **Step 1: Write the failing tests:**
  - `compat_test.dart`:
    - `adviceFor_installedFits_isFits`;
    - `adviceFor_otherBranchCurrentFits_isSwitch` (expects `SwitchBranch('public', '3.3.2 r140 (public)')`);
    - `adviceFor_noCurrentFits_isWait`;
    - `adviceFor_unknownInstalledBuild_isNone` (Review Focus 2: installed build id not in `builds`);
    - `adviceFor_nullRecommended_isNone`.
  - `app_manifest_test.dart`: parses a fixture `.acf` with `"BetaKey" "alpha"`, then one with no UserConfig (expects `public`); a missing file gives null.
  - `updates_file_test.dart`:
    - `updatesFile_writesPinnedShape`: `switch` true/false and `update` only;
    - `updatesFile_deletesWhenEmpty`;
    - `updatesFile_usesLoadReportIds` (Review Focus 5): catalog id `xperfect`, load report id `XPerfect`, written as `XPerfect`.
- [ ] **Step 2: Run** `cd core && dart test`. Expected: the new tests FAIL.
- [ ] **Step 3: Implement** the three files and wire `mod_registry.dart` and `queries.dart`. A missing or unreachable `mod-compat.json` means `NoAdvice` everywhere, never an error.
- [ ] **Step 4: Run** `cd core && dart test` and `cd cli && dart test`. Expected: all pass.
- [ ] **Step 5: Commit** "Celestine Client: game-build advice per mod from mod-compat.json; write celestine/updates.json".

### Task 7: Celestine Client app — show the advice

**Files:**
- Modify: `app/web/app.js` (mod card/details and Installed row), `app/web/strings.js` (en and ko), `app/web/mock.js` (mock data for each advice kind)
- Test: the existing Dart test that reads `strings.js` keys, plus a backend protocol test in `cli/test` that asserts the `catalog` query carries `advice: {kind, branch?, build?}`

**Interfaces:**
- Consumes: `Advice` from Task 6, serialized by the backend as `{"kind":"fits"|"switch"|"wait"|"none","branch":…,"build":…,"checked":n,"unchecked":n}`.

Copy, with `{build}` from `buildLabel`:
- en:
  - `compatRecommended: 'Recommended game: {build}'`
  - `compatSwitch: "Doesn't fit your game ({installed}). Switch the game to the {branch} branch."`
  - `compatWait: 'Made for {build}. Wait for a mod update.'`
  - `compatChecked: 'Checked {checked} uses of game code; {unchecked} couldn\'t be checked.'` (details only, keeps the guess honest)
- ko:
  - `compatRecommended: '권장 게임 버전: {build}'`
  - `compatSwitch: '지금 게임({installed})과 맞지 않습니다. 게임을 {branch} 브랜치로 바꾸세요.'`
  - `compatWait: '{build}용으로 만들어졌습니다. 모드 업데이트를 기다리세요.'`
  - `compatChecked: '게임 코드 사용 {checked}곳 확인, {unchecked}곳은 확인하지 못했습니다.'`

- [ ] **Step 1: Write the failing tests:**
  - `cli/test`: `catalog query carries advice` (fixture compat + fake installed build gives kind `switch`, branch `public`);
  - the strings test: every `compat*` key exists in en and ko.
- [ ] **Step 2: Run** `cd cli && dart test`. Expected: FAIL.
- [ ] **Step 3: Implement** the backend field and the UI:
  - `fits` shows `compatRecommended` only in details;
  - `switch` / `wait` show a warning line on the card;
  - `none` shows nothing.
  - Use the existing card warning style.
- [ ] **Step 4: Run** `cd cli && dart test`, then open the app with `app/macos/dev.sh` using mock data, and look at all three kinds. Expected: tests pass, and the copy matches the above.
- [ ] **Step 5: Commit** "Celestine Client app: recommended game build and switch/wait advice on mod cards".

### Task 8: Celestine — update dots and the game-version hint

**Files (Celestine, branch `update-dots`):**
- Create: `src/Celestine.Core/Menu/UpdateFile.cs`
- Modify:
  - `src/Celestine.Core/GamePaths.cs`: `UpdatesPath` = `<LoaderDir>/updates.json`, next to `ReportPath`.
  - `src/Celestine.Core/Menu/MenuBehaviour.cs`:
    - read the file on first open and on mod reload;
    - `DrawDot` passes `update`;
    - hover text;
    - the GameVersion line's advice uses the hint.
  - `src/Celestine.Core/Menu/MenuText.cs`: KO and ZH.
- Test: `tests/Celestine.Tests/UpdateFileTests.cs`, `tests/Celestine.Tests/MenuModelTests.cs`, `tests/Celestine.Tests/NoticeTextTests.cs`

**Interfaces:**
- Consumes: the pinned `updates.json` format; `MenuModel.DotOf(state, off, error, guiErrors, update)` (`MenuModel.cs:114`).
- Produces:
  - `sealed record UpdateHint(string? Update, string? Game, string? Branch, bool Switch)`;
  - `static IReadOnlyDictionary<string, UpdateHint> UpdateFile.Read(string path)`: case-insensitive keys; an empty dictionary on a missing, unreadable or malformed file; never throws.

Copy (`MenuText.T` keys, EN as key):

| EN | KO | ZH |
|---|---|---|
| "Update {0} available in Celestine Client" | "Celestine Client에서 {0} 업데이트 가능" | "可在 Celestine Client 中更新到 {0}" |
| "Made for game {0}" | "게임 {0}용으로 만들어졌습니다" | "为游戏 {0} 制作" |
| "Switch the game to the {0} branch" | "게임을 {0} 브랜치로 바꾸세요" | "请将游戏切换到 {0} 分支" |
| "Wait for a mod update" | "모드 업데이트를 기다리세요" | "请等待模组更新" |

- [ ] **Step 1: Write the failing tests:**
  - `UpdateFileTests`:
    - `UpdateFile_ReadsPinnedShape`;
    - `UpdateFile_MissingFile_Empty`;
    - `UpdateFile_Garbled_Empty` (Review Focus 1: truncated JSON, wrong types, `mods` an array);
    - `UpdateFile_KeysCaseInsensitive` (Review Focus 5).
  - `MenuModelTests`: `DotOf_UpdateHint_Blue`, and red and yellow still win over update.
  - `NoticeTextTests`: `GameVersionAdvice_WithHint_Switch` gives "Made for game 3.3.2 r140" + "Switch the game to the public branch"; `…_Wait` gives "Wait for a mod update"; without a hint, the existing advice is unchanged.
- [ ] **Step 2: Run** `/Users/preluminance/Coding/PrismMods/.claude/skills/quiet-build/quiet.sh ./build.sh`. Expected: the new tests fail (newest `$TMPDIR/quiet.*` shows them).
- [ ] **Step 3: Implement.**
  - Read the file only when the menu first opens and on reload, never per frame.
  - A row's dot is blue when its hint has `Update` different from `row.Version`. Hover text: "Update {0} available in Celestine Client".
  - The GameVersion problem line shows "Made for game {Game}" and the switch or wait advice when a hint has `Game`.
- [ ] **Step 4: Run** the build again. Expected: all tests pass, 0 compiler warnings.
- [ ] **Step 5: Commit** "Menu: update dots and game-build advice from Celestine Client's updates.json".

### Task 9: End to end (owner checks in game)

- [ ] **Step 1:**
  - Build Celestine Client from `main`.
  - Run it against the installed game, so it writes `celestine/updates.json`.
  - Deploy Celestine `update-dots` with `tools/ingame.sh quit; tools/ingame.sh deploy; tools/ingame.sh launch arm64`.
- [ ] **Step 2: Read `celestine/updates.json` and `latest.log` yourself.** Expected: the file matches the pinned shape, and there are no new warnings.
- [ ] **Step 3: Ask the owner to check:**
  - blue dots on mods with updates, and their hover text;
  - a game-version row naming a build and saying switch or wait;
  - Celestine Client's cards showing the same advice.
  
  Don't drive the game.
