#!/bin/bash
#
# release.sh — tag a v3 release and leave it on GitHub as a draft.
#
#   ./release.sh 3.0.1.0     # release v3.0.1.0
#   ./release.sh             # bump the last part of the latest release
#   ./release.sh -n 3.0.1.0  # dry run: check and print the plan, change nothing
#   ./release.sh --no-wait   # don't wait for the builds
#   ./release.sh --no-compat # don't check the mods against the game builds
#
# Versions have four parts, major.minor.patch.small, and a release raises the first part its biggest change calls for:
#   major  a huge rework, or an entirely new foundation
#   minor  a sizable new feature, or any breaking change
#   patch  small new features and bug fixes
#   small  minor bug fixes and small UI changes
#
# Checks the mod releases added since the last check against the game builds (compat/README.md) and commits
# compat/mod-compat.json if that changed it: GitHub can't, because the index of the game's builds is on this computer
# alone. Then sets appVersion, commits and pushes that to main, creates a draft release with notes drafted from the commits since the
# last release, then pushes the tag. The tag starts the "Release Celestine Client"
# workflow, which builds the app and amm and uploads them to the draft.
# Write the "What's new" section and publish the draft on GitHub when ready.
set -euo pipefail

cd "$(dirname "$0")"

BRANCH=main
WORKFLOW=release-gui.yml
VERSION_FILE=core/lib/src/version.dart
# What the workflow uploads; the updaters look for these names.
ASSETS=(Installer-macos-apple-silicon.zip Installer-macos-intel.zip Installer-linux.tar.gz cmm-darwin-arm64 cmm-darwin-x64 cmm-linux-x64 amm-darwin-arm64 amm-darwin-x64 amm-linux-x64)

DRY=false
WAIT=true
COMPAT=true
VERSION=""
for arg in "$@"; do
    case "$arg" in
        -n|--dry-run) DRY=true ;;
        --no-wait) WAIT=false ;;
        --no-compat) COMPAT=false ;;
        -h|--help) sed -n '3,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0 ;;
        -*) echo "error: unknown option $arg" >&2; exit 2 ;;
        *) VERSION="$arg" ;;
    esac
done

die() { echo "error: $*" >&2; exit 1; }
# Branch, sync and version checks only report in a dry run; a real run still dies.
SOFT=0
soft() { if $DRY; then echo "note: $*" >&2; SOFT=$((SOFT + 1)); else die "$*"; fi; }
run() { if $DRY; then echo "  would run: $*"; else "$@"; fi; }

command -v gh >/dev/null || die "gh (GitHub CLI) is required."
gh auth status >/dev/null 2>&1 || die "run 'gh auth login' first."

# --- Version: the argument, else the latest release's last part + 1. ---
LATEST="$(gh release view --json tagName -q .tagName 2>/dev/null || true)"
if [ -z "$VERSION" ]; then
    [ -n "$LATEST" ] || die "no version given and no release to bump from."
    IFS=. read -r MA MI PA SM <<<"${LATEST#v}"
    VERSION="$MA.$MI.${PA:-0}.$((${SM:-0} + 1))"
    echo "No version given: $LATEST → v$VERSION"
