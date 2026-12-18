# Celestine Worker

One Cloudflare Worker for Celestine Client:

- `POST /report`: the app's "Report a problem" upload (a gzip of
  `{meta, logs}`), and the same from a Prism mod's menu, which sends `meta.mod`
  ("Topaz 1.4.0") in place of the app's `meta.final`; a mod menu's Suggest adds
  `meta.kind: "suggestion"` (titled "Suggestion" instead of "Report", no logs). Checked, then posted as an embed plus the JSON file to every
  Discord webhook in `DISCORD_WEBHOOKS` (URLs separated by spaces or commas). Replies
  `{"id": "<8 chars>"}` once any channel takes it. Nothing is stored here, and
  mentions in a report never ping anyone. Limits: 5 MB body, 2 reports a
  minute per IP (per Cloudflare location).
- `GET /releases/<owner>/<repo>`: GitHub's release list for a repo that
  mods.json (`MODS_JSON`) names, or for the app's own (CelestineClient,
  Celestine, NeoUMM), asked with `GITHUB_TOKEN` and kept an hour. The app's
  version picker and its update checks use it so users never meet GitHub's
  60-an-hour limit, which players behind one address share; anything else is a
  404.

The webhooks should go to private channels: reports carry users' logs, notes
and Discord names.

## Deploy (owner)

    cd report-worker
    npx wrangler login
    npx wrangler deploy
    npx wrangler secret put DISCORD_WEBHOOKS    # paste both webhook URLs on one line, a space between
    npx wrangler secret put GITHUB_TOKEN        # a fine-grained token with no permissions

Then set `reportEndpoint` (`…/report`) and `releasesProxy` (`…/releases`) in
`core/lib/src/version.dart` to the deployed address.

## Test

    node --test report-worker/
