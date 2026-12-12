'use strict';
// Celestine Client's window. It shows what the backend reports and sends what the user
// asks for; every decision about files, loaders and mods is the backend's.
// Backend and catalog text is untrusted: it only ever reaches the page as
// text nodes, through h().

const $ = (sel) => document.querySelector(sel);

let lang = (() => {
  try {
    const saved = localStorage.getItem('lang');
    if (saved === 'en' || saved === 'ko') return saved;
  } catch {}
  return /^ko\b/i.test(navigator.language) ? 'ko' : 'en';
})();

const S = {
  tab: 'home',
  version: '',
  update: null, // the newer version, when there is one
  doctor: null, // what's wrong with the installation, once known
  celestine: false, // whether the Celestine loader can be downloaded
  state: null,
  stateError: null,
  catalog: null,
  catalogError: null,
  catalogAt: 0,
  installed: null,
  installedError: null,
  history: [],
  queue: [], // the `pending` query: changes waiting for the game to close
  failed: null,
  starting: 0, // when Play asked Steam for the game, until it is seen running
  slow: false, // Steam was asked, but the game never showed
  job: null, // {id, op, key, lines, progress, subtitle, code}
  notice: null, // a dismissible error line
  stuck: false, // that line is about the game not quitting, so it offers Force quit
  preview: null, // the migration preview: {method, re, plan, error, move}
  then: null, // the mod install to start once a loader switch succeeds
  panel: null, // that switch's finished panel, kept while the install runs
  confirm: null, // {text, hint, ok, danger, twoStep, armed, onOk}
  search: '',
  category: null,
  card: null, // the slug whose card is open
  branches: {}, // slug -> 'loading' | [{name, beta, version}]
  versions: {}, // slug -> 'loading' | [{tag, version, beta}], a mod's GitHub releases
  build: {}, // slug -> the branch picked on its row
  historyOpen: false, // Recent changes on Installed
  report: null, // {status: idle | sent | failed | saved, id, error, path}
  fatal: null, // the backend's exit code once it died
};

// ---- Strings ----

function t(key, args = {}) {
  const s = STRINGS[lang][key] ?? STRINGS.en[key] ?? key;
  return s.replace(/\{(\w+)\}/g, (m, k) => (k in args ? String(args[k]) : m));
}

// The singular key (key + '1') when n is 1.
const tn = (key, n, args = {}) =>
  t(n === 1 && STRINGS.en[key + '1'] ? key + '1' : key, { n, ...args });

// A backend log line in the current language when it carries a known key.
const lineText = (l) => (l.key && STRINGS[lang][l.key] ? t(l.key, l.args) : plain(l.text));

// Text without a key, such as an install script's, by the log_ string whose English it reads as.
const PLAIN = Object.entries(STRINGS.en).filter(([k]) => k.startsWith('log_')).map(([key, en]) => ({
  key,
  names: [...en.matchAll(/\{(\w+)\}/g)].map((m) => m[1]),
  re: new RegExp(`^${en.replace(/[.*+?^$()|[\]\\]/g, '\\$&').replace(/\{\w+\}/g, '(.+)')}$`),
}));
function plain(text) {
  if (lang === 'en' || !text) return text;
  const [, number, rest] = /^(\d+\. )?([^]*)$/.exec(text);
  for (const { key, names, re } of PLAIN) {
    const m = re.exec(rest);
    if (m) return (number ?? '') + t(key, Object.fromEntries(names.map((n, i) => [n, m[i + 1]])));
  }
  return text;
}

function ago(when) {
  const s = (Date.now() - new Date(when)) / 1000;
  if (s > 7 * 86400) return new Date(when).toLocaleDateString(lang);
  const rtf = new Intl.RelativeTimeFormat(lang, { numeric: 'auto' });
  for (const [unit, n] of [['day', 86400], ['hour', 3600], ['minute', 60]]) {
    if (s >= n) return rtf.format(-Math.floor(s / n), unit);
  }
  return t('justNow');
}


// ---- Bridge ----

let nextId = 1;
const waiting = new Map();

function request(op, args = {}) {
  const id = nextId++;
  return new Promise((resolve) => {
    waiting.set(id, resolve);
    window.webkit.messageHandlers.amm.postMessage(JSON.stringify({ v: 1, id, op, args }));
  });
}

// WebKit won't follow a file:// link outside the page's folder, so the backend opens logs and folders.
const openPath = (path) => request('openPath', { path });

window.amm = {
  receive(m) {
    if ('ok' in m) {
      const resolve = waiting.get(m.id);
      waiting.delete(m.id);
      resolve?.(m);
      return;
    }
    if (m.event === 'hello') S.version = m.version;
    else if (S.job && m.job === S.job.id) jobEvent(m);
    render();
  },
  backendDied(code) {
    S.fatal = code;
    render();
  },
};

// While the game runs or is starting, or Steam is closing, re-read the state
// every 3 s, so Play follows it. Changes queued while ADOFAI runs apply once it closes (R30):
// once it is seen closed with changes still queued and no job running, apply
// them. The "Apply now" beside the queue is the fallback.
const START_LIMIT = 60000; // Steam may need to open and log in first
let watching = 0;
let closed = false; // the game was seen closing, and the queue wasn't looked at since
function gotState(s) {
  const wasRunning = S.state?.gameRunning;
  S.state = s;
  if (s) closed = !s.gameRunning && (closed || !!wasRunning);
  if (closed && S.stuck) {
    S.notice = null;
    S.stuck = false;
  }
  // A job can be running, such as the one that quit the game: its end reads the state again.
  if (closed && !busy()) {
    closed = false;
    if (s.pendingCount > 0) runJob('pendingApply', { restart: false }, 'apply');
  }
  if (s?.gameRunning) {
    S.starting = 0;
    S.slow = false;
  }
  if (s?.steam === 'stuck') S.starting = 0; // Home says why the game won't come
  if (s?.gameRunning || S.starting || s?.steam) {
    watching ||= setInterval(watch, 3000);
  } else {
    clearInterval(watching);
    watching = 0;
  }
}

function watch() {
  // Nobody is looking and nothing waits: leave the game alone.
  if (document.hidden && !S.starting && !S.state?.pendingCount) return;
  request('state').then((r) => {
    if (!r.ok) return;
    const was = S.state;
    if (S.starting && Date.now() - S.starting > START_LIMIT) {
      S.starting = 0;
      S.slow = !r.data.gameRunning;
      render();
    }
    gotState(r.data);
    // A redraw takes the focus off a button, so only for news.
    if (JSON.stringify(was) === JSON.stringify(r.data)) return;
    render();
    // What failed to load, say, or that Steam is stuck.
    if (((was?.gameRunning && !r.data.gameRunning) || was?.steam !== r.data.steam) && !busy()) refresh();
  });
}

// Resolves once the new state is in.
function refresh() {
  const state = request('state').then((r) => {
    gotState(r.ok ? r.data : null);
    S.stateError = r.ok ? null : r.error;
    render();
  });
  for (const [op, key, fallback] of [
    ['installed', 'installed', null],
    ['history', 'history', []],
    ['pending', 'queue', []],
    ['failed', 'failed', null],
    ['doctor', 'doctor', null],
  ]) {
    request(op).then((r) => {
      S[key] = r.ok ? r.data : fallback;
      if (op === 'installed') S.installedError = r.ok ? null : r.error;
      if (op === 'installed' && r.ok) {
        for (const m of r.data.on) if (m.slug && m.recorded && !(m.slug in S.versions)) loadVersions(m.slug);
      }
      render();
    });
  }
  return state;
}

