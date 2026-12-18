# Celestine Client Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the 42MB Flutter GUI with Celestine Client: a thin native window (Swift on macOS, C/GTK on Linux) around a hand-written HTML/CSS/JS UI. It drives a new `amm backend` mode, and it adds a Report button that posts to a private Discord channel through a Cloudflare Worker.

**Architecture:**
- The shell owns the window and starts the bundled `amm backend` as a child process.
- It relays JSON lines between the web view (`window.webkit.messageHandlers.amm`, the same API on both platforms) and `amm`'s stdin/stdout without reading them.
- All logic stays in Dart `core/`. The backend reuses the CLI's command functions through an `Out` subclass that emits JSON events.

**Tech Stack:** Dart 3.12 (`core/`, `cli/`), Swift + AppKit + WKWebView (macOS 12+), C + GTK 3 + WebKitGTK 4.1 (Linux x64), vanilla HTML/CSS/JS, Cloudflare Workers (plain JS, `node --test`), GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-10-lightweight-gui-design.md`. Read it with this plan. Mockup: `.superpowers/brainstorm/59491-1796863352/content/visual-style-v3.html`.

## Global Constraints

- **Branch:** start a new branch from `neoumm-borrowed-features`, after it has been rebased onto the rewritten v2 (`43a7b40`). The target is **v3**, GitHub's default branch. Merging into v3 is the owner's call.
- **Version 3.0.0.** Releases are tagged `v3.*`. v2 and main become mirrors of v3 (Task 12), because installed copies read scripts and `mods.json` from them by name.
- **Never push, merge or open a PR** unless the owner asks.
- **Commits carry no `Co-Authored-By: Claude` trailer and no Claude attribution.** The owner wants Claude kept out of the contributors list.
- **Display name `Celestine Client`.** Window title "Celestine Client" plus "for ADOFAI" in dim text. The macOS bundle file is `Celestine Client.app`.
- **Identifiers do not change:**
  - bundle id `com.sbrothers.adofaiModInstaller`
  - Linux app id `com.sbrothers.adofai_mod_installer`
  - Linux launcher executable `adofai_mod_installer`
  - assets `Installer-macos.zip` and `Installer-linux.tar.gz`, and the tarball folder `adofai-mod-installer/`
- **Repo:** `PrismMods/CelestineClient`. Old `sbrothers7/UMMInstall` URLs redirect; never recreate that repo.
- **The command is `cmm`, not `amm`** (Task 14, which runs right after Task 4).
  - The symlinks are `cmmtui` (formerly `ammtui`) and `cmmgui`, which opens the app.
  - When a later task's text says `amm` for the command or the bundled binary, use `cmm`:
    - `final backend` and `final report`
    - the bundled backend at `Celestine Client.app/Contents/Helpers/cmm` on macOS (never `Contents/MacOS`, where it would collide with `Celestine Client` on case-insensitive APFS), and at `<app dir>/cmm` on Linux
    - `cmm` in the Linux allow-list
    - `$TMP/cmm-update-bin`
  - These names stay: release assets `amm-<os>-<arch>`, `~/.config/amm`, the game's `.amm/` folder, package `amm_core`, the source file `cli/bin/amm.dart`, the build flags `--amm-arm64`, `--amm-x64` and `--amm`, the env var `CMM_BACKEND`, and the JS bridge names `messageHandlers.amm` and `window.amm`.
- **Size:** about 8MB on Linux and about 16.5MB for the universal macOS app; never more than 18MB.
- **Platforms:** macOS 12+ (arm64 and x64, one universal app); Linux x64 with GTK 3 and WebKitGTK 4.1.
- **Look:**
  - 0px corners, 1px hairlines, no gradients, no animations or transitions.
  - The system font: 12px body, 20px/300 title, tab rail 13px/400 with the active tab at 500 plus a 2px accent underline.
  - Colors (the spec's token table, verbatim). Dark: bg `#1c1c1c`, panel `#252525`, line `#383838`, text `#e6e6e6`, dim `#9a9a9a`, accent `#4a8cf0`, destructive `#e8543a`, ok `#5fb36a`. Light: `#fafafa`, `#ffffff`, `#e0e0e0`, `#1f1f1f`, `#767676`, `#2f6fe2`, `#e2492f`, `#2e8b3d`. Follow `prefers-color-scheme`.
- **Copy:** the loader status reads "operational", never "working". No "Shows each step before it changes anything" line anywhere.
- **No UI framework or CSS library.** No build step for the web UI.
- **No business logic in the shells or the JS.** Shells relay; JS renders state and sends requests.
- **No NeoUMM code** (AGPL). This repo is public domain.
- **Backend protocol version `1`.** Every message carries `"v":1`.
- **Report:**
  - 5MB compressed cap.
  - The Worker rate-limits at 2 per 60 s per IP and stores nothing.
  - The webhook only ever exists as a Worker secret.
- **Languages:** English and Korean.

## Review Focus

1. **Backend dies mid-session** (crash, killed): the window shows "Celestine Client's backend stopped (code N)" with a Quit button. It never shows a frozen UI. Covered in Tasks 9 and 10.
2. **Game not found** (no Steam, or an unusual library path): the `state` reply has `found:false` and the game path. The UI shows "ADOFAI not found" with the folder it looked in, and nothing else breaks. Covered in Task 4.
3. **Offline, or the catalog fails:** `catalog` replies `ok:false`, and Browse shows "Couldn't load the mod list" with Retry. Installed, Loader and History still work. Covered in Task 4.
4. **Double clicks** while a job runs: a second job request is refused with `busy`, and the UI disables every action button until `done`. Covered in Task 4.
5. **Non-ASCII home folders** (Korean usernames), and logs too big or unsendable: redaction still applies, `Player.log` is cut to its last 2,000 lines, and a failed send offers "Save report as file". Covered in Task 7.

