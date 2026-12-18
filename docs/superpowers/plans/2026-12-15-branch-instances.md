# Steam Branch Builds as Instances Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Any Steam branch build the account can download (latest public, beta, older, older-2.9.8, alpha, awc2027) becomes a Celestine Client instance, and the running game sees the instance's branch under every loader or none.

**Architecture:** CC lists branch builds next to releases and downloads them with Steam's `+download_depot` into `.celestine-instances/<build>`, remembering each instance's branch. A tiny universal dylib from Celestine (`libcelestine_branch.dylib`) interposes `dlsym` so `SteamAPI_ISteamApps_GetCurrentBetaName` answers from `CELESTINE_STEAM_BRANCH`. CC's launch hub (`<game>/.celestine-launch.sh`) exports that variable and inserts the dylib only while a downloaded instance is active.

**Tech Stack:** Dart (CC `core/`, `cli/`), vanilla JS (`app/web`), C (Celestine `native/`), shell (hub, loader scripts), C# (Celestine, removal only).

**Spec:** `docs/superpowers/specs/2026-12-15-branch-instances-design.md`

## Global Constraints

- macOS only; depot `977952` (macOS game depot), app `977950`.
- CC never hosts game files; every build comes from the player's Steam (`+download_depot`).
- Private branches only from Steam's own `appmanifest_977950.acf` `PrivateDepots` record; nothing typed in, no passwords.
- Steam's own install is never written by a download; downloads land in `.celestine-instances/<build>`.
- Env var name `CELESTINE_STEAM_BRANCH`: unset = real Steam answer; empty = public (returns false); else that name.
- Dylib name `libcelestine_branch.dylib`, arm64 + x86_64, `-mmacosx-version-min=11.0`; in the game folder as `<game>/.celestine-branch.dylib`.
- Every build and test runs through skill `quiet-build`. No commits, pushes or releases unless the user asks (task steps end at "tests pass", not "commit").
- Other sessions' uncommitted changes in both repos stay untouched. Celestine builds need `GameManaged`/`UmmDll` pointed at a 3.4 `Managed` folder while a release is swapped in.
- User copy in EN and KO (`app/web/strings.js`), click-by-click for beginners.

## Review Focus

1. A private branch listed in `PrivateDepots` with no `977952` manifest gid: not offered (no crash, no empty "Add").
2. Two branches on the same build id (alpha and awc2027 often share one): one instance, named after the first branch in order public, then private by name.
3. Steam already on the branch whose build is picked: that build id is Steam's own instance, never offered for download.
4. Switching back to Steam's instance: hub drops both exports, so the real branch shows again.
5. `STEAM_DYLD_INSERT_LIBRARIES` set by Steam (overlay) with MelonLoader's helper, which reads it before `DYLD_INSERT_LIBRARIES`: the dylib must still be inserted.

---

### Task 1: The branch dylib (Celestine)

**Files:**
- Create: `Celestine/native/celestine_branch.c`, `Celestine/native/branch_test.c`, `Celestine/native/branch_fake_steam.c`, `Celestine/native/branch_test.sh`
- Modify: `Celestine/build.sh:4-7` (build the dylib, run `branch_test.sh`). Not added to `pack.sh`: only Celestine Client's instances need it, and CC carries it (Task 6).

**Interfaces:**
- Produces: `native/bin/libcelestine_branch.dylib`, reading `CELESTINE_STEAM_BRANCH`; no exported API.

- [ ] **Step 1: Write the failing test.** `branch_fake_steam.c` builds `libfakesteam.dylib` exporting `bool SteamAPI_ISteamApps_GetCurrentBetaName(void *self, char *name, int size)` that writes `"real"` and returns true, plus `int SteamAPI_Other(void)` returning 7. `branch_test.c` `dlopen`s it, `dlsym`s both names, calls them, prints `"%d %s %d\n"` (result, name, other). `branch_test.sh` builds both, runs the harness under `DYLD_INSERT_LIBRARIES=native/bin/libcelestine_branch.dylib` four times and compares:

```sh
check ""            "1 real 7"      # variable unset (run with env -u)
check "empty"       "0  7"          # CELESTINE_STEAM_BRANCH=""
check "awc2027"     "1 awc2027 7"
check "long"        "1 abcdefghijklmnopqrs 7"   # 25-char value, buffer size 20: truncated, NUL-terminated
```

