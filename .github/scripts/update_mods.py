#!/usr/bin/env python3
"""Validate mods.json and keep its GitHub-hosted entries on their newest release.

    update_mods.py check             validate mods.json (syntax + fields)
    update_mods.py update [REPORT]   bump tracked entries, rewrite mods.json, and
                                     write broken links to REPORT (deleted if none)
    update_mods.py compat            scan new mod releases for the game builds they fit
                                     (mods.json's, then modlist.org's and TUF's)
                                     (compat/mod-compat.json, from the game index, which
                                     only its maker's computer has: see compat/README.md)
    update_mods.py backfill          rescan every mod release
    update_mods.py selftest          offline tests

Tracking fields on an entry (all optional; entries without them are left alone):
    repo        "owner/name" whose releases feed `url`
    asset       regex matched against that release's asset names
    assetMelon  regex for `urlMelon` (same repo unless repoMelon is set)
    repoMelon   repo for `urlMelon` when the MelonLoader build lives elsewhere
    prerelease  true to accept pre-releases (alpha-only mods)
The script writes `url` + `version` and `urlMelon` + `versionMelon`. `urlV2`
pins and non-GitHub links are never rewritten, only checked.

    game        {"recommended": "<steam build id>"}: overrides the computed
                recommended game build for every release of the entry
"""
import gzip
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import zipfile
import urllib.error
import urllib.parse
import urllib.request

ROOT = os.path.join(os.path.dirname(__file__), "..", "..")
MODS_JSON = os.path.join(ROOT, "mods.json")
# Outside the repo: it lists the game's code, which stays off GitHub.
GAME_API = os.environ.get("GAME_API") or os.path.expanduser("~/GameBuilds/game-api.json.gz")
MOD_COMPAT = os.path.join(ROOT, "compat", "mod-compat.json")
GAMECOMPAT = os.path.join(ROOT, "tools", "GameCompat", "bin", "Release", "net8.0", "GameCompat.dll")
# mod-compat.json variant -> (url field, version field). urlV2 has no version, so it isn't scanned.
VARIANTS = {"default": ("url", "version"), "melon": ("urlMelon", "versionMelon")}

# (url field, repo field, asset field, version field)
TRACKS = [
    ("url", "repo", "asset", "version"),
    ("urlMelon", "repoMelon", "assetMelon", "versionMelon"),
]
LINK_FIELDS = ("url", "urlV2", "urlMelon")
STR_FIELDS = {"id", "slug", "summary", "url", "urlV2", "urlMelon", "install", "repo", "asset",
              "assetMelon", "repoMelon", "version", "versionMelon"}
BOOL_FIELDS = {"v1", "v2", "v3", "jalib", "prerelease"}


def validate(data):
    """Returns a list of problems; empty means the file is usable by the apps."""
    if not isinstance(data, dict) or not isinstance(data.get("mods"), list):
        return ['top level must be {"mods": [...]}']
    errors, seen, seen_slugs = [], set(), set()
    counts = data.get("downloads", {})
    if not (isinstance(counts, dict) and all(isinstance(v, int) and not isinstance(v, bool) for v in counts.values())):
        errors.append('downloads must be {"<slug>": <count>}')
    for i, m in enumerate(data["mods"]):
        where = f"mods[{i}]"
        if not isinstance(m, dict):
            errors.append(f"{where}: not an object")
            continue
        where = f"mods[{i}] ({m.get('id', '?')})"
        for key in ("id", "url"):
            if not isinstance(m.get(key), str) or not m[key]:
                errors.append(f"{where}: missing {key}")
        if m.get("id") in seen:
            errors.append(f"{where}: duplicate id")
        seen.add(m.get("id"))
        slug = m.get("slug")
        if not isinstance(slug, str) or not slug:
            errors.append(f"{where}: missing slug")
        elif not SLUG.fullmatch(slug):
            errors.append(f"{where}: bad slug {slug!r}")
        elif slug in seen_slugs:
            errors.append(f"{where}: duplicate slug")
        else:
            seen_slugs.add(slug)
        for key, value in m.items():
            if key in STR_FIELDS and not isinstance(value, str):
                errors.append(f"{where}: {key} must be a string")
            elif key in BOOL_FIELDS and not isinstance(value, bool):
                errors.append(f"{where}: {key} must be true/false")
            elif key == "game":
                if not (isinstance(value, dict) and set(value) == {"recommended"} and isinstance(value["recommended"], str)):
                    errors.append(f'{where}: game must be {{"recommended": "<build id>"}}')
            elif key not in STR_FIELDS | BOOL_FIELDS:
                errors.append(f"{where}: unknown field {key}")
        for _, repo_key, asset_key, _ in TRACKS:
            pattern = m.get(asset_key)
            if not isinstance(pattern, str):
                continue
            if not (m.get(repo_key) or m.get("repo")):
                errors.append(f"{where}: {asset_key} needs repo")
            try:
                re.compile(pattern)
            except re.error as e:
                errors.append(f"{where}: bad {asset_key} regex: {e}")
    return errors


