# Game compatibility data

- `game-api.json.gz`: every game member (type, method, field) of each ADOFAI Steam build in `builds.tsv`. Built by
  hand, because it needs a Steam login. CI reads it to work out which builds each mod release fits.
- `mod-compat.json`: written by CI (`.github/scripts/update_mods.py compat`); FINAL reads it from the `v3` branch.

## Refresh the index after a game update

1. Add the new build to `builds.tsv`: its build id from https://steamdb.info/app/977950/patchnotes/ and its manifest
   from https://steamdb.info/depot/977952/manifests/. Move the `#branch` lines to the branch's current build.
2. Run, typing your Steam password when DepotDownloader asks (only the first time; or put `STEAM_QR=1` in front to
   scan a QR code with the Steam mobile app instead):

       STEAM_USER=<your steam name> compat/fetch-builds.sh compat/builds.tsv ~/GameBuilds/adofai

   Builds already downloaded are skipped. It prints each build's version and release, then writes `game-api.json.gz`.
3. Commit `builds.tsv` and `game-api.json.gz`. The next CI run rescans every mod release against the new index.

DepotDownloader: https://github.com/SteamRE/DepotDownloader/releases (the script looks for it in
`~/GameBuilds/DepotDownloader-3.4.0/`, or set `DEPOTDOWNLOADER`).

## Checks

- 2026-12-12, first index (12 builds, 3.3.0 r147 to 3.4.0 r150): Course Mod 0.3.0 as released fits none; its only
  missing member is `GameTracker.get_addedLater()`, which is why it fails in game. A copy patched not to
  call it fits 3.4.0 r150 and recommends 26397875.
- 2026-12-12, AdofaiTweaks 2.9.3 fits 3.4.0 r150 only: 3.3.1 r148 lacks `one game member`, which 3.4.0 added.
  Its release notes say "up to date with v3.4.0".
- 2026-12-12, JipperResourcePack 1.6.0.1 shows as fitting none, which is wrong: it ships one
  `VersionSafe.R<release>.dll` per game release and the scan reads them all together. With only R149 it fits 3.4.0 r150.
  FINAL shows no advice for it. An override (`"game": {"recommended": "<buildid>"}` in mods.json) would give it one.
