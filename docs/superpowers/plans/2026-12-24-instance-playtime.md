# Playtime per Instance Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Celestine Client records how long each instance is played and shows it per instance and in total.

**Architecture:** The launch script Steam starts leaves a small background watcher that appends one byte per tick to a session file while the game's process lives. Core reads and folds those files; the `gameVersions` query passes the numbers to the Instances tab.

**Tech Stack:** POSIX sh, Dart (core, cli), plain JS page.

**Spec:** `docs/superpowers/specs/2026-12-24-instance-playtime-design.md`

## Global Constraints

- Folder `<game>/.celestine-playtime/`; session file `<key>.<steam|direct>.<start>.<pid>`; key `steam` or a build id.
- One byte = one tick = 5 seconds.
- Recording never stops or delays a launch: every step may fail silently.
- The script stays valid under dash and bash; its final `exec ... "$@"` line keeps its form (`resolveHub` parses it).
- Steam's files are only read.
- Every visible string in English and Korean.
- No commits until the user asks.

## Review Focus

1. The Mac sleeps with the game open: the night is not counted (ticks, not wall time). Task 1.
2. The game folder cannot be written: the game still starts. Task 1.
3. A launch script from an older version of this app: recording starts without an instance switch. Task 1.
4. The app opens while the game runs: the running session shows and is not folded away. Task 2.
5. A garbled session name or `totals.json`: ignored or set aside, never a crash of the Instances tab. Task 2.

### Task 1: The launch script records sessions

**Files:** Modify `core/lib/src/platform/steam_config.dart` (`writeHub`), `core/lib/src/pending.dart` (`launchDirect`), `cli/lib/src/cli.dart` (beside `UmmLink.ensure`); Create `core/lib/src/playtime.dart`; Test `core/test/playtime_test.dart`.

**Interfaces:**
- Produces: `Playtime.dir(String game) -> String`; `Playtime.tick` (`static int`, seconds, 5; tests set 1); `Playtime.watcher(String game, {required String key, required String how, required String pid}) -> String`, the sh line, where `key` and `pid` are sh expressions; `SteamConfig.refreshHub()`.

- [ ] Failing tests, running the real script with a stand-in game (`/bin/sleep 3`, tick 1):
  - Steam's build: one file `steam.steam.<start>.<pid>` of 2 to 4 bytes, and `Process.runSync` returns when the game ends.
  - A swapped build `1` in place: the key is `1`. After Steam's build id moves past the swap: `steam`.
  - `.celestine-playtime` is a plain file: the stand-in still runs and exits 0.
  - `refreshHub` on a script without the watcher adds it, keeps every other line, and leaves `resolveHub`'s answer the same; a second call changes nothing; with no script it creates none.
- [ ] Run `dart test test/playtime_test.dart` in `core`: fails, `Playtime` is not defined.
- [ ] Implement. The key test is the state.json and build id check the script already has, shared by both uses. The watcher closes stdin, stdout and stderr, or whoever started the script waits for it.
- [ ] `launchDirect` starts the watcher detached with how `direct`, on the first game pid seen within 60 s.
- [ ] Run the core and cli suites: all pass (390 and 341 before this work).

### Task 2: Reading and folding

**Files:** Modify `core/lib/src/playtime.dart`, `core/lib/src/platform/steam_config.dart`, `core/lib/cmm_core.dart`; Test `core/test/playtime_test.dart`.

**Interfaces:**
- Produces: `Playtime.read(String game, {bool Function(int pid)? alive}) -> Playtime` with `Map<String, ({int seconds, DateTime? last})> instances`, `int direct`, `int overall`, `int untracked` (seconds); `Playtime.rename(String game, String from, String to)`; `SteamConfig.playtime() -> int?` (seconds).

- [ ] Failing tests:
  - Files `steam.steam.100.7` (12 bytes) and `21638462.direct.200.8` (6 bytes) read as 60 and 30 seconds, direct 30.
  - Folding finished sessions leaves the same answer and no session files; a session whose pid is alive stays a file.
  - `totals.json` written but the session files still there (an interrupted fold): nothing counts twice.
  - `rename('1', '2')` adds 1's time to 2's.
  - Steam at 100 minutes, 30 s direct, 90 s recorded in all: overall 6030, untracked 5940. Steam's number missing: overall 90, untracked 0.
  - Two accounts: the newest `LastPlayed` wins. `junk`, `a.b.c.d` and a broken `totals.json`: ignored, and the broken file is kept as `totals.json.bad`.
- [ ] Run, see them fail, implement, run, see them pass. `totals.json` lists the names of the sessions it already holds until their files are gone.

### Task 3: Showing it

**Files:** Modify `cli/lib/src/backend/queries.dart` (`gameVersions`), `cli/lib/src/backend/jobs.dart` (both `replaces` paths call `Playtime.rename`), `app/web/app.js` (`versionChooser`), `app/web/strings.js`, `app/web/mock.js`; Test `cli/test/`.

**Interfaces:**
- Consumes: Task 2's `Playtime`.
- Produces: `playtime: {overall, untracked, instances: {key: {seconds, last}}}` in the `gameVersions` answer, `last` in ISO 8601.

- [ ] Failing cli test: with recorded sessions, `gameVersions` carries those numbers.
- [ ] Implement the query and the two renames.
- [ ] Page: under the loader line "9 h 40 m · played today"; beside the tab's label "1,829 h total · 1,817 h before tracking". Under one minute shows nothing; under one hour minutes only; from 100 hours no minutes. A playtime error never empties the tab.
- [ ] Mock values for three instances (one with none), then look at the page in the browser in light and dark, English and Korean, at 800x600.

### Task 4: Real launches

- [ ] Build the app, launch the Steam instance and one downloaded instance through it, quit each after about a minute.
- [ ] Each has one session of about the right length, and the tab shows both.

## Self-review

Every spec section has a task. `Play without Steam.command` is a non-goal in the spec and has none.
