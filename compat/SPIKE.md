# Spike: can Steam still serve an old ADOFAI build?

Status: done 2026-12-12. Steam serves old manifests to the owner's account (QR login via DepotDownloader 3.4.0).

## What to do (owner)

1. On https://steamdb.info/app/977950/depots/ note the main game depot id (the one holding the game's files).
   Open that depot's Manifests tab and pick a public-branch manifest at least 3 months old. Write its id and date below.
2. Install DepotDownloader (https://github.com/SteamRE/DepotDownloader/releases).
3. Make a file list holding the game's main code file path inside the depot, e.g.
   `echo 'regex:.*/Managed/Assembly-CSharp\.dll$' > /tmp/adofai-filelist.txt`
4. Run, typing your own login when it asks:

       DepotDownloader -app 977950 -depot <DEPOT> -manifest <MANIFEST> -username <you> \
         -filelist /tmp/adofai-filelist.txt -dir ~/GameBuilds/adofai/spike

5. Tell Claude when it finishes (or paste the error). Claude then compares its `Releases.releaseNumber` with the
   installed game's.

## Findings

- Depot: 977952 (macOS; game code is the same DLL on every platform). Others: 977951 Win32, 977953 Win64, 977954 Linux.
- Manifest / date: 3606983167934430243, public, seen 26 July 2026 (5 months old).
- Branches (SteamDB, 2026-12-12): public 26397875, beta 26397875, older 24397494 (previous default), older-2.9.8 23805287
  (before 3.1). alpha is private (the owner's install: build 26835838). SteamDB shows only the newest 10 manifests
  without a SteamDB sign-in via Steam; Task 4's full list needs the owner signed in there.
- Newest 10 manifests of 977952: 5637818361193598336 (2026-11-03), 100846539843204376 (10-30), 8644278305130766898
  (10-30), 4836958787853742163 (10-29), 3606983167934430243 (07-26), 9121693029653953250 (07-25 beta),
  4670683549777830567 (07-25 beta), 1088374790351956526 (07-23), 5756966599215381042 (07-22), 6463414331199812201 (07-22).
- Result: all 8 manifests from 22 Jul to 3 Nov 2026 downloaded (managed DLLs + globalgamemanagers, 334 MB in all).
- releaseNumber (spike) vs installed: 3606983167934430243 (build 24397494) reads 148; the installed build 26397875 reads 150.
  The builds differ, so per-build indexing is worth it.
- Where the version string lives: globalgamemanagers, as the first bare x.y.z string ("3.3.1"), next to Unity's version.
