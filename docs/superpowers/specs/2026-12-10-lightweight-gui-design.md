# Celestine Client: lightweight GUI

Date: 2026-12-10 · Status: draft, waiting for approval

## Why

The Flutter GUI is 42MB on macOS (30MB Flutter engine, 12MB compiled app) and
ships as a 17MB zip. That's too much for an installer, and its stock Material
look reads as generic. The owner wants a small app with a deliberate look, and a
Report button so players can send their logs and setup to the owner, who reviews
them and ships fixes.

## Goals

- Everything the current GUI does (see "Current GUI inventory"), plus screens for
  the core features on the `neoumm-borrowed-features` branch: undo history,
  failed-mods report, queued changes with "Apply changes now", migration preview,
  TUF as a mod source, modlist.org branches and betas, and download checksums.
- Small: about 8MB on Linux, and about 16.5MB for the universal macOS app.
  Never more than 18MB, against 42MB today.
- The approved look: late-2010s flat, mockup C in dark mode (details below).
- A Report button that sends logs and setup details to a private Discord channel.
- Rename the app to **Celestine Client** ("Celestine Client Is Not A mod Loader"), the owner's
  choice. "ADOFAI Mod Manager" was dropped because KGH1113's competing app
  already uses it.
- Remove the legacy Swift app.
- A new app icon, designed after this doc is approved and matched to the look
  (separate step, below).

## Non-goals

- A Windows build.
- Profiles, and the NeoUMM loader (`--neo`): both deferred by the feature map.
- Changes to the CLI or TUI beyond the backend mode the GUI needs.
- Moving any logic out of Dart `core/`.

## Anti-goals (failure even if it works)

- Rounded, glassy or gradient styling, or animation for decoration.
- A UI framework or CSS library: no React, no Tailwind, no component kits.
- The Discord webhook secret shipped inside the app.
- Logs sent without the player seeing exactly what goes.
- Business logic in the shells or the web UI. They display and relay; `core/`
  decides.

## Constraints

- macOS 12+ (arm64 and x64), and Linux x64 with GTK 3 and WebKitGTK 4.1
  (`libwebkit2gtk-4.1`, present on most desktops; the Flutter build already
  needs GTK 3).
- Build on `neoumm-borrowed-features`, which must be merged into `v2` first.
  Local `v2` is also 8 commits behind `origin/v2`; the feature branch already
  contains them.
- UMMInstall is public domain and NeoUMM is AGPL-3.0, so reimplement and never
  copy code.