---

### Task 1: Point code and docs at `PrismMods/CelestineClient`

**Files:**
- Modify: `core/lib/src/install/install_scripts.dart`, `core/lib/src/mod_registry.dart`, `core/lib/src/release.dart`, `cli/install.sh`, `release.sh`, `README.md`, `README.kr.md`
- Test: `core/test/install_scripts_test.dart`, `core/test/mod_registry_test.dart`, `core/test/release_test.dart`

**Interfaces:**
- Produces: in `core/lib/src/version.dart`, `const repoSlug = 'PrismMods/CelestineClient';` and `const contentBranch = 'v3';`. Every URL builder uses them. v2 still serves old copies through the mirror (Task 12).

- [ ] **Step 1: Update the three tests to expect `PrismMods/CelestineClient` and branch `v3` in their URLs.** For example, `expect(call.url, startsWith('https://raw.githubusercontent.com/PrismMods/CelestineClient/v3/'))`.
- [ ] **Step 2:** Run `cd core && dart test`. Expected: those three tests FAIL.
- [ ] **Step 3:** Add `repoSlug` and use it in the three core files. Change `cli/install.sh` and `release.sh` to the new slug. Change the README titles to `# Celestine Client`, add one line explaining the name ("Celestine Client Is Not A mod Loader"), and update the repo links.
- [ ] **Step 4:** Run `cd core && dart test && cd ../cli && dart test`. Expected: all PASS.
- [ ] **Step 5:** Commit: "Point at the renamed repo PrismMods/CelestineClient".

### Task 2: Message keys for lines the GUI shows in Korean

**Files:**
- Create: `cli/lib/src/msg.dart`
- Modify: `cli/lib/src/out.dart`, `cli/lib/src/loader_commands.dart` (the loader install, uninstall, migrate and launch-option lines)
- Test: `cli/test/out_test.dart`, `cli/test/loader_commands_test.dart`

**Interfaces:**
- Produces:
  - `enum Msg` with an English template per value, using `{name}` and `{n}` placeholders. The values are `installing`, `installed`, `installFailed`, `uninstalling`, `uninstalled`, `uninstallFailed`, `unsupported`, `skipMelon`, `skipUmm`, `movedMods`, `moveFailed`, `launchOptionsSet`, `launchOptionsCleared`, `launchOptionsManual`, `launchOptionsFailed`, `quitSteam`.
  - `String Msg.text(Map<String, String> args)` fills the placeholders.
  - `void Out.say(LogLevel level, Msg msg, [Map<String, String> args = const {}])`. The base `Out` logs `msg.text(args)`.
- The Korean text for each value comes later (Task 8), from the `t(en, ko)` pairs in `gui/lib/src/app_state.dart` lines 410–633.

- [ ] **Step 1: Write the failing tests.**
  - `out_test`: `test('say prints the English template', ...)` expects `Out(sink: b).say(LogLevel.ok, Msg.installed, {'name': 'MelonLoader'})` to write `✓ MelonLoader installed.`.
  - `loader_commands_test`: the existing install and uninstall expectations still pass unchanged. CLI text must not change.
- [ ] **Step 2:** Run `cd cli && dart test test/out_test.dart`. Expected: FAIL, `say` not defined.
- [ ] **Step 3:** Implement `Msg` and `Out.say`. Switch the matching `c.out.log(...)` call sites in `loader_commands.dart` to `c.out.say(...)`, keeping each line's current English wording as its template.
- [ ] **Step 4:** Run `cd cli && dart test`. Expected: all PASS.
- [ ] **Step 5:** Commit: "Give loader progress lines message keys".

### Task 3: JSON event output and protocol

**Files:**
- Create: `cli/lib/src/backend/protocol.dart`, `cli/lib/src/backend/event_out.dart`
- Test: `cli/test/backend/event_out_test.dart`

**Interfaces:**
- Produces:
  - `const protocolVersion = 1;`
  - `Map<String, Object?> event(String type, Map<String, Object?> fields)`, which adds `v` and `event`.
  - `Map<String, Object?> reply(int id, {Object? data, String? error})`, which adds `v`, `id`, and `ok` (true when `error` is null).
  - `class EventOut extends Out`: `EventOut(void Function(Map<String, Object?>) emit, {required int job})`.
- Event shapes (one JSON object per line):
  - `{"v":1,"event":"log","job":7,"level":"ok","text":"…","key":"installed","args":{"name":"MelonLoader"}}`. `key` and `args` appear only when the line came from `say`.
  - `{"event":"progress","job":7,"label":"quartz","fraction":0.42}`. `fraction` may be null.
  - `{"event":"subtitle","job":7,"text":"…"}`
  - `{"event":"done","job":7,"code":0}`
  - `{"event":"hello","version":appVersion,"protocol":1}`
- `EventOut.confirm` always returns true, because the UI confirms before it sends a job. `clearProgress` emits nothing.

- [ ] **Step 1: Write tests.**
  - `log emits level and text`.
  - `say emits key and args` asserts `{'key': 'installed', 'args': {'name': 'MelonLoader'}}`.
  - `progress emits fraction`.
  - `line becomes an info log`.
  - `confirm answers yes without output`.
