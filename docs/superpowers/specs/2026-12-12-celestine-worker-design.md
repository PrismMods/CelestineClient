# Celestine Worker: reports and a releases proxy

Approved by the owner 2026-12-12 ("build it").

## Why

- The Report button has never worked: `report-worker/` was written but never
  deployed, so `reportEndpoint` is empty.
- The Installed tab's version picker asks GitHub's API directly, which allows
  60 unsigned requests an hour per IP. A proxy with a token (5,000/hour) and an
  hour of caching takes that limit off users.

## Approaches

1. **One Worker, two routes** (picked): the existing report Worker, renamed
   `celestine`, also serves `GET /releases/<owner>/<repo>`. One deploy, one
   address.
2. Two Workers: same code split in two; two deploys and two addresses for
   nothing.
3. Release lists in mods.json via the daily CI: no Worker for releases, but up
   to a day stale. The owner picked the proxy.

## Design

**Reports** (`POST /report`): unchanged checks (5 MB body, 16 MB unzipped,
2/min per IP, mentions never ping). Posts the embed and file to every URL in
the `DISCORD_WEBHOOKS` secret (one per line; the owner's two private
channels). Replies `{id}` when at least one webhook accepts it, else 502.

**Releases** (`GET /releases/<owner>/<repo>`):
- Answers only for a repo named in mods.json (`repo` or `repoMelon`), read from
  the raw mods.json URL; anything else is 404, so it is no open proxy.
- Fetches `api.github.com/repos/<owner>/<repo>/releases?per_page=30` with the
  `GITHUB_TOKEN` secret (a token with no permissions) and passes GitHub's JSON
  through unchanged, so the app parses it as before.
- Caches answers (and mods.json) for an hour with the Cache API.
- GitHub failing is a 502; the app then asks GitHub directly.

**App**: `releasesProxy` in `core/lib/src/version.dart` (empty until deployed).
`GithubRelease.all` tries it first, then GitHub's API.

**Owner-only steps**: Cloudflare sign-in, the two webhook URLs, the GitHub
token. Nobody else sees or types them.

## Not in scope

Storing reports, a report UI, or proxying anything but release lists.
