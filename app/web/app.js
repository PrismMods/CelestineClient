'use strict';
// Celestine Client's window. It shows what the backend reports and sends what the user
// asks for; every decision about files, loaders and mods is the backend's.
// Backend and catalog text is untrusted: it only ever reaches the page as
// text nodes, through h().

const $ = (sel) => document.querySelector(sel);

const TABS = ['home', 'browse', 'installed', 'adofai', 'loader', 'profiles', 'settings'];

// The Settings tab's choices, kept in the page's own storage.
const saved = (key) => { try { return localStorage.getItem(key); } catch { return null; } };
const save = (key, value) => { try { localStorage.setItem(key, value); } catch {} };
let lang = ['en', 'ko'].find((l) => l === saved('lang')) ?? (/^ko\b/i.test(navigator.language) ? 'ko' : 'en');
let animationMs = parseInt(saved('animationMs'), 10); // NaN until the player picks one
let effect = ['line', 'rays', 'off'].find((x) => x === saved('effect')) ?? 'gems';
let floating = saved('floating') === 'on'; // Home's crystals turn and float
let onPlay = ['both', 'turn', 'off'].find((x) => x === saved('onPlay')) ?? 'glint'; // what the crystals do on Play
let hideWhilePlaying = saved('hideWhilePlaying') === 'on';
let focusOnOpen = saved('focusGame') === 'on'; // Play's game comes to the front
const icon = ['light', 'dark', 'mono'].find((x) => x === saved('icon')) ?? 'blue';
const theme = ['light', 'dark'].find((x) => x === saved('theme')) ?? 'system';

// How Browse and Installed can be sorted; equals go by name.
const byName = (a, b) => (a.name ?? '').localeCompare(b.name ?? '', undefined, { sensitivity: 'base' });
const BROWSE_SORTS = {
  downloads: (a, b) => (b.downloads ?? -1) - (a.downloads ?? -1),
  updated: (a, b) => (Date.parse(b.updated) || 0) - (Date.parse(a.updated) || 0),
  name: () => 0,
};
const INSTALLED_SORTS = {
  name: () => 0, // turning a mod off or on doesn't move its row
  updates: (a, b) => !!b.mod.latest - !!a.mod.latest,
  on: (a, b) => b.isOn - a.isOn,
};
const savedSort = (key, sorts) => (Object.hasOwn(sorts, saved(key) ?? '') ? saved(key) : Object.keys(sorts)[0]);
let browseSort = savedSort('browseSort', BROWSE_SORTS);
let installedSort = savedSort('installedSort', INSTALLED_SORTS);
// Each list can run the other way round; most downloads, newest, updates and on come first unless turned.
let browseRev = saved('browseRev') === 'on';
let installedRev = saved('installedRev') === 'on';
const fitFilters = { browse: 'all', installed: 'all' };
const matchesFit = (filter, advice) => {
  const kind = adviceWarns(advice) ? 'warning' : advice?.kind === 'fits' ? 'fits' : 'unknown';
  return filter === 'all' || filter === kind;
};
const fitSelect = (page) => h('select', {
  class: 'build', 'aria-label': t('compatibility'), 'data-key': 'compatibility',
  onchange: (event) => {
    fitFilters[page] = event.target.value;
    render();
  },
}, [['all', 'anyCompat'], ['fits', 'fitYes'], ['warning', 'fitWarning'],
    ['unknown', 'fitUnknown']]
  .map(([value, key]) => h('option', { value, selected: value === fitFilters[page] }, t(key))));
const DESC_FIRST = new Set(['downloads', 'updated', 'updates', 'on']);
const sorted = (sorts, by, rev) => (a, b) => (rev ? -1 : 1) * (sorts[by](a, b) || byName(a, b));
// The button that turns a list: its arrow says which way it runs now.
function sortDir(by, rev, onclick) {
  const desc = DESC_FIRST.has(by) !== rev;
  const name = t(desc ? 'sortDesc' : 'sortAsc');
  return h('button', { class: 'btn small sortdir', 'aria-label': name, title: name, onclick }, desc ? '↓' : '↑');
}

const S = {
  tab: 'home',
  editorBuild: null, // inactive build being edited, independent of the live game
  iconPick: null, // the instance whose icon list is open
  version: '',
  update: null, // the newer version, when there is one
  doctor: null, // what's wrong with the installation, once known
  looked: false, // the doctor has answered, if only with an error
  checking: false, // Run check was pressed and isn't done
  checkedAt: null, // when it was, as text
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
  starting: 0, // when Play asked for the game, until it is seen running
  direct: false, // it was asked for without Steam
  slow: false, // it was asked for, but never showed
  job: null, // {id, op, key, starts (the game), lines, progress, subtitle, code}
  notice: null, // a dismissible error line
  notGameFolder: null, // the folder last chosen for the game, when it had no game in it
  stuck: false, // that line is about the game not quitting, so it offers Force quit
  preview: null, // the migration preview: {method, re, plan, error, move}
  then: null, // the mod install to start once a loader switch succeeds
  cardPanel: null,
  loaderPanel: null, // that switch's finished panel, kept while the install runs
  confirm: null, // {text, hint, ok, danger, field, onOk, alt, onAlt}
  open: new Set(), // foldouts and menus that are open (fold, moreMenu)
  search: '',
  category: null,
  card: null, // the slug whose card is open
  picked: null, // while picking several on Installed: the Set of their rows' keys
  steps: [], // the jobs still to run after this one: runJob's arguments
  flips: new Map(), // a mod row's key: what it is being switched to, until the list says so too
  errors: [], // what went wrong in those that ran
  copied: 0, // the timer while the game folder's button says Copied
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
  const out = s.replace(/\{(\w+)\}/g, (m, k) => (k in args ? String(args[k]) : m));
  return lang === 'ko' ? out.replace(PARTICLE, (p, at, all) => particle(p, coda(all.slice(0, at)))) : out;
}