- [ ] **Step 2:** Run `cd cli && dart test test/backend/event_out_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement `protocol.dart` and `event_out.dart`.
- [ ] **Step 4:** Run the same command. Expected: PASS.
- [ ] **Step 5:** Commit: "Add the backend protocol and JSON event output".

### Task 4: `amm backend`: request loop and queries

**Files:**
- Create: `cli/lib/src/backend/server.dart`, `cli/lib/src/backend/queries.dart`
- Modify: `cli/lib/src/cli.dart` (add the `backend` command, and add `'backend'` to the set that skips `autoUpdate`)
- Test: `cli/test/backend/server_test.dart`, `cli/test/backend/queries_test.dart`

**Interfaces:**
- Consumes: `EventOut`, `reply`, `event` (Task 3); `Ctx`, `TestEnv.ctx` from the existing CLI.
- Produces:
  - `Future<int> serve(Stream<String> input, void Function(String line) output, {required Ctx Function(Out out) makeCtx})`
    - Emits `hello` first.
    - Reads one request per line: `{"v":1,"id":N,"op":"…","args":{…}}`.
    - Answers queries straight away.
    - Runs at most one job at a time; a job request while one runs replies `error:"busy"`.
    - Returns 0 at EOF.
  - `typedef Query = Future<Object?> Function(Ctx c, Map<String, Object?> args);`
  - `final Map<String, Query> queries`, with these ops:
    - `state`: `{found, gamePath, os, appleSilicon, hasArm64Slice, version, major, loader, method, gameRunning, pendingCount}`
    - `catalog`: entries with `slug, name, author, summary, version, source, downloads, categories, needs, visible`, plus `warnings` and `jalibHidden`
    - `installed`: on items `{slug?, name, version, latest?}`, off items `{key, name, slug?}`
    - `history`: `TxInfo.toJson()` list, newest first
    - `failed`: `{problems:[{mod, message}], sources, umm}`
    - `pending`: `PendingOp.toJson()` list
    - `migrationPlan`, args `{to}`: `{steps, warnings, moveChoice:{from,to,names}?}`
    - `branches`, args `{slug}`: `ModlistBranch.branches(slug)` as `[{name, beta, version}]`. Browse fetches it when a row's build picker opens.
- A query that throws replies `ok:false` with the exception's `toString()`.

- [ ] **Step 1: Write failing tests**, using `TestEnv` from `cli/test/helpers.dart`:
  - `hello comes first`.
  - `unknown op replies an error`.
  - `state reports a missing game`: `facts(found:false)` gives `data.found == false` and `data.gamePath == env.game.path`.
  - `catalog failure is an ok:false reply and installed still answers`.
  - `a second job while one runs is busy`: the job op from Task 5 is stubbed with a `Completer`.
  - `EOF returns 0`.
- [ ] **Step 2:** Run `cd cli && dart test test/backend`. Expected: FAIL.
- [ ] **Step 3:** Implement `serve` and the queries.
  - Queries read core directly: `GameFacts.detect`, `Catalog.load`, `ModOps.installedItems`, `ModStore.scanArchived`, `Journal.list`, `LoadReport.read`, `PendingQueue.load`, `MigrationPlan.of`, `ModMove.forLoader`.
  - Wire `amm backend` in `cli.dart` to `serve(stdin lines, stdout.writeln, makeCtx: (o) => Ctx(out: o, yes: true))`.
- [ ] **Step 4:** Run `cd cli && dart test`. Expected: all PASS.
- [ ] **Step 5:** Commit: "Add amm backend with read-only queries".

### Task 5: Backend jobs, including on/off and apply-now

**Files:**
- Create: `cli/lib/src/backend/jobs.dart`
- Modify: `core/lib/src/mod_ops.dart`, `cli/lib/src/pending_commands.dart`, `cli/lib/src/cli.dart` (adds `amm restore <name>`)
- Test: `cli/test/backend/jobs_test.dart`, `core/test/mod_ops_test.dart`, `cli/test/pending_commands_test.dart`

**Interfaces:**
- Consumes: `serve` (Task 4); the existing command functions `install`, `reinstall`, `uninstall`, `modinstall`, `upgrade`, `remove`, `revert`, `pending`; `queueIfRunning`.
- Produces:
  - `typedef Job = Future<int> Function(Ctx c, Map<String, Object?> args);`
  - `final Map<String, Job> jobs`, with these ops:
    - `loaderInstall {method, moveMods?}`, `loaderReinstall {method, moveMods?}`, `loaderUninstall`
      - `moveMods` is the migration preview's Move or Keep choice.
      - `Ctx` gains `final bool? moveMods;`. Null means ask, as the CLI does today.
      - `_afterInstall` in `loader_commands.dart` uses `c.moveMods ?? c.out.confirm(question, yes: c.yes)`.
    - `modInstall {slug, beta?, branch?}`, `modUpgrade {slugs}` (an empty list means all)
    - `modRemove {slug | name}` (permanent)
    - `modOff {slug | name}`, `modOn {key}`
    - `revert {id}`
    - `pendingApply {restart}`
    - `reportSend` (Task 7)
    - `update` (Task 6)
  - The server replies `{job:id}` at once. It streams the `EventOut` events, then `done` with the command's exit code.
  - `static List<String> ModOps.turnOff(String slugOrName, AmmRecord r, String gameRoot)`: a recorded mod goes through `remove(keep: true)`; an unrecorded one through `ModStore.archive`.
  - `static void ModOps.turnOn(String archiveKey, AmmRecord r, String gameRoot)`: `restore` on the `ModStore.scanArchived()` entry with that `key`.
  - Both run inside a `Journal.begin` transaction, so they show up in history and can be reverted.
  - While the game runs, `modOff` and `modOn` queue `PendingOp('mr', [name, '--keep'])` and `PendingOp('restore', [key])` through `queueIfRunning`.
  - `pending_commands.dart` gains a `'restore'` case.

- [ ] **Step 1: Write failing tests.**
  - core: `turnOff archives a recorded mod and history lists it`; `turnOn restores it and revert undoes the restore`.
  - cli: `modOff while the game runs queues mr --keep` (with `GameProcess.overrideRunning(true)`); `pending apply replays restore`; `moveMods false leaves UMM mods in Mods/` (reinstall to ml with a UMM mod folder in `Mods/`).
  - backend: `modInstall streams progress then done code 0` (stubbed download); `loaderInstall events carry key installing`.
- [ ] **Step 2:** Run `cd core && dart test test/mod_ops_test.dart; cd ../cli && dart test test/backend test/pending_commands_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement `turnOff`/`turnOn`, the `restore` pending case, `amm restore`, and the `jobs` map.
  - Each job calls the existing command function with `Ctx(out: EventOut(...), yes: true)`.
  - `pendingApply` maps `restart:true` to `amm pending apply --restart`.