fi
VERSION="${VERSION#v}"
TAG="v$VERSION"
[[ "$VERSION" =~ ^3\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || soft "$VERSION isn't a v3 version like 3.0.1.0 (four parts; the workflow only builds v3.* tags)."

# --- The tree must be the pushed v3, and the tag new. ---
[ "$(git branch --show-current)" = "$BRANCH" ] || soft "check out $BRANCH first."
[ -z "$(git status --porcelain)" ] || die "commit or stash your changes first."
git fetch -q origin --tags
[ "$(git rev-parse HEAD)" = "$(git rev-parse -q --verify "origin/$BRANCH" || echo none)" ] ||
    soft "$BRANCH differs from origin/$BRANCH; pull or push first."
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null ||
    [ -n "$(git ls-remote --tags origin "refs/tags/$TAG")" ]; then
    die "tag $TAG already exists."
fi
gh release view "$TAG" >/dev/null 2>&1 && die "a release for $TAG already exists (maybe a draft)."
if [ -n "$LATEST" ]; then
    NEWEST="$(printf '%s\n%s\n' "${LATEST#v}" "$VERSION" | sort -V | tail -1)"
    { [ "$NEWEST" = "$VERSION" ] && [ "${LATEST#v}" != "$VERSION" ]; } ||
        die "$TAG isn't newer than the latest release $LATEST; the updaters would never offer it."
fi

# --- Notes: the commits since the last release, for you to rewrite. ---
PREV="$(git describe --tags --abbrev=0 --match 'v3.*' 2>/dev/null || true)"
CHANGES="$(git log --no-merges --format='- %s' ${PREV:+"$PREV"..HEAD})"
NOTES="$(mktemp)"
trap 'rm -f "$NOTES"' EXIT
cat >"$NOTES" <<EOF
### What's new | 새로운 기능
<!-- Draft from the commits since ${PREV:-the start}; rewrite in English and Korean before publishing. -->
${CHANGES:-- (no commits)}

### Installation | 설치 방법
[![Downloads](https://img.shields.io/github/downloads/PrismMods/CelestineClient/total?style=flat-square&logo=github&label=Downloads&color=2ea44f)]()

- macOS with Apple Silicon (M1 or later): \`Installer-macos-apple-silicon.zip\`
- macOS with an Intel processor: \`Installer-macos-intel.zip\`
- Linux (x64): \`Installer-linux.tar.gz\`
- Command line: \`curl -fsSL https://raw.githubusercontent.com/PrismMods/CelestineClient/main/cli/install.sh | bash\`, or \`cmm update\`

Unzip the file for your Mac (Apple menu > About This Mac shows Chip or Processor), then open the resulting app
내 Mac에 맞는 파일(Apple 메뉴 > 이 Mac에 관하여의 칩 또는 프로세서)의 압축을 해제한 후 앱을 실행해주세요

> [!Important]
> When opening the .app, open via \`Right Click > Open\`
> .app 파일을 열 때 \`우클릭 > 열기\`로 열어주세요
>
> If it still doesn't open, go to \`System Settings > Privacy & Security > Open Anyway\`
> 그래도 안 열린다면 \`시스템 설정 > 개인정보 보호 및 보안 > 그래도 열기\` 버튼을 눌러주세요.
EOF

echo "Releasing $TAG (previous: ${PREV:-none})"
if $DRY; then
    echo "--- draft notes ---"
    cat "$NOTES"
    echo "-------------------"
fi

# --- Mod compat: which game builds each mod release fits. Its own commit, ahead of the release's. ---
GAME_API="${GAME_API:-$HOME/GameBuilds/game-api.json.gz}"
if ! $COMPAT; then
    echo "Not checking the mods against the game builds (--no-compat)."
elif [ ! -f "$GAME_API" ]; then
    echo "note: no game index at $GAME_API: the mods are not checked against the game builds." >&2
else
    echo "Checking new mod releases against the game builds"
    run dotnet build -c Release -v quiet --nologo tools/GameCompat ||
        die "tools/GameCompat didn't build; fix it, or pass --no-compat."
    run python3 .github/scripts/update_mods.py compat ||
        die "the mod compat check failed; fix it, or pass --no-compat."
    if $DRY || ! git diff --quiet -- compat/mod-compat.json; then
        run git commit -q -m "compat: check new mod releases" -- compat/mod-compat.json
    fi
fi

# --- Bump the version the updaters compare (and the workflow checks). ---
echo "Setting appVersion to $VERSION"
if ! $DRY; then
    sed -i.bak "s/^const appVersion = '.*';/const appVersion = '$VERSION';/" "$VERSION_FILE"
    rm -f "$VERSION_FILE.bak"
    grep -qx "const appVersion = '$VERSION';" "$VERSION_FILE" || die "couldn't set appVersion."
fi
if $DRY || ! git diff --quiet; then
    run git commit -q -am "Release $TAG"
fi
run git push -q origin "$BRANCH"
SHA="$(git rev-parse HEAD)"

# --- The draft first, so the workflow uploads into it. ---
run gh release create "$TAG" --draft --target "$SHA" --title "$TAG" --notes-file "$NOTES"
run git tag "$TAG" "$SHA"
run git push -q origin "$TAG"

URL="https://github.com/$(gh repo view --json nameWithOwner -q .nameWithOwner)/releases"
if $DRY; then
    echo "Dry run: nothing changed."
    [ "$SOFT" -eq 0 ] || echo "A real run would stop at $SOFT check(s)."
    exit 0
fi
if ! $WAIT; then
    echo "Draft created; the builds upload to it when they finish: $URL"
    exit 0
fi

# --- Wait for the builds, then check every file reached the draft. ---
echo "Waiting for the $WORKFLOW run..."
RUN=""
for _ in $(seq 1 30); do
    RUN="$(gh run list --workflow "$WORKFLOW" --event push --limit 10 \
        --json databaseId,headSha,headBranch \
        -q ".[] | select(.headSha == \"$SHA\" and .headBranch == \"$TAG\") | .databaseId" | head -1)"
    [ -n "$RUN" ] && break
    sleep 5
done
[ -n "$RUN" ] || die "no $WORKFLOW run started for $TAG; check $URL and the Actions tab."
gh run watch "$RUN" --exit-status >/dev/null ||
    die "the build failed: $(gh run view "$RUN" --json url -q .url)"

HAVE="$(gh release view "$TAG" --json assets -q '.assets[].name')"
MISSING=()
for a in "${ASSETS[@]}"; do
    grep -qx "$a" <<<"$HAVE" || MISSING+=("$a")
done
[ ${#MISSING[@]} -eq 0 ] || die "the draft is missing ${MISSING[*]}."
DRAFT="$(gh release view "$TAG" --json isDraft -q .isDraft)"
[ "$DRAFT" = true ] || die "$TAG is no longer a draft; check $URL."

echo "Draft $TAG is ready with all ${#ASSETS[@]} files."
echo "Write the notes and publish it: $URL"
