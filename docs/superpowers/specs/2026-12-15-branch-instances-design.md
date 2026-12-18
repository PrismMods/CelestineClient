# Steam branch builds as instances

Date: 2026-12-15. Repos: CelestineClient (CC, owner of this doc) and Celestine (the loader).

## Why

Many active players are on Steam's alpha or AWC2027 branch and still want the latest public build (and the reverse).
Today Steam's own install is one instance, on whatever branch Steam is set to. The release list hides any build with
the same label as the installed or the public build, so "3.4.0 r150 public" next to "3.4.0 r150 awc2027" is impossible
without switching Steam's branch, which replaces the files and downloads 2.7 GB each way.

## Goals

- Any branch build the account can download is an instance of its own, next to Steam's install: the latest public
  build, beta, older, older-2.9.8, and the private branches the account has (alpha, awc2027).
- Switching between them is an instance switch as today: files swap, Steam stays open (launch hub), no download.
- The running game sees the branch of the files in place, not the account's Steam branch: no "Awc2027 Build" text and
  no alpha-branch splash wait on a public build, and "awc2027" on an AWC build while Steam is on public.
- That works with every loader: Celestine, UMM (incl. NeoUMM), MelonLoader, and no loader.

## Non-goals

- Changing Steam's own branch setting (approach A, not picked).
- Windows and Linux: instances are macOS-only today (manifests are indexed for the macOS depot 977952 only).
- Celestine running on 2.x beyond 2.9.8 and v1: separate work, after this (order: this, then 2.x, then 1.16.0 r88).

## Anti-goals

- CC never hosts game files: every build comes from the player's own Steam (`+download_depot`), as releases do now.
- No password, token or beta code ever passes through CC. A private branch is offered only when Steam's own install
  record already lists its manifests for this account.
- Steam's own install is never edited or replaced by a download: downloads land in `.celestine-instances/<build>`.

## Approaches

- **A. Switch Steam's branch for real** (snapshot each branch's files, rewrite Steam's install record, restart Steam
  hidden). The game sees the real branch with no loader; costs a Steam restart per switch and edits Steam's record.
- **B. Download branch builds like releases; the loader layer reports the instance's branch.** No Steam restart and no
  edit of Steam's record; the branch name has to be faked in the game process. **Picked by the user**, with "let
  Celestine do the work" and "add compat for other loaders".
- C. Let Steam switch, CC keeps the old files: still a full download back unless CC also edits Steam's record (= A).
  Dropped.

## Design

### 1. Which builds are offered (CC core: `game_versions.dart`, `queries.dart` gameVersions)

- Public branches: each branch's current build from `mod-compat.json` (`branches` -> build id -> manifest), as today,
  but no longer hidden when its label equals the installed build's: identity is the build id, not the label.
  Steam's own installed build id is still left out (it is the Steam instance).
- Private branches: from `appmanifest_977950.acf` `PrivateDepots` -> `branches` (name, buildid, description) and
  `PrivateDepots` -> `977952` -> `manifests` -> `<branch>` -> `gid` (the macOS depot manifest). Only branches listed
  there are offered; their build label comes from `mod-compat.json` by build id, else "build <id>".