- [ ] **Step 4:** Run `cd core && dart test && cd ../cli && dart test`. Expected: all PASS.
- [ ] **Step 5:** Commit: "Backend jobs, mod on/off over the archive, amm restore".

### Task 6: Update, Linux housekeeping, version stub

**Files:**
- Create: `core/lib/src/platform/linux_bundle.dart`
- Modify: `cli/lib/src/update_command.dart`, `cli/lib/src/backend/jobs.dart`, `cli/lib/src/backend/server.dart` (does the housekeeping on `hello`)
- Test: `core/test/linux_bundle_test.dart`, `cli/test/update_command_test.dart`

**Interfaces:**
- Produces:
  - `class LinuxBundle`:
    - `static void writeDesktopEntry(String appDir, {Map<String,String>? env})` writes `com.sbrothers.adofai_mod_installer.desktop` with:
      - `Name=Celestine Client`, `Comment=ADOFAI mod manager`
      - `Exec="<appDir>/adofai_mod_installer"`, `Path=<appDir>`, `Icon=<appDir>/icon.png`
      - `StartupWMClass=com.sbrothers.adofai_mod_installer`, `Categories=Game;Utility;`
    - `static void cleanFlutterLeftovers(String appDir)` deletes `lib/`, and everything in `data/` except `flutter_assets/version.json`, only when `data/flutter_assets/` exists and `cmm-window` sits next to it.
    - `static bool hasWebKit({List<String>? libDirs})` is true when `libwebkit2gtk-4.1.so.0` is in `ldconfig -p` or one of the lib dirs.
  - `update_command.dart`:
    - The Linux allow-list becomes `{adofai_mod_installer, cmm-window, amm, web, icon.png, data, lib}`.
    - On Linux it skips the GUI swap with "Install WebKitGTK 4.1 first (libwebkit2gtk-4.1)" when `!hasWebKit()`.
    - New flags `--gui-only`, `--wait-pid <pid>` and `--relaunch`. `--wait-pid` waits up to 30 s for that pid to exit before the "Quit the GUI first" check. `--relaunch` runs `open <app>` on macOS and `<dir>/adofai_mod_installer` on Linux, detached.
  - The backend `update` job:
    1. Copies `Platform.resolvedExecutable` to `$TMP/cmm-update-amm`.
    2. Starts it detached with `update --gui-only --wait-pid $CMM_SHELL_PID --relaunch -y`.
    3. Emits `done` with 0, then exits 0. The shell quits when `amm` exits.
  - The backend `checkUpdate` query returns `{current, latest?, newer}`.

- [ ] **Step 1: Write failing tests.**
  - `desktop entry has Name=Celestine Client and the launcher Exec`.
  - `cleanFlutterLeftovers keeps version.json and removes lib`.
  - `cleanFlutterLeftovers does nothing without cmm-window`.
  - `linux swap skipped without webkit`.
  - `wait-pid proceeds after the pid exits` (injected pid checker).
  - `new layout passes the allow-list`.
- [ ] **Step 2:** Run `cd core && dart test test/linux_bundle_test.dart; cd ../cli && dart test test/update_command_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement. On `hello` on Linux, the server calls `writeDesktopEntry` and then `cleanFlutterLeftovers(dirname(Platform.resolvedExecutable))`.
- [ ] **Step 4:** Run `cd core && dart test && cd ../cli && dart test`. Expected: all PASS.
- [ ] **Step 5:** Commit: "Self-update from the GUI, Linux desktop entry and leftover cleanup".

### Task 7: Report: collect, redact, send, `amm report`

**Files:**
- Create: `core/lib/src/report.dart`, `cli/lib/src/report_command.dart`
- Modify: `core/lib/amm_core.dart` (export), `cli/lib/src/cli.dart` (the `report` command), `cli/lib/src/backend/queries.dart` (`reportPreview`), `cli/lib/src/backend/jobs.dart` (`reportSend`, `reportSave {path}`)
- Test: `core/test/report_test.dart`, `cli/test/report_command_test.dart`

**Interfaces:**
- Produces:
  - `const reportEndpoint = '';` in `core/lib/src/version.dart`. Task 11 sets it once the owner has deployed.
  - `class Report`, with these members:
    - `final Map<String, Object?> meta;` (the spec's "Collected" list, minus the logs)
    - `final Map<String, String> logs;` (`loader.log`, `Player.log`)
    - `static Future<Report> collect({required GameFacts facts, String note = '', String discord = '', Map<String,String>? env})`: `Player.log` is cut to its last 2,000 lines; every string goes through `redact`.
    - `static String redact(String s, {required String home, required String user})`: the home folder becomes `~`; the username, as a whole word, becomes `<user>`; `userdata/<digits>` becomes `userdata/<steamid>`.
    - `List<int> pack()`: gzipped JSON `{meta, logs}`. Throws `ReportException(ReportFailure.tooLarge)` when it's over 5 × 1024 × 1024 bytes.
    - `static Future<String> send(Report r, {http.Client? client, String endpoint = reportEndpoint})` returns the report ID.
  - `enum ReportFailure { notSetUp, offline, tooLarge, rateLimited, server }`
    - an empty endpoint gives `notSetUp`
    - a socket error gives `offline`
    - HTTP 429 gives `rateLimited`
    - any other non-2xx gives `server`
  - Player.log locations:
    - macOS: `~/Library/Logs/7th Beat Games/A Dance of Fire and Ice/Player.log`
    - Linux: `~/.config/unity3d/7th Beat Games/A Dance of Fire and Ice/Player.log`
  - Loader log: the first existing path from `LoadReport.candidates(gameRoot)`.
  - `amm report [--note <text>] [--discord <name>]` prints the preview and asks before sending.

- [ ] **Step 1: Write failing tests.**
  - `redact replaces a Korean home and username`: `redact('/Users/홍길동/x 홍길동', home: '/Users/홍길동', user: '홍길동') == '~/x <user>'`.
  - `redact hides steam ids`.
  - `collect keeps the last 2000 Player.log lines`.
  - `pack refuses over 5MB`.
  - `send maps 429 to rateLimited and SocketException to offline` (MockClient).
  - `empty endpoint is notSetUp`.
  - `amm report sends after confirmation and prints the ID`.
- [ ] **Step 2:** Run `cd core && dart test test/report_test.dart; cd ../cli && dart test test/report_command_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement. POST `pack()` with `content-type: application/gzip`. The reply is `{"id":"…"}`.
- [ ] **Step 4:** Run `cd core && dart test && cd ../cli && dart test`. Expected: all PASS.
- [ ] **Step 5:** Commit: "Add the report: collect, redact, send, amm report".

