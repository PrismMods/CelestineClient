# Celestine Client report Worker

Receives the app's "Report a problem" upload (`POST /report`, a gzip of
`{meta, logs}`), checks it, and posts an embed plus the JSON as an attachment
to a Discord channel through a webhook. Replies `{"id": "<8 chars>"}`.
Nothing is stored server-side. Mentions in a report never ping anyone.

Limits: 5 MB body, 2 reports per minute per IP (per Cloudflare location).
The `namespace_id` in `wrangler.toml` is only a unique number for your
account's rate limiter; you can keep `1001`.

## Deploy (owner)

    cd report-worker && npx wrangler deploy
    npx wrangler secret put DISCORD_WEBHOOK

Paste the webhook URL when asked. Then set `reportEndpoint` in
`core/lib/src/version.dart` to the deployed URL plus `/report`.

## Test

    node --test report-worker/