- Old installs must still be able to update into the new app (see "Release and
  update").

## Approaches

| | Approach | Size | Trade-off |
|---|---|---|---|
| **Chosen** | Thin native window (Swift on macOS, C + GTK on Linux) hosting the system web view; hand-written HTML/CSS/JS UI; `amm` behind it over a pipe | ~8MB | Two tiny shells to maintain; Linux needs WebKitGTK |
| | Tauri (Rust + system web view) with `amm` as a sidecar | 10–12MB | Adds Rust to a Dart repo; duplicates the existing updater and packaging |
| | Full native UI per platform (SwiftUI, GTK) driving `amm` | ~8MB | Two full UIs; both toolkits now default to round, glassy styling that fights the look |
| Dropped | Keep Flutter, trim it | ≥35MB | The engine alone breaks the size goal |

The owner picked the first: smallest, one UI, reuses `core/` as is, and CSS
can match the mockups exactly.

## Architecture

```
┌──────────── native shell (window owner) ────────────┐
│  macOS: Swift + AppKit + WKWebView                  │
│  Linux: C + GTK 3 + WebKitGTK                       │
│                                                     │
│   web view (index.html, app.css, app.js)            │
│      │  postMessage            ▲  receive(json)     │
│      ▼                         │                    │
│   relay ──── stdin (JSON lines) ──▶ amm backend     │
│         ◀─── stdout (JSON lines) ──  (child process)│
└─────────────────────────────────────────────────────┘
```

- The shell owns the window and the main thread. It starts `amm` in a backend
  mode as a child process and relays messages both ways without reading them:
  - JS to native: `WKScriptMessageHandler` on macOS, `WebKitUserContentManager`
    script messages on Linux.
  - Native to JS: evaluate `window.amm.receive(msg)`.
- A pipe rather than a localhost HTTP server: no open port and no token handling.
- Backend mode is a new `amm` subcommand. It takes requests (status, catalog,
  search, install, update, remove, turn on/off, loader install, reinstall,
  uninstall or switch, history, revert, pending, apply now, failed mods, report
  preview, report send, self-update check) and emits events (progress, state
  changes, errors). It calls the same `core/` functions the CLI uses.
- Messages carry a protocol version, so the UI and `amm` can detect a mismatch
  after a partial update.
- The web UI is one `index.html`, one CSS file and one JS file, with no
  framework and no build step. It's bundled in the `.app`'s Resources on macOS
  and next to the binary on Linux.
- The shells stay small: roughly 150–250 lines each. If a shell grows logic,
  that logic belongs in `amm`.

## Look (approved)

Mockup: `.superpowers/brainstorm/59491-1796863352/content/visual-style-v3.html`
(option C, dark, tab rail 1).

- **Shape:** 0px corners everywhere, hairline 1px borders, no shadows inside
  the window, no gradients, no animation or transitions. Progress bars move
  because they carry information. The one round shape is the Installed
  tab's on/off circle (owner, 2026-12-10).
- **Theme:** follows the system's light or dark setting (the owner chose dark;
  supporting light too was my call).

  | Token | Dark | Light |
  |---|---|---|
  | background | `#1c1c1c` | `#fafafa` |
  | panel | `#252525` | `#ffffff` |
  | line | `#383838` | `#e0e0e0` |
  | text | `#e6e6e6` | `#1f1f1f` |
  | dim text | `#9a9a9a` | `#767676` |
  | accent (only accent) | `#4a8cf0` | `#2f6fe2` |
  | destructive / failure | `#e8543a` | `#e2492f` |
  | ok | `#5fb36a` | `#2e8b3d` |

- **Type:** the system UI font (`-apple-system` on macOS, `system-ui` on
  Linux). Body 12px.
  - The title reads "Celestine Client" at 20px, weight 300, followed by "for ADOFAI" in
    dim text (my call; the mockups showed the old name).
  - Tab rail: 13px, sentence case, weight 400. The active tab is weight 500
    with a 2px accent underline.
  - Section headings ("Installed · 6", "Recent changes"): sentence case, body
    size, weight 600, dim text. No all caps and no letter-spacing (owner,
    2026-12-10).
- **Frame:**
  - Top bar: title, the Browse / Installed / Loader tabs, and Report at the
    right.
  - Body.
  - A footer status line: catalog freshness and sources, app version, and
    game-running state.
  - No colored strip at the top.
- **Rows:** flat panels separated by hairlines. The selected row gets a 3px
  accent left edge. Primary actions are filled accent buttons, others are
  outlined.

## Screens

### Browse
- **Status line:** "<loader> on ADOFAI <v2|v3> · N installed · N updates", with
  the update count in the accent color.
- **Search box.**
- **Mods for another loader stay listed** (owner, 2026-12-10). Only the game
  build filter hides mods. A mod the current loader can't take (JALib off
  MelonLoader on macOS, or modlist.org files for MelonLoader only on UMM)
  asks on Install: "<Mod> needs MelonLoader. Switch from Unity Mod Manager to
  MelonLoader, then install <Mod>?" (Switch and install / Cancel). Confirming
  runs the Loader tab's own switch (preview, then progress), and the install
  starts once the switch succeeds. Where switching can't help (JALib on
  Linux), the row says "Needs MelonLoader on macOS" instead of Install.
- **TUF (tuforums.com) is a full provider** (owner, 2026-12-10):
  - It adds the mods the other two don't list, and is recorded as a source
    of those they do (matched by slug or name), so a mod shows every
    catalog that lists it. Its tags become categories when modlist.org gives
    none.
  - At install, a TUF mod takes its latest release's link for this platform
    (`platformDownloadUrls`) when there is one, and a GitHub release page
    becomes that release's .zip (the one naming this platform, else the
    first).
