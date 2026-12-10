const MAX_BODY = 5 * 1024 * 1024;
const MAX_JSON = 64 * 1024 * 1024; // zip-bomb guard on the decompressed size
const FILE_LIMIT = 9 * 1024 * 1024;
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

async function gunzip(bytes) {
  const reader = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip')).getReader();
  const parts = [];
  let n = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    n += value.length;
    if (n > MAX_JSON) throw new Error('too big');
    parts.push(value);
  }
  return new Blob(parts);
}

export async function handle(request, env, fetchImpl = fetch) {
  if (request.method !== 'POST' || new URL(request.url).pathname !== '/report') return reply(405);

  const declared = Number(request.headers.get('content-length'));
  if (declared > MAX_BODY) return reply(413);
  const gzBytes = new Uint8Array(await request.arrayBuffer());
  if (gzBytes.length > MAX_BODY) return reply(413);

  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  if (!(await env.LIMITER.limit({ key: ip })).success) return reply(429);

  let json, data;
  try {
    json = await gunzip(gzBytes);
    data = JSON.parse(await json.text());
  } catch {
    return reply(400);
  }
  const { meta, logs } = data ?? {};
  if (!isObj(meta) || !str(meta.final) || !str(meta.os) || !isObj(logs)) return reply(400);

  const id = newId();
  const os = [meta.os, meta.osVersion].filter(str).join(' ');
  const payload = {
    allowed_mentions: { parse: [] },
    embeds: [{
      title: `Report ${id}`.slice(0, 256),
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
  if (json.size > FILE_LIMIT) {
    form.set('files[0]', new Blob([gzBytes], { type: 'application/gzip' }), `report-${id}.json.gz`);
  } else {
    form.set('files[0]', new Blob([json], { type: 'application/json' }), `report-${id}.json`);
  }

  try {
    const r = await fetchImpl(env.DISCORD_WEBHOOK, { method: 'POST', body: form });
    if (!r.ok) return reply(502);
  } catch {
    return reply(502);
  }
  return reply(200, { id });
}

export default { fetch: (r, env) => handle(r, env) };