// Keeps the list it has while a new one loads.
function loadCatalog() {
  S.catalogError = null;
  render();
  request('catalog').then((r) => {
    if (r.ok) {
      S.catalog = r.data;
      S.catalogAt = Date.now();
      for (const e of r.data.entries) if (e.modlist && !(e.slug in S.branches)) loadBranches(e.slug);
    } else {
      S.catalogError = r.error;
    }
    render();
  });
}

// Once per mod and session (the Celestine Worker keeps the lists an hour).
function loadVersions(slug) {
  S.versions[slug] = 'loading';
  request('versions', { slug }).then((r) => {
    S.versions[slug] = r.ok ? r.data : [];
    render();
  });
}

function loadBranches(slug) {
  S.branches[slug] = 'loading';
  request('branches', { slug }).then((r) => {
    S.branches[slug] = r.ok ? r.data : [];
    render();
  });
}

// ---- Jobs ----

const busy = () => S.job != null && S.job.code == null;

async function runJob(op, args, key) {
  if (busy()) return;
  S.notice = null;
  S.stuck = false;
  // The job id is the id of the request that starts it.
  S.job = { id: nextId, op, key, lines: [], progress: null, subtitle: '', code: null };
  render();
  const r = await request(op, args);
  if (!r.ok) {
    S.job = null;
    S.then = null; // a switch that never ran must not install later
    S.notice = r.error === 'busy' ? t('busy') : r.error;
    render();
  }
}

function jobEvent(m) {
  const j = S.job;
  if (m.event === 'log') j.lines.push(m);
  else if (m.event === 'progress') j.progress = m;
  else if (m.event === 'subtitle') j.subtitle = m.text;
  else if (m.event === 'done') {
    j.code = m.code;
    j.progress = null;
    if (j.op === 'play' && j.code === 0) S.starting = Date.now();
    const state = refresh();
    if (j.op.startsWith('loader')) {
      loadCatalog(); // which mods need another loader has changed
      const next = S.then;
      S.then = null;
      // Exit code 0 isn't proof of the switch: install only once the game
      // reads as on MelonLoader. Otherwise the switch's log stays as it is.
      if (next && j.code === 0) {
        state.then(() => {
          if (S.state?.loader !== 'melonLoader' || busy()) return;
          if (S.job === j) {
            S.panel = j;
            S.job = null;
          }
          next();
        });
      }
      return; // its panel stays until Done
    }
    S.job = null;
    if (j.op.startsWith('report')) reportDone(j);
    else if (j.code !== 0) {
      S.notice = j.lines.filter((l) => l.level === 'error').map(lineText).join('\n') || t('failed');
      S.stuck = j.op === 'quitGame';
    }
  }
}

// ---- DOM ----

const kids = (list) => list.flat(Infinity).filter((k) => k != null && k !== false && k !== '');

function h(tag, props, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props ?? {})) {
    if (v == null || v === false) continue;
    if (typeof v === 'function') el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids(children));
  return el;
}

const fill = (el, ...children) => el.replaceChildren(...kids(children));
const dim = (text, cls = '') => h('div', { class: `dim ${cls}` }, text);
const label = (text) => h('div', { class: 'label' }, text);

// An action button; every one is disabled while a job runs unless [always].
const btn = (text, onclick, cls = '', always = false) =>
  h('button', { class: `btn ${cls}`, onclick, disabled: !always && busy() }, text);

function meter(fraction) {
  if (fraction == null) return null;
  return h('span', { class: 'meter' }, h('span', { style: `width:${Math.round(fraction * 100)}%` }));
}

// The running job's progress in place of [nodes] when the job is [key]'s.
function slot(key, ...nodes) {
  if (!busy() || S.job.key !== key) return nodes;
  const f = S.job.progress?.fraction;
  return h('span', { class: 'prog dim' }, meter(f), f == null ? t('running') : `${Math.round(f * 100)}%`);
}

const rowClass = (key) => (busy() && S.job.key === key ? 'row sel' : 'row');

function ask(c) {
  S.confirm = c;
  render();
}

// ---- Render ----

let timer = 0;
function render() {
  timer ||= setTimeout(() => {
    timer = 0;
    draw();
  }, 16);
}

function draw() {
  document.documentElement.lang = lang;
  for (const el of document.querySelectorAll('[data-t]')) el.textContent = t(el.dataset.t);
  for (const el of document.querySelectorAll('[data-tp]')) el.placeholder = t(el.dataset.tp);
  for (const b of document.querySelectorAll('[data-tab]')) {
    b.classList.toggle('on', b.dataset.tab === S.tab);
    b.setAttribute('aria-current', b.dataset.tab === S.tab ? 'page' : 'false');
    // data-t above just reset the text, so a badge never doubles up.
    const bad = b.dataset.tab === 'loader' ? S.doctor?.filter((x) => x.problem).length
      : b.dataset.tab === 'installed' && S.installed ? loadProblems().length : 0;
    if (bad) b.append(h('span', { class: 'badge', role: 'img', 'aria-label': tn(b.dataset.tab === 'loader' ? 'nProblems' : 'failedTitle', bad) }, String(bad)));
  }
  for (const b of document.querySelectorAll('[data-lang]')) b.classList.toggle('on', b.dataset.lang === lang);
  for (const id of ['home', 'browse', 'installed', 'loader']) $('#' + id).hidden = S.tab !== id;

  const n = $('#notice');
  n.hidden = !S.notice;
  if (S.notice) {
    fill(n, h('span', { class: 'grow' }, S.notice),
      S.stuck && btn(t('forceQuit'), forceQuit, 'small'),
      btn(t('dismiss'), () => { S.notice = null; S.stuck = false; render(); }, 'small', true));
  }

  ({ home: drawHome, browse: drawBrowse, installed: drawInstalled, loader: drawLoader })[S.tab]();
  drawFooter();
  drawReport();
  drawModal();
  motion();

  show($('#fatal'), S.fatal != null);
  if (S.fatal != null) {
    fill($('#fatal'), h('div', { class: 'dialog' },
      h('p', {}, t('backendStopped', { code: S.fatal })),
      h('div', { class: 'row end' }, h('button', { class: 'btn pri', onclick: () => window.close() }, t('quit')))));
  }
}

// ---- Motion ----

// The motion of Celestine's in-game menu, with its lengths and distances. Every redraw rebuilds what it shows, so this
// compares what is on the page with the last draw and moves only what changed; a redraw meanwhile carries a move on.

const still = matchMedia('(prefers-reduced-motion: reduce)');
// [ms] at the animation speed set on the Loader tab, which Celestine's menu follows too; 0: no motion.
const pace = (ms) => (still.matches ? 0 : Math.round(ms * (S.state?.loaderSettings?.animationMs ?? 150) / 150));
const OUT = 'cubic-bezier(.33, 1, .68, 1)';
const REST = { opacity: 1, transform: 'none' };
const last = {}; // key: the value the last draw showed, and the move its change started