- **Mod rows:** name, version, "by <author> · N downloads · Needs X", and an
  action (Install, Update, or Installed in green). For a modlist.org mod an
  organization published, the author is the organization (owner,
  2026-12-10). Beta and branch builds
  from modlist.org are selectable on the row.
- **Mod card** (owner, 2026-12-10): a click on a row (not its buttons) opens a
  floating card under it, or above it when it would run off the bottom: name
  and version, the full summary, author, downloads, categories, needs, every
  catalog that lists it ("mods.json · modlist.org · TUF"), and the project
  and TUF pages when there are some. Flat like the rows (panel colour, 1px
  line, no shadow). Escape, a click outside, or the same row again closes it;
  one at a time. On Installed, a click on a mod's name opens its card.

### Installed
- **Failed-mods alert:** shown only when the last launch's loader log reports
  failures. It names each failed mod with a one-line reason and "Turn off
  <mod>", one line per mod; "Show log" sits once, beside the first line's
  Turn off (owner, 2026-12-10).
- **Installed list:** on/off circle, name, version (or "old → new" when an
  update exists), Update, and Remove. An off mod shows its version too, with
  no "off" label: the circle says it (owner, 2026-12-10).
  - The circle (about 12px) is an indicator: filled accent when on, a dim
    ring when off. The row is the switch: a click anywhere but its buttons
    and links, or Space/Enter on the focused row, turns the mod on or off
    (owner, 2026-12-10).
  - **On/off is built on the existing archive** (my call). Off means
    `ModOps.remove(keep: true)` / `ModStore.archive`: "moves the mod into the
    archive so it stops loading but can be restored". On means
    `ModOps.restore`. No new core mechanism.
  - Off mods stay in the list, toggled off, instead of in a separate "Archived"
    view. They aren't upgraded while off.
  - "Turn off <mod>" in the failed-mods alert does the same thing.
  - The builder confirms that archive and restore go through the undo journal
    and the pending queue like other changes, and adds them where they don't.
  - Remove asks Cancel or Delete permanently, since turning a mod off already
    covers "keep data".
  - **No checksum mark** (my call). Core only records each download's sha256
    and doesn't check it against a published value, so a tick would overstate
    it. The recorded hash goes in the report.
- **Recent changes:** the undo history, newest first, each with Undo. Up to 50
  entries are kept.

### Loader
- **Current loader box:**
  - The loader's name.
  - Its status, reading "operational" when healthy (never "working"). No
    detail line under it (owner, 2026-12-10).
  - Reinstall and Uninstall buttons.
- **Game box:** version (v2 Unity 2022, or v3 Unity 6), folder, and mod count.
- **Switch loader:** one button per available method, matching
  `--ml / --native / --rosetta / --umm` on this OS and architecture. Pressing
  one opens the migration preview: every step with its reason, then Confirm or
  Cancel. Do **not** add a "Shows each step before it changes anything" line
  anywhere.

### Game running
- While the game runs, the footer reads "Game is running · changes will apply
  when it closes", and mod changes queue instead of applying.
- An **Apply changes now** button sits in the footer. It asks for confirmation:
  "ADOFAI will close, your changes will be applied, and it will start again."
  On confirm it calls core's apply-with-restart (`PendingQueue.applyWithRestart`
  / `amm pending apply --restart`).

### Report
- The **Report** button opens a dialog:
  - A preview of everything that will be sent, in collapsible sections, after
    redaction.
  - A "What went wrong?" box.
  - An optional "Discord name, so I can reply" field.
  - Send.
- **Success:** shows a short report ID with a Copy button.
- **Failure:** offline, too large or rate-limited. Says so plainly and offers
  "Save report as file" so it can be sent by hand.

### Carried over from the Flutter GUI

Everything below exists today in `gui/lib` and must survive, placed in the new
frame. "My call" marks a placement or simplification I chose that the owner
hasn't reviewed.