### Task 8: Web UI

**Files:**
- Create: `app/web/index.html`, `app/web/app.css`, `app/web/app.js`, `app/web/strings.js`, `app/web/mock.js`
- Test: `cli/test/web_strings_test.dart`

**Interfaces:**
- Consumes: the Task 3–7 protocol and op names.
- Produces:
  - **Bridge:** `window.amm.receive(msg)`, which the shell calls with one parsed JSON object. Requests go out through `window.webkit.messageHandlers.amm.postMessage(JSON.stringify(req))`.
  - `window.amm.backendDied(code)` shows the fatal panel (Review Focus 1).
  - **Strings:** `strings.js` defines `const STRINGS = { en: {…}, ko: {…} }` with UI strings and every `Msg` name.
  - **Mock:** `mock.js` loads only when the page URL has `?mock`. It fakes `messageHandlers.amm` with canned replies so the UI renders in a plain browser.

- [ ] **Step 1: Write the failing test** `every Msg has en and ko strings`. It reads `app/web/strings.js` and, for each `Msg.values` name, finds `name:` in both the `en` and `ko` blocks.
- [ ] **Step 2:** Run `cd cli && dart test test/web_strings_test.dart`. Expected: FAIL, file missing.
- [ ] **Step 3: Build the UI to the spec's "Look" and "Screens" sections and the v3 mockup** (rail 1, no red strip, "Celestine Client" title).
  - **CSS:** only the tokens in Global Constraints. The font stack is `-apple-system, system-ui, "Segoe UI", "Noto Sans CJK KR", "Noto Sans KR", NanumGothic, sans-serif`, which keeps Korean readable on Linux.
  - **Browse:** status line, search, category chips, rows with author, "Needs X" and download count, JALib note, Retry on catalog failure. Beta and branch builds come from the modlist branches in the catalog data.
  - **Installed:**
    - failed-mods alert, using `failed`: Show log opens the log path as a `file://` URL; "Turn off <mod>" sends `modOff`
    - on/off toggles, Update all, Remove with a two-click "Delete permanently"
    - Recent changes with Undo (`revert`)
  - **Loader:**
    - status reading "operational"; first-run install choices, using spec "Carried over" and `guiMethod`'s mapping
    - the arm64 alert: Verify in Steam opens `steam://validate/977950`; Check again re-queries `state`
    - the migration preview: steps, warnings, and the Move to UMMMods/ or Keep in Mods/ choice; then Confirm
    - an uninstall confirmation
    - the progress panel, whose Done is disabled until `done`
  - **Footer:**
    - catalog sources and freshness, and the app version
    - the update notice and Update button
    - while the game runs, "Game is running · changes will apply when it closes" and **Apply changes now**, behind the confirmation "ADOFAI will close, your changes will be applied, and it will start again."
  - **Report dialog:** a collapsible preview (`reportPreview`), "What went wrong?", "Discord name, so I can reply", and Send. Success shows the ID with Copy; failure shows a plain message plus "Save report as file" (`reportSave`).
  - **EN / KR switch** in the top bar, saved in `localStorage`. The first run follows `navigator.language`.
  - **Behavior:** while a job runs, every action button is disabled. After every `done`, re-query `state`, `installed` and `pending`.
- [ ] **Step 4:** Run `cd cli && dart test test/web_strings_test.dart`. Expected: PASS.
- [ ] **Step 5: Visual check.** Open `app/web/index.html?mock` in the browser pane in dark and light, and screenshot Browse, Installed, Loader and Report. Expected: they match the v3 mockup's spacing, weights and colors. No rounded corners, no transitions (`getComputedStyle` shows `transition-duration: 0s` on buttons).
- [ ] **Step 6:** Commit: "Add the Celestine Client web UI".

### Task 9: macOS shell and app bundle

**Files:**
- Create: `app/macos/CelestineClient.swift`, `app/macos/Info.plist.in`, `app/macos/build.sh`