// Moves [el] when [value] isn't what the last draw showed for [key]. [frames] gets the old value; null: no move.
function change(key, value, el, length, frames, easing = OUT) {
  const ms = pace(length);
  const now = performance.now();
  const was = last[key];
  if (!was || was.value !== value) last[key] = { value, at: now, frames: was ? frames(was.value) : null };
  const { at, frames: f } = last[key];
  if (el && f && now - at < ms) el.animate(f, { duration: ms, easing }).currentTime = now - at;
}

const depth = () => ['home', 'browse', 'installed', 'loader'].indexOf(S.tab)
  + (S.tab !== 'loader' ? 0 : S.panel || S.job?.op.startsWith('loader') ? 0.2 : S.preview ? 0.1 : 0);

let openCard = null;
function motion() {
  // Another page slides in from the side it lies on.
  change('page', depth(), $('#' + S.tab), 150,
    (was) => [{ opacity: 0, transform: `translateX(${depth() > was ? 12 : -12}px)` }, REST]);

  // A switch's dot fills or empties. Two copies of a mod share a name, so count them.
  const seen = {};
  for (const row of document.querySelectorAll('[role="switch"]')) {
    const name = row.getAttribute('aria-label');
    const n = seen[name] = (seen[name] ?? 0) + 1;
    const on = { backgroundColor: 'var(--acc-fill)', borderColor: 'var(--acc-fill)' };
    const off = { backgroundColor: 'transparent', borderColor: 'var(--dim)' };
    const isOn = row.getAttribute('aria-checked') === 'true';
    change(`switch ${n} ${name}`, isOn, row.querySelector('.dot'), 120, () => (isOn ? [off, on] : [on, off]), 'ease-in-out');
  }

  // A card drops out of its row, and fades away.
  const card = $('.card');
  change('card', card && S.card, card, 150,
    () => card && [{ opacity: 0, transform: `translateY(${card.dataset.up ? 6 : -6}px)` }, REST]);
  if (!card && openCard?.tab === S.tab && pace(150)) {
    const { el } = openCard;
    el.inert = true;
    $(`#${S.tab} .list`)?.append(el);
    el.animate([{ opacity: 1 }, { opacity: 0 }], { duration: pace(150), easing: OUT, fill: 'forwards' });
    setTimeout(() => el.remove(), pace(150));
  }
  openCard = card && { el: card, tab: S.tab };

  // Progress glides to its next value instead of jumping; a new job's starts empty.
  const f = busy() ? S.job.progress?.fraction ?? 0 : null;
  for (const bar of document.querySelectorAll('.meter > span')) {
    change('meter', f, bar, 250, (was) => f != null && [{ width: `${(was ?? 0) * 100}%` }, { width: `${f * 100}%` }]);
  }
  if (f == null) last.meter = { value: null };
}

// Shows or hides a dialog's overlay: the dialog rises a little into place, and sinks as it goes. Hidden by a timer, as
// a covered window's moves may never finish.
const closing = new Map(); // overlay: its timer
function show(el, on) {
  const dialog = () => el.querySelector('.dialog');
  const low = `translateY(${Math.round(innerHeight * 0.04)}px)`;
  if (on) {
    if (!el.hidden && !el.inert) return;
    clearTimeout(closing.get(el));
    for (const a of el.getAnimations({ subtree: true })) a.cancel();
    el.hidden = el.inert = false;
    if (!pace(220)) return;
    el.animate([{ opacity: 0 }, { opacity: 1 }], { duration: pace(220), easing: OUT });
    // Once the dialog is filled in.
    queueMicrotask(() => dialog()?.animate([{ transform: low }, { transform: 'none' }], { duration: pace(220), easing: OUT }));
  } else if (!el.hidden && !el.inert) {
    el.inert = true;
    if (!pace(160)) { el.hidden = true; return; }
    const end = { duration: pace(160), easing: OUT, fill: 'forwards' };
    dialog()?.animate([{ transform: 'none' }, { transform: low }], end);
    el.animate([{ opacity: 1 }, { opacity: 0 }], end);
    closing.set(el, setTimeout(() => {
      el.hidden = true;
      for (const a of el.getAnimations({ subtree: true })) a.cancel();
    }, pace(160)));
  }
}

// ---- Home ----

function openTab(tab) {
  S.tab = tab;
  S.card = null;
  render();
}

// What Play says, whether it can be pressed, and the line under it.
function playState() {
  const s = S.state;
  const n = S.queue.length;
  if (!s) return { text: t('play'), off: true, status: S.stateError ?? t('loading') };
  if (!s.found) return { text: t('play'), off: true, status: '' }; // the row below says why
  if (s.gameRunning) return { text: t('playing'), off: true, status: t('playRunning') };
  if (busy() && S.job.key === 'play') {
    return { text: t('starting'), off: true, status: n > 0 ? tn('playApplying', n) : t('playStarting') };
  }
  if (s.steam === 'stuck') return { text: t('play'), off: true, status: '' }; // so does the doctor's row
  if (S.starting) return { text: t('starting'), off: true, status: t('playStarting') };
  if (busy()) return { text: t('play'), off: true, status: t('playBusy') };
  return { text: t('play'), off: false, status: S.slow ? t('playSlow') : n > 0 ? tn('playQueued', n) : '' };
}

function play() {
  if (playState().off) return;
  S.slow = false;
  runJob('play', {}, 'play');
}

// Writes only a change: setting the same text again can make a screen reader repeat it.
const setText = (el, text) => { if (el.textContent !== text) el.textContent = text; };

function drawHome() {
  const s = S.state;
  const p = playState();
  setText($('#home-state'), s?.found
    ? [s.version ? `ADOFAI ${s.version}` : 'ADOFAI', loaderShort(s.loader),
      s.loader !== 'none' && S.installed && t('nInstalled', { n: S.installed.on.length })].filter(Boolean).join(' · ')
    : '');
  setText($('#play-text'), p.text);
  $('#play').setAttribute('aria-disabled', String(p.off));
  setText($('#play-status'), p.status);

  const row = (text, ...actions) => h('div', { class: 'box row' }, h('span', { class: 'grow' }, text), actions);
  const failed = loadProblems().length;
  const ups = S.installed?.on.filter((m) => m.latest).length ?? 0;
  fill($('#home-rows'), s && !s.found ? notFound(s) : s && [
    s.loader === 'none' && row(t('homeNoLoader'), btn(t('installLoader'), () => openTab('loader'), '', true)),
    (S.doctor ?? []).filter((x) => x.problem).map((x) => row(t(x.key, x.args), remedy(x))),
    failed > 0 && row(tn('failedTitle', failed), btn(t('show'), () => openTab('installed'), '', true)),
    ups > 0 && row(tn('homeUpdates', ups), slot('*', btn(t(ups === 1 ? 'update' : 'updateAll'), () => runJob('modUpgrade', { slugs: [] }, '*')))),
  ]);
}

// ---- Browse ----

const loaderShort = (l) => ({ melonLoader: 'MelonLoader', umm: 'UMM', celestine: 'Celestine' })[l] ?? t('noLoader');

function statusLine() {
  const s = S.state;
  if (!s) return [];
  if (!s.found) return [t('gameNotFound')];
  const on = S.installed?.on ?? [];
  const ups = on.filter((m) => m.latest).length;
  const game = s.major ? `ADOFAI v${s.major}` : 'ADOFAI';
  return [
    t('loaderOn', { loader: loaderShort(s.loader), game }), ' · ',
    t('nInstalled', { n: on.length }), ' · ',
    h('span', { class: ups > 0 ? 'acc' : '' }, tn('nUpdates', ups)),
  ];
}

