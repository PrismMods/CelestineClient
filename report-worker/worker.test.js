import { test } from 'node:test';
import assert from 'node:assert/strict';
import { gzipSync } from 'node:zlib';
import { handle, releases } from './worker.js';

const ok = { limit: async () => ({ success: true }) };
const env = (o = {}) => ({ LIMITER: ok, DISCORD_WEBHOOKS: 'https://discord.test/hook', ...o });
const goodBody = {
  meta: { final: '1.0', os: 'macos', osVersion: '14', game: { version: '2.9' }, loader: 'bepinex',
    mods: [1, 2, 3], note: 'hi @everyone', discord: 'bob' },
  logs: { 'Player.log': 'x' },
};
const post = (body, headers = {}) =>
  new Request('https://x.test/report', { method: 'POST', body, headers });
const gz = (o) => gzipSync(typeof o === 'string' ? o : JSON.stringify(o));
const hook = (status = 204) => {
  const calls = [];
  const f = async (url, init) => { calls.push({ url, init }); return new Response(status === 204 ? null : 'secret text', { status }); };
  return { f, calls };
};

test('rejects GET', async () => {
  const r = await handle(new Request('https://x.test/report'), env());
  assert.equal(r.status, 405);
});

test('rejects oversize', async () => {
  const r = await handle(post(new Uint8Array(5 * 1024 * 1024 + 1)), env());
  assert.equal(r.status, 413);
  const r2 = await handle(post('x', { 'content-length': String(6 * 1024 * 1024) }), env());
  assert.equal(r2.status, 413);
});

test('429 when limited, keyed by CF-Connecting-IP', async () => {
  let key;
  const LIMITER = { limit: async (o) => { key = o.key; return { success: false }; } };
  const r = await handle(post(gz(goodBody), { 'CF-Connecting-IP': '1.2.3.4' }), env({ LIMITER }));
  assert.equal(r.status, 429);
  assert.equal(key, '1.2.3.4');
});

test('400 on bad shape', async () => {
  const bad = [
    { meta: { os: 'x' }, logs: {} },
    { meta: { final: '1' }, logs: {} },
    { meta: { final: '1', os: 'x' }, logs: [] },
    { meta: 'no', logs: {} },
    { meta: { final: '1', os: 'x' } },
  ];
  for (const b of bad) assert.equal((await handle(post(gz(b)), env())).status, 400);
});

test('400 on gzip garbage and bad json', async () => {
  assert.equal((await handle(post('not gzip at all'), env())).status, 400);
  assert.equal((await handle(post(gz('{nope')), env())).status, 400);
});

test('posts an embed and file to the webhook and returns an id', async () => {
  const { f, calls } = hook();
  const r = await handle(post(gz(goodBody)), env(), f);
  assert.equal(r.status, 200);
  const { id } = await r.json();
  assert.match(id, /^[a-z2-7]{8}$/);
  assert.equal(calls[0].url, 'https://discord.test/hook');
  const fd = calls[0].init.body;
  const p = JSON.parse(fd.get('payload_json'));
  assert.equal(p.embeds[0].title, `Report ${id}`);
  const v = Object.fromEntries(p.embeds[0].fields.map((x) => [x.name, x.value]));
  assert.equal(v.OS, 'macos 14');
  assert.equal(v['Game version'], '2.9');
  assert.equal(v.Loader, 'bepinex');
  assert.equal(v.Mods, '3');
  assert.equal(v.Note, 'hi @everyone');
  assert.equal(v.Discord, 'bob');
  const file = fd.get('files[0]');
  assert.equal(file.name, `report-${id}.json`);
  assert.deepEqual(JSON.parse(await file.text()), goodBody);
});

test('never pings: allowed_mentions parse is empty', async () => {
  const { f, calls } = hook();
  await handle(post(gz(goodBody)), env(), f);
  const p = JSON.parse(calls[0].init.body.get('payload_json'));
  assert.deepEqual(p.allowed_mentions, { parse: [] });
});

test('missing fields become a dash and long values are truncated', async () => {
  const { f, calls } = hook();
  const b = { meta: { final: '1', os: 'linux', note: 'n'.repeat(5000) }, logs: {} };
  await handle(post(gz(b)), env(), f);
  const p = JSON.parse(calls[0].init.body.get('payload_json'));
  const v = Object.fromEntries(p.embeds[0].fields.map((x) => [x.name, x.value]));
  assert.equal(v.Note.length, 1024);
  assert.equal(v.Loader, '—');
  assert.equal(v.Mods, '—');
  assert.equal(v['Game version'], '—');
  assert.equal(v.Discord, '—');
});

test('502 when discord fails or throws, without leaking its text', async () => {
  const { f } = hook(500);
  const r = await handle(post(gz(goodBody)), env(), f);
  assert.equal(r.status, 502);
  assert.ok(!(await r.text()).includes('secret'));
  const t = await handle(post(gz(goodBody)), env(), async () => { throw new Error('boom'); });
  assert.equal(t.status, 502);
});

test('413 when a small gzip inflates past the decompressed cap', async () => {
  const r = await handle(post(gz({ meta: goodBody.meta, logs: { a: 'x'.repeat(100000) } })), env(), fetch,
    { decompressed: 50000 });
  assert.equal(r.status, 413);
});

test('413 for a streamed body with no content-length over the body cap', async () => {
  let pulled = 0;
  const body = new ReadableStream({
    pull(c) { pulled++; c.enqueue(new Uint8Array(1000)); if (pulled > 1000) c.close(); },
  });
  const req = new Request('https://x.test/report', { method: 'POST', body, duplex: 'half' });
  const r = await handle(req, env(), fetch, { body: 5000 });
  assert.equal(r.status, 413);
  assert.ok(pulled < 20);
});