**Interfaces:**
- Consumes:
  - `app/web/*`
  - `amm` binaries: `build.sh` takes `--amm-arm64 <path> --amm-x64 <path>`
  - `appVersion`, read from `core/lib/src/version.dart`
- Produces: `build/Celestine Client.app`
  - `Contents/MacOS/Celestine Client`: universal, from `swiftc -O -target arm64-apple-macos12` and `x86_64-apple-macos12`, then `lipo`
  - `Contents/MacOS/amm`: `lipo` of the two binaries
  - `Contents/Resources/web/`
  - `Contents/Resources/AppIcon.icns`: from `icon.png` via `sips` and `iconutil`
  - `Info.plist`:
    - `CFBundleIdentifier=com.sbrothers.adofaiModInstaller`, `CFBundleName=Celestine Client`, `CFBundleExecutable=Celestine Client`
    - `CFBundleShortVersionString=<appVersion>`, `LSMinimumSystemVersion=12.0`
    - `CFBundleIconFile=AppIcon`, `NSHighResolutionCapable=true`
  - Ad-hoc signed with `codesign --force --deep -s -`.
- Shell behavior, in about 200 lines and no SwiftUI:
  - **Window:** an `NSWindow` with a minimum size of 800×600, titled "Celestine Client". The app quits when the window closes. The `WKWebView` loads `web/index.html` with `loadFileURL(_:allowingReadAccessTo: web dir)`.
  - **Bridge:** a `WKScriptMessageHandler` named `amm` writes each message plus `\n` to `amm`'s stdin.
  - **Backend:** started with `Process` as `amm backend`, with env `CMM_SHELL_PID=<own pid>`.
  - **Relay:** each stdout line becomes `evaluateJavaScript("window.amm.receive(" + line + ")")`. The line is a JSON object, which is a valid JS literal.
  - **Backend exit:** code 0 terminates the app; any other code calls `window.amm.backendDied(code)`.
  - **Links:** navigation outside the web dir opens with `NSWorkspace.shared.open` and is cancelled.
  - **`--smoke` flag:** exits 0 after the UI posts its first request (proof that the round trip works), or exits 1 after 20 s.
  - **Env override:** `CMM_BACKEND=<path>` replaces the bundled `amm` (for tests).

- [ ] **Step 1:** Write `build.sh`, `Info.plist.in` and `CelestineClient.swift`.
- [ ] **Step 2:** Run `cd cli && dart compile exe bin/amm.dart -o /tmp/amm-arm64` (and on an Intel Mac or CI, `amm-x64`; locally, pass the same file twice). Then run `app/macos/build.sh --amm-arm64 /tmp/amm-arm64 --amm-x64 /tmp/amm-arm64`. Expected: `build/Celestine Client.app` exists, and `lipo -archs build/Celestine Client.app/Contents/MacOS/CelestineClient` prints `x86_64 arm64`.
- [ ] **Step 3:** Run `build/Celestine Client.app/Contents/MacOS/CelestineClient --smoke; echo $?`. Expected: `0` within 20 s.
- [ ] **Step 4:** Run `CMM_BACKEND=/usr/bin/false build/Celestine Client.app/Contents/MacOS/CelestineClient`. Expected: the window shows "Celestine Client's backend stopped (code 1)" with Quit.
- [ ] **Step 5:** Run `du -sh build/Celestine Client.app`. Expected: under 18M. Open it for real and check Browse, Installed and Loader against the Task 8 screenshots.
- [ ] **Step 6:** Commit: "Add the macOS shell and Celestine Client.app build".

### Task 10: Linux launcher, window and tarball

**Files:**
- Create: `app/linux/launcher.c`, `app/linux/window.c`, `app/linux/build.sh`

**Interfaces:**
- Consumes: `app/web/*`, `amm-linux-x64`, `appVersion`.
- Produces: `build/adofai-mod-installer/` containing:
  - `adofai_mod_installer`: the launcher
  - `cmm-window`
  - `amm`
  - `web/`
  - `icon.png`
  - `data/flutter_assets/version.json`, containing `{"version":"<appVersion>"}`

  It ships as `build/Installer-linux.tar.gz`.
- **`launcher.c`:**
  - Built with `gcc launcher.c $(pkg-config --cflags --libs gtk+-3.0) -ldl`.
  - If `dlopen("libwebkit2gtk-4.1.so.0", RTLD_LAZY)` succeeds, it calls `dlclose`, then `execv("<own dir>/cmm-window", argv)`.
  - Otherwise it shows a GTK error dialog, "Celestine Client needs WebKitGTK 4.1", naming the package for each distro, then exits 1:
    - Debian/Ubuntu `libwebkit2gtk-4.1-0`
    - Fedora `webkit2gtk4.1`
    - Arch `webkit2gtk-4.1`
- **`window.c`:**
  - Built with `gcc window.c $(pkg-config --cflags --libs gtk+-3.0 webkit2gtk-4.1)`.
  - Behaves like Task 9's shell:
    - the `amm` handler is registered with `webkit_user_content_manager_register_script_message_handler`
    - `amm backend` runs through `GSubprocess` with stdin and stdout pipes and `CMM_SHELL_PID` set
    - lines are read with `GDataInputStream`; each is passed to `webkit_web_view_evaluate_javascript`
    - external links open with `gtk_show_uri_on_window`
  - Also supports `--smoke` and `CMM_BACKEND`.
  - Window class `com.sbrothers.adofai_mod_installer`, 800×600 minimum, title "Celestine Client".