function drawBrowse() {
  fill($('#browse-status'), statusLine());
  const chips = $('#chips');
  const list = $('#browse-list');
  if (S.catalogError) {
    fill(chips);
    return fill(list, h('div', { class: 'box' },
      h('b', {}, t('catalogFailed')),
      dim(S.catalogError),
      h('div', {}, btn(t('retry'), loadCatalog, '', true))));
  }
  if (!S.catalog) {
    fill(chips);
    return fill(list, dim(t('loading')));
  }

  const shown = S.catalog.entries.filter((e) => e.visible);
  const cats = [...new Set(shown.flatMap((e) => e.categories))].sort();
  const chip = (c, text) => h('button', {
    class: S.category === c ? 'chip on' : 'chip',
    onclick: () => { S.category = c; render(); },
  }, text);
  fill(chips, chip(null, t('all')), cats.map((c) => chip(c, catName(c))));

  const q = S.search.trim().toLowerCase();
  const rows = shown
    .filter((e) => !S.category || e.categories.includes(S.category))
    .filter((e) => !q || [e.name, e.slug, e.author, e.summary].some((s) => s?.toLowerCase().includes(q)))
    .sort((a, b) => (b.downloads ?? -1) - (a.downloads ?? -1) || a.name.localeCompare(b.name));

  const inst = S.installed ?? { on: [], off: [] };
  const on = new Map(inst.on.filter((m) => m.slug).map((m) => [m.slug.toLowerCase(), m]));
  const off = new Set(inst.off.map((a) => a.slug?.toLowerCase()));

  fill(list,
    S.catalog.warnings.map((w) => dim(w, 'note')),
    h('div', { class: 'list' },
      rows.length ? rows.map((e) => browseRow(e, on.get(e.slug), off.has(e.slug))) : dim(t('noMatch'))));
  placeCard(list);
}

// What the newest release means for the installed game build (mod-compat.json): all but fits are warnings.
const adviceText = (a) => a && ({
  fits: a.build && t('compatRecommended', { build: a.build }),
  switch: t('compatSwitch', { installed: a.installed, branch: a.branch }),
  update: t('compatUpdate', { installed: a.installed, build: a.build }),
  wait: t('compatWait', { build: a.build }),
}[a.kind]);
const adviceWarns = (a) => ['switch', 'update', 'wait'].includes(a?.kind);

// Name, version and one line of details; the rest is on the mod's card,
// which a click on the row (not its buttons), Enter or Space opens.
function browseRow(e, mine, isOff) {
  const meta = [
    e.author && t('by', { name: e.author }),
    e.downloads != null && tn('downloads', e.downloads, { n: e.downloads.toLocaleString(lang) }),
    e.needs.length > 0 && t('needs', { names: e.needs.join(', ') }),
  ].filter(Boolean).join(' · ');
  return h('div', {
    class: rowClass(e.slug),
    'data-card': e.slug,
    tabindex: 0,
    onkeydown: (ev) => {
      if (ev.target !== ev.currentTarget || (ev.key !== 'Enter' && ev.key !== ' ')) return;
      ev.preventDefault();
      toggleCard(e.slug);
    },
  },
  h('div', { class: 'grow' },
    h('div', { class: 'ell' }, h('b', {}, e.name), ' ', h('span', { class: 'dim' }, e.version)),
    meta && dim(meta, 'ell small'),
    adviceWarns(e.advice) && h('div', { class: 'bad ell small' }, adviceText(e.advice))),
  slot(e.slug, browseAction(e, mine, isOff)));
}

function browseAction(e, mine, isOff) {
  if (mine?.latest) return btn(t('update'), () => runJob('modUpgrade', { slugs: [e.slug] }, e.slug), 'pri');
  if (mine) return h('span', { class: 'ok' }, t('installedTag'));
  if (isOff) return h('span', { class: 'dim' }, t('offTag'));
  // needsLoader is only ever 'melonloader'. Where switching can't help
  // (JALib off macOS, or no MelonLoader for this build), say so instead.
  if (e.needsLoader && !e.loaderFixable) {
    return h('span', { class: 'dim' }, S.state?.os === 'linux' ? t('needsMelonMac') : t('needs', { names: 'MelonLoader' }));
  }
  // Fetched for every modlist.org mod when the catalog loads. A single
  // branch is the stable one, so the picker shows only with a real choice.
  const build = buildPicker(e.slug, S.build[e.slug] ?? '', (v) => { S.build[e.slug] = v; });
  const install = () => {
    const branch = S.build[e.slug]; // read now: picking a build doesn't redraw
    runJob('modInstall', branch ? { slug: e.slug, branch } : { slug: e.slug }, e.slug);
  };
  return [build, btn(t('install'), e.needsLoader ? () => switchThenInstall(e, install) : install, 'pri')];
}

// The build picker for modlist.org mod [slug], showing [current] ('' is the
// default branch), or null without a choice. Branches are fetched for every
// modlist.org mod when the catalog loads; one branch is just the default.
function buildPicker(slug, current, onpick) {
  const b = S.branches[slug];
  if (!Array.isArray(b) || b.length < 2) return null;
  return h('select', {
    class: 'build',
    disabled: busy(),
    onchange: (ev) => onpick(ev.target.value),
  },
  h('option', { value: '' }, t('stable')),
  b.map((x) => h('option', { value: x.name, selected: current === x.name },
    [x.name, x.version, x.beta && '(beta)'].filter(Boolean).join(' '))));
}

// A mod the loader can't take: once confirmed, the Loader tab's own switch
// to MelonLoader (preview, then progress), and the install when it succeeds.
function switchThenInstall(e, install) {
  ask({
    text: t('switchAsk', { mod: e.name, from: loaderName(S.state.loader), to: 'MelonLoader' }),
    ok: t('switchAndInstall'),
    onOk: () => {
      S.then = install;
      S.tab = 'loader';
      S.card = null;
      openPreview('ml');
    },
  });
}

// ---- Mod card ----

// Known categories are translated; others (TUF tags) are shown as they come.
function catName(c) {
  const key = 'cat_' + c.toLowerCase().replace(/\W+/g, '_');
  if (STRINGS.en[key]) return t(key);
  return c.length <= 2 ? c.toUpperCase() : c[0].toUpperCase() + c.slice(1);
}

function toggleCard(slug) {
  S.card = S.card === slug ? null : slug;
  render();
}

// Catalog links are untrusted: only https ones become links.
const extLink = (url, text) => /^https:\/\//i.test(url ?? '') && h('a', { class: 'btn small', href: url }, text);