- **App update check at start.**
  - Today it's a blocking "Update available" screen with Skip and Update Now.
  - It becomes a footer notice, "Version X is available · Update", that doesn't
    block the app (my call).
  - The update itself goes through the same code `amm update` uses, so there's
    one updater. `gui/lib/src/updater.dart` goes away.
- **First run, no loader installed.**
  - The app opens on the Loader tab, which shows today's confirmation text for
    this machine (game v2, Linux, Apple Silicon or Intel) and the install
    choices:
    - Proceed on v2
    - UMM or MelonLoader on v3, with UMM labelled "Native UMM" on Apple Silicon
    - MelonLoader only where UMM can't install
  - The method mapping stays `guiMethod`'s: MelonLoader is `ml`; UMM is
    `rosetta` on v2 or Intel, `native` otherwise.
- **Missing arm64 slice** (Apple Silicon, v3, no loader, `hasArm64Slice()`
  false).
  - Today it's a full screen. It becomes an alert on the Loader tab with
    "Verify in Steam" (opens `steam://validate/977950`) and "Check again".
- **Loader install, uninstall and migration progress.**
  - Today it's a log list with ok, error, info and detail lines. It becomes a
    panel on the Loader tab with the same lines and colors, and a Done button.
  - Done stays disabled until the script exits. Today "Go Back" can be clicked
    mid-run; that's a bug not to copy.
  - Script output keeps its `info:/ok:/error:/detail:/subtitle:` protocol
    (`ScriptRunner`).
- **Steam launch options outcome.**
  - Keep the log lines: "set", "set them manually", "Fully quit and reopen
    Steam".
  - Uninstalling MelonLoader still clears them.
- **UMM to MelonLoader migration.**
  - The migration preview includes today's "Found N UMM mods in Mods/" choice
    (Move to UMMMods/ or Keep in Mods/) as a step with both options.
  - Uninstall gets a confirmation step; today it has none.
- **Mods, from today's three tabs** (Browse, Installed, Updates):
  - Updates merges into Installed: update badges plus an **Update all** button
    (my call).
  - Search matches name, slug, author and summary.
  - Category filter is a row of flat chips.
  - Rows show author, "Needs X" dependencies and download count.
  - Logos and the grid/list toggle are dropped. Rows only, to match the mockup
    and avoid loading images (my call).
  - Catalog warnings show as lines. A failed catalog shows "Couldn't load the mod
    list" with Retry.
  - Remove asks Cancel or Delete permanently, and the delete takes a second
    click.
  - Today's "Keep data" and the **Archived (n)** view (Restore, Delete
    permanently) become the on/off toggle on Installed.
  - Mod errors show as a dismissible line.
  - One mod job at a time. Progress goes in the row: core's `onProgress`
    callback, which the Flutter GUI never wired up.
