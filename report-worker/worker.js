const LIMITS = { body: 5 * 1024 * 1024, decompressed: 16 * 1024 * 1024, file: 9 * 1024 * 1024 };
const ALPHABET = 'abcdefghijklmnopqrstuvwxyz234567';

const reply = (status, body = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

const newId = () =>
  Array.from(crypto.getRandomValues(new Uint8Array(8)), (b) => ALPHABET[b % 32]).join('');

const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const str = (v) => typeof v === 'string' && v !== '';
const field = (name, v) => ({
  name,
  value: (v === undefined || v === null || v === '' ? '—' : String(v)).slice(0, 1024),
  inline: true,
});

class TooBig extends Error {}

// Read a stream into one Uint8Array, cancelling as soon as it passes max.
async function readCapped(stream, max) {
  const reader = stream.getReader();
  const parts = [];
  let n = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    n += value.length;
    if (n > max) {
      await reader.cancel().catch(() => {});
      throw new TooBig();
    }
    parts.push(value);
  }
  const out = new Uint8Array(n);
  let o = 0;
  for (const p of parts) { out.set(p, o); o += p.length; }
  return out;
}

export async function handle(request, env, fetchImpl = fetch, limits = {}) {
  const lim = { ...LIMITS, ...limits };
  if (request.method !== 'POST' || new URL(request.url).pathname !== '/report')
    return new Response(null, { status: 405, headers: { allow: 'POST' } });

  if (Number(request.headers.get('content-length')) > lim.body) return reply(413);
  let gzBytes;
  try {
    gzBytes = request.body ? await readCapped(request.body, lim.body) : new Uint8Array(0);
  } catch (e) {
    if (e instanceof TooBig) return reply(413);
    return reply(400);
  }

  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  if (!(await env.LIMITER.limit({ key: ip })).success) return reply(429);

  let json, data;
  try {
    json = await readCapped(
      new Blob([gzBytes]).stream().pipeThrough(new DecompressionStream('gzip')), lim.decompressed);
  } catch (e) {
    return reply(e instanceof TooBig ? 413 : 400);
  }
  try {
    data = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(json));
  } catch {
    return reply(400);
  }
  if (!isObj(data)) return reply(400);
  const { meta, logs } = data;
  // From the app (meta.final, its version) or from a mod's own menu (meta.mod, "Topaz 1.4.0").
  if (!isObj(meta) || !(str(meta.final) || str(meta.mod)) || !str(meta.os) || !isObj(logs)) return reply(400);

  const id = newId();
  const os = [meta.os, meta.osVersion].filter(str).join(' ');
  const payload = {
    allowed_mentions: { parse: [] },
    embeds: [{
      // A mod menu's Suggest sends meta.kind "suggestion": an idea, no logs.
      title: (`${meta.kind === 'suggestion' ? 'Suggestion' : 'Report'} ${id}` + (str(meta.mod) ? ` · ${meta.mod}` : '')).slice(0, 256),
      fields: [
        field('OS', os),
        field('Game version', meta.game?.version),
        field('Loader', meta.loader),
        field('Mods', Array.isArray(meta.mods) ? meta.mods.length : undefined),
        field('Note', meta.note),
        field('Discord', meta.discord),
      ],
    }],
  };
  const form = new FormData();
  form.set('payload_json', JSON.stringify(payload));
  if (json.length > lim.file) {
    form.set('files[0]', new Blob([gzBytes], { type: 'application/gzip' }), `report-${id}.json.gz`);
  } else {
    form.set('files[0]', new Blob([json], { type: 'application/json' }), `report-${id}.json`);
  }

  // Every channel gets it; one taking it is enough.
  const hooks = (env.DISCORD_WEBHOOKS ?? '').split(/[\s,]+/).filter(Boolean);
  let sent = false;
  for (const [i, url] of hooks.entries()) {
    try {
      const r = await fetchImpl(url, { method: 'POST', body: form });
      sent = r.ok || sent;
      // Discord's own reason, for `wrangler tail`; never the webhook URL.
      if (!r.ok) console.error(`webhook ${i + 1}: HTTP ${r.status} ${(await r.text()).slice(0, 300)}`);
    } catch (e) {
      console.error(`webhook ${i + 1}: ${e}`); // the next channel may still take it
    }
  }
  return sent ? reply(200, { id }) : reply(502);
}

// ---- GET /releases/<owner>/<repo>: GitHub's releases of a mod, for the app's
// version picker, or of the app and the loaders it installs, for its update
// checks. Asked with a token and kept an hour, so users never meet GitHub's
// 60-an-hour limit (players behind one address share it); only repos mods.json
// names and the app's own, so it is no open proxy.

const OWN = new Set(['prismmods/celestineclient', 'prismmods/celestine', 'modlist-org/neoumm']);

const HOUR = 3600;
const RELEASES = /^\/releases\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)$/;

// The cached answer for [key], else [make]'s, kept only when it is a 200.
async function cached(cache, key, make) {
  const hit = await cache.match(key);
  if (hit) return hit;
  const r = await make();
  if (r.status === 200) await cache.put(key, r.clone());
  return r;
}

const keep = (body) =>
  new Response(body, { headers: { 'content-type': 'application/json', 'cache-control': `max-age=${HOUR}` } });

// The repos mods.json names (lowercase), or null when it can't be read.
async function listed(env, fetchImpl, cache) {
  try {
    const r = await cached(cache, env.MODS_JSON, async () => {
      const m = await fetchImpl(env.MODS_JSON);
      return m.ok ? keep(await m.text()) : reply(502);
    });
    if (r.status !== 200) return null;
    const { mods } = await r.json();
    return new Set(mods.flatMap((m) => [m.repo, m.repoMelon]).filter((s) => typeof s === 'string')
      .map((s) => s.toLowerCase()));
  } catch {
    return null;
  }
}

export async function releases(request, env, fetchImpl = fetch, cache = caches.default) {
  const m = RELEASES.exec(new URL(request.url).pathname);
  if (!m || m[1].startsWith('.') || m[2].startsWith('.')) return reply(404);
  const repo = `${m[1]}/${m[2]}`.toLowerCase();
  if (!OWN.has(repo)) {
    const repos = await listed(env, fetchImpl, cache);
    if (!repos) return reply(502);
    if (!repos.has(repo)) return reply(404);
  }
  // ponytail: no rate limit here; the hour's cache means a flood costs GitHub nothing.
  return cached(cache, `https://releases.celestine/${repo}`, async () => {
    try {
      const g = await fetchImpl(`https://api.github.com/repos/${repo}/releases?per_page=30`, {
        headers: {
          accept: 'application/vnd.github+json',
          authorization: `Bearer ${env.GITHUB_TOKEN}`,
          'user-agent': 'celestine-worker',
        },
      });
      return g.ok ? keep(await g.text()) : reply(502);
    } catch {
      return reply(502);
    }
  });
}

export default {
  fetch: (r, env) => (r.method === 'GET' && new URL(r.url).pathname.startsWith('/releases/')
    ? releases(r, env)
    : handle(r, env)),
};