function card(e) {
  const kv = (k, v) => v && [h('span', { class: 'dim' }, k), h('span', {}, v)];
  const links = [extLink(e.project, t('projectPage')), extLink(e.tufPage, t('tufPage'))].filter(Boolean);
  return h('aside', { class: 'card' },
    h('div', {}, h('b', {}, e.name), ' ', h('span', { class: 'dim' }, e.version)),
    e.summary && h('div', {}, e.summary),
    h('div', { class: 'kv' },
      kv(t('cardAuthor'), e.author),
      kv(t('cardDownloads'), e.downloads?.toLocaleString(lang)),
      kv(t('cardCategories'), e.categories.map(catName).join(', ')),
      kv(t('cardNeeds'), e.needs.join(', ')),
      kv(t('cardSources'), e.sources.join(' · '))),
    adviceText(e.advice) && h('div', { class: adviceWarns(e.advice) ? 'bad' : '' }, adviceText(e.advice)),
    e.advice && e.advice.kind !== 'none' && dim(t('compatChecked', { checked: e.advice.checked, unchecked: e.advice.unchecked }), 'small'),
    links.length > 0 && h('div', { class: 'row' }, links));
}

// Puts the open card in [scope]'s list under the row that opened it, or above
// that row when below would run past the bottom of the window.
function placeCard(scope) {
  const e = S.card && S.catalog?.entries.find((x) => x.slug === S.card);
  const row = e && [...scope.querySelectorAll('[data-card]')]
    .find((el) => el.dataset.card === e.slug)?.closest('.list > div');
  if (!row) return;
  row.classList.add('sel'); // the row whose card is open keeps its accent strip
  const c = card(e);
  row.parentElement.append(c);
  const room = $('main').getBoundingClientRect().bottom - row.getBoundingClientRect().bottom;
  const up = c.offsetHeight > room && row.offsetTop >= c.offsetHeight;
  if (up) c.dataset.up = 'true';
  c.style.top = `${up ? row.offsetTop - c.offsetHeight + 1 : row.offsetTop + row.offsetHeight - 1}px`;
}

// ---- Installed ----

function notFound(s) {
  return h('div', { class: 'alert' },
    h('b', {}, t('gameNotFound')),
    dim(t('lookedIn', { path: s.gamePath })),
    h('div', {}, btn(t('checkAgain'), refresh, '', true)));
}

// What failed in the last launch; a mod turned off since is no longer a problem.
function loadProblems() {
  const off = S.installed?.off ?? [];
  const names = new Set(off.flatMap((a) => [a.name, a.slug]).filter(Boolean).map((x) => x.toLowerCase()));
  return (S.failed?.problems ?? []).filter((p) => !p.mod || !names.has(p.mod.toLowerCase()));
}

// An Installed row that is its mod's on/off switch: a click anywhere but on
// its buttons, links and card-opening name, or Space/Enter on the row, flips
// it. The circle only shows the state.
function switchRow(key, isOn, name, flip, ...children) {
  const go = () => { if (!busy()) flip(); };
  return h('div', {
    class: rowClass(key),
    tabindex: 0,
    role: 'switch',
    'aria-checked': String(isOn),
    'aria-label': name,
    'aria-disabled': busy() && 'true',
    onclick: (ev) => { if (!ev.target.closest('button, a, select, [data-card]')) go(); },
    onkeydown: (ev) => {
      if (ev.target !== ev.currentTarget || (ev.key !== ' ' && ev.key !== 'Enter')) return;
      ev.preventDefault();
      go();
    },
  }, h('span', { class: isOn ? 'dot on' : 'dot' }), children);
}

function drawInstalled() {
  const el = $('#installed');
  const s = S.state;
  if (s && !s.found) return fill(el, notFound(s));
  if (!S.installed) {
    return fill(el, S.installedError
      ? h('div', { class: 'box' },
        h('b', {}, t('installedFailed')),
        dim(S.installedError),
        h('div', {}, btn(t('retry'), refresh, '', true)))
      : dim(t('loading')));
  }
  const { on, off } = S.installed;
  const problems = loadProblems();
  const log = S.failed?.sources?.[0];
  const ups = on.filter((m) => m.latest).length;

  fill(el,
    problems.length > 0 && h('div', { class: 'alert' },
      h('b', {}, tn('failedTitle', problems.length)),
      // One line per problem; Show log once, beside the first one's Turn off.
      problems.map((p, i) => h('div', { class: 'row' },
        h('span', { class: 'dim grow ell' }, p.mod ? `${p.mod}: ${p.message}` : p.message),
        i === 0 && log && btn(t('showLog'), () => openPath(log), '', true),
        p.mod && slot('fail:' + p.mod, btn(t('turnOff', { name: p.mod }), () => runJob('modOff', { name: p.mod }, 'fail:' + p.mod), 'warn'))))),

    h('div', { class: 'labelrow' },
      label(t('installedCount', { n: on.length + off.length })),
      ups > 0 && slot('*', btn(t('updateAll'), () => runJob('modUpgrade', { slugs: [] }, '*'), 'pri small'))),
    h('div', { class: 'list' },
      // One list by name, so turning a mod off or on doesn't move its row.
      [...on.map((m) => [m.name, () => onRow(m)]), ...off.map((a) => [a.name, () => offRow(a)])]
        .sort(([x], [y]) => (x ?? '').localeCompare(y ?? '', undefined, { sensitivity: 'base' }))
        .map(([, row]) => row()),
      on.length + off.length === 0 && dim(t('noMods'))),

    S.queue.length > 0 && [
      h('div', { class: 'labelrow' },
        label(t('queued', { n: S.queue.length })),
        S.state && !S.state.gameRunning &&
          slot('apply', btn(t('applyQueued'), () => runJob('pendingApply', { restart: false }, 'apply'), 'small'))),
      h('div', { class: 'list' }, S.queue.map((o) => h('div', { class: 'dim' }, queuedText(o, off)))),
    ],

    // Collapsed until opened; kept open or shut across redraws.
    h('details', { class: 'section', open: S.historyOpen, ontoggle: (ev) => { S.historyOpen = ev.target.open; } },
      h('summary', { class: 'label' }, t('recentChanges')),
      h('div', { class: 'list' },
        S.history.map((x) => h('div', { class: rowClass('h:' + x.id) },
          h('div', { class: 'grow ell' }, x.description, ' ', h('span', { class: 'dim' }, '· ' + ago(x.created))),
          x.status === 'reverted'
            ? h('span', { class: 'dim' }, t('undone'))
            : slot('h:' + x.id, btn(t('undo'), () => runJob('revert', { id: x.id }, 'h:' + x.id))))),
        S.history.length === 0 && dim(t('noChanges')))));
  placeCard(el);
}

// A mod's name on Installed; a click on it opens its card when the catalog
// has the mod.
function modName(slug, name) {
  const s = slug?.toLowerCase();
  const known = s && S.catalog?.entries.some((e) => e.slug === s);
  return h('b', { 'data-card': known ? s : null }, name);
}

// A turned-off mod: its archive entry, which Remove deletes for good.
function offRow(a) {
  const remove = () => ask({
    text: t('removeAsk', { name: a.name }),
    hint: t('deleteHint'),
    ok: t('deletePermanently'),
    danger: true,
    twoStep: true,
    onOk: () => runJob('modDelete', { key: a.key }, a.key),
  });
  return switchRow(a.key, false, a.name, () => runJob('modOn', { key: a.key }, a.key),
    h('div', { class: 'grow ell' }, modName(a.slug, a.name), ' ', h('span', { class: 'dim' }, a.version)),
    slot(a.key, btn(t('remove'), remove)));
}