- [ ] **Step 2: Run it to see it fail.** `cd Celestine && $QB sh native/branch_test.sh`. Expected: FAIL, dylib missing.
- [ ] **Step 3: Implement `celestine_branch.c`.** A `__DATA,__interpose` entry replacing `dlsym`: for the exact name `SteamAPI_ISteamApps_GetCurrentBetaName` while `getenv("CELESTINE_STEAM_BRANCH")` is non-NULL, return a local function that empties the buffer and returns false for `""`, else `strlcpy`s the value and returns true; every other lookup goes to the real `dlsym`. Add the clang line to `build.sh` (`-arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -dynamiclib -O2 -install_name @rpath/libcelestine_branch.dylib`).
- [ ] **Step 4: Run it to see it pass.** Same command. Expected: four `ok` lines, exit 0; `lipo -archs native/bin/libcelestine_branch.dylib` prints `x86_64 arm64`.

### Task 2: One mechanism in Celestine (remove the managed patch)

**Files:**
- Modify: `Celestine/src/Celestine.Core/Bootstrap/Startup.cs` (delete the `state.json` block in `StartupPatches.Install`, and `NoBeta`, `NoBetaName`, `NoBetaProperty`)
- Modify: `PrismLib/docs/game-knowledge.md` (the `GCS.steamBranchName` bullet: "Celestine Client's hub inserts `libcelestine_branch.dylib`" instead of the Harmony patch)

- [ ] **Step 1:** Delete the block and the three methods; `grep -n "NoBeta\|state.json" src/Celestine.Core/Bootstrap/Startup.cs` prints nothing.
- [ ] **Step 2:** `$QB ./build.sh`. Expected: build succeeded, `Test Count: 608, Passed: 608`, Task 1's test still passes.

### Task 3: Spike the four risks (no product code)

Run with the hub edited by hand (CC rewrites it on the next switch). Record each result as a line under this task and in `PrismLib/docs/game-knowledge.md` (macOS section).