test('attachment falls back to the gzip over the file limit', async () => {
  const { f, calls } = hook();
  await handle(post(gz(goodBody)), env(), f, { file: 10 });
  const file = calls[0].init.body.get('files[0]');
  assert.match(file.name, /^report-[a-z2-7]{8}\.json\.gz$/);
  assert.equal(file.type, 'application/gzip');
});

test('405 carries Allow: POST', async () => {
  const r = await handle(new Request('https://x.test/report'), env());
  assert.equal(r.headers.get('allow'), 'POST');
});

test('posts to every webhook; one taking it is enough', async () => {
  const calls = [];
  const f = async (url) => { calls.push(url); return new Response(null, { status: url.endsWith('a') ? 500 : 204 }); };
  const r = await handle(post(gz(goodBody)), env({ DISCORD_WEBHOOKS: 'https://d.test/a, https://d.test/b \n' }), f);
  assert.equal(r.status, 200);
  assert.deepEqual(calls, ['https://d.test/a', 'https://d.test/b']);
  const none = await handle(post(gz(goodBody)), env({ DISCORD_WEBHOOKS: 'https://d.test/a' }), f);
  assert.equal(none.status, 502);
});

// ---- releases ----

const MODS = 'https://raw.test/mods.json';
const renv = { MODS_JSON: MODS, GITHUB_TOKEN: 'tok' };
const memCache = () => {
  const m = new Map();
  return { match: async (k) => m.get(k)?.clone(), put: async (k, r) => { m.set(k, r); } };
};
const gh = (status = 200) => {
  const calls = [];
  const f = async (url, init) => {
    calls.push({ url, init });
    if (url === MODS) return Response.json({ mods: [{ repo: 'Owner/Mod' }, { repo: 'a/b', repoMelon: 'c/melon' }, { id: 'none' }] });
    return new Response(status === 200 ? '[{"tag_name":"v1"}]' : 'nope', { status });
  };
  return { f, calls };
};
const get = (path) => new Request(`https://x.test${path}`);

test('releases: only repos named in mods.json, nothing asked of GitHub otherwise', async () => {
  const { f, calls } = gh();
  for (const p of ['/releases/evil/repo', '/releases/owner', '/releases/../x/y', '/elsewhere']) {
    assert.equal((await releases(get(p), renv, f, memCache())).status, 404, p);
  }
  assert.ok(calls.every((c) => c.url === MODS));
});

test("releases: the app's own repos, without reading mods.json", async () => {
  const { f, calls } = gh();
  for (const p of ['/releases/PrismMods/CelestineClient', '/releases/PrismMods/Celestine', '/releases/modlist-org/NeoUMM']) {
    assert.equal((await releases(get(p), renv, f, memCache())).status, 200, p);
  }
  assert.ok(calls.every((c) => c.url !== MODS));
});

test("releases: passes GitHub's list through, asked with the token", async () => {
  const { f, calls } = gh();
  const r = await releases(get('/releases/owner/mod'), renv, f, memCache());
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), [{ tag_name: 'v1' }]);
  const c = calls.find((x) => x.url.startsWith('https://api.github.com/'));
  assert.equal(c.url, 'https://api.github.com/repos/owner/mod/releases?per_page=30');
  assert.equal(c.init.headers.authorization, 'Bearer tok');
  assert.equal((await releases(get('/releases/c/melon'), renv, f, memCache())).status, 200);
});

test('releases: an answer is kept, a failure is not', async () => {
  const cache = memCache();
  const { f, calls } = gh();
  await releases(get('/releases/owner/mod'), renv, f, cache);
  await releases(get('/releases/owner/mod'), renv, f, cache);
  assert.equal(calls.length, 2); // mods.json once, GitHub once
  const bad = gh(403);
  const c2 = memCache();
  assert.equal((await releases(get('/releases/owner/mod'), renv, bad.f, c2)).status, 502);
  await releases(get('/releases/owner/mod'), renv, bad.f, c2);
  assert.equal(bad.calls.filter((x) => x.url !== MODS).length, 2);
});

test('releases: 502 when mods.json cannot be read', async () => {
  const f = async () => new Response('x', { status: 500 });
  assert.equal((await releases(get('/releases/owner/mod'), renv, f, memCache())).status, 502);
});

test('a mod report names its mod instead of the app', async () => {
  const { f, calls } = hook();
  const body = { meta: { mod: 'Topaz 1.4.0', os: 'macos', loader: 'celestine', note: 'n' }, logs: { 'TopazLog.txt': 'x' } };
  const r = await handle(post(gz(body)), env(), f);
  assert.equal(r.status, 200);
  const { id } = await r.json();
  const p = JSON.parse(calls[0].init.body.get('payload_json'));
  assert.equal(p.embeds[0].title, `Report ${id} · Topaz 1.4.0`);
  const v = Object.fromEntries(p.embeds[0].fields.map((x) => [x.name, x.value]));
  assert.equal(v.Loader, 'celestine');
  // A suggestion from the mod's menu: its own title, and no logs is fine.
  const r3 = await handle(post(gz({ meta: { mod: 'Topaz 1.4.0', os: 'macos', kind: 'suggestion', note: 'idea' }, logs: {} })), env(), f);
  assert.equal(r3.status, 200);
  const p3 = JSON.parse(calls[1].init.body.get('payload_json'));
  assert.equal(p3.embeds[0].title, `Suggestion ${(await r3.json()).id} · Topaz 1.4.0`);
  // Neither an app nor a mod: not a report.
  const r2 = await handle(post(gz({ meta: { os: 'macos' }, logs: {} })), env(), f);
  assert.equal(r2.status, 400);
});