// A PendingOp (core/lib/src/pending.dart) in words.
function queuedText(o, off) {
  const names = o.args.filter((a) => !a.startsWith('--'));
  const list = names.map((n) => S.catalog?.entries.find((e) => e.slug === n.toLowerCase())?.name ?? n).join(', ');
  switch (o.command) {
    case 'install': return t('queuedInstall', { names: o.branch ? `${list} (${o.branch})` : list });
    case 'upgrade': return names.length ? t('queuedUpdate', { names: list }) : t('updateAll');
    case 'remove': return o.keep ? t('turnOff', { name: list }) : t('queuedRemove', { names: list });
    case 'mr': return t('turnOff', { name: list });
    case 'restore': return t('turnOn', { name: off.find((a) => a.key === names[0])?.name ?? list });
  }
  return [o.command, ...o.args].join(' ');
}

function onRow(m) {
  // A ref is one row's own (an unrecorded copy's is its path), so two rows
  // of one slug never share a spinner or a Remove.
  const key = m.ref ?? m.slug ?? m.name;
  const ref = { name: m.ref }; // what the backend matches; m.name is for display
  const remove = () => ask({
    text: t('removeAsk', { name: m.name }),
    hint: t('removeHint'),
    ok: t('deletePermanently'),
    danger: true,
    twoStep: true,
    onOk: () => runJob('modRemove', ref, key),
  });
  return switchRow(key, true, m.name, () => runJob('modOff', ref, key),
    h('div', { class: 'grow ell' }, modName(m.slug, m.name), ' ',
      h('span', { class: 'dim' }, m.latest ? `${m.version ?? '?'} → ${m.latest}` : m.version)),
    slot(key,
      // Picking another build reinstalls the mod from it (undoable below);
      // only a mod Celestine Client installed, or an unrecorded copy would stay beside it.
      m.slug && m.recorded && (buildPicker(m.slug, m.branch ?? '', (v) =>
        runJob('modInstall', v ? { slug: m.slug, branch: v } : { slug: m.slug }, key)) ?? versionPicker(m, key)),
      m.latest && btn(t('update'), () => runJob('modUpgrade', { slugs: [m.slug] }, key), 'pri'),
      btn(t('remove'), remove)));
}

// Another release of [m] from its GitHub repo; picking one reinstalls the
// mod from it, undoable under Recent changes.
function versionPicker(m, key) {
  const v = S.versions[m.slug];
  if (!Array.isArray(v) || v.length < 2) return null;
  const listed = v.some((x) => x.version === m.version);
  return h('select', {
    class: 'build',
    'aria-label': t('changeVersion'),
    disabled: busy(),
    onchange: (ev) => runJob('modInstall', { slug: m.slug, version: ev.target.value }, key),
  },
  !listed && h('option', { value: '', selected: true, disabled: true }, m.version ?? '?'),
  v.map((x) => h('option', { value: x.tag, selected: x.version === m.version },
    x.beta ? `${x.version} (beta)` : x.version)));
}

// ---- Loader ----

const loaderName = (l) => (l === 'umm' ? 'Unity Mod Manager' : loaderShort(l));

// Celestine is offered once it can be had: its files are in the game folder,
// or there is a release to download.
const hasCelestine = (s) => s.methods.includes('celestine') && (s.celestine || S.celestine);

function methodLabel(m) {
  if (m === 'ml') return 'MelonLoader';
  if (m === 'celestine') return 'Celestine';
  if (m === 'native') return t('ummNativeLabel');
  return S.state?.appleSilicon ? t('ummRosettaLabel') : 'UMM';
}

function openPreview(method) {
  const p = { method, re: S.state.loader !== 'none', plan: null, error: null, move: true };
  S.preview = p;
  render();
  request('migrationPlan', { to: method }).then((r) => {
    if (r.ok) p.plan = r.data;
    else p.error = r.error;
    render();
  });
}

function drawLoader() {
  const el = $('#loader');
  const s = S.state;
  const done = S.job?.op.startsWith('loader') ? S.job : S.panel;
  if (done) return fill(el, progressPanel(done));
  if (!s) return fill(el, S.stateError ? h('div', { class: 'alert' }, S.stateError) : dim(t('loading')));
  if (!s.found) return fill(el, notFound(s));
  if (S.preview) return fill(el, previewPanel(S.preview));
  fill(el, s.loader === 'none' ? firstRun(s) : currentLoader(s), checkup(s), loaderSettings(s), gameBox(s), switchLoader(s), goodToKnow());
}

// What 7th Beat Games' modding rules ask mod tools to tell players.
function goodToKnow() {
  return [
    label(t('goodToKnow')),
    h('div', { class: 'box dim' }, ['modsCanCrash', 'unofficial'].map((k) => h('div', {}, t(k)))),
  ];
}

function currentLoader(s) {
  const name = loaderName(s.loader);
  const bad = S.doctor?.filter((x) => x.problem).length;
  const uninstall = () => ask({
    text: t('uninstallAsk', { name }),
    ok: t('uninstall'),
    danger: true,
    onOk: () => runJob('loaderUninstall', {}, 'loader'),
  });
  return [
    label(t('currentLoader')),
    h('div', { class: 'box row' },
      h('div', { class: 'grow' },
        h('span', { class: 'big' }, name), ' ',
        S.doctor && (bad > 0
          ? h('span', { class: 'bad' }, '· ' + tn('nProblems', bad))
          : h('span', { class: 'ok' }, '· ' + t('operational')))),
      s.current && btn(t('reinstall'), () => openPreview(s.current)),
      btn(t('uninstall'), uninstall, 'warn')),
  ];
}

// The button that deals with something the doctor found.
function remedy(x) {
  const key = 'fix:' + x.key;
  const run = () => runJob('doctorFix', { key: x.key }, key);
  if (x.key === 'docArm64') return h('a', { class: 'btn', href: 'steam://validate/977950' }, t('verifySteam'));
  if (x.key === 'docSteamStuck') {
    return slot(key, btn(t('restartSteam'), () => ask({
      text: t('restartSteamConfirm'),
      ok: t('restartSteam'),
      danger: true,
      onOk: () => runJob('restartSteam', {}, key),
    })));
  }
  if (x.key === 'docFiles') {
    return btn(t('reinstall'), () => { openTab('loader'); openPreview(S.state.current); });
  }
  if (!x.fix) return btn(t('show'), () => openTab('installed'), '', true);
  const steam = x.key === 'docLaunch' || x.key === 'docLaunchGone';
  return slot(key, btn(t(x.key === 'docLeftovers' ? 'cleanUp' : 'fix'), steam ? () => ask({ text: t('steamRestarts'), ok: t('fix'), onOk: run }) : run));
}

// Everything the doctor found, harmless leftovers included.
function checkup(s) {
  if (!S.doctor || (s.loader === 'none' && S.doctor.length === 0)) return null;
  return [
    label(t('checkup')),
    S.doctor.length === 0
      ? h('div', { class: 'box dim' }, t('checkupClean'))
      : h('div', { class: 'findings' }, S.doctor.map((x) =>
        h('div', { class: 'box row' }, h('span', { class: 'grow' }, t(x.key, x.args)), remedy(x)))),
  ];
}

