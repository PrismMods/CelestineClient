import { test } from 'node:test';
import assert from 'node:assert/strict';
import { gzipSync } from 'node:zlib';
import { handle } from './worker.js';

const ok = { limit: async () => ({ success: true }) };
const env = (o = {}) => ({ LIMITER: ok, DISCORD_WEBHOOK: 'https://discord.test/hook', ...o });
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
