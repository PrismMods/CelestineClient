# Playtime per instance

Date: 2026-12-24. Repo: CelestineClient (macOS and Linux app, `cmm backend`). Size: small.
Approved in conversation on 2026-12-24. Read by the Stats mod (`../Stats`), page "Playtime".

## Why

Steam keeps one playtime for the game, whichever instance ran, and none at all for sessions started with Steam closed.
The user wants playtime by instance, and through it a more accurate overall playtime.

## Goals

- Every instance card shows its playtime and when it was last played.
- The Instances tab shows an overall total: Steam's own number plus what was played with Steam closed.
- Recording works with any loader the current app set up, or none if Steam starts the game through the app's script, with Celestine Client closed, and survives a crash of the game.

## Non-goals

- Splitting the hours from before this feature: Steam has no record of which instance they belong to.
- Windows (install scripts only there).
- Sessions started with Celestine's own `Play without Steam.command`: it does not go through this app's launch script.

## Anti-goals

- Recording must never stop or delay a launch. Every step of it may fail silently.
- Steam's files are only read.

## Approaches

- **A. The launch script records (picked).** `.celestine-launch.sh` starts every Steam launch the app has set up and already knows
  the active instance. A small watcher beside the game covers closed-app and no-loader sessions.
- B. The app polls while it is open: misses every session with the app closed.
- C. A mod records: misses unmodded sessions and 1.x instances.

## Design

### Session files

Folder `<game>/.celestine-playtime/`. It is not in `InstanceProfiles.paths` and no version swap moves it, so all
instances share it. One file per session: `<key>.<steam|direct>.<start, unix seconds>.<pid>`.

- `key` is `steam` for Steam's own build, else the instance's build id.
- The watcher appends one byte every 5 seconds while the game process lives. Played time = bytes x 5 s. Wall time is
  not used: a Mac that sleeps with the game open would count the whole night.
- Last played = the file's modification time.

### Watcher

`SteamConfig.writeHub` adds, before its final `exec`, a background subshell that loops while `kill -0 $$` succeeds. The
script's pid stays the game's because every step after it replaces the process: checked in Celestine's `run.sh`,
MelonLoader's helper and `CamDisplayLaunch` (`POSIX_SPAWN_SETEXEC`). On Linux
the script becomes Steam's `reaper`, which waits for its children, so the watcher is started from a subshell that ends
at once and is nobody's child: otherwise the two would wait for each other and Steam would show the game as running.

Not recorded: launches that do not go through the script, which are Steam's own copy without launch options and loaders
installed before 3.0.0.0 whose launch options still name `run.sh`. That time shows as "before tracking".

A session is over when its process is gone and its file has not grown for three ticks: Steam from Flatpak has process
ids of its own, so its running game is not among the ones the app sees.

A script written by an older version of this app has no watcher, and only a switch of instance or loader rewrites it:
the app adds the watcher to such a script when it starts (`SteamConfig.refreshHub`).

The key is worked out when the script runs, not when it is written: Steam can replace a swapped build without the
script changing. It uses the test the script already has (state.json is there and Steam's build id is the one the swap
was made on).

`GameProcess.launchDirect` starts the same watcher, detached, on the game's pid once it appears (it gives up after
60 s).

The final `exec` line keeps its exact form: `resolveHub` parses it.

### Reading

New `core/lib/src/playtime.dart`:

- `Playtime.read(game)`: per key, the seconds played and the last-played time, plus the seconds from `direct` sessions.
- Finished sessions are folded into `totals.json` in the same folder (written to a temp file, then renamed; the session
  files are deleted only after that), so the folder stays small. A session still running is never folded.
- Steam's number: `Playtime` (minutes) under Software/Valve/Steam/apps/977950 in `localconfig.vdf`, through the existing
  block finder in `steam_config.dart`. With several accounts, the one with the newest `LastPlayed`.
- Overall = max(Steam + direct, sum of all keys). Untracked = overall - sum of all keys.

Updating an instance to a newer build (`replaces`) renames its key, as `InstanceProfiles.rename` does for profiles.
Removing an instance keeps its key in `totals.json`, so its time stays in the overall total.

### Showing

- `gameVersions` (queries.dart) gains `playtime`: overall, untracked, and `{key: {seconds, last}}`.
- Card: "9 h 40 m · played today" under the loader line; nothing when the instance has no recorded time.
- Tab heading: "1,829 h total · 1,817 h before tracking".
- Every string in English and Korean in `app/web/strings.js`; `mock.js` gets sample values.

## Checks

- Core tests: reading, folding (including a running session and an interrupted fold), the key rename, Steam's number
  with none, one and two accounts.
- A test that runs the generated script against a stand-in game that exits after a few ticks (the tick length is a
  parameter of the script writer).
- `resolveHub` still reads the new script.
- One real launch of the Steam instance and one of a downloaded instance.