def pick(releases, pattern, prerelease):
    """Newest eligible release's matching asset -> (version, url), or an error string."""
    for r in releases:
        if r.get("draft") or (r.get("prerelease") and not prerelease):
            continue
        tag = r["tag_name"]
        for a in r.get("assets", []):
            if re.search(pattern, a["name"]):
                return re.sub(r"^[vV](?=\d)", "", tag), a["browser_download_url"]
        return f"release {tag} has no asset matching {pattern!r}"
    return "no eligible release"


def fetch_releases(repo):
    req = urllib.request.Request(
        # ponytail: one page, the newest 100 releases; enough for every mod listed so far.
        f"https://api.github.com/repos/{repo}/releases?per_page=100",
        headers={"Accept": "application/vnd.github+json", "User-Agent": "mods-json-bot"})
    token = os.environ.get("GITHUB_TOKEN")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def probe(url):
    """None if url downloads a zip, else a short reason."""
    req = urllib.request.Request(url, headers={"Range": "bytes=0-3", "User-Agent": "mods-json-bot"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            if r.read(4) != b"PK\x03\x04":
                return f"not a zip ({r.headers.get_content_type()})"
    except urllib.error.HTTPError as e:
        return f"HTTP {e.code}"
    except Exception as e:
        return str(e)
    return None


def update(data, fetch=fetch_releases, check=probe):
    """Bumps tracked entries in place. Returns (changed, problems)."""
    changed, problems, cache, checked = False, [], {}, {}

    def check_once(url):
        if url not in checked:
            checked[url] = check(url)
        return checked[url]

    for m in data["mods"]:
        for url_key, repo_key, asset_key, ver_key in TRACKS:
            repo, pattern = m.get(repo_key) or m.get("repo"), m.get(asset_key)
            if not (repo and pattern):
                continue
            try:
                if repo not in cache:
                    cache[repo] = fetch(repo)
                result = pick(cache[repo], pattern, m.get("prerelease", False))
            except Exception as e:
                result = f"couldn't read releases of {repo}: {e}"
            if isinstance(result, str):
                problems.append(f"{m['id']} `{url_key}`: {result}")
                continue
            version, url = result
            if (m.get(url_key), m.get(ver_key)) == (url, version):
                continue
            err = check_once(url)
            if err:
                problems.append(f"{m['id']} `{url_key}`: new release {version} not usable ({err}), kept old link")
                continue
            m[url_key], m[ver_key] = url, version
            changed = True

    for m in data["mods"]:
        for key in LINK_FIELDS:
            if m.get(key) and (err := check_once(m[key])):
                problems.append(f"{m['id']} `{key}`: {err} — {m[key]}")
    return changed, problems


MODLIST = "https://modlist.org/api/mods"
TUF = "https://api.tuforums.com/v2/mods"
SLUG = re.compile(r"[a-z0-9][a-z0-9._-]*")  # as the client checks them


def get_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": "mods-json-bot"})
    if url.startswith("https://api.github.com/") and os.environ.get("GITHUB_TOKEN"):
        req.add_header("Authorization", f"Bearer {os.environ['GITHUB_TOKEN']}")
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def site_mods(listed, game, get=get_json):
    """The mods of modlist.org and TUF that mods.json doesn't list, most downloaded first, as mods.json entries whose
    id is their slug. As Celestine Client merges them (catalog.dart): modlist.org wins, then a TUF mod is the same one
    when its slug or name is. modlist.org gives the file for `game`, a game
    version; a mod with one per game version gets all their labels instead, for scan_games. Returns (mods, notes)."""
    found, notes = [], []
    taken = {x.lower() for m in listed for x in (m["slug"], m["id"])}
    # The plugins that load UMM mods; the client hides them too.
    taken |= {"ummcompat", "ummcompatrevival"}

    def add(slug, name, downloads, links, *pages):
        names = {slug.lower(), name.lower()}
        repo = next(filter(None, map(github_repo, pages)), None)
        if SLUG.fullmatch(slug) and not names & taken:
            found.append((downloads or 0, dict(links, id=slug, slug=slug, **({"repo": repo} if repo else {}))))
        taken.update(names)

    try:
        page, pages = 1, 1
        while page <= pages:
            body = get(f"{MODLIST}?game=adofai&limit=50&page={page}")
            pages, page = body["pagination"]["totalPages"], page + 1
            for m in body["mods"]:
                latest, links = m.get("latestVersion") or {}, {}
                files = latest.get("files") or []
                for f in files:
                    loader = f.get("loader") or "umm"
                    labels = list(dict.fromkeys(x["gameVersion"] for x in files
                                                if x.get("gameVersion") and (x.get("loader") or loader) == loader))
                    want = "|".join(map(urllib.parse.quote, labels)) if len(labels) > 1 else game
                    url = f"{MODLIST}/{m['slug']}/download?loader={loader}&platform=macos&gameVersion={want}"
                    melon = loader == "melonloader"
                    links["urlMelon" if melon else "url"] = url
                    links["versionMelon" if melon else "version"] = latest.get("version")
                add(m["slug"], m["name"], m.get("downloads"), links, m.get("sourceUrl"))
    except (OSError, ValueError, KeyError, TypeError) as e:
        notes.append(f"couldn't list modlist.org: {e}")
    try:
        offset, more = 0, True
        while more:
            body = get(f"{TUF}?offset={offset}&limit=100")
            offset, more = offset + 100, bool(body.get("hasMore") and body["mods"])
            for m in body["mods"]:
                if m.get("deprecatedAfter") is None:
                    add(m["slug"], m["name"], m.get("downloadCount"),
                        {"url": m.get("downloadUrl"), "version": m.get("version")}, m.get("downloadUrl"), m.get("projectUrl"))
    except (OSError, ValueError, KeyError, TypeError) as e:
        notes.append(f"couldn't list tuforums.com: {e}")
    return [m for _, m in sorted(found, key=lambda x: -x[0])], notes


GITHUB = re.compile(r"https://github\.com/([\w.-]+)/([\w.-]+?)(?:\.git)?(?:[/?#]|$)")


def github_repo(url):
    """`owner/name` of a GitHub link, else None."""
    m = GITHUB.match(url or "")
    return f"{m[1]}/{m[2]}" if m else None


def fork_source(repo):
    """The repo a fork was made from, else None."""
    return (get_json(f"https://api.github.com/repos/{repo}").get("source") or {}).get("full_name")


def github_downloads(mods, fetch=fetch_releases, source=fork_source):
    """Each mod's downloads of every release file on GitHub, by slug: mods.json's by its repo, a site's by the GitHub
    link it gives. TUF and modlist.org count only their own, so the client prefers these. A fork's count adds the
    original's: mods.json follows a fork that ships fixes (JipperResourcePack), while most players got the original."""
    def total(repo):
        try:
            return sum(a.get("download_count", 0) for r in fetch(repo) for a in r.get("assets", []))
        except Exception:
            return 0  # gone or private: the site's count stands

    counts, by_repo = {}, {}
    for m in mods:
        repo = m.get("repo")
        if not repo:
            continue
        if repo not in by_repo:
            try:
                up = source(repo)
            except Exception:
                up = None
            by_repo[repo] = total(repo) + (total(up) if up else 0)
        if by_repo[repo]:
            counts[m["slug"].lower()] = by_repo[repo]
    return dict(sorted(counts.items()))


def pick_zip(names, major):
    """The .zip for a Mac on game v<major>, as the client's TufClient.pickZip: one named for that game if any is."""
    zips = [n for n in names if n.lower().endswith(".zip")]
    zips = [n for n in zips if re.search(rf"(?<![a-z0-9])v{major}(?!\.?\d)", n.lower())] or zips
    mac = [n for n in zips if "mac" in n.lower() or "osx" in n.lower()]
    if not zips:
        raise ValueError("the release has no .zip")
    return (mac or zips)[0]


def site_files(url, get=get_json):
    """The files behind a site's link, as (game label, url): one per label site_mods listed, or per game v2 and v3 for
    a GitHub release page with a zip for each. The label is None when every game gets the same file."""
    base, _, labels = url.partition("&gameVersion=")
    if "|" in labels:
        return [(urllib.parse.unquote(x), f"{base}&gameVersion={x}") for x in labels.split("|")]
    page = re.match(r"https://github\.com/([^/]+)/([^/]+)/releases/tag/([^/?#]+)", url)
    if not page:
        return [(None, url)]
    owner, repo, tag = page.groups()
    assets = {a["name"]: a["browser_download_url"]
              for a in get(f"https://api.github.com/repos/{owner}/{repo}/releases/tags/{tag}")["assets"]}
    v2, v3 = (assets[pick_zip(assets, major)] for major in (2, 3))
    return [(None, v3)] if v2 == v3 else [("2.x", v2), ("3.x", v3)]


def compat(data, results, api, scan):
    """Scans each (mod, variant, version) missing from results; results is mod-compat.json, changed in place.
    Each result keeps its download url, so a new game index (other builds) rescans every stored release, old ones
    too. An entry's "game": {"recommended"} override is applied to all its results on every run. A result is also
    kept under the id and version the mod's own Info.json gives ("onDisk"), which is what an installed copy shows.
    Returns (changed, problems)."""
    changed, problems, todo, scans = False, [], {}, {}

    def versions_of(mod_id, variant):
        # The client looks ids up in lower case, so one that differs only by case is the same entry.
        mods = results["mods"]
        key = next((k for k in mods if k.lower() == mod_id.lower()), mod_id)
        return mods.setdefault(key, {}).setdefault(variant, {})

    if results.get("builds") != api["builds"] or results.get("branches") != api["branches"]:
        for mod_id, variants in results.get("mods", {}).items():
            for variant, versions in variants.items():
                for version, r in versions.items():
                    if r.get("url"):
                        todo[(mod_id, variant, version)] = r["url"]
        results.clear()
        results.update(builds=api["builds"], branches=api["branches"], mods={})
        changed = True
    for m in data["mods"]:
        for variant, (url_key, ver_key) in VARIANTS.items():
            if m.get(url_key) and m.get(ver_key):
                todo[(m["id"], variant, m[ver_key])] = m[url_key]
    for (mod_id, variant, version), url in todo.items():
        known = next((v for k, v in results["mods"].items() if k.lower() == mod_id.lower()), {})
        if version in known.get(variant, {}):
            continue
        try:
            if url not in scans:
                scans[url] = scan(url)
            result = dict(scans[url])
        except Exception as e:
            problems.append(f"{mod_id} `{VARIANTS[variant][0]}`: couldn't check game builds: {e}")
            continue
        on_disk = result.pop("onDisk", None)
        result.update(url=url, scanned=result["recommended"])
        versions_of(mod_id, variant)[version] = result
        if on_disk:
            versions_of(on_disk[0], variant).setdefault(on_disk[1], dict(result))
        changed = True
    overrides = {m["id"]: (m.get("game") or {}).get("recommended") for m in data["mods"]}
    for mod_id, variants in results["mods"].items():
        for versions in variants.values():
            for r in versions.values():
                want = overrides.get(mod_id) or r.get("scanned", r["recommended"])
                if r["recommended"] != want:
                    r["recommended"], changed = want, True
    return changed, problems


MAX_DOWNLOAD = 200 * 1024 * 1024
MAX_UNPACKED = 1024 * 1024 * 1024


class HttpsOnly(urllib.request.HTTPRedirectHandler):
    """Refuses a redirect that leaves https."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not newurl.startswith("https://"):
            raise ValueError(f"redirected away from https: {newurl}")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def read_capped(stream, limit):
    data = stream.read(limit + 1)
    if len(data) > limit:
        raise ValueError(f"download is over {limit} bytes")
    return data


def unpack(path, into, limit):
    with zipfile.ZipFile(path) as z:
        # zipfile never writes more of an entry than the size it declares, so the declared sizes are the real cap.
        if sum(i.file_size for i in z.infolist()) > limit:
            raise ValueError(f"zip unpacks to over {limit} bytes")
        z.extractall(into)  # strips absolute paths and ".." parts


def fetch_asset(url, into):
    """Downloads a release asset into the empty dir `into`: a zip is unpacked, anything else is saved as a .dll.
    Only read by GameCompat with Cecil, never loaded or run."""
    if not url.startswith("https://"):
        raise ValueError(f"not https: {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "mods-json-bot"})
    path = os.path.join(into, "asset")
    with urllib.request.build_opener(HttpsOnly).open(req, timeout=120) as r, open(path, "wb") as f:
        f.write(read_capped(r, MAX_DOWNLOAD))
    if zipfile.is_zipfile(path):
        unpack(path, into, MAX_UNPACKED)
        os.remove(path)
    else:
        os.rename(path, path + ".dll")


def on_disk(folder):
    """The (id, version) of the one UMM mod in `folder`, from its Info.json; None for none, several or a bad one."""
    infos = [os.path.join(at, f) for at, _, files in os.walk(folder) for f in files if f.lower() == "info.json"]
    if len(infos) != 1:
        return None
    try:
        with open(infos[0], encoding="utf-8-sig") as f:
            info = {k.lower(): v for k, v in json.load(f).items()}
    except (ValueError, AttributeError, OSError):
        return None
    found = (info.get("id"), info.get("version"))
    return found if all(isinstance(x, str) and 0 < len(x) <= 100 for x in found) else None


def scan_release(url):
    """Runs `GameCompat check` on one release; returns its mod-compat.json result, with onDisk for compat()."""
    with tempfile.TemporaryDirectory() as d:
        fetch_asset(url, d)
        cmd = ["dotnet", GAMECOMPAT, "check", GAME_API, d]
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
        if p.returncode != 0:
            raise RuntimeError((p.stderr or p.stdout).strip() or f"exit {p.returncode}")
        if p.stderr.strip():
            print(f"note: {url}: {p.stderr.strip()}")
        result = dict(json.loads(p.stdout), onDisk=on_disk(d))
        missing = result.pop("missing", None)  # the game's own names: printed here, never published
        if missing:
            print(f"note: {url}: no game build has {', '.join(missing)}")
        return result


def label_start(label, game):
    """Where the range in modlist.org's free-text `label` that covers `game` starts, as a list of numbers; None when
    none does. As ModlistFile in the client's modlist.dart."""
    def parts(v):
        return [int(p) for p in v.split(".") if p.isdigit()]

    def against(bound):  # only as many parts as the bound names: 3.4.x covers every 3.4
        b = parts(bound)
        g = (parts(game) + [0] * len(b))[:len(b)]
        return (g > b) - (g < b)

    for part in label.replace(" ", "").split(","):
        m = re.fullmatch(r"(>=)?(\d[\d.x]*)(\+)?(?:-(\d[\d.x]*))?", part)
        if not m:
            continue
        low = against(m[2])
        if low >= 0 if m[1] or m[3] else low == 0 if m[4] is None else low >= 0 >= against(m[4]):
            return parts(m[2])
    return None


def scan_games(url, builds, scan=scan_release, get=get_json):
    """Scans what a site's link gives; with a file per game version, each build is judged by the one it gets."""
    files = [(label, scan(file)) for label, file in site_files(url, get)]
    if len(files) == 1:
        return files[0][1]
    fits, newest = [], files[-1][1]
    for i, b in enumerate(builds):
        # Of several, the one starting nearest the game, as the client asks for it.
        starts = [(at, r) for label, r in files if (at := label_start(label, b["version"]))]
        mine = max(starts, key=lambda x: x[0])[1] if starts else None
        newest = mine or newest
        if mine and any(lo <= i <= hi for lo, hi in mine["fits"]):
            if fits and fits[-1][1] == i - 1:
                fits[-1][1] = i
            else:
                fits.append([i, i])
    return dict(newest, fits=fits, recommended=builds[fits[-1][1]]["id"] if fits else None)


def run_compat(data, fresh=False):
    """compat over mods.json against the local game index; writes mod-compat.json if it changed.
    Without the index (on GitHub, say), does nothing. Returns problems."""
    if not os.path.exists(GAME_API):
        return []
    if not os.path.exists(GAMECOMPAT):
        raise RuntimeError("tools/GameCompat isn't built")  # before a new index clears the stored results
    with gzip.open(GAME_API, "rt", encoding="utf-8") as f:
        index = json.load(f)
    api = {"builds": index["builds"], "branches": index["branches"]}
    results = {} if fresh or not os.path.exists(MOD_COMPAT) else load(MOD_COMPAT)
    sites, notes = site_mods(data["mods"], api["builds"][-1]["version"])
    changed, problems = compat({"mods": data["mods"] + sites}, results, api,
                               lambda url: scan_games(url, api["builds"]))
    # Other people's broken links and odd files are nobody's to fix here: only printed.
    theirs = tuple(f"{m['id']} `" for m in sites)
    for n in notes + [p for p in problems if p.startswith(theirs)]:
        print(f"note: {n}")
    problems = [p for p in problems if not p.startswith(theirs)]
    if changed:
        with open(MOD_COMPAT, "w", encoding="utf-8") as f:
            json.dump(results, f, indent=1, ensure_ascii=False, sort_keys=True)
            f.write("\n")
    print("mod-compat.json updated" if changed else "mod-compat.json already current")
    return problems


def compat_problems(data, run=run_compat):
    """run_compat, with a failure as one more problem: mods.json is bumped whatever happens here."""
    try:
        return run(data)
    except Exception as e:
        return [f"game builds: check failed: {e}"]


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "check"
    if cmd == "selftest":
        selftest()
        print("selftest ok")
        return 0
    try:
        data = load(MODS_JSON)
    except json.JSONDecodeError as e:
        print(f"mods.json is not valid JSON: {e}")
        return 1
    errors = validate(data)
    for e in errors:
        print(f"error: {e}")
    if errors:
        return 1
    if cmd == "check":
        print(f"mods.json ok ({len(data['mods'])} mods)")
        return 0
    if cmd in ("compat", "backfill"):
        for p in run_compat(data, fresh=cmd == "backfill"):
            print(f"problem: {p}")
        return 0
    if cmd != "update":
        print(__doc__)
        return 2

    changed, problems = update(data)
    sites, notes = site_mods(data["mods"], "")
    counts = github_downloads(data["mods"] + sites)
    if counts and counts != data.get("downloads"):
        data["downloads"], changed = counts, True
    problems += notes
    if changed:
        with open(MODS_JSON, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
    print("mods.json updated" if changed else "mods.json already current")
    problems += compat_problems(data)
    report = argv[2] if len(argv) > 2 else None
    for p in problems:
        print(f"problem: {p}")
    if report:
        if problems:
            with open(report, "w", encoding="utf-8") as f:
                f.write("The daily mods.json check found these problems:\n\n")
                f.writelines(f"- {p}\n" for p in problems)
        elif os.path.exists(report):
            os.remove(report)
    return 0


def selftest():
    # A mod download is capped, stays on https, and can't unpack to more than the cap.
    def refuses(f, *args):
        try:
            f(*args)
        except ValueError:
            return True
        return False
    assert read_capped(io.BytesIO(b"12345"), 5) == b"12345" and refuses(read_capped, io.BytesIO(b"123456"), 5)
    hop = lambda url: HttpsOnly().redirect_request(urllib.request.Request("https://dl/a.zip"), None, 302, "Found", {}, url)
    assert refuses(hop, "http://dl/a.zip") and hop("https://cdn/a.zip").full_url == "https://cdn/a.zip"
    with tempfile.TemporaryDirectory() as d:
        big = os.path.join(d, "big.zip")
        with zipfile.ZipFile(big, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("a.dll", b"0" * 600)
            z.writestr("b.dll", b"0" * 600)
        assert refuses(unpack, big, d, 1000) and not os.path.exists(os.path.join(d, "a.dll"))
        unpack(big, d, 1200)
        assert os.path.getsize(os.path.join(d, "b.dll")) == 600

    # Trouble with the game check is reported and never costs the day's mods.json update.
    def broken(data):
        raise OSError("no dotnet")
    assert compat_problems({}, broken) == ["game builds: check failed: no dotnet"]
    assert compat_problems({}, lambda data: ["x"]) == ["x"]

    # GitHub downloads: every release file, once per repo, by slug; a link names the repo.
    assert github_repo("https://github.com/o/r/releases/download/v1/R.zip") == "o/r"
    assert github_repo("https://github.com/o/r.git") == "o/r" and github_repo("https://git.x/o/r") is None
    gh = [{"assets": [{"download_count": 5}, {"download_count": 2}]}, {"assets": [{"download_count": 7}]}]
    asked = []
    fetch = lambda repo: asked.append(repo) or (gh if repo == "o/r" else [])
    assert github_downloads([{"slug": "A", "repo": "o/r"}, {"slug": "b", "repo": "o/r"}, {"slug": "c"},
                             {"slug": "d", "repo": "o/none"}], fetch, lambda repo: None) == {"a": 14, "b": 14}
    assert asked == ["o/r", "o/none"]
    # A fork counts its original's downloads too.
    assert github_downloads([{"slug": "f", "repo": "me/fork"}], fetch,
                            lambda repo: "o/r" if repo == "me/fork" else None) == {"f": 14}
    assert validate({"mods": [], "downloads": {"a": "x"}}) and not validate({"mods": [], "downloads": {"a": 1}})

    rel = lambda tag, names, pre=False: {
        "tag_name": tag, "prerelease": pre, "draft": False,
        "assets": [{"name": n, "browser_download_url": f"https://dl/{tag}/{n}"} for n in names]}
    releases = [rel("v2.0.0-a1", ["Mod.zip"], pre=True), rel("v1.2.0", ["Mod.zip", "ModMelon.zip"])]

    assert pick(releases, r"^Mod\.zip$", False) == ("1.2.0", "https://dl/v1.2.0/Mod.zip")
    assert pick(releases, r"^Mod\.zip$", True) == ("2.0.0-a1", "https://dl/v2.0.0-a1/Mod.zip")
    assert pick(releases, r"Other", False).startswith("release v1.2.0 has no asset")
    assert pick([rel("latest-alpha", ["Mod.zip"])], "Mod", False)[0] == "latest-alpha"

    assert validate({"mods": [{"id": "A", "slug": "a", "url": "u"}]}) == []
    assert validate({"mods": [{"id": "A", "slug": "a"}]}) == ["mods[0] (A): missing url"]
    assert any("duplicate id" in e for e in validate({"mods": [{"id": "A", "slug": "a", "url": "u"}] * 2}))
    assert validate({"mods": [{"id": "A", "url": "u"}]}) == ["mods[0] (A): missing slug"]
    assert any("bad slug" in e for e in validate({"mods": [{"id": "A", "slug": "Abc", "url": "u"}]}))
    assert any("duplicate slug" in e for e in validate({"mods": [{"id": "A", "slug": "a", "url": "u"}, {"id": "B", "slug": "a", "url": "u"}]}))
    assert any("regex" in e for e in validate({"mods": [{"id": "A", "url": "u", "slug": "a", "repo": "o/r", "asset": "("}]}))
    assert any("unknown field" in e for e in validate({"mods": [{"id": "A", "url": "u", "slug": "a", "urll": "x"}]}))

    data = {"mods": [
        {"id": "A", "url": "https://dl/v1.0.0/Mod.zip", "repo": "o/a", "asset": r"^Mod\.zip$",
         "assetMelon": "Melon", "urlMelon": "old"},
        {"id": "B", "url": "https://dl/v1.0.0/B.zip", "repo": "o/b", "asset": "B"},
        {"id": "C", "url": "https://dead"},
    ]}
    fetch = {"o/a": releases, "o/b": [rel("v9", ["B.zip"])]}.__getitem__
    bad = {"https://dl/v9/B.zip": "HTTP 404", "https://dead": "HTTP 404"}
    changed, problems = update(data, fetch=fetch, check=bad.get)
    a, b = data["mods"][0], data["mods"][1]
    assert changed
    assert (a["url"], a["version"]) == ("https://dl/v1.2.0/Mod.zip", "1.2.0")
    assert (a["urlMelon"], a["versionMelon"]) == ("https://dl/v1.2.0/ModMelon.zip", "1.2.0")
    assert b["url"] == "https://dl/v1.0.0/B.zip" and "version" not in b  # broken new release: kept old
    assert any(p.startswith("B `url`: new release 9 not usable") for p in problems)
    assert any(p.startswith("C `url`: HTTP 404") for p in problems)
    assert update(data, fetch=fetch, check=bad.get)[0] is False  # second run is a no-op

    # validate accepts a hand-written game override
    assert validate({"mods": [{"id": "A", "slug": "a", "url": "u", "game": {"recommended": "15800211"}}]}) == []
    assert any("game" in e for e in validate({"mods": [{"id": "A", "slug": "a", "url": "u", "game": "x"}]}))

    api = {"builds": [{"id": "1"}, {"id": "2"}], "branches": {"public": "2"}}
    res = lambda: {"fits": [[0, 1]], "recommended": "2", "checked": 5, "unchecked": 0}
    mods = {"mods": [
        {"id": "TUFHelper", "url": "https://dl/3.3.0/T.zip", "version": "3.3.0"},
        {"id": "Over", "url": "https://dl/1/O.zip", "version": "1", "game": {"recommended": "15800211"},
         "urlMelon": "https://dl/1/OM.zip", "versionMelon": "1"},
        {"id": "Bad", "url": "https://dl/1/B.zip", "version": "1"},
        {"id": "NoVersion", "url": "https://elsewhere/x.zip"},
    ]}
    calls = []

    def scan(url):
        calls.append(url)
        if "B.zip" in url:
            raise RuntimeError("no .NET assembly among: B.zip")
        return res()

    # test_compat_scans_new_versions_only: 3.2.0 kept, 3.3.0 scanned (its url kept); NoVersion skipped
    old = dict(res(), url="https://dl/3.2.0/T.zip", scanned="2")
    results = {"builds": api["builds"], "branches": api["branches"], "mods": {"TUFHelper": {"default": {"3.2.0": old}}}}
    changed, problems = compat(mods, results, api, scan)
    tuf = results["mods"]["TUFHelper"]["default"]
    assert changed and "https://dl/3.3.0/T.zip" in calls and "https://dl/3.2.0/T.zip" not in calls
    assert set(tuf) == {"3.2.0", "3.3.0"} and tuf["3.3.0"]["url"] == "https://dl/3.3.0/T.zip"
    assert not any("elsewhere" in u for u in calls)
    # test_override_applied: on every variant, and on results stored before the override was written (review I3)
    assert results["mods"]["Over"]["default"]["1"]["recommended"] == "15800211"
    assert results["mods"]["Over"]["melon"]["1"]["recommended"] == "15800211"
    mods["mods"][0]["game"] = {"recommended": "777"}
    assert compat(mods, results, api, scan)[0] and tuf["3.2.0"]["recommended"] == tuf["3.3.0"]["recommended"] == "777"
    del mods["mods"][0]["game"]
    compat(mods, results, api, scan)
    assert tuf["3.2.0"]["recommended"] == "2", "dropping the override restores the scan's own answer"
    # test_scan_bad_asset_is_skipped (Review Focus 4): others still scanned, failure reported
    assert "Bad" not in results["mods"]
    assert problems == ["Bad `url`: couldn't check game builds: no .NET assembly among: B.zip"]
    # nothing new: no scans but the failing one
    calls.clear()
    assert compat(mods, results, api, scan)[0] is False and calls == ["https://dl/1/B.zip"]
    # a new game index rescans every stored release, old ones too (review I4)
    calls.clear()
    compat(mods, results, {"builds": api["builds"] + [{"id": "3"}], "branches": {"public": "3"}}, scan)
    assert "https://dl/3.2.0/T.zip" in calls and len(calls) == 5 and results["branches"] == {"public": "3"}
    assert set(results["mods"]["TUFHelper"]["default"]) == {"3.2.0", "3.3.0"}

    # The mod sites: most downloaded first, one entry per mod, mods.json's own left out; one site down is a note.
    pages = {
        f"{MODLIST}?game=adofai&limit=50&page=1": {"pagination": {"totalPages": 1}, "mods": [
            {"slug": "over", "name": "Overlayer", "downloads": 5, "latestVersion": {"version": "2", "files": [
                {"loader": "melonloader"}, {"loader": "umm"}]}},
            {"slug": "a", "name": "Ours", "downloads": 9, "latestVersion": None}]},
        f"{TUF}?offset=0&limit=100": {"hasMore": False, "mods": [
            {"slug": "big", "name": "Big", "version": "1", "downloadUrl": "https://x/b.zip", "downloadCount": 7},
            {"slug": "overlayer-tuf", "name": "Overlayer", "version": "1", "downloadUrl": "https://x/o.zip"},
            {"slug": "../up", "name": "Bad", "version": "1", "downloadUrl": "https://x/u.zip"},
            {"slug": "gone", "name": "Gone", "version": "1", "downloadUrl": "https://x/g.zip", "deprecatedAfter": "1"}]}}
    sites, notes = site_mods([{"id": "A", "slug": "a"}], "3.4.0", pages.__getitem__)
    assert [m["id"] for m in sites] == ["big", "over"] and notes == []
    assert sites[1]["version"] == sites[1]["versionMelon"] == "2" and sites[1]["urlMelon"].endswith(
        "/over/download?loader=melonloader&platform=macos&gameVersion=3.4.0")
    del pages[f"{TUF}?offset=0&limit=100"]
    sites_up, notes = site_mods([], "3.4.0", pages.__getitem__)
    assert [m["id"] for m in sites_up] == ["a", "over"] and len(notes) == 1
    release = {"assets": [{"name": n, "browser_download_url": f"https://github.com/o/r/{n}"}
                          for n in ("a.dll", "Win.zip", "Mac.zip")]}
    page = "https://github.com/o/r/releases/tag/v1"
    assert site_files(page, lambda url: release) == [(None, "https://github.com/o/r/Mac.zip")]
    assert site_files("https://x/b.zip") == [(None, "https://x/b.zip")]
    assert [pick_zip(("I_2.1.1+adofai_v2.zip", "I_2.1.1+adofai_v3.zip"), n)[-5] for n in (2, 3)] == ["2", "3"]
    assert pick_zip(("M-v2.1-win.zip", "M-v2.1-mac.zip"), 3) == pick_zip(("M-v2.1-win.zip", "M-v2.1-mac.zip"), 2)

    # A file per game version: each build is judged by the one it gets.
    for label, game, want in (("3.4.0", "3.4.0", 1), (">=3.1.0", "2.9.8", 0), ("2.9.8+", "3.1.0", 1), ("any", "3.4.0", 0),
                              ("2.9.5-2.9.8", "2.9.8", 1), ("2.9.5-2.9.8", "3.1.0", 0), ("3.3.1-3.4.x", "3.4.2", 1),
                              ("2.9.5-2.9.8, 3.1.0-3.4.0", "3.2.0", 1), ("3.10.0", "3.1.0", 0)):
        assert bool(label_start(label, game)) == bool(want), (label, game)
    two = {f"{MODLIST}?game=adofai&limit=50&page=1": {"pagination": {"totalPages": 1}, "mods": [
        {"slug": "iridium", "name": "Iridium", "latestVersion": {"version": "2", "files": [
            {"loader": None, "gameVersion": "2.9.5-2.9.8"}, {"loader": None, "gameVersion": ">=3.1.0"}]}}]}}
    url = site_mods([], "3.4.0", two.__getitem__)[0][0]["url"]
    assert url.endswith("&gameVersion=2.9.5-2.9.8|%3E%3D3.1.0")
    builds = [{"id": str(i), "version": v} for i, v in enumerate(("2.9.8", "3.1.0", "3.4.0"))]
    old, new = dict(res(), fits=[[0, 0]], recommended="0"), dict(res(), fits=[[1, 2]], recommended="2")
    merged = scan_games(url, builds, lambda u: new if u.endswith("=%3E%3D3.1.0") else old)
    assert merged["fits"] == [[0, 2]] and merged["recommended"] == "2"
    assert scan_games(url, builds, lambda u: old)["fits"] == [[0, 0]]
    both = f"{MODLIST}/m/download?loader=umm&platform=macos&gameVersion=2.9.8%2B|%3E%3D3.1.0"
    assert scan_games(both, builds, lambda u: new if u.endswith("=%3E%3D3.1.0") else old)["fits"] == [[0, 2]]
    assert scan_games("https://x/b.zip", builds, lambda u: old) is old
    release = {"assets": [{"name": n, "browser_download_url": f"https://github.com/o/r/{n}"} for n in ("I_v2.zip", "I_v3.zip")]}
    assert scan_games(page, builds, lambda u: new if u.endswith("_v3.zip") else old, lambda u: release)["fits"] == [[0, 2]]

    # A result is also kept under what the mod's Info.json says, without touching one already there.
    with tempfile.TemporaryDirectory() as d:
        os.mkdir(os.path.join(d, "Mod"))
        with open(os.path.join(d, "Mod", "Info.json"), "w", encoding="utf-8-sig") as f:
            f.write('{"Id": "BigMod", "Version": "1.0.0"}')
        assert on_disk(d) == ("BigMod", "1.0.0")
        with open(os.path.join(d, "info.json"), "w") as f:
            f.write("{}")
        assert on_disk(d) is None
    results = {"builds": api["builds"], "branches": api["branches"], "mods": {}}
    compat({"mods": sites[:1]}, results, api, lambda url: dict(res(), onDisk=("BigMod", "1.0.0")))
    assert set(results["mods"]) == {"big", "BigMod"} and "onDisk" not in results["mods"]["big"]["default"]["1"]
    assert results["mods"]["BigMod"]["default"]["1.0.0"]["url"] == "https://x/b.zip"


if __name__ == "__main__":
    sys.exit(main(sys.argv))
