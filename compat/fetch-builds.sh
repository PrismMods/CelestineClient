#!/usr/bin/env bash
# Downloads the game code of each ADOFAI build in builds.tsv and indexes it into game-api.json.gz.
#
#   STEAM_USER=<your steam name> compat/fetch-builds.sh compat/builds.tsv ~/GameBuilds/adofai
#
# builds.tsv: "buildid<TAB>manifest<TAB>branch<TAB>date" per build, oldest first, and "#branch<TAB>name<TAB>buildid"
# for each branch's current build. Builds that share a manifest share one download.
# DepotDownloader asks for the password itself the first time and remembers the login (-remember-password); this
# script never sees, stores or passes it. STEAM_QR=1 logs in by scanning a QR code with the Steam mobile app instead. Only the managed DLLs and globalgamemanagers are downloaded (~50 MB each).
set -euo pipefail

tsv=${1:?usage: STEAM_USER=<name> fetch-builds.sh <builds.tsv> <outRoot>}
out=${2:?usage: STEAM_USER=<name> fetch-builds.sh <builds.tsv> <outRoot>}
[ -n "${STEAM_USER:-}" ] || read -rp "Steam account name (the one you sign in with): " STEAM_USER
: "${STEAM_USER:?set STEAM_USER to your Steam account name}"
here=$(cd "$(dirname "$0")" && pwd)
dd=${DEPOTDOWNLOADER:-$HOME/GameBuilds/DepotDownloader-3.4.0/DepotDownloader}
gc="$here/../tools/GameCompat/bin/Release/net8.0/GameCompat.dll"
app=977950 depot=977952 # macOS depot: the game code is the same on every platform

[ -f "$gc" ] || dotnet build -c Release "$here/../tools/GameCompat" >/dev/null
mkdir -p "$out"
list="$out/filelist.txt"
printf '%s\n' 'regex:.*/Data/Managed/.*\.dll$' 'regex:.*/Data/globalgamemanagers$' > "$list"

login=(-username "$STEAM_USER" -remember-password)
[ -n "${STEAM_QR:-}" ] && login=(-qr -remember-password) # first download only; DepotDownloader then keeps a token

index="$out/index-input.tsv"
: > "$index"
while IFS=$'\t' read -r id manifest branch date; do
  case $id in ''|'# '*) continue;; esac # blank lines and "# comments"
  if [ "$id" = "#branch" ]; then printf '#branch\t%s\t%s\n' "$manifest" "$branch" >> "$index"; continue; fi
  dir="$out/$manifest"
  if [ ! -f "$dir/.done" ]; then
    # Steam hands out a branch's old builds only when asked for that branch.
    # /dev/tty: a password prompt mustn't read the build list.
    if ! "$dd" -app $app -depot $depot -manifest "$manifest" -branch "$branch" "${login[@]}" -filelist "$list" -dir "$dir" </dev/tty ||
      [ -z "$(find "$dir" -path '*/Data/Managed/Assembly-CSharp.dll' 2>/dev/null | head -1)" ]; then
      echo "$id: SKIPPED, Steam didn't give its files" >&2
      continue
    fi
    touch "$dir/.done"
    login=(-username "$STEAM_USER" -remember-password)
  fi
  managed=$(dirname "$(find "$dir" -path '*/Data/Managed/Assembly-CSharp.dll' | head -1)")
  release=$(dotnet "$gc" release "$managed/Assembly-CSharp.dll") || { echo "$id: SKIPPED, no release number in its code" >&2; continue; }
  # The game's version text sits next to Unity's ("6000.3.25f1") in globalgamemanagers.
  # ponytail: first bare x.y.z string; read it off the title screen if a build ever gets it wrong.
  version=$(strings "$managed/../globalgamemanagers" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | head -1)
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$manifest" "$version" "$release" "$branch" "$date" "$managed" >> "$index"
  echo "$id: $version r$release ($branch)"
done < "$tsv"

grep -qv '^#' "$index" || { echo "no build could be read; the old index is kept" >&2; exit 1; }
dotnet "$gc" index "$index" "${GAME_API:-$here/game-api.json.gz}"
# Only the encrypted copy is committed: the index lists the game's code, which 7th Beat Games' modding rules keep
# out of public. CI decrypts it with the GAME_API_KEY secret; the key also lives in your Keychain.
key=$(security find-generic-password -s celestine-game-api -w)
GAME_API_KEY=$key openssl enc -aes-256-cbc -pbkdf2 -salt -pass env:GAME_API_KEY \
  -in "${GAME_API:-$here/game-api.json.gz}" -out "$here/game-api.json.gz.enc"