// Celestine's settings that are the client's to set (LoaderSettings in core/). Saved at once, also while ADOFAI runs.
const SPEEDS = { 0: 'speedOff', 75: 'speedFast', 150: 'speedNormal', 300: 'speedSlow' };
function loaderSettings(s) {
  const now = s.loaderSettings;
  if (!now) return null;
  const set = (key, value) => request('setLoaderSetting', { key, value }).then((r) => {
    if (r.ok) S.state = { ...S.state, loaderSettings: r.data };
    else S.notice = r.error;
    render();
  });
  const toggle = (key, name, note) => switchRow('setting:' + key, now[key], t(name), () => set(key, !now[key]),
    h('div', { class: 'grow' }, t(name), dim(t(note))));
  return [
    label(t('loaderSettings')),
    h('div', { class: 'list' },
      toggle('openOnStart', 'openOnStart', 'openOnStartNote'),
      toggle('loadingScreen', 'loadingScreen', 'loadingScreenNote'),
      toggle('detailedLoading', 'detailedLoading', 'detailedLoadingNote'),
      h('div', { class: 'row' },
        h('label', { class: 'grow', for: 'animation-speed' }, t('animationSpeed'), dim(t('animationSpeedNote'))),
        h('select', { id: 'animation-speed', onchange: (ev) => set('animationMs', Number(ev.target.value)) },
          Object.entries(SPEEDS).map(([ms, key]) =>
            h('option', { value: ms, selected: Number(ms) === now.animationMs }, t(key)))))),
  ];
}

function firstRun(s) {
  if (s.os === 'macos' && s.appleSilicon && s.major !== 2 && !s.hasArm64Slice) {
    return h('div', { class: 'alert' },
      h('b', {}, t('verifyTitle')),
      h('div', { class: 'pre' }, t('verifyText')),
      h('div', { class: 'row' },
        h('a', { class: 'btn pri', href: 'steam://validate/977950' }, t('verifySteam')),
        btn(t('checkAgain'), refresh, '', true)));
  }
  const v2 = s.major === 2;
  const canUmm = s.os === 'macos' || s.os === 'linux';
  // The old GUI's guiMethod: UMM is rosetta on v2 or Intel, native otherwise.
  const umm = v2 || !s.appleSilicon ? 'rosetta' : 'native';
  const ummLine = s.os === 'linux' ? 'ummLinux' : s.appleSilicon ? 'ummNative' : 'ummIntel';
  const text = v2
    ? t('confirmV2', { v: s.version ?? '?' })
    : [
      s.version ? t('detected', { v: s.version }) : t('notDetected'), ' ', t('chooseLoader'), '\n\n',
      canUmm ? t(ummLine) + '\n' : '',
      hasCelestine(s) ? t('melonLine') + '\n' + t('celestineRecommended') : t('melonRecommended'),
    ].join('');
  const choices = v2
    ? [btn(t('proceed'), () => openPreview('rosetta'), 'pri')]
    : canUmm
      ? [btn(s.os === 'macos' && s.appleSilicon ? t('nativeUmm') : 'UMM', () => openPreview(umm)),
        btn('MelonLoader', () => openPreview('ml'), 'pri')]
      : [btn(t('installMelon'), () => openPreview('ml'), 'pri')];
  if (!v2 && hasCelestine(s)) {
    choices.at(-1).classList.remove('pri');
    choices.push(btn('Celestine', () => openPreview('celestine'), 'pri'));
  }
  return [
    label(t('installLoader')),
    h('div', { class: 'box' }, h('div', { class: 'pre' }, text), h('div', { class: 'row' }, choices)),
  ];
}

function gameBox(s) {
  const unity = { 2: 'Unity 2022', 3: 'Unity 6' }[s.major];
  const version = s.version ? `ADOFAI ${s.version}` : s.major ? `ADOFAI v${s.major}` : t('unknown');
  const count = (S.installed?.on.length ?? 0);
  return [
    label(t('game')),
    h('div', { class: 'box kv' },
      h('span', { class: 'dim' }, t('version')), h('span', {}, unity ? `${version} (${unity})` : version),
      h('span', { class: 'dim' }, t('folder')), h('span', { class: 'ell', title: s.gamePath }, s.gamePath),
      h('span', { class: 'dim' }, t('mods')), h('span', {}, t('nInstalled', { n: count }))),
  ];
}

function switchLoader(s) {
  if (s.loader === 'none') return null;
  const others = s.methods.filter((m) => m !== s.current && (m !== 'celestine' || hasCelestine(s)));
  if (others.length === 0) return null;
  return [
    label(t('switchLoader')),
    h('div', { class: 'row' }, others.map((m) => btn(methodLabel(m), () => openPreview(m)))),
  ];
}

function previewPanel(p) {
  const name = methodLabel(p.method);
  const title = !p.re ? t('installTitle', { name })
    : p.method === S.state.current ? t('reinstallTitle', { name }) : t('switchTitle', { name });
  const cancel = btn(t('cancel'), () => { S.preview = null; S.then = null; render(); }, '', true);
  if (!p.plan) {
    return [label(title), h('div', { class: 'box' }, p.error ? h('div', { class: 'bad' }, plain(p.error)) : dim(t('loading'))), h('div', { class: 'row end' }, cancel)];
  }
  const mc = p.plan.moveChoice;
  const choose = (move) => () => { p.move = move; render(); };
  const confirm = () => {
    S.preview = null;
    const args = { method: p.method };
    if (mc) args.moveMods = p.move;
    runJob(p.re ? 'loaderReinstall' : 'loaderInstall', args, 'loader');
  };
  return [
    label(title),
    h('div', { class: 'box' },
      h('ol', { class: 'steps' }, p.plan.steps.map((step) => h('li', {}, plain(step)))),
      p.plan.warnings.map((w) => h('div', { class: 'bad' }, plain(w))),
      mc && [
        h('div', {}, tn('moveFound', mc.names.length, { from: mc.from }), ' ', h('span', { class: 'dim' }, mc.names.join(', '))),
        h('div', { class: 'row' },
          btn(t('moveTo', { to: mc.to }), choose(true), p.move ? 'pri' : ''),
          btn(t('keepIn', { from: mc.from }), choose(false), p.move ? '' : 'pri')),
      ]),
    h('div', { class: 'row end' }, cancel, btn(t('confirm'), confirm, 'pri')),
  ];
}

function progressPanel(j) {
  const status = j.code == null ? t('running') : j.code === 0 ? t('finished') : t('failed');
  const panel = h('div', { class: 'box' },
    h('div', { class: 'row' },
      h('b', { class: j.code == null ? '' : j.code === 0 ? 'ok' : 'bad' }, status),
      h('span', { class: 'dim grow ell' }, plain(j.subtitle))),
    j.progress && h('div', { class: 'prog' }, meter(j.progress.fraction), h('span', { class: 'dim' }, plain(j.progress.label))),
    h('div', { class: 'log' }, j.lines.map((l) => h('div', { class: 'l-' + l.level }, lineText(l)))));
  // Keep the newest line in view once the panel is on the page.
  setTimeout(() => { const log = panel.querySelector('.log'); log.scrollTop = log.scrollHeight; });
  return [
    label(t('op_' + j.op)),
    panel,
    h('div', { class: 'row end' },
      h('button', {
        class: 'btn pri',
        disabled: j.code == null,
        onclick: () => {
          if (S.job === j) S.job = null;
          S.panel = null;
          render();
        },
      }, t('done'))),
  ];
}

// ---- Footer ----

