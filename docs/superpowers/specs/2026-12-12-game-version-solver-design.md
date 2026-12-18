# Game-version solver and update dots

Status: design, waiting for the owner's approval.

## Intent

A player whose mod doesn't fit their game should be told which game version the mod was made for, rather than just "made
for a different game version". Course Mod is the motivating case. On the installed alpha game it fails because
`scrMarginTracker.progressiveXAcc` is missing, and nothing tells the player whether to update the game, roll it back, or
wait for the mod.

The owner's idea: scrape the list of the game's methods (and other members) for every game version, then compare each
mod against those lists. The newest game version where everything the mod uses exists is the recommended one.

This also builds the update dots planned in `Celestine/docs/superpowers/specs/2026-12-11-update-dot-client-link.md`,
because they ride on the same link from Celestine Client to Celestine.

## Goals

- **A game API index.** For every game version, the members of the game's own code. It is stored once per member with
  the versions the member exists in, built from past versions downloaded from Steam once, and extended when a new game
  version ships.
- **A compatibility check per mod release.** It lists the game members the mod uses and reports the game versions where
  all of them exist, plus a recommended version.
- **Celestine Client shows it.** "Recommended game: X" on each mod in mods.json, and a warning when the installed game is outside
  the mod's range.
- **Celestine shows it.** Celestine's game-version problem row names the recommended version. Mods with an update get
  the blue dot. Celestine stays offline.

## Non-goals (for now)

- Changing the player's game version or downloading game builds for players.
- Picking an older mod release that fits an older game (the reverse direction). The index makes this possible later.
- Mods listed only on modlist.org or TUF. mods.json comes first (14 mods); the others come once the mods.json path
  works.
- Course Mod itself. It is only used for AWC, so it stays out of mods.json (owner). It remains the example of the
  problem; the first version is tested on catalog mods.

## Anti-goals

- Celestine making network requests.
- Storing or redistributing game files. Only member names and signatures go in the index, never the DLLs.
- CI needing the owner's Steam login. Downloading past versions happens on the owner's Mac.
- Shouting "incompatible" from a guess. When the check can't see everything a mod uses, the result says so.

## Approaches

1. **Download past versions once, then keep up (chosen by the owner).** A tool on the owner's Mac uses DepotDownloader,
   with the owner's Steam login typed by the owner, to fetch only the game's code files for each manifest of the game's
   depot (listed on SteamDB). From those it builds the index, which is committed to the Celestine Client repo. New game versions
   are added by running it again. This gives full history and small downloads. It needs the owner's login, and it
   depends on Steam still serving old manifests, which is unverified (see Risks).
2. **Record from now on.** Celestine Client snapshots the installed game's members whenever its version changes. This needs no
   login, but there is no history, so it can't help Course Mod-style mods made for earlier versions.
3. **Infer from dates.** Compare mod release dates against game update dates. Dropped as unreliable.

## How it works

### 1. Game API index (Celestine Client repo, owner-run tool)

- Input: one directory per game version, holding the game's managed DLLs. Each version is labelled with its game version
  string (what `Application.version` reports) and its Steam branch (public, beta, alpha).
  - The game shows "Alpha Build", so beta branches are in scope. A recommended version can be on a beta branch, and the
    output must say which branch.
- Which assemblies are indexed: the game's own (`Assembly-CSharp`, `Assembly-CSharp-firstpass`, and any other non-Unity,
  non-Mono DLL in `Managed/`), plus `UnityEngine*.dll`, because the v2/v3 split is a Unity 2022 → Unity 6 change and
  mods break on Unity API differences too.
- What counts as a member: types, methods (with parameter types, so overloads differ), fields, properties (via their
  accessors) and events, public or not. Mods patch and reflect into private members.
- Output: `game-api.json.gz` in the Celestine Client repo, with:
  - the ordered list of indexed versions (label, branch, depot manifest id, date);
  - for each member signature, the version ranges it exists in.

  Storing ranges keeps the file small when most members never change.
- Mapping a depot manifest to a game version string: the builder works out how (for example the version in
  `globalgamemanagers`, or SteamDB patch notes), and the tool records it.

### 2. Mod check (Celestine Client CI, in the job that bumps mods.json)

- When the daily bump adds or changes a mod release, CI downloads the release asset (it already resolves the URL) and
  scans every DLL in it.
- What "uses" means (best effort, each counted separately):
  - member references into indexed assemblies (calls, field access, type references);
  - Harmony patch targets from attributes (`[HarmonyPatch(typeof(T), "Name")]` and friends);
  - string lookups that name a game member (`AccessTools.Method("T:Name")`, `"T", "Name"` pairs, `nameof`), resolved
    where the strings are constants;
  - lookups the scan can't resolve are counted as "unchecked", not guessed.