- [ ] **Risk 1 (interposing reaches Mono):** copy `native/bin/libcelestine_branch.dylib` to `<game>/.celestine-branch.dylib`; add to the hub before `exec`: `export CELESTINE_STEAM_BRANCH=` and `export DYLD_INSERT_LIBRARIES="<game>/.celestine-branch.dylib${STEAM_DYLD_INSERT_LIBRARIES:+:$STEAM_DYLD_INSERT_LIBRARIES}"`. Launch (`adofai-launch`) on 3.4.0 (Steam's awc2027 instance), 2.9.8 r136 and 1.8.0.1 r52 (Rosetta). Pass: no "Awc2027 Build" text on each (`app_screenshot`), and with `CELESTINE_STEAM_BRANCH=awc2027` on 2.9.8 the text shows. 1.8.0.1 has no branch text: pass there is the game starting with the dylib loaded (`vmmap <pid> | grep celestine_branch`).
- [ ] **Risk 3 (overlay):** in the same runs `vmmap <pid> | grep -c gameoverlayrenderer` prints 1 or more.
- [ ] **Risk 2 (private download):** `steam_osx +download_depot 977950 977952 <alpha 977952 gid from PrivateDepots>`; Steam's `content_log.txt` shows `Depot download complete` (pass) or a refusal (then Task 4 offers public branches only). Delete the download folder after.
- [ ] **Risk 4 (shared folders):** compare depot `977955` and `1977573` gids across `InstalledDepots` and every branch in `PrivateDepots`. Same gids: pass. Different: list the folders those depots own (from the download of Risk 2 if needed) and add them to the instance `files` in Task 5.

### Task 4: List branch builds (CC core)

**Files:**
- Modify: `core/lib/src/platform/app_manifest.dart` (`privateBranches`), `core/lib/src/game_versions.dart` (`switchable`, new `branchBuilds`)
- Test: `core/test/app_manifest_test.dart`, `core/test/game_versions_test.dart`

**Interfaces:**
- Produces: `AppManifest.privateBranches(String gamePath) -> Future<List<({String name, String description, String buildId, String? manifest})>>` (`manifest` = `PrivateDepots` -> `"977952"` -> `"manifests"` -> name -> `"gid"`).
- Produces: `List<Build> branchBuilds(ModCompat c, InstalledBuild? steam, List<({String name, String description, String buildId, String? manifest})> private)`: public branches in `c.branches` order with `public` first (manifest from `c.builds` by id), then private by name; one entry per build id (first branch wins); drops `steam.buildId` and entries without a manifest. `Build.branch` = the branch name; version/release from `c.builds` by id, else `Build(id, 'build $id', 0, name, gid)`.
- Produces: `switchable(c, installed)` also drops ids that `branchBuilds` returns (callers pass nothing new: it calls `branchBuilds(c, installed, const [])` for public ones).

- [ ] **Step 1: Write the failing tests.** `app_manifest_test`: the sample acf from this machine (alpha + awc2027, gids `9053702515659731335` / `3234851374202820094`) gives `manifest` per branch; a branch absent from `"977952"` gives `null`. `game_versions_test`: `branchBuilds` with `steam.buildId == '27252795'`, `c.branches == {'public': 'P', 'beta': 'P', 'older': 'O'}`, private alpha `A` and awc2027 `27252795` returns `[P (public), O (older), A (alpha)]` (Review Focus 2 and 3); a private branch with `manifest: null` is left out (Review Focus 1); `switchable` no longer contains `P` or `O`.
- [ ] **Step 2:** `cd core && $QB dart test test/app_manifest_test.dart test/game_versions_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement as the Interfaces say; `olderFit` keeps using `switchable`.
- [ ] **Step 4:** Same command, PASS; `dart analyze` clean.

### Task 5: Instances remember their branch (CC core)

**Files:**
- Modify: `core/lib/src/game_versions.dart` (`VersionSwap`, `instances`, `_keep`, `swapIn`, `keepActive`)
- Test: `core/test/game_versions_test.dart`

**Interfaces:**
- Produces: `VersionSwap.branch` (`String`, `'public'` when `state.json` has none); `state.json` gains `"branch"`. `.celestine-instances/<id>/branch` file next to `label`, written only for a build downloaded as a branch build (it follows that branch); absent = a release (`public`, follows nothing). `instances()` returns `Build(..., branch)`. `swapIn(game, from, b, steamBuild, {bool follows = false})` writes `b.branch` to `state.json` and, when `follows`, the `branch` file.
- Produces: `VersionSwap.followed(String game) -> Map<String, String>`: instance id -> branch, for instances with a `branch` file.

- [ ] **Step 1: Failing test:** `swapIn` of `Build('A', '3.4.0', 150, 'alpha', 'g')` with `follows: true` then `VersionSwap.followed(game) == {'A': 'alpha'}` and `VersionSwap.read(game)!.branch == 'alpha'` and `VersionSwap.instances(game).single.branch == 'alpha'`; an instance folder without a `branch` file reads `'public'`; an old `state.json` without `"branch"` reads `'public'`.
- [ ] **Step 2:** run, FAIL. **Step 3:** implement. **Step 4:** run core suite, PASS.

### Task 6: The hub tells the game its branch (CC core + cli)

**Files:**
- Modify: `core/lib/src/platform/steam_config.dart` (`writeHub`), `cli/lib/src/loader_commands.dart` (`clearLaunchOptions`, `applyLaunchOptions`)
- Create: `core/lib/src/branch_shim.dart`, `app/macos/libcelestine_branch.dylib` (Task 1's build, copied by hand; refresh it when `celestine_branch.c` changes)
- Modify: `app/macos/build.sh:37` (copy the dylib to `Contents/Resources/`, ad hoc sign it with the helpers at line 48)
- Test: `core/test/steam_config_test.dart`, `cli/test/loader_commands_test.dart`

**Interfaces:**
- Consumes: `VersionSwap.read(game)?.branch` (Task 5).
- Produces: `BranchShim.path(String game) => '<game>/.celestine-branch.dylib'`; `static String? BranchShim.source` (tests set it; default `<dir of Platform.resolvedExecutable>/../Resources/libcelestine_branch.dylib`); `BranchShim.ensure(String game) -> bool`: copies `source` to `path(game)` when the bytes differ; false when `source` is missing (running from `dart run`: then the hub writes no exports and logs `branch shim missing`). Lives in the game root, outside `InstanceProfiles.paths`, so instance and profile switches never move it.
- Produces: `writeHub` adds, while `VersionSwap.read(game)` is non-null and the shim file exists, before the `.app` line and `exec`:

```sh
export CELESTINE_STEAM_BRANCH='<branch, empty for public>'
s=${STEAM_DYLD_INSERT_LIBRARIES:-$DYLD_INSERT_LIBRARIES}
export STEAM_DYLD_INSERT_LIBRARIES="<shim>${s:+:$s}" DYLD_INSERT_LIBRARIES="<shim>${s:+:$s}"
```

  Both variables carry it because MelonLoader's helper prefers `STEAM_DYLD_INSERT_LIBRARIES` and Doorstop's run.sh prefers `DYLD_INSERT_LIBRARIES` (Review Focus 5). With no loader and no swap, the hub restores the overlay: `export DYLD_INSERT_LIBRARIES="$STEAM_DYLD_INSERT_LIBRARIES"` when only that is set.
- Changes: `clearLaunchOptions` (no loader) while a swap is active and Steam doesn't start the hub yet: point Steam at the hub (one Steam restart, as `applyLaunchOptions` does) instead of clearing.

- [ ] **Step 1: Failing tests.** `steam_config_test`: with a swap of branch `awc2027`, the hub run as `env -i STEAM_DYLD_INSERT_LIBRARIES=/o.dylib <hub> /usr/bin/env` prints `CELESTINE_STEAM_BRANCH=awc2027`, `DYLD_INSERT_LIBRARIES=<shim>:/o.dylib` and the same `STEAM_DYLD_INSERT_LIBRARIES`; with branch `public` the value is empty; with no swap neither `CELESTINE_` line appears and `DYLD_INSERT_LIBRARIES=/o.dylib` (overlay restored, Review Focus 4). `loader_commands_test`: `clearLaunchOptions` with an active swap and no hub sets Steam's launch options to the hub.
- [ ] **Step 2:** run both, FAIL. **Step 3:** implement; `_profileLaunch` already rewrites the hub after every switch. **Step 4:** core + cli suites PASS, analyzer clean.

### Task 7: Pick and see branch builds (CC backend + UI)

**Files:**
- Modify: `cli/lib/src/backend/queries.dart` (`gameVersions`), `cli/lib/src/backend/jobs.dart` (`_gameVersion` accepts branch build ids), `app/web/app.js` (`versionChooser`), `app/web/strings.js`, `app/web/mock.js`
- Test: `cli/test/backend/game_versions_test.dart`

**Interfaces:**
- Consumes: `branchBuilds` (Task 4), `Build.branch` (Task 5).
- Produces: `gameVersions` adds `'branchBuilds': [{'id', 'label', 'branch', 'description'}]`; `instances` entries gain `'branch'` and `'update'` (the id of the branch's current build when `VersionSwap.followed` names a branch whose `branchBuilds` id differs; absent otherwise).
- Produces: `InstanceProfiles.rename(String game, String from, String to)` in `core/lib/src/instance_profiles.dart`: moves `.celestine-profiles/<from>` to `<to>` (no-op when `from` has none; refuses when `to` exists).
- Update flow: an instance card with `update` shows "Update available" and an Update button; it runs `gameVersion {'build': update, 'replaces': <old id>}`, which downloads the new build as a following instance, renames the old profile to the new id before restoring it, swaps in, then removes the old instance with `VersionSwap.removeInstance`. `_gameVersion` resolves `id` from `switchable` or `branchBuilds` (private list from `AppManifest.privateBranches`).
- UI: branch builds on top of the picker as `"<branch> · <label>"` (public shown as `versionLatest`), then releases; picking one reads "Add". The `branch:` choices leave the picker; a "Change Steam's branch…" button on the Steam card opens today's Steam steps. Instance cards show `"<label> · <branch>"`. New keys EN/KO: `versionBranchBuild`, `versionChangeSteamBranch`, `versionUpdateAvailable`, `versionUpdate`.

- [ ] **Step 1: Failing test:** `gameVersions` on a fixture acf with Steam on awc2027 returns `branchBuilds` with the public build first and no `27252795`; `gameVersion {'build': <public id>}` downloads via the stubbed `SteamDepot.run` and the instance reads `branch == 'public'` and is followed (`swapIn(..., follows: true)` for every id that came from `branchBuilds`, never for releases); with a following instance `A` of branch `alpha` and `PrivateDepots` alpha now at `B`, `gameVersions` gives that instance `update: 'B'`, and `gameVersion {'build': 'B', 'replaces': 'A'}` leaves instance `B` with `A`'s profile and no instance `A`. A release instance (no `branch` file) never gets `update`.
- [ ] **Step 2:** FAIL. **Step 3:** implement backend, then UI and mock (`?mock=closed` shows the branch builds on top and "Add"). **Step 4:** cli suite PASS; `node --check app/web/app.js app/web/strings.js`; mock checked in the browser pane.

### Task 8: In game, every loader

- [ ] **Step 1:** `app/macos/dev.sh deploy` (quits Celestine Client: ask the user first). In the app, with Steam on awc2027, add "Latest release · 3.4.0 r150", activate it.
- [ ] **Step 2:** For each loader profile (Celestine, UMM, MelonLoader, none): launch with `adofai-launch`; pass = no "Awc2027 Build" text, `vmmap` shows `celestine_branch` and `gameoverlayrenderer`, the loader's own log shows its mods loaded. Steam's pid unchanged across the switches.
- [ ] **Step 3:** Switch back to the Steam instance: "Awc2027 Build" text back, `celestine_branch` absent.
- [ ] **Step 4:** Full suites (Celestine, CC core, CC cli) pass; leave the user's original instance active; report results with screenshots.
