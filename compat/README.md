# Game compatibility data

- `game-api.json.gz.enc`: every game member (type, method, field) of each ADOFAI Steam build in `builds.tsv`,
  encrypted. Built by hand, because it needs a Steam login. CI decrypts it with the `GAME_API_KEY` secret to work out
  which builds each mod release fits. The plain `game-api.json.gz` is never committed: it maps the game's code, which
  7th Beat Games' modding rules keep out of public. The key is in your Keychain as `celestine-game-api`.
- `mod-compat.json`: written by CI (`.github/scripts/update_mods.py compat`); Celestine Client reads it from the `v3` branch.
  It covers every mod in mods.json under its id, and every other mod on modlist.org and tuforums.com under its site
  slug. Each result is also kept under the id and version in the mod's own `Info.json`, which is how the client finds an
  installed copy. A mod whose link isn't a mod file (a web page, a repo) is skipped and has no entry.
  A mod with a file per game version (Iridium) has one result: each build is judged by the file the client installs there.

## Refresh the index after a game update

1. Add the new build to `builds.tsv`: its build id from https://steamdb.info/app/977950/patchnotes/ and its manifest
   from https://steamdb.info/depot/977952/manifests/. Move the `#branch` lines to the branch's current build.
2. Run, typing your Steam password when DepotDownloader asks (only the first time; or put `STEAM_QR=1` in front to
   scan a QR code with the Steam mobile app instead):

       STEAM_USER=<your steam name> compat/fetch-builds.sh compat/builds.tsv ~/GameBuilds/adofai

   Builds already downloaded are skipped. It prints each build's version and release, then writes `game-api.json.gz` and its encrypted copy.
3. Commit `builds.tsv` and `game-api.json.gz.enc`. The next CI run rescans every mod release against the new index.

DepotDownloader: https://github.com/SteamRE/DepotDownloader/releases (the script looks for it in
`~/GameBuilds/DepotDownloader-3.4.0/`, or set `DEPOTDOWNLOADER`).

## Checks

- 2026-12-12, first index (12 builds, 3.3.0 r147 to 3.4.0 r150): Course Mod 0.3.0 as released fits none; its only
  missing member is `GameTracker.get_addedLater()`, which is why it fails in game. A copy patched not to
  call it fits 3.4.0 r150 and recommends 26397875.
- 2026-12-12, AdofaiTweaks 2.9.3 fits 3.4.0 r150 only: 3.3.1 r148 lacks `one game member`, which 3.4.0 added.
  Its release notes say "up to date with v3.4.0".
- 2026-12-12, JipperResourcePack 1.6.0.1 fits 3.4.0 r150. It ships one `VersionSafe.R<release>.dll` per game release; the
  scan checks each build with the one the mod would load there (the highest not above the game's release).
- 2026-12-13, builds from 2.9.8 r136 to 3.2.0 r145 added (23 builds): 14 mods that fitted nothing turned out to be made
  for a game before 3.3.0, and so did 6 that seemed to fit 3.4.0: they use code only those games had. Sapphire 1.0.0-a11 and Iridium name code of several game versions and use what is
  there, so when no build has everything a mod names, only the code it is compiled against counts.