- Result per mods.json entry (and per build variant: v2, v3, Melon):

  ```json
  "game": { "range": [["3.0.0", "3.3.2"]], "recommended": "3.3.2", "branch": "public",
            "checked": 412, "unchecked": 3, "missing": [] }
  ```

  - `recommended` is the newest indexed version where every checked member exists, preferring the public branch when it
    ties with a beta.
  - When no version has everything, `missing` lists the members absent from the newest version, and `recommended` is
    null.

### 3. What the recommendation tells a player (owner: a pointer, not just information)

Steam only serves the current build of each branch, so a player can't go back to an old build. The index therefore also
records each branch's current build (the tool refreshes it when run, and CI keeps the last known one).

- The mod fits the installed build: nothing to say.
- The current build of another branch fits: "Switch the game to the alpha branch" (or public, or beta), naming the
  branch and its build.
- No current build of any branch fits: "Made for 3.3.2 r140. Wait for a mod update." Never a switch the player can't
  make.

### 4. Celestine Client app

- The mod card or details shows the mod's recommended build, for example "Recommended game: 3.3.2 r140 (public)".
- When the installed build isn't in the range, the card warns with the pointer from section 3, for example "Doesn't
  fit your game (3.4.0 r150, alpha). Switch the game to the public branch."
- After each catalog check, Celestine Client writes `<game>/celestine/updates.json` (the file from the update-dot plan, extended):

  ```json
  { "checked": "2026-12-12T21:00:00Z",
    "mods": { "XPerfect": { "update": "3.1.0" }, "TUFHelper": { "game": "3.3.2 r140", "branch": "public", "switch": true } } }
  ```

  Keys are mod ids as Celestine reports them in `celestine/load-report.json`. `update` appears only when a newer
  release fits this game and loader. `game` appears only when the installed game is outside the mod's range. `switch` is true when that branch's current
  build fits (say "Switch to …"), false when it doesn't (say "Wait for a mod update").

### 5. Celestine

- `UpdateFile.Read(path)` tolerates a missing or bad file. It is read when the menu first opens and again on mod
  reload, never per frame.
- Blue dot when `update` is set. Hover text: "Update 3.1.0 available in Celestine Client". Red and yellow still win over blue.
- The game-version problem row and its hint use `game` when present: "Made for game 3.3.2 r140" with the hint "Switch
  the game to the public branch" (when `switch`) or "Wait for a mod update". EN/KO/ZH like the rest of the menu.
- Celestine never writes the file.

## Constraints

- Celestine Client's catalog job is Python on ubuntu-latest. The scanner needs a .NET metadata reader (Mono.Cecil or
  System.Reflection.Metadata), so CI installs .NET or uses the preinstalled one. Builder's call.
- The index tool runs on macOS (owner's Mac). DepotDownloader is a separate download the owner installs. The tool
  never stores the Steam login.
- Never NeoUMM code. Don't copy UMM or ML source.

## Risks

- Steam may not serve old manifests, or DepotDownloader may need manifest request codes. The first plan task is a
  spike: fetch one old manifest's `Assembly-CSharp.dll` by hand before anything else is built.
- Reflection by computed strings is invisible to the scan, so the recommendation can be too optimistic. The
  `unchecked` count is shown to keep that honest.
- Some mods check the game version at run time and branch, so they use members from several versions. The scan sees
  the union and can report "no version fits". Showing `missing` makes that visible. A per-mod override in mods.json
  (`"game": {"recommended": "..."}` written by hand) wins over the computed one.

## Left to the builder

The index file layout, member-signature format, manifest-to-version mapping, scanner library, where the scanner code
lives (Celestine Client repo vs a shared tool in Celestine's `tools/`), and the exact UI copy within the lines above.

## Calls made after the builder check (Claude's, for the owner to check)

- **A game version is a build, not a version string.** Several builds share one string: the menu already shows
  "3.4.0 (r150)". The index is keyed by Steam build (depot manifest), labelled with the version string, the release
  number (`Releases.releaseNumber`, as Celestine's menu shows it) and the branch. Results name a build, for example
  "3.4.0 r150 (alpha)".
- **The installed build and branch come from Steam's `appmanifest_977950.acf`** (build id, and the beta key under
  UserConfig). It is read the same way on macOS, Windows and Linux, so Celestine Client's macOS-only `detectGameVersion` isn't
  needed for this.
- **Results are kept per mod release, not only the current one.** CI writes them to a side file next to mods.json
  (`mod-compat.json`, keyed by mod id, build variant and mod version). It scans on each bump, plus a one-time backfill of
  the releases already in mods.json, including untracked entries. Celestine Client and `updates.json` use a result only when the
  installed mod version matches a scanned one; otherwise they say nothing, and Celestine's own "made for a different
  game version" check still applies.
