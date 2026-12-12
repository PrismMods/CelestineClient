#!/usr/bin/env python3
"""Validate mods.json and keep its GitHub-hosted entries on their newest release.

    update_mods.py check             validate mods.json (syntax + fields)
    update_mods.py update [REPORT]   bump tracked entries, rewrite mods.json, and
                                     write broken links to REPORT (deleted if none)
    update_mods.py compat            scan new mod releases for the game builds they fit
                                     (compat/mod-compat.json, from compat/game-api.json.gz,
                                     which CI decrypts from game-api.json.gz.enc)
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
import urllib.request

ROOT = os.path.join(os.path.dirname(__file__), "..", "..")
MODS_JSON = os.path.join(ROOT, "mods.json")
GAME_API = os.path.join(ROOT, "compat", "game-api.json.gz")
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
BOOL_FIELDS = {"v2", "v3", "jalib", "prerelease"}


def validate(data):
    """Returns a list of problems; empty means the file is usable by the apps."""
    if not isinstance(data, dict) or not isinstance(data.get("mods"), list):
        return ['top level must be {"mods": [...]}']
    errors, seen, seen_slugs = [], set(), set()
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
        elif not re.fullmatch(r"[a-z0-9][a-z0-9._-]*", slug):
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
        f"https://api.github.com/repos/{repo}/releases?per_page=20",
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


def compat(data, results, api, scan):
    """Scans each (mod, variant, version) missing from results; results is mod-compat.json, changed in place.
    Each result keeps its download url, so a new game index (other builds) rescans every stored release, old ones
    too. An entry's "game": {"recommended"} override is applied to all its results on every run.
    Returns (changed, problems)."""
    changed, problems, todo = False, [], {}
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
        if version in results["mods"].get(mod_id, {}).get(variant, {}):
            continue
        try:
            result = scan(url)
        except Exception as e:
            problems.append(f"{mod_id} `{VARIANTS[variant][0]}`: couldn't check game builds: {e}")
            continue
        result.update(url=url, scanned=result["recommended"])
        results["mods"].setdefault(mod_id, {}).setdefault(variant, {})[version] = result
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


def scan_release(url):
    """Runs `GameCompat check` on one release; returns its mod-compat.json result."""
    with tempfile.TemporaryDirectory() as d:
        fetch_asset(url, d)
        cmd = ["dotnet", GAMECOMPAT, "check", GAME_API, d]
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
        if p.returncode != 0:
            raise RuntimeError((p.stderr or p.stdout).strip() or f"exit {p.returncode}")
        if p.stderr.strip():
            print(f"note: {url}: {p.stderr.strip()}")
        return json.loads(p.stdout)


def run_compat(data, fresh=False):
    """compat over mods.json against the committed game index; writes mod-compat.json if it changed.
    Without an index yet (it is built by hand), does nothing. Returns problems."""
    if not os.path.exists(GAME_API):
        return []
    if not os.path.exists(GAMECOMPAT):
        raise RuntimeError("tools/GameCompat isn't built")  # before a new index clears the stored results
    with gzip.open(GAME_API, "rt", encoding="utf-8") as f:
        index = json.load(f)
    api = {"builds": index["builds"], "branches": index["branches"]}
    results = {} if fresh or not os.path.exists(MOD_COMPAT) else load(MOD_COMPAT)
    changed, problems = compat(data, results, api, scan_release)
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
    res = lambda: {"fits": [[0, 1]], "recommended": "2", "checked": 5, "unchecked": 0, "missing": []}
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


if __name__ == "__main__":
    sys.exit(main(sys.argv))