// Korean particles after a name the text can't know: 을(를) and the like become the one its last sound takes.
const PARTICLE = /을\(를\)|이\(가\)|은\(는\)|과\(와\)|와\(과\)|\(으\)로/g;
// How [text] ends when read out: 'c' a final consonant, 'l' a final ㄹ, '' a vowel, null when unknown.
function coda(text) {
  const w = text.match(/([가-힣]|\d|[A-Za-z]+)[^가-힣\dA-Za-z]*$/)?.[1];
  if (!w) return null;
  if (/[가-힣]/.test(w)) {
    const j = (w.charCodeAt(0) - 0xac00) % 28;
    return j === 0 ? '' : j === 8 ? 'l' : 'c';
  }
  if (/\d/.test(w)) return '178'.includes(w) ? 'l' : '036'.includes(w) ? 'c' : '';
  // An acronym (UMM) is read letter by letter; a word by its usual Korean spelling (Celestine 셀레스틴).
  if (w.length === 1 || /[A-Z]{2}$/.test(w)) {
    const c = w.slice(-1).toUpperCase();
    return 'LR'.includes(c) ? 'l' : 'MN'.includes(c) ? 'c' : '';
  }
  return /l$/i.test(w) ? 'l' : /([mn]|ine|cet)$/i.test(w) ? 'c' : '';
}
function particle(p, end) {
  if (end == null) return p;
  if (p === '(으)로') return end === 'c' ? '으로' : '로';
  const [hard, soft] = { '을(를)': ['을', '를'], '이(가)': ['이', '가'], '은(는)': ['은', '는'] }[p] ?? ['과', '와'];
  return end ? hard : soft;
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

// A playtime; nothing under a minute, and no minutes from 100 hours on.
function hours(seconds) {
  const m = Math.floor(seconds / 60), h = Math.floor(m / 60);
  if (h >= 100) return t('timeHours', { h: h.toLocaleString(lang) });
  return h > 0 ? t('timeHoursMinutes', { h, m: m % 60 }) : m > 0 ? t('timeMinutes', { m }) : '';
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
  const epoch = editorEpoch;
  const scoped = !['gameVersions', 'waitGame', 'checkUpdate', 'celestineRelease'].includes(op);
  if (scoped && S.editorBuild) args = {...args, editorBuild:S.editorBuild};
  const id = nextId++;
  return new Promise((resolve) => {
    // A late catalog or mod list from the previous instance cannot populate this editor.
    waiting.set(id, reply => { if (!scoped || epoch === editorEpoch) resolve(reply); });
    window.webkit.messageHandlers.amm.postMessage(JSON.stringify({ v: 1, id, op, args }));
  });
}

// Asks the window itself: focusGame, hide, or show after a hide; theme-light, theme-dark or theme-system, which the
// page's prefers-color-scheme follows; icon- and a file's name in icons/, for the app's icon.
const shell = (what) => window.webkit.messageHandlers.shell.postMessage(what);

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
  if (s && wasRunning === false && s.gameRunning) gameOpened();
  if (s && wasRunning && !s.gameRunning) {
    shell('show');
    if (S.tab === 'adofai' && S.gameVersions !== 'loading' && !S.versionPick) S.gameVersions = null; // its playtime has grown
  }
  watchGame();
  if (!S.editorBuild) sendSpeed();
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

// Play's game comes to the front when Settings asks: Steam's window can be there instead. One started elsewhere already
// has its place, and hides this window only when nobody is using it.
function gameOpened() {
  if (S.starting && focusOnOpen) shell('focusGame');
  if (hideWhilePlaying && (S.starting || !document.hasFocus())) shell('hide');
}

// While the game hides this window, the backend tells when it opens and closes: a hidden page's timers slow down.
let asked = false;
function watchGame() {
  if (S.editorBuild) return;
  if (asked || !hideWhilePlaying || !S.state) return;
  asked = true;
  request('waitGame', { open: !S.state.gameRunning }).then(() => {
    asked = false;
    if (S.editorBuild) return {ok:false};
    return request('state');
  }).then((r) => {
    if (!r.ok) return;
    gotState(r.data);
    render();
  });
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

// state resolves once the new state is in; scene once all is that answers fast. The installed list waits for the catalog.
// Asks once for each installed loader and version whether there is a newer one.
function checkLoader() {
  const s = S.state;
  const v = s?.loaderVersion ? `${s.loader} ${s.loaderVersion}` : null;
  if (v === S.newerThan) return;
  S.newerThan = v;
  S.newer = null;
  if (v) request('newerLoader').then((r) => { if (r.ok && S.newerThan === v) { S.newer = r.data; render(); } });
}

// Goes where its progress shows. Mods and settings stay as they are.
function updateLoader() {
  openTab('loader');
  runJob('loaderUpdate', {}, 'loader');
}

// The doctor on demand: looks at everything again, a newer loader included.
function runDoctor() {
  S.checking = true;
  S.newerThan = undefined;
  refresh().scene.then(() => {
    S.checking = false;
    S.checkedAt = new Date().toLocaleTimeString(lang);
    render();
  });
  render();
}

function refresh() {
  const state = request('state').then((r) => {
    gotState(r.ok ? r.data : null);
    S.stateError = r.ok ? null : r.error;
    render();
    checkLoader();
  });
  const scene = [state];
  let installed;
  for (const [op, key, fallback] of [
    ['installed', 'installed', null],
    ['history', 'history', []],
    ['pending', 'queue', []],
    ['failed', 'failed', null],
    ['doctor', 'doctor', null],
  ]) {
    if (S.editorBuild && (op === 'failed' || op === 'doctor')) continue;
    const got = request(op).then((r) => {
      S[key] = r.ok ? r.data : fallback;
      if (op === 'doctor') S.looked = true;
      if (op === 'installed') {
        S.installedError = r.ok ? null : r.error;
        const preview = editorPreview();
        if (preview && r.ok) preview.installed = r.data;
      }
      render();
    });
    if (op === 'installed') installed = got;
    else scene.push(got);
  }
  return { state, installed, scene: Promise.all(scene) };
}

// Keeps the list it has while a new one loads.
function loadCatalog() {
  S.catalogError = null;
  render();
  request('catalog').then((r) => {
    if (r.ok) {
      S.catalog = r.data;
      S.catalogAt = Date.now();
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

// Only a card, or an installed mod's row, offers builds: none are fetched before one is asked for.
function wantBranches(slug) {
  if (!slug || slug in S.branches) return;
  if (S.catalog?.entries.some((x) => x.slug === slug && x.modlist)) loadBranches(slug);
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
const FLIPS = { modOn: true, modOff: false };
// Mods are being switched on or off: more can join the line, and nothing else dims for so short a while.
const flipping = () => busy() && S.job.op in FLIPS;

async function runJob(op, args, key) {
  if (busy()) return;
  if (key === "loader") S.switchOpen = false;
  S.notice = null;
  S.stuck = false;
  // The job id is the id of the request that starts it.
  // A restart goes through Steam.
  const restart = op === 'pendingApply' && args.restart;
  if (restart) S.direct = false;
  S.job = { id: nextId, op, key, replacement: args.replaces && [args.replaces, args.build], local: op === 'gameVersion' && S.gameVersions?.instances?.some((b) => b.id === args.build), starts: restart || op === 'play', lines: [], progress: null, subtitle: '', code: null };
  render();
  const r = await request(op, args);
  if (!r.ok) {
    S.job = null;
    S.flips.delete(key);
    S.then = null; // a switch that never ran must not install later
    nextStep(r.error === 'busy' ? t('busy') : r.error);
    render();
  }
}

// Runs [steps] (runJob's arguments) one after another; one that fails doesn't stop the rest.
function runEach(steps) {
  if (busy()) return;
  S.picked = null;
  S.steps = steps;
  for (const [op, , key] of steps) if (op in FLIPS) S.flips.set(key, FLIPS[op]);
  nextStep();
}

// Switches the mod in row [key] on or off, after those already in line. Its row shows it at once.
function turn(op, args, key) {
  if (!busy()) return runEach([[op, args, key]]);
  S.flips.set(key, FLIPS[op]);
  S.steps.push([op, args, key]);
  render();
}

// A job ended, with [error] or well: starts the next, or after the last shows what went wrong.
function nextStep(error) {
  if (error) S.errors.push(error);
  const next = S.steps.shift();
  if (next) runJob(...next);
  else if (S.errors.length) S.notice = [...new Set(S.errors.splice(0))].join('\n');
}

function jobEvent(m) {
  const j = S.job;
  if (m.event === 'log') j.lines.push(m);
  else if (m.event === 'progress') j.progress = m;
  else if (m.event === 'subtitle') j.subtitle = m.text;
  else if (m.event === 'done') {
    j.code = m.code;
    j.progress = null;
    if (j.op.startsWith('mod') || j.op.startsWith('loader') || j.op === 'revert') {
      const preview = editorPreview();
      if (preview) delete preview.installed;
    }
    if (j.op === 'modMove' && j.code === 0) {
      S.picked = S.gameVersions = null;
      S.notice = t('transferDone');
    }
    if (j.starts && j.code === 0) S.starting = Date.now();
    if (S.editorBuild && j.op === 'gameVersionProfile') editorEpoch++;
    const { state, installed } = refresh();
    if (j.code !== 0) S.flips.delete(j.key);
    else installed.then(() => S.flips.delete(j.key));
    if (S.editorBuild && j.op === 'gameVersionProfile') {
      S.job = null;
      S.gameVersions = S.installed = S.catalog = null;
      if (j.code !== 0) S.notice = j.lines.map(lineText).join('\n') || t('failed');
      loadCatalog();
      return;
    }
    if (j.op.startsWith('loader') || j.op.startsWith('gameVersion')) {
      if (j.op.startsWith('gameVersion')) {
        if (j.code === 0 && j.replacement) {
          const [from, to] = j.replacement, icons = instanceIcons();
          if (icons[from]) {
            icons[to] = icons[from];
            delete icons[from];
            save('instanceIcons', JSON.stringify(icons));
          }
        }
        S.gameVersions = S.preview = S.loaderPanel = S.versionSel = S.versionPick = null;
        S.versions = {};
        S.branches = {};
        S.loaderVersions = S.catalog = S.category = S.installed = null;
        S.flips.clear();
        const target = S.returnEditor;
        S.returnEditor = null;
        if (j.code === 0 && target) {
          state.then(() => {
            if (S.job !== j) return;
            S.job = null;
            if (S.tab === 'adofai') openTab(target);
            else render();
          });
        }
      }
      loadCatalog(); // which mods need another loader, or fit the game, has changed
      const next = S.then;
      S.then = null;
      // Exit code 0 isn't proof of the switch: install only once the game
      // reads as on MelonLoader. Otherwise the switch's log stays as it is.
      if (next && j.code === 0) {
        state.then(() => {
          if (S.state?.loader !== 'melonLoader' || busy()) return;
          if (S.job === j) {
            S.loaderPanel = j;
            S.job = null;
          }
          next();
        });
      }
      return; // its panel stays until Done
    }
    S.job = null;
    if (j.op.startsWith('report')) reportDone(j);
    else {
      nextStep(j.code !== 0 && (j.lines.filter((l) => l.level === 'error').map(lineText).join('\n') || t('failed')));
      if (j.code !== 0) S.stuck = j.op === 'quitGame';
    }
  }
}

// ---- DOM ----

const kids = (list) => list.flat(Infinity).filter((k) => k != null && k !== false && k !== '');

function h(tag, props, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props ?? {})) {
    if (v == null || v === false) continue;
    if (typeof v === 'function') (el.handlers ??= {})[k] = el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids(children));
  return el;
}

const fill = (el, ...children) => el.replaceChildren(...kids(children));

// fill, but changes what is already there instead of replacing it. A replaced row loses its hover, focus and moves for
// a frame, which flickers. Only for what [h] made: that keeps the handlers where they can be handed over.
function patch(el, ...children) {
  const old = [...el.childNodes];
  const next = kids(children);
  next.forEach((n, i) => {
    const o = old[i];
    const text = n.nodeType ? n.nodeType === Node.TEXT_NODE && n.data : String(n);
    if (!o) el.append(n);
    else if (text !== false && o.nodeType === Node.TEXT_NODE) { if (o.data !== text) o.data = text; }
    else if (text !== false || o.nodeName !== n.nodeName) o.replaceWith(n);
    else become(o, n);
  });
  for (const o of old.slice(next.length)) o.remove();
}

// Makes [o] the same as [n], an element of the same kind.
function become(o, n) {
  for (const { name } of [...o.attributes]) if (!n.hasAttribute(name)) o.removeAttribute(name);
  for (const { name, value } of n.attributes) if (o.getAttribute(name) !== value) o.setAttribute(name, value);
  for (const k in o.handlers) o[k] = null;
  Object.assign(o, o.handlers = n.handlers);
  patch(o, ...n.childNodes);
  if (o.nodeName === 'SELECT') o.selectedIndex = n.selectedIndex; // a choice made in it outlives its options' attributes
}
const dim = (text, cls = '') => h('div', { class: `dim ${cls}` }, text);

// Hover help: text that only repeats what is on screen sits in [data-tip] and shows in one bubble under its element
// (#tip in app.css) while the pointer is on it.
function tips() {
  const tip = h('div', { id: 'tip', role: 'tooltip', hidden: true });
  document.body.append(tip);
  const hide = () => { tip.hidden = true; };
  document.addEventListener('pointerover', (e) => {
    const el = e.target.closest?.('[data-tip]');
    if (!el) return hide();
    tip.textContent = el.dataset.tip;
    tip.hidden = false;
    const r = el.getBoundingClientRect(), w = tip.offsetWidth, ht = tip.offsetHeight;
    tip.style.left = `${Math.max(8, Math.min(innerWidth - w - 8, r.left + r.width / 2 - w / 2))}px`;
    tip.style.top = `${r.bottom + 6 + ht > innerHeight ? r.top - 6 - ht : r.bottom + 6}px`; // above, near the bottom
  });
  document.addEventListener('pointerout', (e) => { if (!e.relatedTarget) hide(); });
  document.addEventListener('scroll', hide, true);
}
const label = (text) => h('h2', { class: 'label' }, text);

// A foldout that stays open or shut across redraws, by [id].
const fold = (id, summary, ...body) => h('details', {
  class: 'section', open: S.open.has(id), ontoggle: (ev) => { if (ev.target.open) S.open.add(id); else S.open.delete(id); },
}, h('summary', { class: 'dim' }, summary), body);

// A "⋯" button with a short list of seldom-used actions under it; a choice, or a click elsewhere, closes it.
const moreMenu = (id, ...items) => h('details', {
  class: 'more', open: S.open.has('more:' + id), ontoggle: (ev) => { if (ev.target.open) S.open.add('more:' + id); else S.open.delete('more:' + id); },
}, h('summary', { class: 'btn small', 'aria-label': t('moreActions'), title: t('moreActions') }, '⋯'),
h('div', { class: 'pop', onclick: () => { S.open.delete('more:' + id); render(); } }, items));

// An action button; every one is disabled while a job runs unless [always].
const btn = (text, onclick, cls = '', always = false) =>
  h('button', { class: `btn ${cls}`, onclick, disabled: !always && busy() }, text);

function meter(fraction) {
  if (fraction == null) return null;
  return h('span', { class: 'meter' }, h('span', { style: `width:${Math.round(fraction * 100)}%` }));
}

// The running job's progress in place of [nodes] when the job is [key]'s.
function slot(key, ...nodes) {
  if (!busy() || S.job.key !== key || S.flips.has(key)) return nodes;
  const f = S.job.progress?.fraction;
  return h('span', { class: 'prog dim' }, meter(f), f == null ? t('running') : `${Math.round(f * 100)}%`);
}

const rowClass = (key) => (busy() && S.job.key === key && !S.flips.has(key) ? 'row sel' : 'row');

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
  drawEditor();
  const problems = loadProblems();
  for (const b of document.querySelectorAll('[data-tab]')) {
    const selected = b.dataset.tab === S.tab;
    b.classList.toggle('on', selected);
    b.setAttribute('aria-current', selected ? 'page' : 'false');
    // data-t above just reset the text, so a badge never doubles up.
    const bad = b.dataset.tab === 'loader' ? S.doctor?.filter((x) => x.problem).length
      : b.dataset.tab === 'installed' && S.installed ? problems.length : 0;
    if (bad) b.append(h('span', { class: 'badge', role: 'img', 'aria-label': b.dataset.tab === 'loader' ? tn('nProblems', bad) : problemTitle(problems) }, String(bad)));
  }
  for (const id of TABS) $('#' + id).hidden = S.tab !== id;

  const n = $('#notice');
  n.hidden = !S.notice;
  if (S.notice) {
    fill(n, h('span', { class: 'grow' }, S.notice),
      S.stuck && btn(t('forceQuit'), forceQuit, 'small'),
      btn(t('dismiss'), () => { S.notice = null; S.stuck = false; render(); }, 'small', true));
  }

  document.body.classList.toggle('flipping', flipping());
  ({ home: drawHome, browse: drawBrowse, installed: drawInstalled, adofai: drawAdofai, loader: drawLoader, profiles: drawProfiles, settings: drawSettings })[S.tab]();
  drawFooter();
  drawReport();
  drawCard();
  drawModal();
  // While a dialog is open the page behind it takes no focus, clicks or screen reader.
  const covered = [...document.querySelectorAll('.overlay')].some((o) => !o.hidden && !o.inert);
  for (const el of document.querySelectorAll('body > header, main, body > footer')) el.inert = covered;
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

const reduced = matchMedia('(prefers-reduced-motion: reduce)');
// The player's own choice wins over the system's. Every length here is as at 150 ms, the setting's default.
const motionMs = () => (animationMs >= 0 ? animationMs : reduced.matches ? 0 : 150);
const still = () => motionMs() === 0;
const scaled = (ms) => ms * motionMs() / 150;

// Celestine's menu and loading screen move at the client's speed. One try for each speed, so a failure isn't repeated.
let sentSpeed;
function sendSpeed() {
  const value = motionMs();
  const had = S.state?.loaderSettings?.animationMs;
  if (had == null || had === value || sentSpeed === value) return;
  sentSpeed = value;
  request('setLoaderSetting', { key: 'animationMs', value }).then((r) => {
    if (r.ok && S.state) S.state = { ...S.state, loaderSettings: r.data };
  });
}
const OUT = 'cubic-bezier(.33, 1, .68, 1)';
const REST = { opacity: 1, transform: 'none' };
const last = {}; // key: the value the last draw showed, and the move its change started

// Moves [el] when [value] isn't what the last draw showed for [key]. [frames] gets the old value; null: no move.
function change(key, value, el, ms, frames, easing = OUT) {
  ms = scaled(ms);
  const now = performance.now();
  const was = last[key];
  if (!was || was.value !== value) last[key] = { value, at: now, frames: was && !arriving ? frames(was.value) : null };
  const { at, frames: f } = last[key];
  if (el && f && !still() && now - at < ms) el.animate(f, { duration: ms, easing }).currentTime = now - at;
}

// Headers and pages survive redraws. Run one transition per navigation,
// and wait for the real content when a panel is still loading.
function enterPanel(key, value, el, ms, from) {
  const previous = last[key];
  if (previous?.value === value && !still()) return;
  previous?.animation?.cancel();
  const animate = previous && value != null && !arriving && !still();
  last[key] = { value, animation: animate
    ? el.animate([{opacity:0, transform:`translateX(${from}px)`}, REST], {duration:scaled(ms), easing:OUT})
    : null };
}

const depth = () => TABS.indexOf(S.tab)
  + (S.tab === 'adofai' ? (S.job?.op.startsWith('gameVersion') ? 0.2 : S.versionPick ? 0.1 : 0)
    : S.tab !== 'loader' ? 0 : S.loaderPanel || S.job?.op.startsWith('loader') ? 0.2 : S.preview ? 0.1 : 0);

// Moves [el] from where the last draw had it, when something new pushed it aside; [by]: the element that says how far.
function glide(key, el, by = el) {
  const { offsetLeft: x, offsetTop: y } = by;
  change(`at ${key}`, [x, y, innerWidth, innerHeight].join(' '), el, 250, (was) => {
    const [fromX, fromY, w, h] = was.split(' ').map(Number);
    return w === innerWidth && h === innerHeight && [{ transform: `translate(${fromX - x}px, ${fromY - y}px)` }, { transform: 'none' }];
  });
}

const FADE = [{ opacity: 0 }, { opacity: 1 }];
// Fades [el] in when it wasn't there at the last draw.
function appear(key, el) {
  if (!arriving) last[key] ??= { value: false };
  change(key, true, el, 250, () => FADE);
}

// The first scene: kept back (app.css) until all that answers fast is in, then it rises into place, top to bottom.
let arriving = true;
function arrive() {
  draw(); // where everything starts from
  arriving = false;
  document.body.classList.remove('arriving');
  drawLight();
  if (still()) return;
  for (const el of [$('.bar'), $('.foot'), effect === 'rays' && $('#light')]) el && el.animate(FADE, { duration: scaled(300), easing: OUT });
  [...$('#home').children].filter((el) => el.id !== 'light').forEach((el, i) => {
    el.animate([{ opacity: 0, transform: 'translateY(14px)' }, REST],
      { duration: scaled(380), delay: scaled(i * 45), easing: OUT, fill: 'backwards' });
  });
}

function motion() {
  // What comes late, as the installed list does, fades in, and what it pushes aside glides.
  // Animate each rail as one unit so hidden buttons never glide from (0, 0).
  enterPanel('editorTabs', editing(), editing() ? $('#editor') : $('#global'), 200, editing() ? -24 : 24);
  for (const el of document.querySelectorAll('.badge')) appear(`badge ${el.parentElement.dataset.tab}`, el);
  if (S.version) appear('version', $('#foot-right'));
  if (S.tab === 'home') {
    for (const el of $('#home').children) if (el.id !== 'light') glide(`home ${el.id || el.tagName}`, el);
    if (effect === 'rays' || effect === 'gems') glide('light', $('#light'), $('#home > picture'));
    if ($('#home-count').textContent) appear('home-count', $('#home-count'));
    for (const el of $('#home-rows').children) appear(`row ${el.textContent}`, el);
  }

  // Animate the actual content, even when the request outlasts the tab transition.
  // Updating metadata in an already visible list should never replay the entrance.
  const ready = S.tab === 'installed' ? S.installed || S.installedError
    : S.tab === 'browse' ? S.catalog || S.catalogError
    : S.tab === 'loader' ? S.state || S.stateError
    : S.tab === 'profiles' ? S.gameVersions && S.gameVersions !== 'loading' : true;
  const page = ready ? depth() + '/' + (editing() ? editorEpoch : '') : null;
  enterPanel('page', page, $('#' + S.tab), 180, depth() > last.pageDepth ? 12 : -12);
  if (ready) last.pageDepth = depth();

  // A switch's dot fills or empties. Two copies of a mod share a name, so count them.
  const seen = {};
  for (const row of document.querySelectorAll('[role="switch"]')) {
    const name = row.getAttribute('aria-label');
    const n = seen[name] = (seen[name] ?? 0) + 1;
    const on = { backgroundColor: 'var(--acc-fill)', borderColor: 'var(--acc-fill)' };
    const off = { backgroundColor: 'transparent', borderColor: 'var(--dim)' };
    const isOn = row.getAttribute('aria-checked') === 'true';
    change(`switch ${n} ${name}`, isOn, row.querySelector('.dot'), 120, () => (isOn ? [off, on] : [on, off]), 'ease-in-out');
    // A word says so when the change takes a moment.
    const word = row.querySelector('.turning');
    if (word && !still()) word.came ??= word.animate(FADE, { duration: scaled(150), delay: 250, easing: OUT, fill: 'backwards' });
  }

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
    // Focus goes back where it was when the dialog closes.
    if (el.hidden) el.back = document.activeElement;
    el.hidden = el.inert = false;
    if (still()) return;
    el.animate([{ opacity: 0 }, { opacity: 1 }], { duration: scaled(220), easing: OUT });
    // Once the dialog is filled in.
    queueMicrotask(() => dialog()?.animate([{ transform: low }, { transform: 'none' }], { duration: scaled(220), easing: OUT }));
  } else if (!el.hidden && !el.inert) {
    el.inert = true;
    const back = el.back;
    el.back = null;
    // Once the redraw has made the page take focus again. A redraw may have replaced the opener: take its twin.
    const name = (b) => b.getAttribute('aria-label') || b.textContent;
    setTimeout(() => {
      const to = back?.isConnected ? back : back && [...document.querySelectorAll('button')].find((b) => name(b) === name(back));
      if (to && !to.closest('[inert]')) to.focus({ preventScroll: true });
    });
    if (still()) { el.hidden = true; return; }
    const end = { duration: scaled(160), easing: OUT, fill: 'forwards' };
    dialog()?.animate([{ transform: 'none' }, { transform: low }], end);
    el.animate([{ opacity: 1 }, { opacity: 0 }], end);
    closing.set(el, setTimeout(() => {
      el.hidden = true;
      for (const a of el.getAnimations({ subtree: true })) a.cancel();
    }, scaled(160)));
  }
}

// Takes a dialog from [from], its height before its content changed, to the height it has now.
function fit(el, from) {
  el.getAnimations().find((a) => a.id === 'fit')?.cancel();
  const to = el.offsetHeight;
  if (!from || from === to || still()) return;
  const at = (height) => ({ height: `${height}px`, overflow: 'hidden' });
  el.animate([at(from), at(to)], { id: 'fit', duration: scaled(220), easing: OUT });
}

// ---- Dropdowns ----

// A select's own list is the system's, which can't move as the rest does: this one opens in its place. The select
// stays what holds the value, and gets its change event, even when a redraw has replaced it meanwhile.
let menu = null; // the open list: { el, select, at }

const searchable = (select) => select.matches('#adofai select.build, .releases select.build');

function openMenu(select, initial = '') {
  const options = [...select.options];
  const list = h('div', { class: 'menu-options', id: 'menu-options', role: 'listbox', tabindex: '-1', 'aria-label': select.ariaLabel ?? select.labels[0]?.textContent },
    options.map((o, i) => h('div', {
      id: `option-${i}`, role: 'option', 'aria-selected': String(o.selected), 'aria-disabled': o.disabled && 'true',
      onmousemove: () => pointAt(i), onclick: () => pick(i),
    }, o.textContent)));
  const input = searchable(select) && h('input', {
    type: 'text', role: 'combobox', 'aria-expanded': 'true', 'aria-controls': list.id,
    'aria-autocomplete': 'list', 'aria-label': t('versionSearch'), class: 'version-input', placeholder: select.selectedOptions[0]?.textContent || t('versionSearch'),
    autocomplete: 'off', spellcheck: 'false',
  });
  const empty = h('span', { class: 'dim', role: 'status', hidden: true }, t('versionNoMatch'));
  const el = h('div', { class: 'menu' }, list, empty);
  // rows[i] is options[i]'s row; order holds the shown ones' indices top to bottom.
  const rows = [...list.children];
  menu = { el, list, input, select, at: -1, rows, order: options.map((_, i) => i) };
  const filter = () => {
    const words = input.value.trim().toLowerCase().replace(/^v(?=[0-9])/, '').split(/\s+/);
    // Versions that start with the typed number come first: "1." lists 1.16.0 before 3.1.2, "1.1" lists 1.1 and 1.11.
    const lead = words.find((w) => /^[0-9]/.test(w));
    const leads = (i) => lead && options[i].textContent.match(/[0-9]+(\.[0-9]+)*/)?.[0].startsWith(lead);
    const shown = options.map((_, i) => i).filter((i) => words.every((w) => options[i].textContent.toLowerCase().includes(w)));
    menu.order = [...shown.filter(leads), ...shown.filter((i) => !leads(i))];
    rows.forEach((r) => { r.hidden = true; });
    menu.order.forEach((i) => { rows[i].hidden = false; });
    list.replaceChildren(...menu.order.map((i) => rows[i]), ...rows.filter((r) => r.hidden));
    const first = menu.order.find((i) => !options[i].disabled) ?? -1;
    empty.hidden = first >= 0;
    rows[menu.at]?.classList.remove('at');
    menu.at = -1;
    input.removeAttribute('aria-activedescendant');
    list.scrollTop = 0;
    pointAt(input.value.trim() ? first : select.selectedIndex);
  };
  if (input) input.addEventListener('input', filter);
  el.addEventListener('click', (ev) => ev.stopPropagation()); // a click outside a mod's card would close the card
  el.addEventListener('keydown', menuKey);
  document.body.append(el);
  const r = select.getBoundingClientRect();
  if (input) {
    Object.assign(input.style, { left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' });
    input.addEventListener('keydown', menuKey);
    input.addEventListener('click', ev => ev.stopPropagation());
    document.body.append(input);
  }
  const below = innerHeight - r.bottom - 12, above = r.top - 12;
  const up = el.offsetHeight > below && above > below;
  Object.assign(el.style, {
    minWidth: `${r.width}px`,
    maxHeight: `${Math.min(320, up ? above : below)}px`,
    [up ? 'bottom' : 'top']: `${up ? innerHeight - r.top + 4 : r.bottom + 4}px`,
  });
  el.style.left = `${Math.max(8, Math.min(r.left, innerWidth - el.offsetWidth - 8))}px`;
  (input || list).focus({ preventScroll: true });
  if (initial) { input.value = initial; filter(); }
  else pointAt(select.selectedIndex);
  if (!still()) el.animate([{ opacity: 0, transform: `translateY(${up ? 6 : -6}px)` }, REST], { duration: scaled(150), easing: OUT });
}

function closeMenu() {
  const { el, select, input } = menu;
  const focused = el.contains(document.activeElement) || input === document.activeElement;
  menu = null;
  if (input) input.remove();
  if (focused && select.isConnected) select.focus({ preventScroll: true });
  if (still()) return el.remove();
  el.inert = true;
  el.animate([{ opacity: 1 }, { opacity: 0 }], { duration: scaled(120), easing: OUT, fill: 'forwards' });
  setTimeout(() => el.remove(), scaled(120));
}

function pointAt(i) {
  const { list: el, rows, at, input } = menu;
  if (i === at || !rows[i]) return;
  rows[at]?.classList.remove('at');
  rows[i].classList.add('at');
  rows[i].scrollIntoView({ block: 'nearest' });
  (input || el).setAttribute('aria-activedescendant', `option-${i}`);
  menu.at = i;
}

function pick(i) {
  const { select } = menu;
  if (select.options[i]?.disabled) return;
  closeMenu();
  if (i < 0 || select.selectedIndex === i) return;
  select.selectedIndex = i;
  select.dispatchEvent(new Event('change'));
  if (!select.isConnected) render(); // the one that replaced it shows the choice too
}

function menuKey(e) {
  e.stopPropagation(); // Escape closes the list, not the card or dialog under it
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  if (e.isComposing) return;
  if (menu.input && !['ArrowDown', 'ArrowUp', 'Enter', 'Tab', 'Escape'].includes(e.key)) return;
  const options = [...menu.select.options];
  // The next shown option from place [p] in the list on, going [step] at a time, that can be picked and passes [test].
  const { at, order } = menu;
  const next = (p, step, test = () => true) => {
    for (; p >= 0 && p < order.length; p += step) if (!options[order[p]].disabled && test(options[order[p]])) return order[p];
    return -1;
  };
  const pos = order.indexOf(at);
  if (e.key === 'Tab') return closeMenu();
  if (e.key === 'Escape') closeMenu();
  else if (e.key === 'Enter' || e.key === ' ') { if (at >= 0) pick(at); }
  else if (e.key === 'ArrowDown') pointAt(next(pos + 1, 1));
  else if (e.key === 'ArrowUp') pointAt(next(pos - 1, -1));
  else if (e.key === 'Home') pointAt(next(0, 1));
  else if (e.key === 'End') pointAt(next(order.length - 1, -1));
  else if (e.key.length === 1) {
    const starts = (o) => o.textContent.toLowerCase().startsWith(e.key.toLowerCase());
    const i = next(pos + 1, 1, starts);
    pointAt(i < 0 ? next(0, 1, starts) : i);
  } else return;
  e.preventDefault();
}

function startMenus() {
  // A click that only closes the menu does nothing else, as with the system's list: it would flip the row under it.
  const swallow = (e) => { e.stopPropagation(); e.preventDefault(); };
  document.addEventListener('mousedown', (e) => {
    document.removeEventListener('click', swallow, true);
    if (menu?.el.contains(e.target) || menu?.input === e.target) return;
    const was = menu?.select;
    if (menu) { closeMenu(); document.addEventListener('click', swallow, { capture: true, once: true }); }
    const select = e.target.closest('select');
    if (!select || select.disabled || e.button !== 0) return;
    e.preventDefault(); // the system's list
    if (select !== was) openMenu(select);
  });
  document.addEventListener('keydown', (e) => {
    if (e.target.tagName !== 'SELECT' || e.metaKey || e.ctrlKey || e.altKey || e.isComposing) return;
    const typed = searchable(e.target) && e.key.length === 1 && e.key !== ' ';
    if (!typed && ![' ', 'Enter', 'ArrowDown', 'ArrowUp'].includes(e.key)) return;
    e.preventDefault();
    openMenu(e.target, typed ? e.key : '');
  });
  const away = (e) => { if (menu && e.target !== menu.input && (e.target === window || !menu.el.contains(e.target))) closeMenu(); };
  document.addEventListener('scroll', away, true);
  addEventListener('resize', away);
  addEventListener('blur', away);
}

// ---- Home ----

const editing = () => ['installed','loader','browse','profiles'].includes(S.tab);
const activeId = (v) => v?.olderId ?? v?.steamId;
const editorId = v => S.editorBuild ?? activeId(v);
const editorPreview = () => S.gameVersions?.previews?.[editorId(S.gameVersions)];
let editorEpoch = 0;

function setEditorTarget(build) {
  if (build === S.editorBuild) return;
  S.editorBuild = build;
  editorEpoch++;
  // The card scan already has the local mod rows. Show them on the first
  // frame, then patch in compatibility and update information in place.
  S.installed = editorPreview()?.installed ?? null;
  S.state = S.catalog = S.doctor = S.failed = S.newer = null;
  S.preview = S.loaderPanel = S.loaderVersions = S.then = S.notice = null;
  S.catalogError = S.installedError = S.stateError = S.newerThan = null;
  S.versions = {};
  S.branches = {};
  S.history = [];
  S.queue = [];
  S.switchOpen = S.filesOpen = S.checking = false;
  S.flips.clear();
  if (S.job?.code != null) S.job = null;
  $('#new-profile').hidden = true;
  refresh();
  loadCatalog();
}

function editInstance(build, tab) {
  if (busy()) return;
  const v = S.gameVersions;
  if (tab === 'profiles' && !v?.profiles?.[build]) tab = 'installed';
  setEditorTarget(build === activeId(v) ? null : build);
  S.installed ??= editorPreview()?.installed ?? null;
  openTab(tab);
  clearTimeout(timer);
  timer = 0;
  draw();
}

function drawEditor() {
  $('#back-instances').disabled = busy();
  const back = $('#back-instances span');
  back.dataset.t = S.editorFrom === 'home' ? 'tabHome' : 'tabAdofai';
  setText(back, t(back.dataset.t));
  $('#global').hidden = editing();
  $('#editor-status').hidden = $('#editor').hidden = !editing();
  if (!editing()) {
    $('#awc-rules').hidden = true;
    return;
  }
  fill($('#editor-status'), statusLine());
  if (!S.gameVersions) loadGameVersions();
  const v = S.gameVersions;
  const rules = S.state?.awcMods;
  $('#awc-rules').hidden = !rules;
  if (rules) {
    setText($('#awc-summary'), t('awcRules'));
    setText($('#awc-list'), Object.entries(rules).map(([id, min]) => {
      const extra = S.state.awcExceptions?.[id];
      return min ? id + ' ≥ ' + min + (extra ? ' / ' + extra : '') : id;
    }).join(' · '));
  }
  const profile = v?.profiles?.[editorId(v)];
  const picker = $('#editing-build');
  const active = editorId(v);
  const builds = new Map();
  if (v?.steamId) builds.set(v.steamId, 'ADOFAI ' + v.steam + ' · Steam · ' + (v.branch ?? 'public'));
  for (const b of v?.instances ?? []) builds.set(b.id, 'ADOFAI ' + b.label);
  if (!builds.has(active)) builds.set(active ?? '', 'ADOFAI ' + (v?.older ?? S.state?.version ?? ''));
  picker.setAttribute('aria-label', t('tabAdofai'));
  picker.disabled = !v?.supported || !active || builds.size < 2 || busy();
  fill(picker, [...builds].map(([value, name]) => h('option', {value, selected: value === active}, name)));
  const canProfile = v?.supported && profile && !S.state?.awc;
  $('[data-tab="profiles"]').hidden = !canProfile;
  $('#profile-controls').hidden = !canProfile;
  if (S.tab === 'profiles' && !canProfile && v && v !== 'loading') S.tab = 'loader';
}
function drawProfiles() {
  const v = S.gameVersions;
  const profile = v?.profiles?.[editorId(v)];
  const locked = busy() || S.state?.gameRunning || S.state?.pendingCount > 0;
  setText($('#profile-status'), !profile ? t('loading') : S.state?.gameRunning ? t('closeGame') : S.state?.pendingCount ? t('pendingProfile') : '');
  const canProfile = !!profile;
  if (!canProfile) $('#new-profile').hidden = true;
  $('#profile').disabled = $('#rename-profile').disabled = $('#duplicate').disabled = $('#create-profile').disabled = !!locked;
  // The last profile stays: an instance always has one.
  $('#delete-profile').disabled = !!locked || !(profile?.names.length > 1);
  $('#new-profile [type=submit]').disabled = !!locked;
  $('#profile-name').disabled = !!locked;
  if (profile) fill($('#profile'), profile.names.map((name) => h('option', {value:name, selected:name===profile.active}, name)));
  // What the active profile holds, as its instance's card says.
  const preview = v?.previews?.[editorId(v)];
  patch($('#profile-preview'), preview && h('div', { class: 'box row' },
    h('span', { class: 'grow' }, h('b', {}, profile?.active ?? ''), h('span', { class: 'dim' }, ' · ' + loaderShort(preview.loader) + ' · ' + tn('instanceMods', preview.mods))),
    btn(t('tabInstalled'), () => openTab('installed'), 'small', true)));
}
// The profile next to [name] takes its place, as the backend picks it.
const nextProfile = (names, name) => { const i = names.indexOf(name); return names[i === 0 ? 1 : i - 1]; };
function deleteProfile() {
  const v = S.gameVersions, profile = v?.profiles?.[editorId(v)];
  if (!profile || profile.names.length < 2) return;
  const name = profile.active;
  ask({
    text: t('deleteProfileAsk', { name }),
    hint: t('deleteProfileHint', { next: nextProfile(profile.names, name) }),
    ok: t('deletePermanently'),
    danger: true,
    onOk: () => switchProfile(name, false, false, null, true),
  });
}
function switchProfile(name, create, blank = false, renameFrom = null, del = false) {
  const v=S.gameVersions, build=editorId(v);
  if (!build || S.state?.awc || !v.profiles?.[build] || busy() || S.state?.gameRunning || S.state?.pendingCount) return;
  if ((create || renameFrom) && (!name || v.profiles[build].names.includes(name))) {
    $('#profile-name').setCustomValidity(t('uniqueProfile'));
    $('#profile-name').reportValidity();
    return;
  }
  $('#new-profile').hidden=true;
  const args = del ? {build, name, delete: true} : {build,name,create,blank,renameFrom};
  if (S.editorBuild) {
    runJob('gameVersionProfile', args, 'gameVersion');
    return;
  }
  S.returnEditor=S.tab;
  S.tab='adofai';
  runJob('gameVersionProfile', args, 'gameVersion');
}
function openTab(tab) {
  const editorTab = ['loader', 'installed', 'browse', 'profiles'].includes(tab);
  if (S.editorBuild && !editorTab) {
    if (busy()) return;
    setEditorTarget(null);
  }
  // The editor's back button returns to where it was opened from: Home's Mods tab, or Instances.
  if (editorTab && !editing()) S.editorFrom = S.tab === 'settings' ? 'home' : S.tab;
  if (tab !== 'loader') S.switchOpen = false;
  if (tab !== 'profiles') $('#new-profile').hidden=true;
  light.enter = tab === 'home' && S.tab !== tab;
  if (light.enter) Crystals.run(true); // drawn again once Home shows
  if (tab === 'adofai' && S.tab !== tab && S.gameVersions !== 'loading') S.gameVersions = null;
  S.tab = tab;
  S.card = S.mine = null;
  S.picked = null;
  render();
}

// What Play says, whether it can be pressed, and the line under it.
function playState() {
  const s = S.state;
  const n = S.queue.length;
  if (!s) return { text: t('play'), off: true, status: S.stateError ?? t('loading') };
  if (!s.found) return { text: t('play'), off: true, status: t('playNotFound') }; // the row below says why
  const starting = t(S.direct ? 'playStartingDirect' : 'playStarting');
  if (s.gameRunning) return { text: t('playing'), off: true, status: '', tip: t('playRunning') }; // Playing says it
  if (busy() && S.job.key === 'play') {
    return { text: t('starting'), off: true, status: n > 0 ? tn('playApplying', n) : starting };
  }
  if (s.steam === 'stuck') return { text: t('play'), off: true, status: '' }; // so does the doctor's row
  if (S.starting) return { text: t('starting'), off: true, status: starting };
  if (busy()) return { text: t('play'), off: true, status: t('playBusy') };
  return { text: t('play'), off: false, status: S.slow ? t(S.direct ? 'playSlowDirect' : 'playSlow') : n > 0 ? tn('playQueued', n) : '' };
}

function play() {
  if (playState().off) return;
  effect === 'gems' ? spinCrystals() : drawIn();
  // Steam can have opened or closed since the last look.
  request('state').then((r) => {
    if (r.ok) gotState(r.data);
    render();
    const s = S.state;
    if (playState().off) return;
    if (!s.withoutSteam) return startGame(true);
    ask({
      text: t('steamClosed'),
      hint: [t('withoutSteamLoses'), s.withoutSteam === 'noMods' && t('withoutSteamNoMods', { loader: loaderShort(s.loader) })].filter(Boolean).join(' '),
      ok: t('openWithSteam'),
      onOk: () => startGame(true),
      alt: t('withoutSteam'),
      onAlt: () => startGame(false),
    });
  });
}

function startGame(steam) {
  if (playState().off) return render();
  S.slow = false;
  S.direct = !steam;
  runJob('play', { steam }, 'play');
}

// Writes only a change: setting the same text again can make a screen reader repeat it.
const setText = (el, text) => { if (el.textContent !== text) el.textContent = text; };

// The Prism mods that are on, from red to purple, in their colours on PrismMods' site: a line along Home's bottom edge,
// Home's crystal as a prism, a beam coming in and leaving as a ray each, or their own crystals beside it. Still, but for
// drawIn.
const GEMS = { quartz: '#e5484d', topaz: '#f0703c', sapphire: '#3a6ff0', amethyst: '#8b5cf6' };
// parts: what drawIn moves, as [element, the clip or move it starts from, ms, delay]. enter: it moves once it's drawn; as the
// client opens, the rays don't.
const light = { shown: '', parts: [], enter: effect !== 'rays', settling: 0 };

// Degrees round the colour wheel, red at 0; a pink is a little under.
function hue(hex) {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
  const max = Math.max(r, g, b), d = max - Math.min(r, g, b);
  return 60 * (max === r ? (g - b) / d : max === g ? 2 + (b - r) / d : 4 + (r - g) / d);
}

// The mods in the spectrum's order. One without a colour of its own takes the middle of the widest gap left, so it
// changes only when another such mod comes or goes. Celestine's menu gives the same ones (PrismMod.cs).
function spectrum(mods) {
  const taken = Object.values(GEMS).map(hue);
  return mods.map((m) => {
    if (GEMS[m.prism]) return { name: m.name, color: GEMS[m.prism], at: hue(GEMS[m.prism]), prism: m.prism };
    taken.sort((a, b) => a - b);
    const gaps = taken.slice(1).map((to, i) => Math.round(to - taken[i]));
    const i = gaps.indexOf(Math.max(...gaps));
    const at = (taken[i] + taken[i + 1]) / 2;
    taken.push(at);
    return { name: m.name, color: `hsl(${at} 60% 62%)`, at, prism: m.prism };
  }).sort((a, b) => a.at - b.at);
}

// The Prism mods that are on. The installed list waits for the catalog, so until it's here they are the last run's.
function prismMods() {
  if (!S.installed) try { return JSON.parse(saved('prismMods')) ?? []; } catch { return []; }
  const mods = [...new Map(S.installed.on.filter((m) => m.prism).map(({ prism, name }) => [prism, { prism, name }])).values()];
  save('prismMods', JSON.stringify(mods));
  return mods;
}

function drawLight() {
  const box = $('#light');
  if (box.hidden) return;
  const mods = effect === 'off' ? [] : spectrum([...prismMods()].sort(byName));
  if (effect !== 'gems') $('#home-marks').replaceChildren(); // first: it can move the crystal
  const img = $('#home > picture'); // not its img: while the picture moves, that one's offset is from the picture
  const w = box.clientWidth;
  const x = img.offsetLeft + 72, y = img.offsetTop + 62; // the middle of its tallest crystal
  // The line is the same wherever the crystal is: drawn again, it would lose its motion.
  const live = effect === 'gems' && floating && !still();
  const shown = [effect, live, ...(effect === 'rays' ? [w, x, y] : []), ...mods.map((m) => m.name)].join('\n');
  if (shown !== light.shown) {
    light.shown = shown;
    light.parts = [];
    box.replaceChildren();
    if (mods.length) effect === 'rays' ? castLight(box, mods, w, x, y) : effect === 'gems' ? drawGems(box, mods) : drawLine(box, mods);
    Crystals.show(effect === 'gems' ? crystalParts() : [], crystalsMay, live);
  }
  if (effect === 'gems') Crystals.run();
  if (box.firstChild?.className === 'gems') box.firstChild.style.top = `${img.offsetTop + img.offsetHeight}px`; // on its ground
  if (arriving || !light.enter || !light.parts.length) return;
  light.enter = false;
  drawIn();
}

// Play pressed, or Home opened from another tab: the light comes in again.
function drawIn() {
  if (still()) return;
  for (const [el, from, ms, delay] of light.parts) {
    const [prop, rest] = from.startsWith('inset') ? ['clipPath', 'inset(0)'] : ['transform', 'none'];
    el.animate([{ opacity: 0, [prop]: from }, { opacity: 1, [prop]: rest }],
      { duration: scaled(ms), delay: scaled(delay), easing: OUT, fill: 'backwards' });
  }
}

// Home's crystal and the Prism mods' beside it, as Crystals.show takes them; they move only on Home while the game is
// closed, which needs the graphics card more.
function crystalParts() {
  return [['celestine', $('#home > picture'), 144],
    ...[...document.querySelectorAll('#light .gems .gem')].map((g) => [g.dataset.mod, g.querySelector('picture'), 80])];
}
function crystalsMay() { return S.tab === 'home' && !S.state?.gameRunning; }

// Play pressed with the crystals: a glint crosses Home's, or it turns once too, or only turns (Settings), then the Prism
// mods' beside it, pair by pair outward.
function spinCrystals() {
  if (still() || onPlay === 'off') return;
  const out = (mod) => +$(`#light .gem[data-mod=${mod}]`).dataset.out;
  Crystals.spin((mod) => scaled(mod === 'celestine' ? 0 : 140 + out(mod) * 80), scaled(900),
    { turn: onPlay !== 'glint', glint: onPlay !== 'turn' });
}

// A name shows while the pointer is on its mod's part (app.css).
function showsName(hit, name, away) {
  hit.onpointerenter = () => slideName(name, away, true);
  hit.onpointerleave = () => slideName(name, away, false);
}

function drawLine(box, mods) {
  // Each colour is whole in the middle of its mod's part, and runs into the next.
  const stops = mods.map((m, i) => `${m.color} ${(i + 0.5) / mods.length * 100}%`);
  const background = `linear-gradient(90deg, ${stops.length > 1 ? stops : [stops, stops]})`;
  const line = h('div', { class: 'line' }, h('i', { class: 'bloom' }), h('i'), mods.map((m) => {
    const name = h('span', {}, m.name), part = h('div', {}, name);
    showsName(part, name, 'translateY(12px)');
    return part;
  }));
  for (const i of line.querySelectorAll('i')) i.style.background = background;
  box.append(line);
  light.parts.push([line, 'inset(0 50%)', 700, 0]); // outward from under Play
}

// Their crystals (PrismMods' logos without the tile), half on each side of Home's.
const ART = { quartz: 'webp', topaz: 'webp', sapphire: 'webp', amethyst: 'webp', camdisplay: 'svg', facet: 'svg' };
const hasCrystal = (m) => ART[m.prism] === 'webp';

// [m]'s picture with its name under it; it fades and slides in after [delay].
function gem(m, delay, style) {
  const file = `crystals/${m.prism}`, type = ART[m.prism];
  const art = type
    ? h('picture', {}, h('source', { srcset: `${file}-light.${type}`, media: '(prefers-color-scheme: light)' }), h('img', { src: `${file}-dark.${type}`, alt: '' }))
    : h('i', { style: `background:${m.color}` });
  const name = h('span', {}, m.name), part = h('div', { class: 'gem', 'data-mod': m.prism, style }, art, name);
  showsName(part, name, 'translateY(12px)');
  // Their names show until the pointer first finds one: then it's known what they are.
  part.addEventListener('pointerenter', () => {
    if (saved('gemsSeen')) return;
    save('gemsSeen', 'on');
    document.body.classList.remove('gems-new');
  });
  light.parts.push([art, 'translateY(14px)', 380, delay]); // as arrive
  return part;
}

// The mods without a crystal, CamDisplay and Facet, are a row of small marks at the bottom; a mod newer than this client is
// a plain gem in its colour there.
function drawGems(box, mods) {
  document.body.classList.toggle('gems-new', !saved('gemsSeen'));
  $('#home-marks').replaceChildren(...mods.filter((m) => !hasCrystal(m)).map((m, i) => gem(m, 200 + i * 70)));
  const crystals = mods.filter(hasCrystal), half = Math.ceil(crystals.length / 2);
  box.append(h('div', { class: 'gems' }, crystals.map((m, i) => {
    const out = i < half ? half - 1 - i : i - half; // 0: next to Home's
    const g = gem(m, out * 70, `left:calc(50% + ${(i < half ? -1 : 1) * (126 + out * 84)}px)`);
    g.dataset.out = out; // when Play's turn reaches it
    return g;
  })));
}

function castLight(box, mods, w, x, y) {
  const svg = (tag, props, ...children) => {
    const el = document.createElementNS('http://www.w3.org/2000/svg', tag);
    for (const [k, v] of Object.entries(props)) el.setAttribute(k, v);
    el.append(...children);
    return el;
  };
  // Shapes glowing along x from [x1] to [x2]: [points, blur, [offset, colour, opacity]...] each, points as [x, y]. The
  // picture is only as large as they are: a blur or a layer the window's size would be slow, and take much memory.
  const glow = (id, x1, x2, shapes) => {
    const ys = shapes.flatMap(([points, blur]) => points.flatMap(([, py]) => [py - blur * 3, py + blur * 3]));
    const left = Math.max(x1 - 30, 0), top = Math.min(...ys), width = Math.min(x2 + 30, w) - left, tall = Math.max(...ys) - top;
    return svg('svg', { viewBox: `${left} ${top} ${width} ${tall}`, width, height: tall, style: `left:${left}px;top:${top}px` },
      ...shapes.flatMap(([points, blur, ...stops], i) => [
        svg('linearGradient', { id: `${id}-${i}`, gradientUnits: 'userSpaceOnUse', x1, x2, y1: 0, y2: 0 },
          ...stops.map(([offset, color, o]) => svg('stop', { offset, style: `stop-color:${color};stop-opacity:${o}` }))),
        svg('filter', { id: `${id}-b${i}`, filterUnits: 'userSpaceOnUse', x: left, y: top, width: width + 40, height: tall },
          svg('feGaussianBlur', { stdDeviation: blur })),
        svg('polygon', { points: points.join(' '), fill: `url(#${id}-${i})`, filter: `url(#${id}-b${i})` }),
      ]));
  };
  const add = (el, ms, delay) => {
    box.append(el);
    light.parts.push([el, 'inset(0 100% 0 0)', ms, delay]);
  };

  const from = y + x * 0.12; // the beam climbs a little on its way in
  const wedge = (a, b) => [[0, from - a], [0, from + a], [x, y + b], [x, y - b]];
  const white = 'var(--beam)';
  const beam = glow('beam', 0, x, [
    [wedge(9, 7), 9, [0, white, .1], [1, white, .45]],
    [wedge(1.5, 1.5), .6, [0, white, .15], [.6, white, .9], [1, white, 1]],
  ]);
  add(beam, 350, 0);

  // The fan opens more upward, clear of the game's name; a few rays don't grow to fill it.
  const far = w - x;
  const each = Math.min(far * 0.42 / mods.length, 52);
  const top = Math.max(y - far * 0.08 - each * mods.length / 2, 6);
  mods.forEach((m, i) => {
    const mid = top + each * (i + 0.5);
    const at = y + (i - (mods.length - 1) / 2) * 2; // they leave the crystal side by side
    // It runs on past the edge, so the blur never shows its end.
    const ray = (half, start) => [[x, at - start], [x, at + start], [w + 40, mid + half], [w + 40, mid - half]];
    const color = m.color;
    // A bloom, the colour itself, and a core still white where it leaves the crystal.
    const el = glow('ray' + i, x, w, [
      [ray(each * 0.55, 5), 9, [0, color, .6], [1, color, .22]],
      [ray(each * 0.3, 2), 2.5, [0, color, .95], [.5, color, .7], [1, color, .3]],
      [ray(each * 0.1, 1.5), 1, [0, white, 1], [.22, white, .7], [.6, color, .5], [1, color, 0]],
    ]);
    const hit = svg('polygon', { class: 'hit', points: ray(each / 2, 1).join(' ') });
    const name = svg('text', { x: w - 18, y: mid + 4 }, m.name);
    showsName(hit, name, 'translateX(-12px)');
    el.append(hit, name);
    add(el, 600, 150 + i * 60);
  });
}

// A name fades in from [away] and back; from wherever the last such move had got to.
function slideName(name, away, on) {
  if (still()) return;
  const hidden = { opacity: 0, transform: away, visibility: 'visible' }, shown = { opacity: 1, transform: 'none', visibility: 'visible' };
  const running = name.getAnimations();
  const { opacity, transform } = getComputedStyle(name);
  const from = running.length ? { opacity, transform, visibility: 'visible' } : on ? hidden : shown;
  for (const a of running) a.cancel();
  name.animate([from, on ? shown : hidden], { duration: scaled(180), easing: OUT });
}

// Turned off is still installed: every "N installed" counts both.
const nInstalled = () => t('nInstalled', { n: (S.installed?.on.length ?? 0) + (S.installed?.off.length ?? 0) });

// Only the updates on show: the backend lists none that doesn't fit the game.
const updateAll = () => runJob('modUpgrade', { slugs: [...new Set(S.installed.on.filter((m) => m.latest).map((m) => m.slug))] }, '*');

function inputSetup(s, details = false) {
  if (!s.asyncInput || (!details && !s.inputDenied && s.asyncInput !== 'disabled')) return null;
  const off = s.asyncInput === 'disabled';
  const status = s.inputDenied ? 'inputDenied' : off ? 'inputOff' : s.asyncInput === 'enabled' ? 'inputOn' : 'inputUnknown';
  const settings = async () => {
    shell({action:'inputTray', gamePath:s.gamePath, title:t('inputMonitoring'), hint:t('inputDrag')});
    const r = await request('inputMonitoring');
    if (!r.ok) { S.notice = r.error; render(); }
  };
  // macOS forgets the stale grant (password), then the game asks again as it starts.
  const fix = async () => {
    const r = await request('resetInputMonitoring', {prompt:t('inputResetPrompt')});
    if (!r.ok) {
      if (r.error !== 'cancelled') { S.notice = r.error; render(); }
      return;
    }
    // Signing the game again was enough: macOS has nothing to ask.
    if (r.data === true) return play();
    shell({action:'inputTray', gamePath:s.gamePath, title:t('inputMonitoring'), hint:t('inputAllow')});
    play();
    // macOS's own question is easy to miss: once the game has asked, show the list it is in.
    if ((await request('waitGame', {open:true})).ok) setTimeout(() => request('inputMonitoring'), 5000);
  };
  const denied = s.os === 'macos' && s.inputDenied;
  return h('div', {class:details ? 'row' : 'box row'},
    h('div', {class:'grow' + (off || s.inputDenied ? ' bad' : '')}, t(status),
      denied && dim(t('inputFixHint')),
      (off || denied) && s.gameRunning && dim(t('closeGame'))),
    denied && h('button', {class:'btn small pri', disabled:busy() || s.gameRunning, onclick:fix}, t('inputFix')),
    off && h('button', {class:'btn small pri', disabled:busy() || s.gameRunning || s.pendingCount > 0,
      onclick: () => ask({text:t('inputAsk'),hint:t('inputShared'),ok:t('enable'),
        onOk:() => runJob('enableAsyncInput',{},'asyncInput')})}, t('enable')),
    s.os === 'macos' && details && btn(t('inputMonitoring'), settings, 'small'));
}

function drawHome() {
  const s = S.state;
  const p = playState();
  setText($('#home-game'), s?.found ? [s.version ? `ADOFAI ${s.version}` : 'ADOFAI', loaderShort(s.loader)].filter(Boolean).join(' · ') : '');
  // The installed count opens Installed; with none yet, Browse.
  const count = S.installed && (S.installed.on.length + S.installed.off.length);
  patch($('#home-count'), s?.found && s.loader !== 'none' && S.installed ? [' · ',
    h('button', { class: 'btn link', onclick: () => openTab(count ? 'installed' : 'browse') }, count ? nInstalled() : t('browseMods'))] : []);
  setText($('#play-text'), p.text);
  $('#play').setAttribute('aria-disabled', String(p.off));
  if (p.tip) $('#play').dataset.tip = p.tip; else delete $('#play').dataset.tip;
  setText($('#play-status'), p.status);

  const row = (text, ...actions) => h('div', { class: 'box row' }, h('span', { class: 'grow' }, text), actions);
  const failed = loadProblems();
  const ups = S.installed?.on.filter((m) => m.latest).length ?? 0;
  const stops = blocking(), others = (S.doctor ?? []).filter((x) => x.problem && !BLOCKING.has(x.key));
  // Without a loader, or with something that stops the game, setting that right comes before Play.
  $('#play').classList.toggle('pri', !(s?.found && (s.loader === 'none' || stops.length > 0)));
  patch($('#home-rows'), s && !s.found ? notFound(s) : s && [
    s.loader === 'celestine' && celestineWarning(s.version),
    inputSetup(s),
    s.loader === 'none' && row(t('homeNoLoader'), btn(t('setUpMods'), () => openTab('loader'), 'pri', true)),
    stops.length > 0 && h('div', { class: 'labelrow' },
      label(tn('nProblems', stops.length)),
      btn(tn('fixProblems', stops.length), stops.every(plainFix) ? () => fixAll(stops) : () => openTab('loader'), 'pri')),
    stops.map((x) => row(t(x.key, x.args), remedy(x))),
    others.length > 0 && row(tn('otherProblems', others.length), btn(t('show'), () => openTab('loader'), '', true)),
    S.newer && row(t('homeLoaderUpdate', { name: loaderName(s.loader), v: S.newer }), slot('loader', btn(t('update'), updateLoader))),
    failed.length > 0 && row(problemTitle(failed), btn(t('show'), () => openTab('installed'), '', true)),
    ups > 0 && row(tn('homeUpdates', ups), slot('*', btn(t(ups === 1 ? 'update' : 'updateAll'), updateAll))),
  ]);
  drawLight(); // last: the rows above move the crystal
}

// ---- Browse ----

const loaderShort = (l) => ({ melonLoader: 'MelonLoader', umm: 'UMM', celestine: 'Celestine', neoumm: 'NeoUMM' }[l] ?? t('noLoader'));

function drawBrowse() {
  $('#browse-sort').setAttribute('aria-label', t('sortBy'));
  $('#search').setAttribute('aria-label', t('searchMods'));
  if (S.focusSearch) { S.focusSearch = false; $('#search').focus(); $('#search').select(); }
  const chips = $('#chips');
  const list = $('#browse-list');
  if (S.catalogError) {
    fill(chips);
    // No connection is the usual reason: say so in words, and keep the error itself for a report.
    const offline = /ClientException|SocketException|host lookup|timed out|Connection (refused|reset|closed)|Network is unreachable/i.test(S.catalogError);
    return patch(list, h('div', { class: 'box' },
      h('b', {}, t(offline ? 'offlineTitle' : 'catalogFailed')),
      offline && h('div', {}, t('offlineText')),
      fold('catalogError', t('details'), dim(S.catalogError, 'pre')),
      h('div', {}, btn(t('retry'), loadCatalog, 'pri', true))));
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
    .filter((e) => matchesFit(fitFilters.browse, e.advice))
    .sort(sorted(BROWSE_SORTS, browseSort, browseRev));
  patch($('#browse-dir'), sortDir(browseSort, browseRev, () => { save('browseRev', (browseRev = !browseRev) ? 'on' : 'off'); render(); }));
  patch($('#browse-fit'), fitSelect('browse'));

  const inst = S.installed ?? { on: [], off: [] };
  const on = new Map(inst.on.filter((m) => m.slug).map((m) => [m.slug.toLowerCase(), m]));
  const off = new Set(inst.off.map((a) => a.slug?.toLowerCase()));

  // Nothing shown while something narrows the list: say what does, and offer the way back to everything.
  const narrowed = [q && `"${S.search.trim()}"`, S.category && catName(S.category),
    fitFilters.browse !== 'all' && t({ fits: 'fitYes', warning: 'fitWarning', unknown: 'fitUnknown' }[fitFilters.browse])].filter(Boolean);
  const clear = () => {
    S.search = $('#search').value = '';
    S.category = null;
    fitFilters.browse = 'all';
    render();
  };
  patch(list,
    S.catalog.warnings.map((w) => dim(w, 'note')),
    h('div', { class: 'list', role: 'list', 'aria-label': t('tabBrowse') },
      rows.length ? rows.map((e) => browseRow(e, on.get(e.slug), off.has(e.slug))) : h('div', { class: 'box empty' },
        h('div', {}, t('noMatch')),
        narrowed.length > 0 && dim(t('activeFilters', { list: narrowed.join(' · ') })),
        narrowed.length > 0 && h('div', {}, btn(t('clearFilters'), clear, '', true)))));
}

// What a release means for the installed game build (mod-compat.json); see adviceWarns for the warnings.
const adviceText = (a) => a && ({
  fits: a.build && t('compatRecommended', { build: a.build }),
  switch: t('compatSwitch', { installed: a.installed, branch: a.branch }),
  update: a.back ? t('compatBack', { build: a.build }) : t('compatUpdate', { installed: a.installed, build: a.build }),
  wait: a.older ? t('compatOlder', { build: a.build, older: a.older.build })
    : t(a.newer ? 'compatNewer' : 'compatWait', { build: a.build }),
  misfit: t('compatMisfit'),
  unchecked: t('compatUnchecked'),
}[a.kind]);
const adviceWarns = (a) => ['switch', 'update', 'wait', 'misfit'].includes(a?.kind);
// How strongly: red when it won't work as things are, amber when it only may not.
const adviceClass = (a) => (a?.kind === 'misfit' || (a?.kind === 'update' && a.back) ? 'warn' : 'bad');
// The game change that makes the release fit, when there is one: an older public build, or another Steam branch.
const olderButton = (a) => (a?.older || a?.kind === 'switch') && h('div', { class: 'row' }, a.older
  ? btn(t('compatOlderGo', { older: a.older.build }), () => { pickVersion('release:' + a.older.id); openTab('adofai'); })
  : btn(t('compatSwitchGo', { branch: a.branch }), () => { pickVersion('branch:' + a.branch); openTab('adofai'); }));
// Checked against the installed game build and fits: a tick after the name and version, which says so on hover, with
// the build it was made for. Unchecked says nothing.
const checkMark = (a) => {
  if (a?.kind !== 'fits') return null;
  const says = [S.state?.version ? t('worksWith', { v: S.state.version }) : t('compatFits'), adviceText(a)].filter(Boolean).join('\n');
  return h('span', { class: 'fits', role: 'img', 'aria-label': says, 'data-tip': says }, '✓');
};

// Name, version and one line of details; the rest is on the mod's card,
// which a click on the row (not its buttons), Enter or Space opens.
function browseRow(e, mine, isOff) {
  const meta = [
    e.author && t('by', { name: e.author }),
    e.downloads != null && tn('downloads', e.downloads, { n: e.downloads.toLocaleString(lang) }),
    browseSort === 'updated' && Date.parse(e.updated) && ago(e.updated),
    e.needs.length > 0 && t('needs', { names: e.needs.join(', ') }),
  ].filter(Boolean).join(' · ');
  return h('div', {
    class: rowClass(e.slug),
    role: 'listitem',
    'aria-label': `${e.name} ${e.version ?? ''}`.trim(),
    'data-card': e.slug,
    tabindex: 0,
    onkeydown: (ev) => {
      if (ev.target !== ev.currentTarget || (ev.key !== 'Enter' && ev.key !== ' ')) return;
      ev.preventDefault();
      toggleCard(e.slug);
    },
  },
  h('div', { class: 'grow' },
    h('div', { class: 'ell' }, h('b', {}, e.name), ' ', h('span', { class: 'dim' }, e.version), ' ', checkMark(e.advice)),
    meta && dim(meta, 'ell small'),
    adviceWarns(e.advice) && h('div', { class: adviceClass(e.advice) + ' ell small' }, adviceText(e.advice))),
  slot(e.slug, browseAction(e, mine, isOff)));
}

// A row's button, named for its mod: "Remove" alone says nothing when a screen reader reads it out of its row.
const named = (b, label) => { b.setAttribute('aria-label', label); return b; };

function browseAction(e, mine, isOff) {
  if (mine?.latest) return named(btn(t('update'), () => runJob('modUpgrade', { slugs: [e.slug] }, e.slug)), t('updateNamed', { name: e.name }));
  // The row names the newest release; when that one doesn't fit, yours may be an older one that does.
  if (mine) return h('span', { class: 'ok' }, adviceWarns(e.advice) && mine.version ? t('installedVersion', { version: mine.version }) : t('installedTag'));
  if (isOff) return h('span', { class: 'dim' }, t('offTag'));
  // needsLoader is only ever 'melonloader'. Where switching can't help (JALib
  // with no Celestine release for this system, or no MelonLoader for this
  // build), say so instead.
  if (e.needsLoader && !fixable(e)) {
    return h('span', { class: 'dim' }, e.jalib ? t('needsJalib') : t('needs', { names: 'MelonLoader' }));
  }
  // The card says what it is and installs it: the button says a step comes first.
  return named(btn(t('installDots'), () => openCard(e.slug)), t('installNamed', { name: e.name }));
}

// What the card offers: for a mod you can install, its builds and Install, else what its row says.
// [e] as installed, on or off.
function installedOf(e) {
  const inst = S.installed ?? { on: [], off: [] };
  const slug = e.slug.toLowerCase();
  return { mine: inst.on.find((m) => m.slug?.toLowerCase() === slug), isOff: inst.off.some((a) => a.slug?.toLowerCase() === slug) };
}

// Whether switching loaders lets [e] install: the switch goes to Celestine when
// it has a release here (switchThenInstall), else to MelonLoader.
const fixable = (e) => hasCelestine(S.state) ? e.celestineFixes : e.loaderFixable;

// Whether the card installs [e]: it isn't there yet, and its loader is or can be.
function installable(e) {
  const { mine, isOff } = installedOf(e);
  return !mine && !isOff && !(e.needsLoader && !fixable(e));
}

function cardAction(e) {
  if (!installable(e)) {
    const { mine, isOff } = installedOf(e);
    return browseAction(e, mine, isOff);
  }
  // The release or branch picked on the card; the catalog's build when nothing is.
  const install = () => {
    const k = picks(e.slug, { version: e.version, branch: '' });
    runJob('modInstall', k.byBranch
      ? (k.branch ? { slug: e.slug, branch: k.branch } : { slug: e.slug })
      : (k.ver.version !== e.version ? { slug: e.slug, version: k.ver.tag } : { slug: e.slug }), e.slug);
  };
  // One that won't fit the game as it is installs only once that is confirmed.
  const go = e.needsLoader ? () => switchThenInstall(e, install) : install;
  if (!adviceWarns(e.advice)) return btn(t('install'), go, 'pri');
  return btn(t('install'), () => ask({ text: t('installAnywayAsk', { mod: e.name }), hint: adviceText(e.advice), ok: t('installAnyway'), onOk: go }));
}

// A mod the loader can't take: once confirmed, the Loader tab's own switch to
// Celestine, else MelonLoader (preview, then progress), and the install when it
// succeeds. Celestine takes every mod MelonLoader does.
function switchThenInstall(e, install) {
  const to = hasCelestine(S.state) ? 'celestine' : 'ml';
  ask({
    text: t('switchAsk', { mod: e.name, from: loaderName(S.state.loader), to: methodLabel(to) }),
    ok: t('switchAndInstall'),
    onOk: () => {
      S.then = install;
      S.tab = 'loader';
      S.card = null;
      openPreview(to);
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
  if (S.card === slug) closeCard();
  else openCard(slug);
}

function openCard(slug) {
  S.card = slug;
  S.pick = { version: null, branch: null, notes: 'version' };
  S.cardPanel = 'about'; // on Browse, what a mod is comes first
  wantReleases(slug);
  render();
}

function closeCard() {
  S.card = S.mine = null;
  render();
}

// Catalog links are untrusted: only https ones become links.
const extLink = (url, text) => /^https:\/\//i.test(url ?? '') && h('a', { class: 'btn small', href: url }, text);

// TUF's summary is its description's first line, Markdown aside: the card shows it once.
const firstLine = (d) => d.split('\n').map((l) => l.replace(/[*_#>`]|-# |<[^>]*>/g, '').trim()).find(Boolean) ?? '';

const kv = (k, v) => v && [h('span', { class: 'dim' }, k), h('span', {}, v)];

// What the catalog says of [e] besides its description: summary, details, advice and links.
function about(e) {
  const links = [extLink(e.project, t('projectPage')), extLink(e.tufPage, t('tufPage'))].filter(Boolean);
  const summary = e.summary && !firstLine(e.description ?? '').startsWith(e.summary.replace(/\.\.\.$/, '')) && e.summary;
  return [
    summary && h('div', {}, summary),
    h('div', { class: 'kv' },
      kv(t('cardAuthor'), e.author),
      kv(t('cardDownloads'), e.downloads?.toLocaleString(lang)),
      kv(t('cardCategories'), e.categories.map(catName).join(', ')),
      kv(t('cardNeeds'), e.needs.join(', ')),
      // mods.json is where the client keeps its own list: a site name only means something to players.
      kv(t('cardSources'), e.sources.filter((s) => s !== 'mods.json').join(' · '))),
    !['unchecked', 'fits'].includes(e.advice?.kind) && adviceText(e.advice) && h('div', { class: adviceWarns(e.advice) ? adviceClass(e.advice) : '' }, adviceText(e.advice)),
    olderButton(e.advice),
    e.advice?.checked > 0 && fold('compat:' + e.slug, t('details'),
      dim(t('compatChecked', { checked: e.advice.checked, unchecked: e.advice.unchecked }), 'small')),
    links.length > 0 && h('div', { class: 'row' }, links),
  ];
}

// A mod's card: what it is on the left, its description or a release's notes on the right ([side]), buttons below.
const cardBox = (name, main, side, buttons) =>
  h('div', { class: side ? 'dialog card wide' : 'dialog card', role: 'dialog', 'aria-modal': 'true', 'aria-label': name, tabindex: '-1' },
    h('div', { class: 'main' }, main), side, buttons);

// The right of a card: a switch between [e]'s description and the notes of the release [k] has picked (as S.cardPanel
// says) when there are both, the release pickers [pick], and the text. Null with neither text.
function sidePanel(e, k, pick) {
  const desc = e?.description?.trim() ? e.description : null;
  const notes = !!k && (k.loading || k.vs.length > 0 || k.bs.length > 0);
  if (!desc && !notes) return null;
  const which = !notes ? 'about' : !desc ? 'notes' : S.cardPanel;
  const tab = (id, text) => h('button', {
    class: which === id ? 'on' : null, 'aria-pressed': String(which === id), onclick: () => { S.cardPanel = id; render(); },
  }, text);
  const shown = which === 'notes' && k.shown;
  return h('div', { class: 'side' },
    desc && notes && h('div', { class: 'seg', role: 'group' }, tab('about', t('cardDescription')), tab('notes', t('cardChangelog'))),
    pick,
    h('div', {
      class: which === 'notes' && k.loading ? 'desc md ph' : 'desc md',
      tabindex: '0',
      'aria-label': which === 'about' ? t('cardDescription') : shown ? t('releaseNotes', { version: shown.version ?? shown.name }) : t('cardChangelog'),
    },
    which === 'about' ? markdown(desc)
      : k.loading ? null
        : [shown && h('div', { class: 'dim small' }, t('releaseNotes', { version: shown.version ?? shown.name })),
          shown?.notes ? markdown(shown.notes) : dim(t('noNotes'))]));
}

function card(e) {
  const k = installable(e) && picks(e.slug, { version: e.version, branch: '' });
  return cardBox(e.name,
    [h('div', {}, h('b', {}, e.name), ' ', h('span', { class: 'dim' }, e.version), ' ', checkMark(e.advice)), about(e)],
    sidePanel(e, k, k && pickers(k, { version: e.version, branch: '' })),
    h('div', { class: 'row end' }, btn(t('close'), closeCard, '', true), slot(e.slug, cardAction(e))));
}

// The open card, over a dimmed page: a click on the page, Close or Escape puts it away.
function drawCard() {
  const m = $('#mod-card');
  const e = S.card && S.catalog?.entries.find((x) => x.slug === S.card);
  const mine = S.mine && mineByKey(S.mine);
  const opening = !!(e || mine) && (m.hidden || m.inert);
  show(m, !!(e || mine));
  if (!e && !mine) return;
  m.onclick = (ev) => { if (ev.target === m) closeCard(); };
  const waiting = !opening && !!m.querySelector('.releases.loading');
  const from = m.firstChild?.offsetHeight;
  patch(m, e ? card(e) : mineCard(mine)); // in place: a redraw keeps focus on Install or the picker
  if (opening) m.firstChild.focus({ preventScroll: true });
  // The card opens at its height with empty pickers; what loads into them fades in.
  if (waiting && !m.querySelector('.releases.loading') && !still()) {
    fit(m.firstChild, from);
    for (const el of m.querySelectorAll('.releases select, .side .md')) el.animate([{ opacity: 0 }, { opacity: 1 }], { duration: scaled(220), easing: OUT });
  }
}

// ---- Markdown ----

// [text] as Markdown, built from text nodes: headings, paragraphs, lists, quotes and GitHub's alerts (> [!NOTE]),
// tables, code, rules, emphasis and links (https ones only). HTML tags are dropped and pictures left out; nothing a site
// wrote becomes HTML.
function markdown(text) {
  const lines = text.replace(/\r\n?/g, '\n').replace(/<\/?[a-zA-Z][^>\n]*>/g, (tag) => (/^<https?:/i.test(tag) ? tag : '')).split('\n');
  const out = [];
  let para = [];
  let list = null;
  const flush = () => {
    // Lines of badges only stay one row, as on GitHub.
    const badges = (l) => !l.replace(/\[!\[[^\]]*\]\([^)]*\)\]\([^)]*\)/g, '').trim();
    if (para.length) out.push(h('p', {}, para.flatMap((l, i) => (i ? [badges(l) && badges(para[i - 1]) ? ' ' : h('br'), ...inline(l)] : inline(l)))));
    para = [];
    list = null;
  };
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    let m;
    if ((m = line.match(/^\s*(```|~~~)/))) {
      flush();
      const code = [];
      while (++i < lines.length && !lines[i].trim().startsWith(m[1])) code.push(lines[i]);
      out.push(h('pre', {}, code.join('\n')));
    } else if (!line.trim()) {
      flush();
    } else if (/^\s{0,3}([-*_])(\s*\1){2,}\s*$/.test(line)) {
      flush();
      out.push(h('hr'));
    } else if ((m = line.match(/^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$/))) {
      flush();
      out.push(h('div', { class: m[1].length <= 2 ? 'md-h big' : 'md-h' }, inline(m[2])));
    } else if ((m = line.match(/^\s{0,3}-#\s+(.*)$/))) {
      flush();
      out.push(h('div', { class: 'dim small' }, inline(m[1])));
    } else if (/^\s{0,3}>/.test(line)) {
      flush();
      const quoted = [];
      for (; i < lines.length && (m = lines[i].match(/^\s{0,3}>\s?(.*)$/)); i++) quoted.push(m[1]);
      i--;
      const alert = quoted[0].match(/^\s*\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*$/i);
      const kind = alert?.[1].toLowerCase();
      out.push(alert
        ? h('blockquote', { class: `callout ${kind}` }, h('div', { class: 'callout-title' }, t(`md_${kind}`)), markdown(quoted.slice(1).join('\n')))
        : h('blockquote', {}, markdown(quoted.join('\n'))));
    } else if (/^\s*\|/.test(line) && /^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$/.test(lines[i + 1] ?? '')) {
      flush();
      const cells = (l) => l.trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map((c) => c.trim());
      const head = cells(line);
      const rows = [];
      for (i += 2; i < lines.length && /^\s*\|/.test(lines[i]); i++) rows.push(cells(lines[i]));
      i--;
      out.push(h('table', {},
        head.some(Boolean) && h('thead', {}, h('tr', {}, head.map((c) => h('th', {}, inline(c))))),
        h('tbody', {}, rows.map((r) => h('tr', {}, head.map((_, k) => h('td', {}, inline(r[k] ?? ''))))))));
    } else if ((m = line.match(/^(\s*)([-*+]|\d+[.)])\s+(.*)$/))) {
      if (para.length) flush();
      const ordered = /\d/.test(m[2]);
      if (!list || list.ordered !== ordered) {
        list = { ordered, el: h(ordered ? 'ol' : 'ul') };
        out.push(list.el);
      }
      list.el.append(h('li', { class: m[1].length >= 2 ? 'sub' : null }, inline(m[3])));
    } else {
      if (list && /^\s{2,}\S/.test(line)) { list.el.lastChild.append(' ', ...inline(line.trim())); continue; }
      list = null;
      para.push(line.trim());
    }
  }
  flush();
  return out;
}

// One line's emphasis, code and links, as nodes. A linked picture (a badge) is its link, named by the picture's text.
function inline(s) {
  const out = [];
  const re = /(`+)(.+?)\1|\*\*(.+?)\*\*|__(.+?)__|~~(.+?)~~|\[!\[([^\]]*)\]\([^)]*\)\]\(\s*<?([^)\s>]+)>?\s*\)|!\[[^\]]*\]\([^)]*\)|\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)|\[([^\]]+)\]<(https?:\/\/[^>\s]+)>\)?|<(https?:\/\/[^>\s]+)>|(https?:\/\/[^\s<>()]*[^\s<>().,!?:;'"])|\*([^*\s](?:[^*]*[^*\s])?)\*|(?<![\w])_([^_\s](?:[^_]*[^_\s])?)_(?![\w])/g;
  const link = (url, text) => (/^https:\/\//i.test(url) ? h('a', { href: url }, text || url) : text || url);
  let at = 0;
  for (const m of s.matchAll(re)) {
    if (m.index > at) out.push(s.slice(at, m.index));
    at = m.index + m[0].length;
    if (m[2] != null) out.push(h('code', {}, m[2]));
    else if (m[3] != null || m[4] != null) out.push(h('b', {}, inline(m[3] ?? m[4])));
    else if (m[5] != null) out.push(h('s', {}, inline(m[5])));
    else if (m[7] != null) out.push(/^https:\/\//i.test(m[7]) ? h('a', { href: m[7], class: 'badge' }, m[6] || m[7]) : m[6]);
    else if (m[9] != null) out.push(link(m[9], m[8] ? inline(m[8]) : null));
    else if (m[11] != null) out.push(link(m[11], m[10]));
    else if (m[12] != null) out.push(link(m[12]));
    else if (m[13] != null) out.push(link(m[13]));
    else if (m[14] != null || m[15] != null) out.push(h('i', {}, inline(m[14] ?? m[15])));
    // A picture: left out.
  }
  if (at < s.length) out.push(s.slice(at));
  return out;
}

// ---- Installed ----

function notFound(s) {
  return h('div', { class: 'alert' },
    h('b', {}, t('gameNotFound')),
    dim(t('lookedIn', { path: s.gamePath })),
    h('div', {}, t('notFoundSteam')),
    // Every Steam library is searched; a game elsewhere needs its folder chosen.
    h('div', {}, t('notFoundElsewhere')),
    h('ol', { class: 'steps' }, [1, 2, 3].map((n) => h('li', {}, t('chooseStep' + n)))),
    dim(t('notFoundWhere')),
    S.notGameFolder && h('div', { class: 'bad' }, t('notGameFolder', { path: S.notGameFolder })),
    s.localBuild && h('div', {class:'row'}, localControls(s)),
    h('div', { class: 'row' },
      btn(t('checkAgain'), refresh, 'pri', true),
      btn(t('chooseGameFolder'), chooseGameFolder, '', true),
      h('a', { class: 'btn', href: 'steam://nav/games/details/977950' }, t('openInSteam'))));
}

// The system's folder dialog; the backend saves a folder with the game in it, and detection tries it first.
async function chooseGameFolder() {
  const r = await request('chooseGameFolder', { prompt: t('chooseGameFolderPrompt') });
  if (!r.ok) S.notice = r.error;
  else if (r.data) {
    S.notGameFolder = r.data.found ? null : r.data.path;
    if (r.data.found) return refresh();
  }
  render();
}

// UMM can report several runtime exceptions after a successful load. Keep
// each distinct message, but count the mod once and offer one action.
function loadProblems() {
  const id = (name) => name?.trim().toLowerCase().replace(/[\s_-]/g, '');
  const installed = S.installed?.on ?? [];
  const off = [...(S.installed?.off ?? []), ...installed.filter((m) => m.offInGame)];
  const hidden = new Set(off.flatMap((m) => [m.name, m.slug, m.key]).filter(Boolean).map(id));
  const groups = new Map();
  for (const { mod, message } of S.failed?.problems ?? []) {
    const key = id(mod) || null;
    if (key && hidden.has(key)) continue;
    if (!groups.has(key)) {
      const match = key && installed.find((m) => id(m.name) === key || id(m.slug) === key);
      groups.set(key, { mod, ref: match?.ref ?? mod, messages: new Set() });
    }
    groups.get(key).messages.add(message);
  }
  for (const { messages } of groups.values()) {
    if ([...messages].some((m) => /Exception\b/.test(m))) {
      for (const m of messages) {
        if (/An exception has been thrown; see below\.?$/i.test(m)) messages.delete(m);
      }
    }
  }
  return [...groups.values()];
}

const problemTitle = (groups) => groups.some((g) => !g.mod)
  ? t('launchErrors') : tn('failedTitle', groups.length);

// An Installed row that is its mod's on/off switch, or while picking several
// its checkbox: a click anywhere but on its buttons, links and card-opening
// name, or Space/Enter on the row, flips it. The mark only shows the state.
// An installed mod's row: a click opens its card and its dot switches it. A picking row ticks itself.
function flipRow(role, key, isOn, name, flip, ...children) {
  const sw = role === 'switch';
  const turning = sw && S.flips.has(key);
  // While the game runs the change only joins the queue, so the switch stays; unless Celestine switches the mod live.
  const live = () => S.installed?.on.some((m) => m.live && modKey(m) === key);
  if (turning && (!S.state?.gameRunning || live())) isOn = S.flips.get(key);
  const locked = () => (busy() && !flipping()) || (sw && !isOn && mineByKey(key)?.awcBlocked);
  const go = () => { if (!locked() && !turning) flip(); };
  const state = { 'aria-checked': String(isOn), 'aria-label': name, 'aria-disabled': locked() && 'true', 'aria-busy': turning && 'true' };
  const act = sw ? () => openMine(key) : go;
  return h('div', {
    class: rowClass(key),
    'data-key': key,
    tabindex: 0,
    // A switch row is a list item named for its mod, with its switch and buttons inside: no control in a control.
    ...(sw ? { role: 'listitem', 'aria-label': name } : { role, ...state }),
    onclick: (ev) => { if (!ev.target.closest('button, a, select')) act(); },
    onkeydown: (ev) => {
      if (ev.target !== ev.currentTarget || (ev.key !== ' ' && ev.key !== 'Enter')) return;
      ev.preventDefault();
      act();
    },
  }, sw
    ? h('button', { class: 'dot' + (isOn ? ' on' : ''), role: 'switch', ...state, title: t(isOn ? 'turnOff' : 'turnOn', { name }), onclick: go })
    : h('span', { class: 'tick', 'aria-hidden': 'true' }), children);
}

const switchRow = (...args) => flipRow('switch', ...args);

// A row's key: a ref is one row's own (an unrecorded copy's is its path), so
// two rows of one slug never share a spinner, a Remove or a pick.
const modKey = (m) => m.key ?? m.ref ?? m.slug ?? m.name;

function archiveLabel(m) {
  if (!m.key) return '';
  const copies = S.installed.off.filter(other => other.name === m.name).map(other => other.key).sort();
  return copies.length > 1 ? ' · ' + t('archiveCopy', { n: copies.indexOf(m.key) + 1 }) : '';
}

function pickRow({ mod, key, name, isOn }) {
  return flipRow('checkbox', key, S.picked.has(key), name, () => {
    if (!S.picked.delete(key)) S.picked.add(key);
    render();
  },
  h('div', { class: 'grow ell' }, h('b', {}, name), ' ',
    h('span', { class: 'dim' }, mod.latest ? `${mod.version ?? '?'} → ${mod.latest}` : mod.version, archiveLabel(mod))),
  !isOn && h('span', { class: 'dim' }, t('offTag')));
}

async function openInstalled(kind) {
  const r = await request('openPath', { kind });
  if (!r.ok) { S.notice = r.error; render(); }
}

function moveDestinations() {
  const v = S.gameVersions;
  if (!v?.supported || S.state?.awc || !v.profiles?.[editorId(v)]) return [];
  return [{ id: v.steamId, label: 'Steam · ' + v.steam, branch: v.branch }, ...v.instances]
    .filter(b => b.id !== editorId(v) && v.profiles[b.id] && !/^awc/i.test(b.branch ?? b.follows ?? ''));
}

function chooseMove(picked, destinations) {
  const v = S.gameVersions, build = editorId(v);
  let target = destinations[0].id;
  ask({
    text: t('moveTarget'),
    hint: t('moveHint', { names: picked.map(x => x.name + archiveLabel(x.mod)).join(', ') }),
    field: () => h('select', { class: 'build', 'aria-label': t('moveTarget'), onchange: ev => { target = ev.target.value; } },
      destinations.map(b => h('option', { value: b.id, selected: b.id === target },
        b.label + ' · ' + v.profiles[b.id].active + ' · ' + loaderShort(v.previews[b.id].loader)))),
    ok: t('moveMods'),
    onOk: () => runJob('modMove', {
      build, target, profile: v.profiles[build].active, destinationProfile: v.profiles[target].active,
      refs: picked.filter(x => !x.mod.key).map(x => x.mod.ref),
      archives: picked.filter(x => x.mod.key).map(x => x.mod.key),
    }, 'modMove'),
  });
}

// What can be done to the picked ones of [items], each button only with the mods it applies to.
function pickBar(items) {
  const destinations = moveDestinations();
  const picked = items.filter((x) => S.picked.has(x.key));
  const off = picked.filter((x) => !x.isOn && !x.mod.awcBlocked);
  const on = picked.filter((x) => x.isOn);
  const action = (text, list, run, cls = '') => {
    const b = btn(text, run, `small ${cls}`);
    b.disabled ||= list.length === 0;
    return b;
  };
  const each = (list, step) => () => runEach(list.map((x) => [...step(x.mod), x.key]));
  const ups = on.filter((x) => x.mod.latest);
  const all = picked.length === items.length;
  const remove = () => ask({
    text: picked.length === 1 ? t('removeAsk', { name: picked[0].name }) : t('removeMany', { n: picked.length }),
    hint: `${picked.map((x) => x.name).join(', ')}. ${t(off.length ? 'removeManyOff' : 'removeManyHint')}`,
    // Turned-off ones go for good: only then is it asked as what can't be undone.
    ok: t(off.length ? 'deletePermanently' : 'remove'),
    danger: off.length > 0,
    onOk: each(picked, (m) => (m.key ? ['modDelete', { key: m.key }] : ['modRemove', { name: m.ref }])),
  });
  return h('div', { class: 'labelrow picking' },
    label(t('nSelected', { n: picked.length })),
    btn(t(all ? 'selectNone' : 'selectAll'), () => { S.picked = new Set(all ? [] : items.map((x) => x.key)); render(); }, 'small', true),
    action(t('turnOnPicked'), off, each(off, (m) => ['modOn', m.key ? { key: m.key } : { name: m.ref }])),
    action(t('turnOffPicked'), on, each(on, (m) => ['modOff', { name: m.ref }])),
    action(t('update'), ups, each(ups, (m) => ['modUpgrade', { slugs: [m.slug] }])),
    destinations.length > 0 && action(t('moveMods'), picked, () => chooseMove(picked, destinations)),
    action(t('remove'), picked, remove),
    btn(t('done'), () => { S.picked = null; render(); }, 'small', true));
}

function statusLine() {
  const s = S.state ?? editorPreview();
  if (!s) return [];
  const on = S.installed?.on ?? [];
  const ups = on.filter((m) => m.latest).length;
  // One span: the footer's flex gap would split the link from its text.
  return [h('span', {},
    loaderShort(s.loader), ' · ',
    nInstalled(), ' · ',
    // Updates waiting: a way to them, Installed sorted with them first.
    ups > 0 ? h('button', { class: 'btn link acc', onclick: () => { save('installedSort', installedSort = 'updates'); openTab('installed'); } }, tn('nUpdates', ups))
      : tn('nUpdates', ups))];
}

function drawInstalled() {
  const el = $('#installed');
  const s = S.state;
  // Do not act on the card scan before the backend validates the target.
  el.inert = !s && !S.stateError && !!S.installed;
  if (!s && S.stateError) return fill(el, h('div', {class:'alert'}, S.stateError));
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
  const ups = on.filter((m) => m.latest).length;
  const items = [...on, ...off]
    .filter((m) => fitFilters.installed === 'all' || matchesFit(fitFilters.installed, installedAdvice(m)))
    .map((mod) => ({ mod, key: modKey(mod), name: mod.name, isOn: !mod.key && !mod.offInGame }))
    .sort(sorted(INSTALLED_SORTS, installedSort, installedRev));
  const focused = el.contains(document.activeElement) && document.activeElement.dataset.key;

  patch(el,
    // A mod's own error text is English and technical: a sentence first, the text itself folded under it.
    problems.length > 0 && h('div', { class: 'alert' },
      h('div', { class: 'row' },
        h('b', { class: 'grow' }, problemTitle(problems)),
        !S.editorBuild && btn(t('openLog'), () => openInstalled('log'), 'small', true)),
      problems.map((p) => h('div', { class: 'row' },
        h('div', { class: 'grow' },
          p.mod && h('b', {}, p.mod),
          p.mod
            ? [h('div', {}, t('modFailed')), fold('fail:' + p.mod, t('details'), [...p.messages].map((m) => dim(m, 'small pre')))]
            : [...p.messages].map((m) => dim(m, 'pre'))),
        p.mod && slot('fail:' + p.mod, btn(t('turnOff', { name: p.mod }), () => runJob('modOff', { name: p.ref }, 'fail:' + p.mod)))))),

    S.picked ? pickBar(items) : h('div', { class: 'labelrow' },
      label(t('installedCount', { n: items.length })),
      fitSelect('installed'),
      h('select', {
        class: 'build',
        'data-key': 'sort',
        'aria-label': t('sortBy'),
        onchange: (ev) => { save('installedSort', installedSort = ev.target.value); render(); },
      }, [['name', t('sortName')], ['updates', t('sortUpdates')], ['on', t('sortOn')]]
        .map(([value, text]) => h('option', { value, selected: value === installedSort }, text))),
      sortDir(installedSort, installedRev, () => { save('installedRev', (installedRev = !installedRev) ? 'on' : 'off'); render(); }),
      items.length > 0 && btn(t('select'), () => { S.picked = new Set(); S.card = S.mine = null; render(); }, 'small'),
      ups > 0 && slot('*', btn(t('updateAll'), updateAll, 'pri small')),
      // The folders are seldom needed: out of the way, in a menu.
      moreMenu('installed', btn(t('openMods'), () => openInstalled('mods'), '', true),
        !S.editorBuild && btn(t('openLog'), () => openInstalled('log'), '', true))),
    h('div', { class: 'list', role: 'list', 'aria-label': t('tabInstalled') },
      // Archived rows have a key; one Celestine's menu turned off is still an installed mod.
      items.map((x) => (S.picked ? pickRow(x) : x.mod.key ? offRow(x.mod) : onRow(x.mod))),
      items.length === 0 && on.length + off.length > 0 && dim(t('noMatch'))),
    // Nothing installed: where to get some.
    on.length + off.length === 0 && h('div', { class: 'box empty' },
      h('div', {}, t('noMods')), dim(t('noModsHint')),
      h('div', {}, btn(t('browseMods'), () => openTab('browse'), 'pri', true))),

    // Waiting for the game to close; each one, or all, can be taken back.
    S.queue.length > 0 && [
      h('div', { class: 'labelrow' },
        label(t('queued', { n: S.queue.length })),
        S.state && !S.state.gameRunning &&
          slot('apply', btn(t('applyQueued'), () => runJob('pendingApply', { restart: false }, 'apply'), 'small')),
        slot('pq', btn(t('cancelAll'), () => runJob('pendingCancel', {}, 'pq'), 'small'))),
      h('div', { class: 'list' }, S.queue.map((o, i) => h('div', { class: 'row' },
        h('span', { class: 'grow dim' }, queuedText(o, off)),
        slot('pq', btn(t('cancel'), () => runJob('pendingCancel', { n: i + 1 }, 'pq'), 'small'))))),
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
  // The row or menu being used from the keyboard may have moved.
  if (focused) [...el.querySelectorAll('[data-key]')].find((x) => x.dataset.key === focused)?.focus({ preventScroll: true });
}

// The catalog's entry for installed mod [m], if it lists it.
const entryOf = (m) => m.slug && S.catalog?.entries.find((e) => e.slug === m.slug.toLowerCase());

const installedAdvice = (m, e = entryOf(m)) =>
  m.advice ?? (e && e.version && e.version === m.version ? e.advice : null);

const turningText = (key) => S.flips.has(key)
  && h('span', { class: 'dim turning' }, ' · ', t(S.flips.get(key) ? 'turningOn' : 'turningOff'));

// The row's switch turns it on and off; Remove is the one button, named for the mod.
const modActions = (name, remove) => named(btn(t('remove'), remove), t('removeNamed', { name }));

// Removing from Mods/ goes into the undo history; deleting a turned-off mod's archive entry doesn't. The first is
// asked plainly, the second as what can't be undone, starting on Cancel.
const removeAsk = (name, forGood, onOk) => ask(forGood
  ? { text: t('removeAsk', { name }), hint: t('deleteHint'), ok: t('deletePermanently'), danger: true, onOk }
  : { text: t('removeAsk', { name }), hint: t('removeHint'), ok: t('remove'), onOk });

// A turned-off mod: its archive entry, which Remove deletes for good.
function offRow(a) {
  const remove = () => removeAsk(a.name, true, () => runJob('modDelete', { key: a.key }, a.key));
  return switchRow(a.key, false, a.name, () => turn('modOn', { key: a.key }, a.key),
    h('div', { class: 'grow ell' }, h('b', {}, a.name), ' ', h('span', { class: 'dim' }, a.version, archiveLabel(a)), turningText(a.key), a.awcBlocked && h('div',{class:'bad small'},t('awcBlocked'))),
    slot(a.key, modActions(a.name, remove)));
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
    case 'restore': return t('turnOn', { name: [...off, ...S.installed.on].find((a) => (a.key ?? a.ref) === names[0])?.name ?? list });
  }
  return [o.command, ...o.args].join(' ');
}

// An installed mod; switched off in Celestine's menu, it stays in Mods/ and Turn on clears that.
function onRow(m) {
  const key = modKey(m);
  const ref = { name: m.ref }; // what the backend matches; m.name is for display
  const remove = () => removeAsk(m.name, false, () => runJob('modRemove', ref, key));
  return switchRow(key, !m.offInGame, m.name, () => turn(m.offInGame ? 'modOn' : 'modOff', ref, key),
    h('div', { class: 'grow' },
      h('div', { class: 'ell' }, h('b', {}, m.name), ' ',
        h('span', { class: 'dim' }, m.latest ? `${m.version ?? '?'} → ${m.latest}` : m.version), ' ', checkMark(m.advice), turningText(key)),
      m.awcBlocked && h('div',{class:'bad small'},t('awcBlocked')),
      // With Update beside it, the way out is that update; else it may say to wait for one.
      adviceWarns(m.advice) && h('div', { class: adviceClass(m.advice) + ' small' },
        m.latest && m.advice.kind !== 'misfit' ? t('compatOutdated', { version: m.latest }) : adviceText(m.advice))),
    slot(key,
      m.latest && named(btn(t('update'), () => runJob('modUpgrade', { slugs: [m.slug] }, key)), t('updateNamed', { name: m.name })),
      modActions(m.name, remove)));
}

// ---- An installed mod's card ----

// The installed row [key] is: a mod in Mods/, or a turned-off one's archive entry.
const mineByKey = (key) => [...(S.installed?.on ?? []), ...(S.installed?.off ?? [])].find((m) => modKey(m) === key);

// Opens [key]'s card; its releases and branches are fetched only now.
function openMine(key) {
  const m = mineByKey(key);
  if (!m) return;
  S.mine = key;
  S.pick = { version: null, branch: null, notes: 'version' };
  S.cardPanel = 'notes'; // on Installed, what changed matters more than what it is
  if (m.slug && !m.key) wantReleases(m.slug);
  render();
}

// Fetches [slug]'s GitHub releases and modlist.org branches, those it has, unless already there.
function wantReleases(slug) {
  if (!(slug in S.versions) && S.catalog?.entries.some((x) => x.slug === slug && x.releases)) loadVersions(slug);
  wantBranches(slug);
}

function mineCard(m) {
  const key = modKey(m);
  const e = entryOf(m);
  const off = !!m.key; // archived
  const isOn = !off && !m.offInGame;
  const remove = () => removeAsk(m.name, off, () => { S.mine = null; runJob(off ? 'modDelete' : 'modRemove', off ? { key: m.key } : { name: m.ref }, key); });
  const flip = () => (off ? turn('modOn', { key: m.key }, key) : turn(m.offInGame ? 'modOn' : 'modOff', { name: m.ref }, key));
  const have = { version: m.version, branch: m.branch ?? '' };
  // Picking a release or a branch offers it here: the card's own buttons are for the mod as it is.
  const apply = (k) => (k.byBranch
    ? k.branch !== have.branch
      && btn(t('followBranch', { branch: k.branch || t('stable') }), () => runJob('modFollow', { slug: m.slug, branch: k.branch || null }, key), 'pri')
    : k.ver.version !== m.version
      && btn(t('installVersion', { version: k.ver.version }), () => runJob('modInstall', { slug: m.slug, version: k.ver.tag }, key), 'pri'));
  // Not for a hand-copied second copy of a mod that is there already: picking swaps the other.
  const k = !off && m.slug && (m.recorded || !S.installed.on.some((x) => x.recorded && x.slug === m.slug)) && picks(m.slug, have);
  return cardBox(m.name,
    [h('div', {}, h('b', {}, m.name), ' ', h('span', { class: 'dim' }, m.version), ' ', checkMark(m.advice), turningText(key)),
      // Catalog metadata describes the project, but compatibility belongs to the installed release.
      e ? about({ ...e, advice: installedAdvice(m, e) }) : [
        !off && adviceWarns(m.advice) && h('div', { class: adviceClass(m.advice) }, adviceText(m.advice)),
        !off && olderButton(m.advice),
      ]],
    sidePanel(e, k, k && pickers(k, have, (x) => slot(key, apply(x)))),
    h('div', { class: 'row end' },
      btn(t('close'), closeCard, '', true),
      slot(key,
        (isOn || !m.awcBlocked) && btn(t(isOn ? 'disable' : 'enable'), flip),
        !off && m.latest && btn(t('update'), () => runJob('modUpgrade', { slugs: [m.slug] }, key), 'pri'),
        btn(t('remove'), remove))));
}

// What the open card has picked among [slug]'s releases and branches; [have] is the version and branch installed, or
// the catalog's version for a mod that isn't.
function picks(slug, have) {
  const v = S.versions[slug];
  const b = S.branches[slug];
  const p = (S.pick ??= { version: null, branch: null, notes: 'version' });
  const vs = Array.isArray(v) ? v : [];
  const bs = Array.isArray(b) && b.length > 1 ? b.filter((x) => x.version || x.name === have.branch) : [];
  const tag = p.version ?? vs.find((x) => x.version === have.version)?.tag ?? '';
  const branch = p.branch ?? have.branch ?? '';
  const ver = vs.find((x) => x.tag === tag);
  // Stable is the catalog's build: its notes are those of the first branch that isn't a beta.
  const br = bs.find((x) => x.name === branch) ?? (branch ? null : bs.find((x) => !x.beta));
  const byBranch = p.notes === 'branch' || !ver;
  return { loading: v === 'loading' || b === 'loading', vs, bs, tag, branch, ver, br, byBranch, shown: byBranch ? br : ver };
}

// The pickers for the releases and branches in [k] (picks); [have] is what is installed. Picking one shows its notes
// on the card's right, and [button] makes what goes beside them for it. While they load, an empty one keeps the place.
function pickers(k, have, button) {
  if (k.loading) {
    // Not a select: the real one must be new, or it keeps the empty one's choice.
    return h('div', { class: 'releases loading', 'aria-busy': 'true' }, h('div', { class: 'row' }, h('span', { class: 'ph sel', 'aria-hidden': 'true' })));
  }
  if (!k.vs.length && !k.bs.length) return null;
  const pick = (what, value) => { S.pick[what] = value; S.pick.notes = what; S.cardPanel = 'notes'; render(); };
  return h('div', { class: 'releases' },
    h('div', { class: 'row' },
      k.vs.length > 0 && h('label', { class: 'row' }, h('span', { class: 'dim' }, t('version')), h('select', {
        class: 'build', disabled: busy(), onchange: (ev) => pick('version', ev.target.value),
      },
      !k.ver && h('option', { value: '', selected: true, disabled: true }, have.version ?? '?'),
      k.vs.map((x) => h('option', { value: x.tag, selected: x.tag === k.tag }, x.beta ? `${x.version} (beta)` : x.version)))),
      k.bs.length > 0 && h('label', { class: 'row' }, h('span', { class: 'dim' }, t('updatesFrom')), h('select', {
        class: 'build', disabled: busy(), onchange: (ev) => pick('branch', ev.target.value),
      },
      h('option', { value: '', selected: !k.branch }, t('stable')),
      k.bs.map((x) => h('option', { value: x.name, selected: x.name === k.branch }, x.version ? `${x.name} · ${x.version}` : x.name)))),
      button?.(k)));
}

// ---- Loader ----

const loaderName = (l) => (l === 'umm' ? 'Unity Mod Manager' : loaderShort(l));

// Celestine is offered once it can be had: its files are in the game folder,
// or there is a release to download.
const hasCelestine = (s) => s.methods.includes('celestine') && (s.celestine || S.celestine);

function methodLabel(m) {
  if (m === 'ml') return 'MelonLoader';
  if (m === 'celestine') return 'Celestine';
  if (m === 'neoumm') return 'NeoUMM';
  if (m === 'native') return t('ummNativeLabel');
  return S.state?.appleSilicon ? t('ummRosettaLabel') : 'UMM';
}

const loads = { ml: 'loadsMelon', celestine: 'loadsCelestine', neoumm: 'loadsNeo', native: 'loadsUmm', rosetta: 'loadsUmm' };

// What [m] would install beyond which mods it loads: who makes it, how it runs.
const offerFacts = (s, m) => [
  t('madeBy', { who: t('copy_' + s.copies[m]) }),
  s.appleSilicon && t(m === 'rosetta' ? 'runsRosetta' : 'runsNative'),
  s.os === 'linux' && m === 'rosetta' && t('needsMono'),
].filter(Boolean).join(' · ');

// The loaders on offer, each with its button; a first install marks the one to take with a badge and the one blue
// button. Each says which mods it loads; the rest is folded away.
function offers(s, methods, action) {
  const best = action === 'install' && (s.awc ? 'native' : s.major === 2 ? 'rosetta' : hasCelestine(s) ? 'celestine' : 'ml');
  return h('div', { class: 'findings' }, methods.map((m) =>
    h('div', { class: 'box row' + (m === best ? ' best' : '') },
      h('div', { class: 'grow' },
        h('div', {}, h('b', {}, methodLabel(m)), S.loaderVersions?.[m] && h('span', { class: 'dim' }, ' ' + S.loaderVersions[m]),
          m === best && h('span', { class: 'tag' }, t('recommendedBadge'))),
        h('div', {}, t('loadsLine', { mods: t(loads[m]) })),
        fold('offer:' + m, t('details'), dim(offerFacts(s, m), 'small'))),
      btn(t(action), () => openPreview(m), m === best ? 'pri' : ''))));
}

// A Mac with Apple Silicon whose game lacks the part native loaders need (firstRun says what to do).
const needsArm64 = (s) => s.os === 'macos' && s.appleSilicon && s.major !== 2 && !s.hasArm64Slice;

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

function celestineWarning(build) {
  const version = build?.split(' ')[0];
  if (!/^[12]\./.test(version)) return null;
  return h('div', { class: 'box bad' },
    t(['1.8.0', '1.16.0', '2.9.8'].includes(version) ? 'celestineTrial' : 'celestineUnsupported', { version }));
}

function drawLoader() {
  const el = $('#loader');
  const s = S.state;
  // Once, and only here: it downloads UMM and Celestine to read their versions.
  if (!S.loaderVersions) {
    S.loaderVersions = {};
    request('loaderVersions').then((r) => { if (r.ok) { S.loaderVersions = r.data; render(); } });
  }
  const done = S.job?.op.startsWith('loader') ? S.job : S.loaderPanel;
  if (done) return fill(el, progressPanel(done));
  if (!s) return fill(el, S.stateError ? h('div', { class: 'alert' }, S.stateError) : dim(t('loading')));
  if (!s.found) return fill(el, notFound(s));
  if (S.preview) return fill(el, previewPanel(S.preview));
  // While the game needs verifying first, a clean check below it would say the opposite.
  const check = !S.editorBuild && !(s.loader === 'none' && needsArm64(s));
  fill(el, celestineWarning(s.version), s.loader !== 'none' && currentLoader(s), s.loader === 'none' && firstRun(s), check && checkup(), loaderSettings(s), gameBox(s), goodToKnow());
}

// What 7th Beat Games' modding rules ask mod tools to tell players: always there, as a footnote.
function goodToKnow() {
  return h('div', { class: 'footnote dim small' }, ['modsCanCrash', 'unofficial'].map((k) => h('p', {}, t(k))));
}

function currentLoader(s) {
  const others = s.methods.filter(m => m !== s.current && (!s.awc || m === 'native') && (m !== 'celestine' || hasCelestine(s)));
  const expanded = others.length > 0 && !!S.switchOpen;
  const name = loaderName(s.loader);
  const bad = S.doctor?.filter((x) => x.problem).length;
  const uninstall = () => ask({
    text: t('uninstallAsk', { name }),
    hint: t('uninstallHint', { name }),
    ok: t('uninstallOk', { name }),
    danger: true,
    onOk: () => runJob('loaderUninstall', {}, 'loader'),
  });
  // A click on Switch or Cancel keeps the button's width and the height of the box under it, for switchMoved.
  const from = S.switchFrom;
  S.switchFrom = null;
  const toggle = others.length > 0 && h('button', {
    class:'btn', disabled:busy(), 'aria-expanded':String(expanded),
    onclick:(e) => {
      const b = e.currentTarget;
      S.switchFrom = { button: b.offsetWidth, box: b.closest('.box').nextElementSibling?.offsetHeight };
      S.switchOpen = !expanded;
      render();
    },
  }, t(expanded ? 'cancel' : 'switchTo'));
  const below = expanded ? offers(s, others, 'choose') :
    h('div', { class: 'box kv' }, [
      [t('loads'), t(loads[s.current])],
      s.loaderCopy && [t('loaderCopy'), t('copy_' + s.loaderCopy)],
      // The game runs natively only with its arm64 slice.
      s.appleSilicon && s.loaderCopy && ['Apple Silicon', t(s.hasArm64Slice ? 'runsNative' : 'runsRosetta')],
    ].filter(Boolean).map(([k, v]) => [h('span', { class: 'dim' }, k), h('span', {}, v)]));
  if (from && toggle) queueMicrotask(() => switchMoved(toggle, below, from));
  return [
    label(t('currentLoader')),
    h('div', { class: 'box row' },
      h('div', { class: 'grow' },
        h('span', { class: 'big' }, [name, s.loaderVersion].filter(Boolean).join(' ')), ' ',
        s.current && S.doctor && (bad > 0
          ? h('span', { class: 'bad' }, '· ' + tn('nProblems', bad))
          : h('span', { class: 'ok' }, '· ' + t('operational')))),
      s.current && (!s.awc || s.current === "native") && S.newer && btn(t('updateTo', { v: S.newer }), updateLoader, 'pri'),
      toggle,
      s.current && (!s.awc || s.current === 'native') && btn(t('reinstall'), () => openPreview(s.current)),
      s.current && btn(t('uninstall'), uninstall)),
    below,
  ];
}

// After Switch or Cancel: the box under the button grows or shrinks to its new content, which fades in, and the
// button goes from its old width to the new one as its new label fades in.
function switchMoved(button, box, from) {
  if (!button.isConnected || still()) return;
  const ms = scaled(220);
  fit(box, from.box);
  for (const el of box.children) el.animate(FADE, { duration: ms, easing: OUT });
  const w = button.offsetWidth, c = getComputedStyle(button).color;
  button.animate([{ width: `${from.button}px`, color: 'transparent' }, { width: `${w}px`, color: c }], { duration: ms, easing: OUT });
}

function localFiles(s, restore) {
  const run = () => {
    openTab('loader');
    runJob('loaderInstanceFiles', { build: s.localBuild, profile: s.localProfile, restore }, 'instanceFiles');
  };
  if (!restore) return run();
  ask({ text: t('restoreBuildAsk', { build: s.localLabel }), hint: t('restoreBuildHint'), ok: t('restoreBuild'), onOk: run });
}

function verifyButton(s, cls = '') {
  if (s?.localBuild != null) return btn(t('checkBuild'), () => localFiles(s, false), cls);
  return btn(t('verifySteam'), async () => {
    const r = await request('verifySteam');
    if (!r.ok) { S.notice = r.error; refresh(); render(); }
  }, cls);
}

// The button that deals with something the doctor found.
function remedy(x) {
  const key = 'fix:' + x.key;
  const run = () => runJob('doctorFix', { key: x.key }, key);
  if (x.key === 'docArm64' || x.key === 'docLocalArm64' || (x.key === 'docSignature' && !x.fix)) return verifyButton(S.state);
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
  if (x.key === 'docCamera') return slot(key, btn(t('setUp'), () => ask({ text: t('cameraAsk'), ok: t('setUp'), onOk: run })));
  const steam = ['docLaunch', 'docLaunchGone', 'docCameraGone'].includes(x.key);
  return slot(key, btn(t(x.key === 'docLeftovers' ? 'cleanUp' : 'fix'), steam ? () => ask({ text: t('steamRestarts'), ok: t('fix'), onOk: run }) : run));
}

// What the doctor finds that keeps the game or its mods from starting, as its text says. Home shows these one by one.
const BLOCKING = new Set(['docSteamStuck', 'docSignature', 'docCameraGone', 'docScript', 'docArm64', 'docLocalArm64', 'docLaunch', 'docLaunchGone', 'docFiles']);
const blocking = () => (S.doctor ?? []).filter((x) => x.problem && BLOCKING.has(x.key));
const STEAM_FIX = ['docLaunch', 'docLaunchGone', 'docCameraGone'];
// What remedy's plain Fix deals with: not a verify, a reinstall, Steam's restart or the camera's question.
const plainFix = (x) => x.fix && !['docArm64', 'docLocalArm64', 'docSteamStuck', 'docFiles', 'docCamera'].includes(x.key);

// Every plain fix in [list], one after another; when one restarts Steam, that is asked once first.
function fixAll(list) {
  const fixes = list.filter(plainFix);
  const go = () => runEach(fixes.map((x) => ['doctorFix', { key: x.key }, 'fix:' + x.key]));
  if (fixes.some((x) => STEAM_FIX.includes(x.key))) ask({ text: t('steamRestarts'), ok: t('fixAll'), onOk: go });
  else go();
}

// Everything the doctor found, by how much it matters: what stops the game or mods, other problems, harmless leftovers.
function checkup() {
  const all = S.doctor ?? [];
  const groups = [
    ['blockingGroup', 'bad', all.filter((x) => x.problem && BLOCKING.has(x.key))],
    ['otherGroup', 'warn', all.filter((x) => x.problem && !BLOCKING.has(x.key))],
    ['harmlessGroup', 'dim', all.filter((x) => !x.problem)],
  ].filter(([, , list]) => list.length > 0);
  const fixes = all.filter(plainFix);
  return [
    h('div', { class: 'labelrow' },
      label(t('checkup')),
      S.checkedAt && !S.checking && dim(t('checkedAt', { time: S.checkedAt })),
      fixes.length > 1 && slot('fixAll', btn(t('fixAll'), () => fixAll(all), 'pri')),
      h('button', { class: 'btn', onclick: runDoctor, disabled: !!S.checking || busy() }, t(S.checking ? 'checking' : 'runCheck'))),
    !S.doctor
      ? h('div', { class: 'box dim' }, t(S.looked && !S.checking ? 'checkupFailed' : 'checking'))
      : S.doctor.length === 0
      ? h('div', { class: 'box dim' }, t('checkupClean'))
      : groups.map(([title, cls, list]) => [
        h('h3', { class: 'group ' + cls }, t(title)),
        h('div', { class: 'findings' }, list.map((x) =>
          h('div', { class: 'box row' }, h('span', { class: 'grow' }, t(x.key, x.args)), remedy(x))))]),
  ];
}

// Celestine's settings that are the client's to set (LoaderSettings in core/). Saved at once, also while ADOFAI runs.
function loaderSettings(s) {
  const now = s.loaderSettings;
  if (!now) return null;
  const set = (key, value) => request('setLoaderSetting', { key, value }).then((r) => {
    if (r.ok) S.state = { ...S.state, loaderSettings: r.data };
    else S.notice = r.error;
    render();
  });
  const toggle = (key, name, note) => h('div', {
    class: 'row', role: 'switch', tabindex: 0, 'aria-label': t(name), 'aria-checked': String(now[key]),
    onclick: () => set(key, !now[key]),
    onkeydown: (ev) => {
      if (ev.key !== ' ' && ev.key !== 'Enter') return;
      ev.preventDefault();
      set(key, !now[key]);
    },
  }, h('span', { class: 'dot' + (now[key] ? ' on' : '') }),
    h('div', { class: 'grow' }, t(name), dim(t(note))));
  return [
    label(t('loaderSettings')),
    h('div', { class: 'list' },
      toggle('openOnStart', 'openOnStart', 'openOnStartNote'),
      toggle('loadingScreen', 'loadingScreen', 'loadingScreenNote'),
      toggle('detailedLoading', 'detailedLoading', 'detailedLoadingNote')),
  ];
}

function firstRun(s) {
  if (needsArm64(s)) {
    if (s.major === 1 || S.editorBuild) return h('div', { class: 'box' }, t('intelBuild'));
    if (s.localBuild != null) return h('div', { class: 'box' }, t('localArm64'));
    return h('div', { class: 'alert' },
      h('b', {}, t('verifyTitle')),
      h('div', { class: 'pre' }, t('verifyText')),
      h('div', { class: 'row' },
        verifyButton(s, 'pri'),
        btn(t('checkAgain'), refresh, '', true)));
  }
  // UMM is rosetta on v2, Intel and Linux, native otherwise.
  const methods = s.awc ? s.methods : s.major === 2
    ? ['rosetta', ...(hasCelestine(s) ? ['celestine'] : [])]
    : [hasCelestine(s) && 'celestine', 'ml', 'neoumm', s.appleSilicon ? 'native' : 'rosetta'].filter(Boolean);
  const text = s.major === 2 && !hasCelestine(s)
    ? t('confirmV2', { v: s.version ?? '?' })
    : [s.version ? t('detected', { v: s.version }) : t('notDetected'), t('chooseLoader')].join(' ');
  return [
    label(t('installLoader')),
    h('div', { class: 'box pre' }, text),
    offers(s, methods, 'install'),
  ];
}

// The button says so for a moment.
function copyPath(path) {
  // Through a field: a page from a file may not be allowed the clipboard itself.
  const field = h('textarea', {}, path);
  document.body.append(field);
  field.select();
  const ok = document.execCommand('copy');
  field.remove();
  if (!ok) navigator.clipboard?.writeText(path);
  clearTimeout(S.copied);
  S.copied = setTimeout(() => { S.copied = 0; render(); }, 1500);
  render();
}

function localControls(s) {
  if (!s.localBuild || !s.localProfile) return null;
  const locked = busy() || s.gameRunning || s.pendingCount > 0;
  return [h('button', { class: 'btn small', disabled: locked, onclick: () => localFiles(s, false) }, t('checkBuild')),
    h('button', { class: 'btn small', disabled: locked, onclick: () => localFiles(s, true) }, t('restoreBuild'))];
}

function gameBox(s) {
  const local = S.editorBuild
    ? S.gameVersions?.instances?.find(b => b.id === S.editorBuild && (!b.branch || b.branch === 'public'))?.id
    : s.localBuild;
  const unity = { 2: 'Unity 2022', 3: 'Unity 6' }[s.major];
  const version = s.version ? `ADOFAI ${s.version}` : s.major ? `ADOFAI v${s.major}` : t('unknown');
  return [
    label(t('game')),
    h('div', {class:'box game-info'},
      h('div', {class:'row'},
        h('span', {class:'grow'}, version, h('span', {class:'dim'}, ' · ' + [unity, nInstalled()].filter(Boolean).join(' · '))),
        local && !s.awc && btn(t('changeVersion'), () => { pickVersion('change:' + local); openTab('adofai'); }, 'small')),
      inputSetup(s, true),
      h('details', {class:'section', open:S.filesOpen, ontoggle:e => { S.filesOpen = e.target.open; }},
        h('summary', {}, t('gameFiles')),
        h('div', {class:'row'},
          h('span', {class:'grow ell', title:s.gamePath}, s.gamePath),
          btn(t('openFolder'), () => openPath(s.gamePath), 'small', true),
          btn(t(S.copied ? 'copied' : 'copyPath'), () => copyPath(s.gamePath), 'small', true),
          localControls(s)))),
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
    S.installing = p.method; // for the panel that says it's done
    const args = { method: p.method };
    if (mc) args.moveMods = p.move;
    runJob(p.re ? 'loaderReinstall' : 'loaderInstall', args, 'loader');
  };
  // What it means for the player first, and how to go back; the steps themselves (paths, launch options) folded.
  return [
    label(title),
    h('div', { class: 'box' },
      h('div', {}, t('previewSummary')),
      dim(t('previewUndo')),
      p.plan.warnings.map((w) => h('div', { class: 'bad' }, plain(w))),
      mc && [
        h('div', {}, tn('moveFound', mc.names.length, { from: mc.from }), ' ', h('span', { class: 'dim' }, mc.names.join(', '))),
        h('div', { class: 'row' },
          btn(t('moveTo', { to: mc.to }), choose(true), p.move ? 'on' : ''),
          btn(t('keepIn', { from: mc.from }), choose(false), p.move ? '' : 'on')),
      ],
      fold('steps', t('previewSteps'), h('ol', { class: 'steps' }, p.plan.steps.map((step) => h('li', {}, plain(step)))))),
    h('div', { class: 'row end' }, cancel, btn(title, confirm, 'pri')),
  ];
}

function progressPanel(j) {
  const status = j.code == null ? t('running') : j.code === 0 ? t('finished') : t('failed');
  // A loader just installed: that in one line, and the next step, mods. The log is folded once it has done its job.
  const ready = j.code === 0 && ['loaderInstall', 'loaderReinstall'].includes(j.op) && S.installing;
  const log = h('div', { class: 'log' }, j.lines.map((l) => h('div', { class: 'l-' + l.level }, lineText(l))));
  const panel = h('div', { class: 'box' },
    h('div', { class: 'row' },
      h('b', { class: j.code == null ? '' : j.code === 0 ? 'ok' : 'bad' }, ready ? t('loaderReady', { name: methodLabel(ready) }) : status),
      j.code == null && h('span', { class: 'dim grow ell' }, plain(j.subtitle))),
    j.progress && j.code == null && h('div', { class: 'prog' }, meter(j.progress.fraction), h('span', { class: 'dim' }, plain(j.progress.label))),
    j.code === 0 ? fold('log', t('showLog'), log) : log);
  // Keep the newest line in view once the panel is on the page.
  setTimeout(() => { log.scrollTop = log.scrollHeight; });
  const done = () => {
    if (S.job === j) S.job = null;
    S.loaderPanel = null;
  };
  return [
    label(t('op_' + j.op)),
    panel,
    h('div', { class: 'row end' },
      j.op === 'gameVersion' && !j.local && j.code == null && btn(t('versionStop'), () => request('gameVersionStop'), '', true),
      h('button', { class: ready ? 'btn' : 'btn pri', disabled: j.code == null, onclick: () => { done(); render(); } }, t('done')),
      ready && h('button', { class: 'btn pri', onclick: () => { done(); openTab('browse'); } }, t('browseMods'))),
  ];
}

// ---- ADOFAI ----

// The game's versions, as a launcher lists them: Steam's branches (a password-protected one only when this Steam
// account has it already) and older public releases, which Celestine Client downloads with the player's own account.
function loadGameVersions() {
  S.gameVersions = 'loading';
  request('gameVersions').then((r) => {
    S.gameVersions = r.ok ? r.data : { error: r.error, branches: [] };
    render();
  });
}

// What the game folder has now, as a choice: the older release swapped in, else Steam's branch.
const versionNow = (v) => (v.olderId ? 'release:' + v.olderId : 'branch:' + (v.branch ?? 'public'));
const branchName = (b) => (b.name === 'public' ? t('versionLatest', { build: b.build ?? '' })
  : [b.name, b.description].filter(Boolean).join(' · ') + (b.build ? ` (${b.build})` : ''));

function pickVersion(choice) {
  S.versionSel = S.versionPick = choice;
  render();
}

function drawAdofai() {
  const el = $('#adofai');
  const s = S.state;
  if (S.job?.op.startsWith('gameVersion')) return fill(el, progressPanel(S.job));
  if (!s) return fill(el, S.stateError ? h('div', { class: 'alert' }, S.stateError) : dim(t('loading')));
  if (!s.found) return fill(el, notFound(s));
  if (S.gameVersions == null) loadGameVersions();
  const v = S.gameVersions;
  if (!v || v === 'loading') return fill(el, label(t('gameVersion')), h('div', { class: 'box' }, dim(t('loading'))));
  if (S.versionPick) return fill(el, versionPanel(s, v, S.versionPick));
  fill(el, versionChooser(s, v));
}

// The icons an instance can wear: the app's own four, then icons/instances/. Each instance keeps its pick here.
const INSTANCE_ICONS = ['blue', 'light', 'dark', 'mono', 'fire', 'ice', 'planets', 'tiles', 'heart', 'star', 'note', 'clock', 'trophy', 'bolt', 'flask', 'crown'];
const iconSrc = (name) => (INSTANCE_ICONS.indexOf(name) < 4 ? `icons/${name}.png` : `icons/instances/${name}.svg`);
const iconName = (name) => t('icon' + name[0].toUpperCase() + name.slice(1));
const instanceIcons = () => { try { return JSON.parse(saved('instanceIcons')) ?? {}; } catch { return {}; } };

function iconPicker(key, current) {
  return h('div', { class: 'icon-picker', role: 'listbox', 'aria-label': t('changeIcon') },
    INSTANCE_ICONS.map((n) => h('button', {
      class: 'icon-choice' + (n === current ? ' on' : ''), role: 'option', 'aria-selected': String(n === current), title: iconName(n),
      onclick: () => { save('instanceIcons', JSON.stringify({ ...instanceIcons(), [key]: n })); S.iconPick = null; render(); },
    }, h('img', { src: iconSrc(n), alt: iconName(n) }))));
}

function availableVersions(v, change = false) {
  const local = new Map((v.instances ?? []).map((b) => [b.id, b]));
  if (v.olderId && !local.has(v.olderId)) local.set(v.olderId, { id: v.olderId, label: v.older });
  // A build already here, by id or by version (2.9.8 r136 is both a release and older-2.9.8's build), isn't offered.
  const labels = new Set([...local.values()].map((b) => b.label));
  if (v.steam && (v.branch ?? 'public') === 'public') labels.add(v.steam);
  const fresh = (b) => {
    if (local.has(b.id) || labels.has(b.label) || b.id === v.steamId || (change && v.retainedProfiles?.includes(b.id))) return false;
    labels.add(b.label);
    return true;
  };
  // Each public branch's build on top, then the long list of releases; the first is preselected and the button reads Add.
  const choices = [
    ...(v.branchBuilds ?? []).filter(fresh).map((b) => ['release:' + b.id,
      b.branch === 'public' ? t('versionLatest', { build: b.label }) : t('versionBranchBuild', { branch: b.branch, build: b.label })]),
    ...(v.builds ?? []).filter(fresh).map((b) => ['release:' + b.id, t('versionRelease', { build: b.label })]),
  ];
  return {local, choices};
}

function changeVersionPanel(s, v, source, cancel) {
  const {local, choices} = availableVersions(v, true);
  const from = local.get(source);
  if (!from || from.branch && from.branch !== 'public' || !choices.length) return [dim(t('noVersions')), cancel];
  const choice = choices.find(([key]) => key === S.versionSel) ?? choices[0];
  const target = choice[0].slice('release:'.length);
  const build = [...(v.branchBuilds ?? []), ...(v.builds ?? [])].find(b => b.id === target).label;
  const go = () => ask({text:t('changeVersionAsk',{from:from.label, to:build}), hint:t('changeVersionHint'), ok:t('changeVersion'),
    onOk:()=>runJob('gameVersion',{build:target,replaces:source},'gameVersion')});
  return [
    label(t('changeVersion') + ' · ADOFAI ' + from.label),
    h('div',{class:'box'}, h('select',{class:'build grow','aria-label':t('gameVersion'),style:'width:100%',
      onchange:e=>{S.versionSel=e.target.value;render();}},
      choices.map(([value,text])=>h('option',{value,selected:value===choice[0]},text)))),
    celestineWarning(build),
    h('div',{class:'row end'},cancel,h('button',{class:'btn pri',disabled:busy() || s.gameRunning || s.pendingCount>0,onclick:go},t('changeVersion'))),
  ];
}

function versionChooser(s, v) {
  const now = versionNow(v);
  const {local, choices} = availableVersions(v);
  const sel = choices.some(([id]) => id === S.versionSel) ? S.versionSel : choices[0]?.[0];
  const otherBranch = v.branches.find((b) => b.name !== (v.branch ?? 'public'));
  const locked = busy() || s.gameRunning || s.pendingCount > 0;
  // The banner at the top says why they can't be pressed (drawBanner).
  const why = s.gameRunning || s.pendingCount > 0 ? 'banner-text' : null;
  const instance = (id, name, build, action, steam = false, info = {}) => {
    const active = id === now;
    const profile = v.profiles?.[build]?.active;
    const preview = v.previews?.[build];
    const branch = steam ? v.branch : info.branch ?? info.follows;
    // AWC branches start on the trophy; a picked icon wins.
    const key = steam ? 'steam' : build;
    const icon = instanceIcons()[key] ?? (/^awc/i.test(branch ?? '') ? 'trophy' : steam ? 'blue' : 'light');
    const played = v.playtime?.instances[key];
    const time = played && hours(played.seconds);
    const update = info.update && (v.branchBuilds?.find((b) => b.id === info.update)?.label ?? info.update);
    const edit = () => editInstance(build, 'installed');
    return h('article', { class:'box' + (active?' active':'') },
      h('div',{class:'row'},
        h('button', { class: 'instance-icon', title: t('changeIcon'), 'aria-label': t('changeIcon'), 'aria-expanded': String(S.iconPick === key),
          onclick: () => { S.iconPick = S.iconPick === key ? null : key; render(); } }, h('img', { src: iconSrc(icon), alt: '' })),
        h('div',{class:'grow'},h('strong',{},name),dim(steam?'Steam · '+(v.branch??'public'):branch?t('localBranch',{branch}):t('localInstance'))),
        active && h('span',{class:'ok'},t('versionCurrent'))),
      S.iconPick === key && iconPicker(key, icon),
      h('div', {},
        preview && h('div', {}, loaderShort(preview.loader), ' · ', tn('instanceMods', preview.mods)),
        profile && h('div',{class:'dim ell', title:profile},t('profile')+' · '+profile),
        time && dim(played.last ? t('playtime', { time, when: ago(played.last) }) : time)),
      update && h('div',{class:'acc'}, t('versionUpdateAvailable',{build:update})),
      steam && v.keep && dim(t(active ? 'versionKeepHint' : 'versionKeepUseFirst')),
      (update || (steam && v.keep)) && h('div',{class:'row end'},
        update && h('button',{class:'btn small',disabled:locked,'aria-describedby':why,
          onclick:()=>runJob('gameVersion',{build:info.update,replaces:build},'gameVersion')},t('versionUpdate')),
        steam && v.keep && active && h('button',{class:'btn small',disabled:locked,
          onclick:()=>runJob('gameVersionKeep',{},'gameVersion')},t('versionKeepCopy'))),
      h('div',{class:'row actions'},
        steam && otherBranch && h('button',{class:'btn small',disabled:busy(),
          onclick:()=>pickVersion('branch:'+otherBranch.name)},t('versionChangeSteamBranch')),
        !steam && h('button', {
          class: 'btn small', disabled: locked, 'aria-describedby': why,
          onclick: () => ask({
            text: t('removeInstanceAsk', {name}),
            hint: t(active ? 'removeActiveHint' : 'removeInstanceHint'),
            danger: true, ok: t('remove'),
            onOk: () => runJob('gameVersionRemove', {build, active}, 'gameVersion'),
          }),
        }, t('remove')),
        h('div', {class:'row instance-controls'},
          !active && h('button',{class:'btn small',disabled:locked,'aria-describedby':why,onclick:action},t('useInstance')),
          // One blue button: the active instance's.
          h('button',{class:'btn small' + (active ? ' pri' : ''),disabled:busy(),onclick:edit},t('editInstance')))));
  };
  const total = hours(v.playtime?.overall ?? 0);
  const before = Object.keys(v.playtime?.instances ?? {}).length > 0 && hours(v.playtime.untracked);
  return [
    h('div', { class: 'labelrow' }, label(t('tabAdofai')),
      total && h('span', { class: 'dim' }, t('playtimeTotal', { time: total }),
        before && h('span', { title: t('playtimeBeforeTip') }, ' · ' + t('playtimeBefore', { time: before })))),
    h('div',{class:'instance-grid'},
      instance('branch:' + (v.branch ?? 'public'), 'ADOFAI ' + (v.steam ?? s.version ?? ''),v.steamId,goBack,true),
      [...local.values()].map((b) => instance('release:' + b.id, 'ADOFAI ' + b.label, b.id, () => pickVersion('release:' + b.id), false, b))),
    celestineWarning(v.older ?? s.version ?? v.steam),
    v.replaced && h('div', { class: 'box bad' }, t('versionReplaced', { build: v.replaced })),
    (choices.length > 0 || !v.supported || v.builds == null) && [label(t('addInstance')),
    h('div', { class: 'box' },
      choices.length > 0 && h('div', { class: 'row' },
        h('select', { class: 'build grow', 'aria-label': t('gameVersion'), disabled: busy(), onchange: (ev) => { S.versionSel = ev.target.value; render(); } },
          choices.map(([value, text]) => h('option', { value, selected: value === sel }, text))),
        h('button', { class: 'btn', disabled: locked, 'aria-describedby': why, onclick: () => pickVersion(sel) }, t('versionAdd'))),
      !v.supported && dim(t('versionNotHere')),
      v.supported && v.builds == null && dim(t('versionListFailed')))],
  ];
}

const goBack = () => ask({
  text: t('versionBackAsk', { steam: S.gameVersions.steam }),
  ok: t('versionBackButton', { steam: S.gameVersions.steam }),
  onOk: () => { S.versionPick = null; runJob('gameVersionBack', {}, 'gameVersion'); },
});

// What switching to [pick] takes, click by click, with its Confirm.
function versionPanel(s, v, pick) {
  const cancel = btn(t('cancel'), () => { S.versionPick = null; render(); }, '', true);
  const [kind, id] = [pick.slice(0, pick.indexOf(':')), pick.slice(pick.indexOf(':') + 1)];
  if (kind === 'change') return changeVersionPanel(s, v, id, cancel);
  if (pick === versionNow(v)) {
    S.versionPick = null;
    return versionChooser(s, v);
  }
  const running = s.gameRunning && h('div', { class: 'bad' }, t('closeGame'));
  if (kind === 'release') {
    const local = v.instances?.find((b) => b.id === id);
    const build = local?.label ?? [...(v.branchBuilds ?? []), ...(v.builds ?? [])].find((b) => b.id === id)?.label ?? id;
    const other = s.major && !build.startsWith(s.major + '.') && build.split('.')[0];
    const go = () => { S.versionPick = S.versionSel = null; runJob('gameVersion', { build: id }, 'gameVersion'); };
    return [
      label(t('versionPreviewTitle', { build })),
      celestineWarning(build),
      h('div', { class: 'box' },
        local ? dim(t('versionAbout')) : h('div', {}, t('versionNeeds')),
        h('ol', { class: 'steps' }, (local ? [3] : [1, 2, 3]).map((n) => h('li', {}, t('versionStep' + n, { build })))),
        other && h('div', { class: 'bad' }, t('versionOtherMajor', { build, other, now: s.major })),
        dim(t('versionUpdateNote', { steam: v.steam })),
        running),
      h('div', { class: 'row end' }, cancel, h('button', { class: 'btn pri', disabled: busy() || s.gameRunning, onclick: go }, t('confirm'))),
    ];
  }
  // A Steam branch: Steam switches it. An older release swapped in goes back first, so Steam updates its own files.
  const b = v.branches.find((x) => x.name === id) ?? { name: id };
  const choice = b.name === 'public' ? t('versionNoneChoice') : b.name;
  const done = btn(t('done'), () => { S.versionPick = S.versionSel = null; S.gameVersions = null; refresh(); render(); }, 'pri', true);
  const otherMajor = b.build && s.major && !b.build.startsWith(s.major + '.');
  return [
    label(t('versionBranchTitle', { branch: branchName(b) })),
    h('div', { class: 'row branch-picker' }, h('span', {}, t('steamBranchPick')),
      h('select', { class: 'build grow', 'aria-label': t('steamBranchPick'), onchange: (ev) => pickVersion('branch:' + ev.target.value) },
        v.branches.filter((x) => x.name !== (v.branch ?? 'public')).map((x) => h('option', { value: x.name, selected: x.name === b.name }, branchName(x))))),
    celestineWarning(b.build),
    v.older
      ? h('div', { class: 'box' }, h('div', {}, t('versionBackFirst', { older: v.older, steam: v.steam })), running)
      : h('div', { class: 'box' },
        h('ol', { class: 'steps' },
          h('li', {}, t('branchStep1')),
          h('li', {}, t('branchStep2')),
          h('li', {}, t('branchStep3')),
          h('li', {}, t('branchStep4', { choice })),
          h('li', {}, t('branchStep5')),
          h('li', {}, t('branchStep6'))),
        otherMajor && h('div', { class: 'bad' }, t('versionOtherMajor', { build: b.build, other: b.build.split('.')[0], now: s.major })),
        dim(t('versionBranchNote'))),
    h('div', { class: 'row end' }, cancel,
      v.older ? btn(t('versionBackButton', { steam: v.steam }), () => runJob('gameVersionBack', {}, 'gameVersion'), 'pri')
        : [btn(t('openSteam'), () => request('openSteamGame'), '', true), done]),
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

// What holds things up, at the top where it isn't cut off: the game running (with Quit game), or changes still queued
// after it closed. Installed and Home show the queue themselves.
function drawBanner() {
  const s = S.state;
  const el = $('#banner');
  const queued = S.queue.length > 0;
  const waiting = !s?.gameRunning && queued && s && !['installed', 'home'].includes(S.tab);
  el.hidden = !s?.gameRunning && !waiting;
  if (el.hidden) return;
  const apply = () => ask({
    text: t('applyConfirm'),
    ok: t('applyNow'),
    onOk: () => runJob('pendingApply', { restart: true }, 'apply'),
  });
  const quit = () => ask({ text: t('quitAsk'), hint: t('quitHint'), ok: t('quitGame'), onOk: () => runJob('quitGame', {}, 'quit') });
  patch(el, s.gameRunning
    ? [h('span', { id: 'banner-text', class: 'grow' }, t(queued ? 'gameRunning' : 'gameOpen')),
      queued && slot('apply', btn(t('applyNow'), apply, 'small')),
      slot('quit', btn(t('quitGame'), quit, 'small'))]
    : [h('span', { id: 'banner-text', class: 'grow' }, tn('queuedWaiting', S.queue.length)),
      slot('apply', btn(t('applyQueued'), () => runJob('pendingApply', { restart: false }, 'apply'), 'small')),
      slot('pq', btn(t('cancelAll'), () => runJob('pendingCancel', {}, 'pq'), 'small'))]);
}

function drawFooter() {
  drawBanner();
  fill($('#foot-left'), h('span', { class: 'ell' },
    S.catalogError ? t('catalogNotLoaded')
      : !S.catalog ? t('loadingCatalog')
        : t('catalogUpdated', { ago: ago(S.catalogAt) })));
  fill($('#foot-right'),
    S.update && [t('updateAvailable', { v: S.update }), slot('update', btn(t('update'), () => runJob('update', {}, 'update'), 'small'))],
    S.version && h('span', {}, 'v' + S.version));
}

// ---- Report ----

function openReport() {
  const pv = $('#report-preview');
  const dialog = $('#report .dialog');
  fill(pv, dim(t('loading')));
  const got = request('reportPreview').then((r) => {
    const from = dialog.offsetHeight;
    queueMicrotask(() => fit(dialog, from));
    if (!r.ok) return fill(pv, h('div', { class: 'bad' }, r.error));
    const section = (title, text) => h('details', {}, h('summary', {}, title), h('pre', {}, text));
    fill(pv,
      section(t('systemDetails'), JSON.stringify(r.data.meta, null, 2)),
      Object.entries(r.data.logs).map(([name, text]) =>
        section(`${name} · ${tn('nLines', text ? text.split('\n').length : 0)}`, text)));
  });
  // It mostly comes at once: then the dialog opens at its full height.
  Promise.race([got, new Promise((r) => setTimeout(r, 150))]).then(() => {
    S.report = { status: 'idle' };
    render();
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
  const opening = !!R && ($('#report').hidden || $('#report').inert);
  show($('#report'), !!R);
  if (!R) return;
  if (opening) $('#note').focus({ preventScroll: true });
  const dialog = $('#report .dialog');
  const from = dialog.offsetHeight;
  fillReport(R);
  fit(dialog, from);
}

function fillReport(R) {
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
  const opening = !!c && (m.hidden || m.inert);
  show(m, !!c);
  if (!c) return;
  const close = () => { S.confirm = null; render(); };
  const ok = () => { S.confirm = null; c.onOk(); };
  // In place, as the card: a redraw keeps the focus where it is.
  patch(m, h('div', {
    class: 'dialog', role: c.danger ? 'alertdialog' : 'dialog', 'aria-modal': 'true',
    'aria-labelledby': 'modal-text', 'aria-describedby': c.hint ? 'modal-hint' : null,
  },
  h('p', { id: 'modal-text' }, c.text),
  c.field?.(),
  c.hint && h('p', { id: 'modal-hint', class: 'dim' }, c.hint),
  h('div', { class: 'row end' },
    btn(t('cancel'), close, 'cancel', true),
    c.alt && btn(c.alt, () => { S.confirm = null; c.onAlt(); }),
    btn(c.ok, ok, c.danger ? 'danger' : 'pri'))));
  // What can't be undone starts on Cancel, so Return keeps things as they are.
  if (opening) m.querySelector(c.field ? '.dialog > select' : c.danger ? '.cancel' : '.pri')?.focus({ preventScroll: true });
}

// ---- Settings ----

function drawSettings() {
  $('#set-motion').value = motionMs();
  // In words first; the number for those who set it by it.
  const ms = motionMs();
  setText($('#motion-ms'), still() ? t('off') : `${t(ms <= 100 ? 'speedFast' : ms <= 200 ? 'speedNormal' : 'speedSlow')} · ${t('ms', { n: ms })}`);
  $('#float-row').hidden = effect !== 'gems' || still(); // only the crystals move
  for (const el of [$('#play-label'), $('#play-row')]) el.hidden = effect !== 'gems' || still();
}

// ---- Start ----

function start() {
  tips();
  for (const b of document.querySelectorAll('[data-tab]')) {
    b.onclick = () => openTab(b.dataset.tab);
  }
  $('#back-instances').onclick = () => {
    S.versionPick = null;
    openTab(S.editorFrom === 'home' ? 'home' : 'adofai');
  };
  $('#editing-build').onchange = (e) => {
    if (!e.target.disabled) editInstance(e.target.value, S.tab);
  };
  const showProfileForm = (mode) => {
    const form = $('#new-profile'), input = $('#profile-name');
    const rename = mode === 'rename';
    form.dataset.mode = mode;
    form.dataset.original = $('#profile').value;
    $('#profile-hint').dataset.t = mode + 'ProfileHint';
    form.querySelector('[type=submit]').dataset.t = rename ? 'renameProfile' : 'saveProfile';
    for (const el of form.querySelectorAll('[data-t]')) setText(el, t(el.dataset.t));
    form.hidden = false;
    input.value = rename ? form.dataset.original : '';
    input.setCustomValidity('');
    input.focus();
    if (rename) input.select();
  };
  $('#duplicate').onclick = () => showProfileForm('copy');
  $('#create-profile').onclick = () => showProfileForm('blank');
  $('#rename-profile').onclick = () => showProfileForm('rename');
  $('#delete-profile').onclick = deleteProfile;
  $('#profile-name').oninput = (e) => e.target.setCustomValidity('');
  $('#profile-cancel').onclick = () => { $('#new-profile').hidden=true; };
  $('#new-profile').onsubmit = (e) => {
    e.preventDefault();
    const {mode, original} = e.currentTarget.dataset;
    switchProfile($('#profile-name').value.trim(), mode !== 'rename', mode === 'blank', mode === 'rename' ? original : null);
  };
  $('#profile').onchange = (e) => {
    const name = e.target.value;
    e.target.value = S.gameVersions.profiles[editorId(S.gameVersions)].active;
    ask({text:t('profileAsk',{name}),hint:S.editorBuild ? '' : t('profileHint'),ok:t('useInstance'),onOk:()=>switchProfile(name,false)});
  };
  $('#set-lang').value = lang;
  $('#set-lang').onchange = (e) => { save('lang', lang = e.target.value); render(); };
  $('#set-theme').value = theme;
  $('#set-theme').onchange = (e) => { save('theme', e.target.value); shell('theme-' + e.target.value); };
  shell('theme-' + theme);
  for (const el of document.querySelectorAll('#set-icon input')) {
    el.checked = el.value === icon;
    el.onchange = () => { save('icon', el.value); shell('icon-' + el.value); };
  }
  shell('icon-' + icon);   // again at each start: an update brings the blue one back
  $('#set-motion').oninput = (e) => { save('animationMs', animationMs = Number(e.target.value)); render(); };
  $('#set-motion').onchange = sendSpeed;
  reduced.onchange = () => { sendSpeed(); render(); };
  $('#set-effect').value = effect;
  $('#set-effect').onchange = (e) => { save('effect', effect = e.target.value); render(); };
  $('#set-float').checked = floating;
  $('#set-float').onchange = (e) => { floating = e.target.checked; save('floating', floating ? 'on' : 'off'); };
  $('#set-play').value = onPlay;
  $('#set-play').onchange = (e) => save('onPlay', onPlay = e.target.value);
  $('#set-focus').checked = focusOnOpen;
  $('#set-focus').onchange = (e) => { focusOnOpen = e.target.checked; save('focusGame', focusOnOpen ? 'on' : 'off'); };
  $('#set-hide').checked = hideWhilePlaying;
  $('#set-hide').onchange = (e) => {
    hideWhilePlaying = e.target.checked;
    save('hideWhilePlaying', hideWhilePlaying ? 'on' : 'off');
    watchGame();
  };
  $('#browse-sort').value = browseSort;
  $('#browse-sort').onchange = (e) => { save('browseSort', browseSort = e.target.value); render(); };
  $('#search').oninput = (e) => { S.search = e.target.value; render(); };
  $('#play').onclick = play;
  // Drawing the rays takes too long to keep up with a resize, so it's away until the window settles.
  addEventListener('resize', () => {
    if (effect === 'gems') drawLight();
    if (effect !== 'rays') return;
    $('#light').hidden = true;
    clearTimeout(light.settling);
    light.settling = setTimeout(() => { $('#light').hidden = false; render(); }, 120);
  });
  document.addEventListener('visibilitychange', render);
  for (const b of document.querySelectorAll('.report-open')) b.onclick = openReport;
  // WebKit's native Edit menu can request a document-wide selection.
  document.addEventListener('selectstart', (e) => {
    const el = e.target.nodeType === Node.TEXT_NODE ? e.target.parentElement : e.target;
    if (!el.closest?.('input, textarea, [contenteditable="true"], .log, details pre')) e.preventDefault();
  });
  document.addEventListener('keydown', (e) => {
    // ⌘F (Ctrl+F) finds mods, ⌘, opens Settings, ⌘R looks at the game again; not under a dialog.
    const mod = /Mac/.test(navigator.platform) ? e.metaKey && !e.ctrlKey : e.ctrlKey && !e.metaKey;
    if (mod && !e.altKey && !e.shiftKey && !document.querySelector('main').inert) {
      const act = { f: () => { S.focusSearch = true; openTab('browse'); }, ',': () => openTab('settings'), r: () => { refresh(); if (S.catalogError) loadCatalog(); } }[e.key.toLowerCase()];
      if (act) { e.preventDefault(); act(); return; }
    }
    // Up and down move between a list's rows.
    if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && e.target.matches?.('.list > [tabindex]')) {
      const rows = [...e.target.parentElement.children].filter((r) => r.matches('[tabindex]'));
      const next = rows[rows.indexOf(e.target) + (e.key === 'ArrowDown' ? 1 : -1)];
      if (next) { e.preventDefault(); next.focus(); next.scrollIntoView({ block: 'nearest' }); }
      return;
    }
    if (e.key !== 'Escape') return;
    const more = document.querySelector('details.more[open]');
    if (more) { more.open = false; more.querySelector('summary').focus(); return; }
    if (S.confirm) S.confirm = null;
    else if (S.report) S.report = null;
    else if (S.card || S.mine) S.card = S.mine = null;
    else if (S.picked) S.picked = null;
    render();
  });
  // A click on a [data-card] element (not its buttons or links) opens that mod's card.
  document.addEventListener('click', (ev) => {
    for (const d of document.querySelectorAll('details.more[open]')) if (!d.contains(ev.target)) d.open = false;
    const el = ev.target.closest('[data-card]');
    if (el && !ev.target.closest('button, a, select, input, .overlay')) openCard(el.dataset.card);
  });
  startMenus();
  // What a foldout holds fades in as it opens, and a dialog around it grows along.
  document.addEventListener('click', (ev) => {
    const d = ev.target.closest('summary')?.parentElement;
    const dialog = d?.closest('.dialog');
    const from = dialog?.offsetHeight;
    if (d && !still()) requestAnimationFrame(() => {
      if (dialog) fit(dialog, from);
      if (d.open) for (const el of [...d.children].slice(1)) el.animate([{ opacity: 0 }, { opacity: 1 }], { duration: scaled(150), easing: OUT });
    });
  });
  addEventListener('focus', refresh); // the game may have started or closed
  setInterval(drawFooter, 60000); // keeps "Catalog updated N minutes ago" true

  Promise.race([refresh().scene, new Promise((r) => setTimeout(r, 600))]).then(arrive);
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