- **Language.**
  - English and Korean, with the "EN / KR" switch kept in the top bar.
  - The choice is saved, and the first run follows the system locale (my
    call; today it isn't saved).
  - UI strings live in one table in the web UI.
  - Today the GUI writes its own progress lines in both languages, e.g. "Steam
    launch options set." / "Steam 실행 옵션을 설정했습니다.". Those must stay
    bilingual (my call; Korean players shouldn't lose them).
    - The backend sends those lines as a message key with parameters, which the
      web UI translates.
    - Raw script output, core exception text and catalog warnings stay
      English, as today.
    - The CLI keeps printing English.
  - Korean font fallback on Linux: Noto Sans CJK KR, Noto Sans KR, NanumGothic.
- **Window.**
  - Minimum 800×600, as today.
  - The app quits when its window closes.
  - On Linux, the `.desktop` entry is rewritten on every launch (today
    `writeDesktopEntry`), now with `Name=Celestine Client` and
    `Comment=ADOFAI mod manager`.
- **Known gap, not in scope:** on Linux the game version is never detected, so
  Browse isn't filtered by game build (`detectGameVersion` is macOS-only;
  `detectGameMajor` exists but is unused).

## Report flow

- **Collected:**
  - app and `amm` version
  - OS name, version and architecture
  - ADOFAI version and folder
  - loader and its version
  - the Steam launch options for ADOFAI
  - installed mods with versions, on/off state and recorded sha256
  - pending changes
  - the last 10 history entries
  - the latest loader log (MelonLoader `Latest.log` or the UMM log)
  - the last 2,000 lines of `Player.log`
- **Redaction**, before the preview and the send:
  - the home folder becomes `~`
  - the username becomes `<user>`
  - Steam account IDs in paths become `<steamid>`
- **Transport:** an HTTPS POST to the report Worker, carrying JSON metadata and
  gzipped logs. Capped at 5MB compressed, which stays under Discord's 10MB
  attachment limit for regular servers. The URL is a constant in `core/`.
- **Worker** (Cloudflare, new `report-worker/` folder in this repo, deployed
  with wrangler):
  1. Checks the shape and size of each report.
  2. Rate-limits per IP with Cloudflare's Rate Limiting binding, which only
     counts over 10- or 60-second windows. Start at 2 per 60 seconds; nothing
     is stored (my call).
  3. Makes a short report ID.
  4. Posts to the owner's private Discord channel through a webhook: a summary
     embed (OS, game version, loader, mod count, the player's note and Discord
     name) with the logs attached as a file.
  5. Returns the ID.
  - The webhook URL is a Worker secret. The Worker stores nothing; Discord is
    the archive.
- **CLI:** `amm report` runs the same flow, with a terminal preview and
  confirmation.
- **Deploying:** the owner deploys the Worker from their own Cloudflare account
  before the first release that has Report:
  - `wrangler deploy`, on its `workers.dev` address.
  - `wrangler secret put` for the webhook.
  - That address becomes the constant in `core/`.
  - The builder prepares the Worker and the steps; the owner runs the two
    commands.

## Rename

- The **display name** becomes Celestine Client everywhere a person sees it. The
  `.app` in the zip is `Celestine Client.app`, and README/INFO explain the name once.
  This covers:
  - window title
  - `CFBundleName`
  - the Linux `.desktop` `Name=`
  - README / INFO (EN and KR)
- The **identifiers** stay as they are, because installed copies find and
  update the app through them:
  - bundle id `com.sbrothers.adofaiModInstaller`
  - Linux app id `com.sbrothers.adofai_mod_installer`
  - the Linux executable name `adofai_mod_installer`
  - asset names `Installer-macos.zip` and `Installer-linux.tar.gz`, plus the
    `adofai-mod-installer/` tarball folder

  Renaming them is possible later behind a transition release; nothing gains
  from it now.
- **The command is `cmm`** (owner's request, 2026-12-10). It replaces `amm`.
  - `cmm`: the CLI. Every usage line, message, script and doc says
    `cmm`.
  - `cmmtui`: the terminal UI, a symlink to `cmm`. It was `ammtui`.
  - `cmmgui`: opens the Celestine Client app, also a symlink to `cmm`. On macOS it
    runs `open -b com.sbrothers.adofaiModInstaller`. On Linux it runs the
    launcher found through the menu entry's `Path=`. If the app isn't
    installed, it prints where to download it.
  - **Old installs move over once.** When the binary runs as a file named
    `amm`, it:
    - renames itself to `cmm`
    - replaces `ammtui` with `cmmtui` and `cmmgui`
    - prints one line saying `amm` is now `cmm`

    No `amm` alias is kept. 2.1.x copies update themselves by writing the
    new binary over `amm`, so the next run completes the move.
  - **These names stay**, because installed copies or user data depend on
    them:
    - the release assets `amm-<os>-<arch>`, which 2.1.x `amm update`
      downloads by name
    - the settings folder `~/.config/amm`
    - the `.amm/` state folder in the game
    - the package name `amm_core`
  - `CMM_NO_AUTO_UPDATE=1` turns off auto-update. The old
    `AMM_NO_AUTO_UPDATE` still works.
  - **The bundled backend is `cmm` too.** On macOS it lives at
    `Celestine Client.app/Contents/Helpers/cmm-arm64` and `cmm-x86_64` (two thin
    binaries; `lipo` breaks a Dart exe's appended snapshot), not in
    `Contents/MacOS`: APFS is case-insensitive by default, so `cmm` would
    collide with the shell binary `Contents/MacOS/Celestine Client`. The shell picks
    one per slice at compile time.

## Repository rename (done 2026-12-10)

- The GitHub repo is now **`PrismMods/CelestineClient`** (it was `sbrothers7/UMMInstall`),
  renamed at the owner's request. The local `origin` points at the new URL.
- Old URLs still work. Checked after the rename:
  - `raw.githubusercontent.com/sbrothers7/UMMInstall/...` returns 200.
  - `api.github.com/repos/sbrothers7/UMMInstall/...` returns 301, which Dart's
    HTTP client follows for GET.
  - `github.com/.../releases/latest/download/...` returns 301 to the new name.

  So 2.1.x installs keep downloading scripts, `mods.json` and updates.
- **Never create a new repo named `UMMInstall`** on this account: that breaks
  every redirect.
- The build switches hard-coded `sbrothers7/UMMInstall` to `PrismMods/CelestineClient`
  in:
  - `core/lib/src/install/install_scripts.dart`, `mod_registry.dart`,
    `release.dart`, and their tests
  - `cli/install.sh`
  - `release.sh`
  - `README.md`, `README.kr.md`

  Leave the old docs under `docs/superpowers/` alone. The README title becomes
  Celestine Client.

## Branches and history (done 2026-12-10)

- **v3** is GitHub's default branch, created from v2. Celestine Client is version 3.0.0,
  developed toward v3, with releases tagged `v3.*`.
- **v2 and main stay**, because installed copies read from them by name:
  - 2.1.x reads install scripts and `mods.json` from `/v2/`.
  - Pre-2.1.0 copies and the Swift app read from `main`.
  - Once the build lands, both become mirrors of v3. On every push to v3, CI
    pushes the same commit to v2 and main, and the mods bot commits to v3 and
    pushes to all three.
  - Until then, the bot keeps committing `mods.json` to v2 and main only, so
    merge those commits into v3 before switching the mirror.
- **v2 and main were rewritten** to drop every `Co-Authored-By: Claude`
  trailer, then force-pushed, at the owner's request.
  - 53 commits changed. Files, authors and dates are unchanged.
  - A backup bundle of the old history is at
    `~/Coding/Celestine Client-v2-before-rewrite.bundle`.
  - Tags still point at the old commits; they were not rewritten.
  - No future commit carries Claude attribution.

## Release and update

How installed copies update today, and what the new bundle must satisfy:

- **Flutter GUI's own updater (2.1.x).**
  - It picks the release asset ending in `-macos.zip` or `-linux.tar.gz`.
  - On macOS it moves the first `*.app` in the zip over the old app's path.
  - On Linux it looks for the folder containing `adofai_mod_installer`, runs
    `cp -af NEW/. APP/` over the old folder, then relaunches
    `adofai_mod_installer`.
  - So the new Linux tarball's top folder must contain an executable named
    `adofai_mod_installer`: the new GTK shell, under that name.
  - On Linux the old Flutter `lib/` and `data/` stay behind after that copy.
    The new app removes them on first launch (only those two folders, and only
    when the `flutter_assets` marker shows they're Flutter's).
- **`amm update`** (any version) finds the GUI by:
  - the bundle id on macOS;
  - on Linux, the `.desktop` file's `Path=`, which must contain
    `adofai_mod_installer`.

  It reads the GUI version from:
  - `CFBundleShortVersionString` on macOS;
  - `data/flutter_assets/version.json` on Linux.

  It refuses to swap a Linux folder holding anything except
  `{adofai_mod_installer, lib, data, icon.png}`.
  - The new bundle keeps `data/flutter_assets/version.json` as a version stub,
    so old and new `amm` read it the same way.
  - New `amm` widens the Linux allow-list to the new layout.
  - Old `amm` only ever swaps the old Flutter folder, which passes.
- **Bundled `amm`:**
  - The app carries its own `amm` as the backend, updated with the app.
  - Backend mode must never auto-update itself mid-session (the daily
    auto-update in `cli/lib/src/update_command.dart`). The app asks it to check
    and update explicitly.
  - The user's separately installed CLI (`~/.local/bin/amm`) is untouched.
- **macOS architectures:**
  - Today one `Installer-macos.zip` serves both Apple Silicon and Intel, and
    old clients only look for that one name.
  - The Swift shell builds universal for almost nothing.
  - `amm` is per-architecture (`dart compile exe`). In v2.1.2,
    `amm-darwin-arm64` is 7.75MB and `amm-darwin-x64` is 8.10MB, so joining
    them side by side (not `lipo`) gives about 15.9MB, and the app about 16.5MB.
  - **Decided (owner): one universal app.** The Swift shell is built for both
    architectures, and both thin `amm` builds ship side by side. It ships as the one
    `Installer-macos.zip`, so nothing changes for old clients.
  - Per-architecture zips at about 8.5MB each were considered and dropped:
    they'd need a universal transition zip as well.
- **CI** (`.github/workflows/release-gui.yml`):
  - Drop Flutter.
  - Build the Swift shell with `swiftc` on macOS, and the C shell with
    `gcc $(pkg-config --cflags --libs gtk+-3.0 webkit2gtk-4.1)` on Ubuntu.
  - Compile `amm`, assemble the bundles, and keep the asset names.
  - Keep the `appVersion` tag check.
  - `ci.yml`'s `gui` job switches from `flutter analyze` to building both shells
    and a headless launch smoke test.
- **Linux without WebKitGTK 4.1.**
  - Old Flutter copies and `amm`'s daily auto-update move Linux installs onto
    the new app without asking. A machine without `libwebkit2gtk-4.1` must not
    be left with an app that won't start.
  - So `adofai_mod_installer` is a small GTK-only launcher (my call). It
    `dlopen`s `libwebkit2gtk-4.1.so.0`:
    - If found, it `exec`s the real window binary next to it.
    - If missing, it shows a GTK dialog naming the package to install (apt,
      dnf and pacman names) and exits.
  - GTK 3 is already required today, so this adds no new requirement.
  - New `amm update` also checks for the library before swapping the Linux GUI,
    and says why when it skips.
- **Versioning and `release.sh`.**
  - `release.sh` stays. On `origin/v2` it's the real release tool: it sets
    `appVersion`, commits, creates the draft release and pushes the tag that
    starts `release-gui.yml`.
  - Its `gui/pubspec.yaml` bump goes away.
  - `appVersion` in `core/lib/src/version.dart` becomes the single source. CI
    writes it into the macOS `Info.plist` (`CFBundleShortVersionString`) and
    into the Linux `data/flutter_assets/version.json` stub.
- **Signing:** ad-hoc, as today. No notarization, no sandbox. The quarantine
  removal in the update path stays.
- **Minimum OS:** macOS 12, the current deployment target. README says 13+;
  align README to 12. Linux x64 with GTK 3 and WebKitGTK 4.1.

## Removals

- **Swift app:**
  - `swift/`: 19 tracked files, plus the untracked zip and `.app` on disk.
  - Swift ignore lines in `.gitignore` and `gui/.gitignore`.
  - `INFO.md` / `INFO.kr.md` lines 28–38 (build from source) and line 50 (the
    Homebrew password dialog and sudoers, which only the Swift app did).
  - `README*.md` "native macOS installer" wording and the Homebrew password
    note.
  - The comment in `mirror-main.yml`.
- **`gui/` (Flutter):** removed in the same release that ships the new app,
  including the unused `installingBrew` phase and the template leftovers
  (`gui/windows/`, `.idea`, `.iml`).
- **Comments** saying "ported from Swift" in `core/` can stay.

## Icon (next step, separate)

After approval, design a new icon in the same flat style: no gradient, and a
1024px source replacing `icon.png`. Every target regenerates from that one file.

## Left to the builder

- The message schema and the backend subcommand's name.
- File layout of the shells and web assets.
- How the shells find `amm` and the web assets inside the bundle.
- Worker code structure.
- How the shells are tested. `core/` and the backend mode are tested in Dart,
  as the CLI is today; the shells get a launch smoke test.