- [ ] **Step 1:** Write the three files.
- [ ] **Step 2:** On Ubuntu (CI or a container with `libgtk-3-dev libwebkit2gtk-4.1-dev xvfb`), run `app/linux/build.sh --amm <amm-linux-x64>`. Expected: the tarball exists, and `du -sh` of the folder is under 10M.
- [ ] **Step 3:** Run `xvfb-run build/adofai-mod-installer/adofai_mod_installer --smoke; echo $?`. Expected: `0`.
- [ ] **Step 4:** In a container without WebKitGTK, run `xvfb-run …/adofai_mod_installer; echo $?`. Expected: `1`, with no crash in stderr (the dialog path).
- [ ] **Step 5:** Commit: "Add the Linux launcher, window and tarball build".

### Task 11: Report Worker

**Files:**
- Create: `report-worker/worker.js`, `report-worker/worker.test.js`, `report-worker/wrangler.toml`, `report-worker/README.md` (the owner's two deploy commands)
- Modify: `core/lib/src/version.dart` (`reportEndpoint`, after the owner deploys)

**Interfaces:**
- Consumes: the Task 7 request, a POST of `/report` with an `application/gzip` body. The decompressed JSON is `{meta, logs}`.
- Produces:
  - `export async function handle(request, env, fetchImpl = fetch)`, plus the default export `{ fetch: (r, env) => handle(r, env) }`.
  - Replies:
    - 405 for anything but POST `/report`
    - 413 when the body is over 5 × 1024 × 1024 bytes
    - 429 when `env.LIMITER.limit({key: ip})` refuses
    - 400 when the shape is bad (`meta.app`, `meta.os` and `logs` are required)
    - 502 when Discord fails
    - `200 {"id":"<8 chars a-z2-7>"}` on success
  - **Discord post:** to `env.DISCORD_WEBHOOK` as multipart, with `payload_json`:
    - one embed titled `Report <id>`
    - fields for OS, game version, loader, mod count, note and Discord name
    - `files[0]` = `report-<id>.json`, the decompressed body; or the gz when the decompressed body is over 9MB
  - **`wrangler.toml`:** `name = "celestine"`, `main = "worker.js"`, and a rate-limit binding `LIMITER` set to 2 requests per 60 s. Check the current binding syntax against Cloudflare's docs (load the `wrangler` skill) before writing it.

- [ ] **Step 1: Write failing tests** with `node:test` and fake `fetchImpl` and `LIMITER`:
  - `rejects GET`
  - `rejects oversize`
  - `429 when limited`
  - `400 on bad shape`
  - `posts an embed and file to the webhook and returns an id`
  - `502 when discord fails`
- [ ] **Step 2:** Run `node --test report-worker/`. Expected: FAIL.
- [ ] **Step 3:** Implement `worker.js`, using `DecompressionStream('gzip')`.
- [ ] **Step 4:** Run `node --test report-worker/`. Expected: PASS.
- [ ] **Step 5:** Hand off to the owner. Their steps are `cd report-worker && npx wrangler deploy`, then `npx wrangler secret put DISCORD_WEBHOOK`. Once they give you the deployed URL, set `reportEndpoint` to `<url>/report`, then run `cd core && dart test`. Expected: PASS. Don't wait on this to continue with the other tasks.
- [ ] **Step 6:** Commit: "Add the report Worker".

### Task 12: CI, release workflow, `release.sh`

**Files:**
- Modify: `.github/workflows/release-gui.yml`, `.github/workflows/ci.yml`, `.github/workflows/mods.yml`, `.github/workflows/mirror-main.yml`, `.github/scripts/test_scripts.sh` (if it parses the `cli:` matrix), `release.sh`

**Interfaces:**
- Consumes: the Task 9 and 10 build scripts.
- Produces:
  - **`release-gui.yml`** keeps the `appVersion` tag check and the asset names. Its jobs:
    1. `cli`: a matrix over macos-latest (arm64), macos-15-intel (x64) and ubuntu-latest. It builds `amm-*`, uploads them as artifacts, and attaches them to the release, as today.
    2. `app-macos`: needs `cli`. It downloads both darwin binaries, runs `app/macos/build.sh`, zips with `ditto -c -k --keepParent build/Celestine Client.app Installer-macos.zip`, and attaches.
    3. `app-linux`: needs `cli`. It installs `libgtk-3-dev libwebkit2gtk-4.1-dev xvfb`, runs `app/linux/build.sh`, runs the `--smoke` test, and attaches `Installer-linux.tar.gz`.
  - **`ci.yml`:**
    - The `gui` job is replaced by `app`: Linux build plus `xvfb-run --smoke`, and macOS build plus `--smoke`.
    - A `worker` job runs `node --test report-worker/`.
    - Core and cli tests stay.
  - **`release.sh`:** drops the `gui/pubspec.yaml` bump. `appVersion` is the only version. It uses `BRANCH=v3`, and the workflow triggers on tags `v3.*` (renamed "Release Celestine Client").
  - **`mirror-main.yml` becomes "Mirror v2 and main":** on push to v3 it runs `git push origin HEAD:v2 HEAD:main`.
  - **`mods.yml`:** checks out and commits to v3, then pushes `HEAD:v3 HEAD:v2 HEAD:main`. A GITHUB_TOKEN push starts no workflows, so it pushes all three itself.
  - **Before** this task's commit lands on v3, merge any `mods.json` bot commits made on v2 since v3 was created (`git log v3..origin/v2`) into v3, so the mirror pushes stay fast-forward.

- [ ] **Step 1:** Edit the workflows and `release.sh`.
- [ ] **Step 2:** Run `bash .github/scripts/test_scripts.sh` and `./release.sh -n 9.9.9`. Expected: both pass, and the dry run doesn't mention pubspec.
- [ ] **Step 3:** Run `actionlint` if it's installed. Otherwise, `python3 -c "import yaml,sys;[yaml.safe_load(open(f)) for f in sys.argv[1:]]" .github/workflows/*.yml`. Expected: no errors.
- [ ] **Step 4:** Commit: "Build Celestine Client in CI and releases".

### Task 13: Remove the Swift and Flutter apps; update docs

**Files:**
- Delete: `swift/`, `gui/`
- Modify: `.gitignore` (the Swift and gui lines), `INFO.md`, `INFO.kr.md`, `README.md`, `README.kr.md`, `.github/workflows/mirror-main.yml` (the comment)

**Interfaces:**
- Consumes: Tasks 9 to 12 working. Only delete `gui/` after Task 12's CI no longer references it.

- [ ] **Step 1:** Run `git rm -r swift gui`, and remove the untracked `swift/Installer.zip`, `swift/*.app` and `gui/ADOFAIModInstaller-macos.zip` from disk.
- [ ] **Step 2: Update the docs.**
  - INFO lines 28–38 (build from source) become `app/macos/build.sh` and `app/linux/build.sh`, and line 50 (the Homebrew dialog) is removed.
  - The READMEs:
    - present Celestine Client: the name, a one-line explanation, and the download names
    - say macOS 12+
    - list the Linux requirement as GTK 3 + WebKitGTK 4.1
    - add a Report button line: what is sent, with redaction
  - Do it in English and Korean.
- [ ] **Step 3:** Run `grep -rn "flutter\|swift/\|UMMInstall" --include='*.md' --include='*.yml' --include='*.sh' . | grep -v docs/superpowers`. Expected: no stale hits.
- [ ] **Step 4:** Run `cd core && dart test && cd ../cli && dart test && node --test ../report-worker/`. Expected: all PASS.
- [ ] **Step 5:** Commit: "Remove the Swift and Flutter apps; document Celestine Client".

### Task 14: Rename the command to `cmm`; add `cmmgui` (runs right after Task 4)

The owner asked on 2026-12-10, after Task 4, to rename the command. The spec's "Rename" section has the rules. This task makes the CLI, scripts, CI and READMEs match; later tasks then build on `cmm`.

**Files:**
- Modify:
  - `cli/bin/amm.dart`: invoked-name dispatch (`cmmtui` and `cmmgui`) and the one-time move
  - `cli/lib/src/cli.dart`: usage text
  - every user-facing `amm` string in `cli/lib`
  - `cli/lib/src/tui.dart`
  - `cli/lib/src/update_command.dart`: the `CMM_NO_AUTO_UPDATE` env var, which also accepts `AMM_NO_AUTO_UPDATE`
  - `cli/install.sh` and `cli/uninstall.sh`
  - `.github/scripts/test_scripts.sh`
  - `.github/workflows/release-gui.yml`: only where it runs the binary by name. The asset names stay.
  - `release.sh`: the notes text
  - `README.md`, `README.kr.md`, `INFO.md` and `INFO.kr.md`: command examples, plus a short note on `cmmgui` and `cmmtui`
- Create: `cli/lib/src/gui_launch.dart`, which opens the app
- Test:
  - `cli/test/gui_launch_test.dart` and `cli/test/rename_test.dart`
  - the existing CLI tests whose expected text says `amm`

**Interfaces:**
- Produces:
  - `Future<int> launchGui(Ctx c, {ProcessRunner? run})`
    - macOS: `open -b com.sbrothers.adofaiModInstaller`
    - Linux: reuse the menu-entry `Path=` lookup in `update_command.dart`, then start `<Path>/adofai_mod_installer` detached
    - Not installed: print one line with `https://github.com/PrismMods/CelestineClient/releases/latest` and return 1
  - `MoveResult? moveFromAmm(String exePath)`
    - Runs only when `basename(exePath) == 'amm'`. Then it renames the file to `cmm` in the same folder.
    - It deletes an `ammtui` link there, and creates `cmmtui` and `cmmgui` symlinks to `cmm`.
    - It returns what it did, or null when there was nothing to do.
    - It never runs under `dart run`; that guard already exists in update_command.dart.
    - It never runs for `final backend`; that guard keeps stdout clean.
- Invoked-name dispatch, by `basenameWithoutExtension(Platform.executable)`:
  - `cmmtui` → TUI. `ammtui` is also accepted until the move.
  - `cmmgui` → `launchGui`.
  - Anything else → the CLI.

- [ ] **Step 1: Write failing tests.**
  - `moveFromAmm renames amm to final and links cmmtui and cmmgui`, using a temp folder holding a file `amm` and a link `ammtui`.
  - `moveFromAmm does nothing for a file named cmm`.
  - `launchGui reports where to download when the app is missing`.
  - `usage says cmm, not amm`: the help text has no `amm ` command examples.
  - Update the existing tests' expected strings from `amm …` to `cmm …`.
- [ ] **Step 2:** Run `cd cli && dart test`. Expected: FAIL on the new tests.
- [ ] **Step 3: Implement.**
  - `install.sh`:
    - downloads `amm-$os-$arch` (unchanged) and saves it as `cmm`
    - `ln -sf final cmmtui` and `ln -sf final cmmgui`
    - removes any old `amm` and `ammtui` in that folder
    - prints `Installed final to $dir`
  - `uninstall.sh` removes `cmm`, `cmmtui`, `cmmgui`, `amm` and `ammtui`. It still keeps or removes `~/.config/amm` as before.
  - `test_scripts.sh` expects the new names. The asset-name checks stay `amm-*`.
- [ ] **Step 4:** Run `cd cli && dart test && dart analyze && bash ../.github/scripts/test_scripts.sh`. Expected: all PASS.
- [ ] **Step 5:** Commit: "Rename the command to cmm; add cmmgui".