// Offered only once the game was asked to quit and stayed open.
const forceQuit = () => ask({
  text: t('forceQuitConfirm'),
  ok: t('forceQuit'),
  danger: true,
  onOk: () => runJob('quitGame', { force: true }, 'quit'),
});

function drawFooter() {
  const s = S.state;
  if (s?.gameRunning) {
    const apply = () => ask({
      text: t('applyConfirm'),
      ok: t('applyNow'),
      onOk: () => runJob('pendingApply', { restart: true }, 'apply'),
    });
    const queued = S.queue.length > 0;
    fill($('#foot-left'), h('span', { class: 'ell' }, t(queued ? 'gameRunning' : 'gameOpen')),
      queued && slot('apply', btn(t('applyNow'), apply, 'small')),
      slot('quit', btn(t('quitGame'), () => runJob('quitGame', {}, 'quit'), 'small')));
  } else {
    fill($('#foot-left'), h('span', { class: 'ell' },
      S.catalogError ? t('catalogNotLoaded')
        : !S.catalog ? t('loadingCatalog')
          : t('catalogUpdated', { ago: ago(S.catalogAt) })));
  }
  fill($('#foot-right'),
    S.update && [t('updateAvailable', { v: S.update }), slot('update', btn(t('update'), () => runJob('update', {}, 'update'), 'small pri'))],
    S.version && h('span', {}, 'v' + S.version));
}

// ---- Report ----

function openReport() {
  S.report = { status: 'idle' };
  render();
  const pv = $('#report-preview');
  fill(pv, dim(t('loading')));
  request('reportPreview').then((r) => {
    if (!r.ok) return fill(pv, h('div', { class: 'bad' }, r.error));
    const section = (title, text) => h('details', {}, h('summary', {}, title), h('pre', {}, text));
    fill(pv,
      section(t('systemDetails'), JSON.stringify(r.data.meta, null, 2)),
      Object.entries(r.data.logs).map(([name, text]) =>
        section(`${name} · ${tn('nLines', text ? text.split('\n').length : 0)}`, text)));
  });
}

function reportArgs() {
  return { note: $('#note').value.trim(), discord: $('#discord').value.trim() };
}

function reportDone(j) {
  const R = S.report;
  if (!R) return;
  const ok = j.lines.find((l) => l.level === 'ok')?.text ?? '';
  const err = j.lines.find((l) => l.level === 'error')?.text ?? t('failed');
  if (j.code !== 0) {
    R.status = 'failed';
    R.error = err.startsWith('failure:') ? t('failure_' + err.slice(8)) : err;
  } else if (j.op === 'reportSend') {
    R.status = 'sent';
    R.id = ok.match(/ID is (.+)\.$/)?.[1] ?? ok;
    $('#note').value = '';
  } else {
    R.status = 'saved';
    R.path = ok.replace(/^Report saved to /, '');
  }
}

function drawReport() {
  const R = S.report;
  show($('#report'), !!R);
  if (!R) return;
  const close = btn(t('close'), () => { S.report = null; render(); }, '', true);
  const send = btn(t('send'), () => runJob('reportSend', reportArgs(), 'report'), 'pri');
  const save = btn(t('saveFile'), () => runJob('reportSave', reportArgs(), 'report'));
  const status = $('#report-status');
  const actions = $('#report-actions');
  if (busy() && S.job.key === 'report') {
    fill(status, dim(t(S.job.op === 'reportSend' ? 'sending' : 'saving')));
    return fill(actions, close);
  }
  if (R.status === 'sent') {
    const id = h('input', { type: 'text', readonly: true, value: R.id, size: Math.max(8, R.id.length) });
    const copy = () => {
      id.select();
      if (!document.execCommand('copy')) navigator.clipboard?.writeText(R.id);
      R.copied = true;
      render();
    };
    fill(status, h('div', { class: 'row' }, h('span', { class: 'ok' }, t('reportSent')), id, btn(R.copied ? t('copied') : t('copy'), copy, '', true)));
    return fill(actions, close);
  }
  if (R.status === 'saved') {
    const dir = R.path.slice(0, R.path.lastIndexOf('/')) || '/';
    fill(status, h('div', { class: 'ok' }, t('savedTo', { path: R.path })), btn(t('showFolder'), () => openPath(dir), '', true));
    return fill(actions, close);
  }
  if (R.status === 'failed') {
    fill(status, h('div', { class: 'bad' }, R.error));
    return fill(actions, close, save, send);
  }
  fill(status);
  fill(actions, close, send);
}

function drawModal() {
  const c = S.confirm;
  const m = $('#modal');
  show(m, !!c);
  if (!c) return;
  const close = () => { S.confirm = null; render(); };
  const ok = () => {
    if (c.twoStep && !c.armed) {
      c.armed = true;
      return render();
    }
    S.confirm = null;
    c.onOk();
  };
  fill(m, h('div', { class: 'dialog', role: 'dialog', 'aria-modal': 'true' },
    h('p', {}, c.text),
    c.hint && h('p', { class: 'dim' }, c.hint),
    h('div', { class: 'row end' },
      btn(t('cancel'), close, '', true),
      btn(c.armed ? t('clickAgain') : c.ok, ok, c.danger ? 'warn' : 'pri'))));
}

// ---- Start ----

function start() {
  for (const b of document.querySelectorAll('[data-tab]')) {
    b.onclick = () => openTab(b.dataset.tab);
  }
  for (const b of document.querySelectorAll('[data-lang]')) {
    b.onclick = () => {
      lang = b.dataset.lang;
      try { localStorage.setItem('lang', lang); } catch {}
      render();
    };
  }
  $('#search').oninput = (e) => { S.search = e.target.value; render(); };
  $('#play').onclick = play;
  $('#report-open').onclick = openReport;
  document.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape') return;
    if (S.confirm) S.confirm = null;
    else if (S.report) S.report = null;
    else S.card = null;
    render();
  });
  // A click on a [data-card] element (not its buttons or links) opens that
  // mod's card, or closes it when it is open; any other click outside the
  // card closes it.
  document.addEventListener('click', (ev) => {
    if (ev.target.closest('.card')) return;
    const el = ev.target.closest('[data-card]');
    if (el && !ev.target.closest('button, a, select, input')) toggleCard(el.dataset.card);
    else if (S.card) toggleCard(S.card);
  });
  // What a foldout holds fades in as it opens.
  document.addEventListener('click', (ev) => {
    const d = ev.target.closest('summary')?.parentElement;
    if (d && pace(150)) requestAnimationFrame(() => {
      if (d.open) for (const el of [...d.children].slice(1)) el.animate([{ opacity: 0 }, { opacity: 1 }], { duration: pace(150), easing: OUT });
    });
  });
  addEventListener('focus', refresh); // the game may have started or closed
  setInterval(drawFooter, 60000); // keeps "Catalog updated N minutes ago" true

  refresh();
  loadCatalog();
  request('celestineRelease').then((r) => { if (r.ok && r.data) { S.celestine = true; render(); } });
  request('checkUpdate').then((r) => {
    if (!r.ok) return;
    S.version ||= r.data.current;
    if (r.data.newer) S.update = r.data.latest;
    render();
  });
  render();
}

if (new URLSearchParams(location.search).has('mock')) {
  const s = document.createElement('script');
  s.src = 'mock.js';
  s.onload = start;
  document.head.append(s);
} else {
  start();
}