- The version picker lists branch builds on top ("awc2027 · 3.4.0 r150", "Latest release · 3.4.0 r150"), then releases.
  Picking one reads "Add" and downloads it like a release. The old "Switch branch…" path (Steam Properties steps)
  stays for players who want Steam itself on another branch, moved to a "Change Steam's branch…" button on the Steam
  instance card (builder's call on its exact place).

### 2. What an instance remembers

- `.celestine-instances/<build>/` gains the branch it came from (`branch`: `public`, `beta`, `awc2027`, ...; releases
  downloaded by version are `public`). Stored next to the existing instance data.
- A branch instance whose branch has moved on (compat data or `PrivateDepots` buildid differs) shows "Update
  available"; updating downloads the new manifest into a new instance and removes the old one after the swap, keeping
  its profile (profiles are keyed by build id today: move them to the new id).

### 3. Telling the game its branch (Celestine repo `native/`, new `libcelestine_branch.dylib`)

- Every build reads the branch through the flat Steam API C function `SteamAPI_ISteamApps_GetCurrentBetaName`
  (3.4.0 Facepunch and 2.9.8 Steamworks.NET in `Contents/PlugIns/libsteam_api.dylib`; 1.8.0.1 in
  `steam_api.bundle`). Mono resolves it with `dlsym`.
- A small universal (arm64 + x86_64, for Rosetta builds) dylib, loaded with `DYLD_INSERT_LIBRARIES`, interposes `dlsym`
  and hands back its own `GetCurrentBetaName` when the env var `CELESTINE_STEAM_BRANCH` is set: empty means public
  (returns false), any other value is copied into the caller's buffer (returns true). Unset: the real function.
- One mechanism for all loaders and no loader. It replaces the managed Harmony patch added to Celestine on 2026-12-15
  (`StartupPatches.NoBeta`, keyed on `.celestine-version/state.json`), which only worked under Celestine.
- Built and shipped by Celestine (`native/`, `pack.sh`), like `libcelestine_screen.dylib`. CC carries a copy in its
  app bundle too, so UMM, MelonLoader and no-loader instances get it without Celestine installed.

### 4. Starting it (CC `SteamConfig.writeHub`, the launch hub)

- When a downloaded instance is active, the hub exports `CELESTINE_STEAM_BRANCH=<its branch, empty for public>` and
  `DYLD_INSERT_LIBRARIES="<shim>:${DYLD_INSERT_LIBRARIES:-$STEAM_DYLD_INSERT_LIBRARIES}"` (Steam passes its overlay
  library in one of those; Doorstop's run.sh keeps whichever it inherits). Steam's own instance: neither is set.
- The hub is rewritten on every instance switch already, so this adds no Steam restart.
- Each loader's own launch script must keep an inherited `DYLD_INSERT_LIBRARIES`: Doorstop's run.sh (Celestine, UMM
  via Doorstop) does; MelonLoader's `setup_helper.sh`, `umm-run.sh` and NeoUMM's script must be checked, and fixed in
  CC's copy where they overwrite it.

## Risks to prove first (spike, before the plan's other tasks)

1. `dlsym` interposing reaches Mono's P/Invoke lookup in ADOFAI 3.4.0 (arm64), 2.9.8 (arm64) and 1.8.0.1 (x86_64 under
   Rosetta), with the stock signature (`allow-dyld-environment-variables`, `disable-library-validation` entitlements).
   Pass: "Awc2027 Build" text gone on public, and shown on an AWC build with `CELESTINE_STEAM_BRANCH=awc2027`.
2. `+download_depot 977950 977952 <awc2027 gid>` works for an account that has the branch (Steam may need the branch's
   password once; if it refuses, private branches are dropped from the list and only public branches are offered).
3. Steam's overlay still loads with the shim in front.
4. Shared folders outside the app (`Bundles` = Neo Cosmos DLC depot 1977573, `FeaturedLevels`, depot 977955) work with a
   different build of the same version. Instances swap only the app today; if a branch build needs its own copies,
   add them to the instance's `files`.

## Left to the builder

- Instance card wording and the "Update available" state, EN and KO (follow `strings.js`).
- Where CC's copy of the shim lives in the bundle and how the hub finds it.
- Tests: core (branch listing from a sample `appmanifest`, label-vs-id dedup), hub text (exports present only for a
  downloaded instance), the shim (a C test harness calling `dlsym` through it), and one in-game check per risk above.

## Calls made without the user (check these)

- Private branches come only from Steam's own `PrivateDepots` record, never typed in.
- Releases downloaded by version count as branch `public`, so they show no beta text.
- Celestine's managed beta patch from 2026-12-15 is removed once the shim works, so there is one mechanism.
- macOS only, like instances today.
- Steam's branch change moves from the version picker to the Steam instance card.
