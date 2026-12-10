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
  if (json.length > lim.file) {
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
