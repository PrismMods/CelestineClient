'use strict';
// Loaded only with ?mock: a fake backend so every screen renders in a plain
// browser. ?mock=fresh (no loader), ?mock=arm64 (no loader, arm64 slice
// gone), ?mock=nogame (Choose game folder… picks a folder without the game, then
// one on another drive), ?mock=offline (the catalog fails), ?mock=closes (the
// game closes after 8 s, so the queued change applies by itself),
// ?mock=queued (the game is closed and a change is still queued),
// ?mock=closed (the game is closed and Play starts it), ?mock=stuck (Play
// asks Steam, but the game never shows), ?mock=stayopen (the game doesn't
// quit when asked, so Force quit is offered), ?mock=steam (Steam hung while
// closing, seen after 5 s), ?mock=nosteam and ?mock=nosteamumm (Steam is
// closed, so Play asks; UMM's mods wouldn't load without it),
// ?mock=umm (native UMM in kkorenn's copy, from before the official one, so PlanetTweaks asks to switch to MelonLoader),
// ?mock=celestine (the Celestine loader with a newer version to update to, and mods left in UMMMods/),
// ?mock=live (Celestine with the game running: AdofaiTweaks, Course Mod and Quartz switch live, the rest queue),
// ?mock=idle (MelonLoader with Celestine's files beside it, started by neither),
// ?mock=sick (everything the doctor can find),
// ?mock=neoumm (NeoUMM, with a newer version to update to),
// ?mock=linux (UMM on Linux, where PlanetTweaks can't be installed).

(() => {
  const mode = new URLSearchParams(location.search).get('mock');
  const neoumm = mode === 'neoumm';
  const fresh = mode === 'fresh' || mode === 'arm64';
  const linux = mode === 'linux';
  const umm = mode === 'umm' || mode === 'nosteamumm' || linux;
  const live = mode === 'live';
  const celestine = mode === 'celestine' || live;
  const kinds = { ml: ['melonLoader', 'MelonLoader'], celestine: ['celestine', 'Celestine'], neoumm: ['neoumm', 'NeoUMM'] };
  const kindOf = (method) => kinds[method] ?? ['umm', 'Unity Mod Manager'];
  const home = '/Users/you';
  const game = `${home}/Library/Application Support/Steam/steamapps/common/A Dance of Fire and Ice`;
  const now = Date.now();
  const iso = (msAgo) => new Date(now - msAgo).toISOString();

  const state = {
    found: mode !== 'nogame',
    gamePath: game,
    os: linux ? 'linux' : 'macos',
    appleSilicon: !linux,
    hasArm64Slice: mode !== 'arm64',
    version: '3.4.0',
    major: 3,
    loader: fresh ? 'none' : neoumm ? 'neoumm' : umm ? 'umm' : celestine ? 'celestine' : 'melonLoader',
    loaderVersion: neoumm ? '26.1.2' : fresh ? null : linux ? '0.34.1' : umm ? '0.32.5' : celestine ? '0.1.0' : '0.7.3',
    loaderCopy: neoumm ? 'neoumm' : fresh ? null : linux ? 'official' : celestine ? 'prism' : 'kkorenn',
    copies: { ml: 'kkorenn', native: 'official', rosetta: 'official', celestine: 'prism', neoumm: 'neoumm' },
    method: 'ml',
    gameRunning: !fresh && !['nogame', 'queued', 'closed', 'stuck', 'idle', 'sick', 'steam', 'nosteam', 'nosteamumm', 'denied'].includes(mode),
    steam: mode === 'steam' ? 'closing' : null,
    withoutSteam: { nosteam: 'mods', nosteamumm: 'noMods' }[mode] ?? null,
    pendingCount: 1,
    current: fresh ? null : neoumm ? 'neoumm' : umm ? (linux ? 'rosetta' : 'native') : celestine ? 'celestine' : 'ml',
    methods: linux ? ['celestine', 'ml', 'neoumm', 'rosetta'] : ['celestine', 'ml', 'neoumm', 'native', 'rosetta'],
    celestine: celestine || mode === 'idle' || mode === 'fresh',
    loaderSettings: celestine ? { animationMs: 150, loadingScreen: true, detailedLoading: false, openOnStart: true } : null,
    asyncInput: 'enabled',
    inputDenied: mode === 'denied',
  };

  // ?mock=neoumm and ?mock=celestine have a newer loader to update to.
  const newerLoader = { neoumm: '26.1.5', celestine: '0.2.0' }[mode] ?? null;

  const finding = (key, args, problem = true, fix = true) => ({ key, args, problem, fix });
  const stranded = finding('docStranded', { from: 'UMMMods', loader: 'Celestine', names: 'Facet, Topaz' });
  const leftovers = finding('docLeftovers', { names: 'MelonLoader' }, false);
  // ?mock=sick has every finding at once.
  let doctor = {
    celestine: [stranded, leftovers],
    idle: [finding('docLaunch', { loader: 'MelonLoader' }), finding('docLeftovers', { names: 'Celestine' }, false)],
    sick: [
      finding('docSignature', {}),
      finding('docCamera', {}),
      finding('docCameraGone', {}),
      finding('docFiles', { loader: 'MelonLoader', files: 'MelonLoader.Bootstrap.dylib, setup_helper.sh' }),
      finding('docArm64', { loader: 'MelonLoader' }, true, false),
      finding('docScript', { file: 'setup_helper.sh' }),
      finding('docLaunchGone', { loader: 'Celestine' }),
      finding('docUmm', { loader: 'MelonLoader' }),
      finding('docStranded', { from: 'Mods', loader: 'MelonLoader', names: 'AdofaiTweaks, BetterCalibration, CourseMod, JALib, JipperResourcePack, KeyLimiter' }),
      finding('docOther', { loader: 'MelonLoader', names: 'SampleMod' }, true, false),
      finding('docDuplicate', { names: 'PrismLib' }, true, false),
      finding('docOpen', { name: 'Upgrade quartz' }, true, false),
      leftovers,
      finding('docDuplicateOff', { names: 'Quartz' }, false, false),
    ],
  }[mode] ?? [];
  if (mode === 'steam') setTimeout(() => {
    state.steam = 'stuck';
    doctor = [finding('docSteamStuck', {}, true, false)];
  }, 5000);

  const tuf = (slug) => ({ tufPage: `https://tuforums.com/mods/${slug}` });
  const entry = (slug, name, version, source, summary, extra = {}) => ({
    slug, name, version, source, summary, sources: [source], tufPage: null, project: null,
    author: null, downloads: null, categories: [], needs: [],
    modlist: source === 'modlist.org', releases: ['quartz', 'sapphire', 'xperfect', 'adofaitweaks', 'keyviewer'].includes(slug), visible: true, ...extra,
  });
  const catalog = {
    entries: [
      entry('adofaitweaks', 'AdofaiTweaks', '2.9.3', 'mods.json', 'Helpful tweaks for A Dance of Fire and Ice',
        { author: 'PizzaLovers007', downloads: 48211, categories: ['utility'], modlist: true,
          sources: ['mods.json', 'modlist.org', 'TUF'], ...tuf('adofaitweaks'),
          project: 'https://github.com/PizzaLovers007/AdofaiTweaks',
          // Long enough to scroll in its card (the backend gives it as plain text).
          description: 'A collection of small tweaks, each switched on and off on its own.\n\nIncludes:\n'
            + ['Key limiter', 'Judgment display', 'Planet opacity', 'Hide UI elements', 'Restrict judgments', 'Tile counter',
              'Disable effects', 'Miscellaneous fixes'].map((x) => `- ${x}`).join('\n')
            + '\n\nSettings are kept between versions. Report problems on the project page.',
          advice: { kind: 'fits', build: '3.4.0 r150 (alpha)', checked: 212, unchecked: 1 } }),
      entry('keyviewer', 'KeyViewer', '4.2.0', 'mods.json', 'Shows the keys you press, with counts and rain',
        { author: 'c3nb', downloads: 30211, categories: ['ui'], modlist: true, sources: ['mods.json', 'modlist.org'],
          advice: { kind: 'unchecked' } }),
      entry('xperfect', 'XPerfect', '3.0.0', 'mods.json', 'Hit error meter, counter and XPerfect-only judgment',
        { author: 'Flower', downloads: 20544, categories: ['gameplay', 'ui'], modlist: true,
          advice: { kind: 'fits', build: '3.4.0 r150 (public)', checked: 88, unchecked: 0 } }),
      entry('overlayer', 'Overlayer', '3.18.2', 'modlist.org', 'Customizable in-game text overlays',
        { author: 'c3nb', downloads: 15032, categories: ['ui'], needs: ['JALib'],
          sources: ['modlist.org', 'TUF'], ...tuf('overlayer'), project: 'https://github.com/modlist-org/Overlayer' }),
      entry('quartz', 'Quartz', '2.1.1', 'modlist.org', 'MelonLoader build',
        // An organization's mod: the backend gives the organization as author.
        { author: 'PrismMods', downloads: 9120, categories: ['visuals'], mlOnly: true }),
      entry('planettweaks', 'PlanetTweaks', '2.0.1.0', 'mods.json', 'Planet colours, sizes and trails',
        { author: 'Jongyeol', downloads: 4120, categories: ['visuals'], jalib: true }),
      entry('tufhelper', 'TUFHelper', '3.2.0', 'TUF', 'TUF level packs browser and in-game leaderboard',
        { author: 'coyami_ke', downloads: 1632, categories: ['gameplay', 'quality of life', 'overlay'], ...tuf('tufhelper'),
          advice: { kind: 'switch', branch: 'public', build: '3.3.2 r140 (public)', installed: '3.4.0 r150 (alpha)', checked: 412, unchecked: 3 } }),
      entry('sapphire', 'Sapphire', '1.0.0-a11', 'modlist.org', 'Editor helpers for level makers',
        { author: 'Lumi', downloads: 2210, categories: ['editor'],
          advice: { kind: 'wait', build: '3.5.0 r160 (alpha)', newer: true, checked: 88, unchecked: 0 } }),
      entry('keylimiter', 'KeyLimiter', '1.0.0-beta.4', 'modlist.org', 'Limits how many keys you can use in a level',
        { author: 'Kiyo', downloads: 1830, categories: ['gameplay'], description: 'Set a key count per level; extra keys do nothing.' }),
      entry('facet', 'Facet', '1.2.0', 'modlist.org', 'Camera and decoration effects',
        { author: 'Mira', downloads: 1102, categories: ['visuals'], needs: ['PrismLib'] }),
      entry('jipperresourcepack', 'JipperResourcePack', '1.4.0', 'mods.json', 'Resource pack loader', { visible: false }),
    ],
    warnings: [],
  };
  catalog.entries.forEach((e, i) => { if (e.sources[0] !== 'mods.json' || e.modlist) e.updated = iso(((i * 5) % 11 + 1) * 86400e3); });

  // What the backend's ModOps.neededLoader works out from the loader.
  const withLoader = (e) => {
    const ml = state.loader === 'melonLoader';
    const need = ['none', 'celestine', 'neoumm'].includes(state.loader) ? null
      : e.jalib ? (ml && state.os === 'macos' ? null : 'melonloader')
        : e.mlOnly && !ml ? 'melonloader' : null;
    return { ...e, needsLoader: need, loaderFixable: need != null && (!e.jalib || state.os === 'macos'),
      celestineFixes: need != null && (state.methods ?? []).includes('celestine') };
  };

  const installed = state.found && !fresh ? {
    on: [
      // ?mock=live: Celestine switches these in the running game.
      { slug: 'adofaitweaks', ref: 'adofaitweaks', name: 'AdofaiTweaks', version: '2.9.3', recorded: true, live },
      // Switched off in Celestine's menu.
      { slug: 'coursemod', ref: 'Mods/CourseMod', name: 'Course Mod', version: '1.2.4', recorded: false, offInGame: true, live },
      { slug: 'quartz', ref: 'quartz', prism: 'quartz', name: 'Quartz', version: '2.1.1', recorded: true, live },
      { slug: 'sapphire', ref: 'sapphire', prism: 'sapphire', name: 'Sapphire', version: '1.0.0-a10', recorded: true },
      { slug: 'xperfect', ref: 'xperfect', name: 'XPerfect', version: '2.4.0', latest: '3.0.0', recorded: true,
        advice: { kind: 'switch', branch: 'older', build: '3.3.1 r148 (public)', installed: '3.4.0 r150 (public)', checked: 74, unchecked: 0 } },
      // Unrecorded: its ref is its path, not its display name.
      { slug: null, ref: 'UMMMods/LegacyTweaksUMM', recorded: false, name: 'LegacyTweaks', version: '0.3',
        advice: { kind: 'misfit', checked: 31, unchecked: 0 } },
    ],
    off: [{ key: 'facet-1765012345', name: 'Facet', slug: 'facet', version: '1.2.0' }],
  } : { on: [], off: [] };

  let tx = 0;
  const history = state.found && !fresh ? [
    { id: '1765370000000002', description: 'Install sapphire 1.0.0-a10', created: iso(2 * 60e3), status: 'committed' },
    { id: '1765370000000001', description: 'Upgrade quartz 2.1.0 → 2.1.1', created: iso(26 * 3600e3), status: 'committed' },
    { id: '1765370000000000', description: 'Turn off facet', created: iso(4 * 86400e3), status: 'reverted' },
  ] : [];
  const record = (description) => history.unshift({
    id: String(1765380000000000 + ++tx), description, created: new Date().toISOString(), status: 'committed',
  });

  let pending = state.gameRunning || mode === 'queued' ? [{ command: 'install', args: ['keyviewer'] }] : [];
  if (mode === 'closes') setTimeout(() => { state.gameRunning = false; }, 8000);

  const failed = {
    problems: [
      { mod: 'Sapphire', message: 'could not load dependency PrismLib (see MelonLoader/Latest.log)' },
      { mod: 'LegacyTweaks', message: 'threw NullReferenceException in OnLoad' },
    ],
    sources: [`${game}/MelonLoader/Latest.log`],
    umm: null,
  };

  const branches = {
    adofaitweaks: [
      { name: 'main', beta: false, version: '2.9.3', notes: 'Fixes the judgement colours after a restart.' },
      { name: 'beta', beta: true, version: '3.0.0-beta.2', notes: 'New settings page.\nMay crash on game 3.3.' },
    ],
    keylimiter: [
      { name: 'main', beta: false, version: '1.0.0-beta.4' },
      { name: 'alpha', beta: true, version: '1.1.0-alpha.1' },
    ],
  };

  // GitHub releases, newest first.
  const versions = {
    quartz: [{ tag: 'v2.1.1', version: '2.1.1', notes: 'Fixes\n- The menu keeps its place after a restart.' },
      { tag: 'v2.1.0', version: '2.1.0', notes: 'New\n- Mods can be sorted.\n- Korean text is complete.' }, { tag: 'v2.0.3', version: '2.0.3', notes: '' }],
    sapphire: [{ tag: 'v1.0.0-a11', version: '1.0.0-a11', beta: true }, { tag: 'v1.0.0-a10', version: '1.0.0-a10', beta: true }],
    adofaitweaks: [{ tag: 'v2.9.3', version: '2.9.3', notes: 'For game 3.4.0.' }, { tag: 'v2.9.2', version: '2.9.2', notes: 'Fixes the key limiter.' }],
    keyviewer: [{ tag: 'v4.1.0', version: '4.1.0', notes: 'Keys can be hidden.' }, { tag: 'v4.0.0', version: '4.0.0', notes: '' }],
    xperfect: [{ tag: '3.0.0', version: '3.0.0' }, { tag: '2.4.0', version: '2.4.0' }, { tag: '1.3.1', version: '1.3.1' }],
  };

  const out = (msg, delay) => setTimeout(() => window.amm.receive({ v: 1, ...msg }), delay);
  const reply = (id, data) => out({ id, ok: true, data }, 20 + Math.random() * 200);
  const fail = (id, error) => out({ id, ok: false, error }, 20 + Math.random() * 200);
  const notFound = (id) => fail(id, 'Game not found');

  // The ADOFAI tab: a game on a private branch this account has, with older public releases to switch to.
  const gameVersions = {
    steamId: '27252795',
    playtime: { overall: 6584400, untracked: 6541800, instances: {
      steam: { seconds: 34800, last: new Date(Date.now() - 3 * 3600e3).toISOString() },
      '23805287': { seconds: 7800, last: new Date(Date.now() - 4 * 86400e3).toISOString() } } },
    previews: {'27252795': {loader: 'umm', mods: 2}, '23805287': {loader: 'celestine', mods: 1}},
    supported: true, steam: '3.4.0 r150', branch: 'awc2027', older: null, olderId: null, replaced: null, keep: true,
    // 23805287 was the latest release once; the public branch has moved on since.
    instances: [{ id: '23805287', label: '3.4.0 r149', follows: 'public', update: '26397875' }],
    profiles: { '27252795': { active: 'Practice', names: ['Default', 'Practice', 'Course'] }, '23805287': { active: 'Default', names: ['Default'] } },
    branchBuilds: [['26397875', '3.4.0 r150', 'public'], ['24397494', '3.3.1 r148', 'older'], ['23805288', '2.9.8 r136', 'older-2.9.8']]
      .map(([id, label, branch]) => ({ id, label, branch })),
    builds: [['24345264', '3.3.0 r147'], ['23935606', '3.2.0 r145'], ['23751637', '3.1.2 r143']]
      .map(([id, label]) => ({ id, label })),
    branches: [
      { name: 'public', build: '3.4.0 r150' }, { name: 'beta', build: '3.4.0 r150' }, { name: 'older', build: '3.3.1 r148' },
      { name: 'older-2.9.8', build: '2.9.8 r136' },
      { name: 'alpha', build: null, description: 'Public alpha', private: true },
      { name: 'awc2027', build: '3.4.0 r150', description: 'For AWC 2027 Participants', private: true },
    ],
  };

  let picks = 0;
  const queries = {
    gameVersions: (id) => reply(id, gameVersions),
    gameVersionStop: (id) => reply(id, true),
    openSteamGame: (id) => reply(id, null),
    chooseGameFolder: (id) => {
      if (!picks++) return reply(id, { path: `${home}/Downloads`, found: false });
      Object.assign(state, { found: true, gamePath: '/Volumes/Games/SteamLibrary/steamapps/common/A Dance of Fire and Ice' });
      reply(id, { path: state.gamePath, found: true });
    },
    state: (id) => reply(id, { ...state, pendingCount: pending.length }),
    waitGame: (id, a) => {
      const timer = setInterval(() => {
        if (state.gameRunning !== a.open) return;
        clearInterval(timer);
        reply(id, null);
      }, 500);
    },
    catalog: (id) => (mode === 'offline'
      ? fail(id, "ClientException: Failed host lookup: 'raw.githubusercontent.com'")
      : reply(id, { ...catalog, entries: catalog.entries.map(withLoader) })),
    installed: (id) => reply(id, installed),
    history: (id) => (state.found ? reply(id, history) : notFound(id)),
    failed: (id) => (state.found ? reply(id, fresh ? { problems: [], sources: [], umm: null } : failed) : notFound(id)),
    pending: (id) => (state.found ? reply(id, pending) : notFound(id)),
    versions: (id, a) => reply(id, versions[a.slug] ?? []),
    branches: (id, a) => (branches[a.slug] ? reply(id, branches[a.slug]) : fail(id, `${a.slug}: not on modlist.org`)),
    openPath: (id) => reply(id, null),
    inputMonitoring: (id) => reply(id, null),
    // ?mock=denied: the password prompt; 'cancelled' when closed.
    resetInputMonitoring: (id) => setTimeout(() => (state.inputDenied = false, reply(id, null)), 800),
    doctor: (id) => reply(id, doctor),
    setLoaderSetting: (id, a) => reply(id, state.loaderSettings = { ...state.loaderSettings, [a.key]: a.value }),
    celestineRelease: (id) => reply(id, false),
    loaderVersions: (id) => reply(id, { ml: '0.7.3', native: '0.34.2', rosetta: '0.34.2', neoumm: '26.1.5', celestine: '1.0.0' }),
    newerLoader: (id) => reply(id, [newerLoader, null].find((v) => v !== state.loaderVersion)),
    checkUpdate: (id) => reply(id, { current: '3.0.0', latest: '3.0.1', newer: true }),
    migrationPlan: (id, a) => {
      const name = kindOf(a.to)[1];
      const from = state.current;
      const script = { ml: 'setup_helper.sh', celestine: 'run.sh', neoumm: 'run.sh', native: 'ADanceOfFireAndIce.app/umm-run.sh' }[a.to];
      const back = a.to === 'celestine' && doctor.includes(stranded) && { names: ['Facet', 'Topaz'] };
      reply(id, {
        steps: [
          from && !(from === a.to && from !== 'rosetta') && !(from === 'ml' && a.to === 'neoumm') && `Uninstall ${kindOf(from)[1]} (${from})`,
          ['ml', 'celestine', 'neoumm'].includes(from) && !script && 'Clear the Steam launch options',
          `Install ${name} (${a.to})`,
          ...(from === 'ml' && a.to === 'neoumm' ? [
            'Remove MelonLoader, setup_helper.sh, MelonLoader.Bootstrap.dylib (MelonLoader; NeoUMM runs MelonLoader mods itself)',
            'Move UMMMods/AdofaiTweaks, UMMMods/XPerfect (UMM mods live in Mods/ under NeoUMM)',
            'Move Mods/Quartz.dll (NeoUMM loads MelonLoader mods from their own folder in Mods/)',
          ] : []),
          script && `Set the Steam launch options to "${game}/${script}" %command%`,
          back && `Offer to move 2 mod(s) from UMMMods/ to Mods/: ${back.names.join(', ')}`,
          from && from !== a.to && a.to !== 'neoumm' && "Clean up what's left of MelonLoader (settings stay, and you can undo it)",
          a.to === 'ml' && 'Move UMM mods from Mods/ to UMMMods/: AdofaiTweaks, XPerfect',
          a.to === 'ml' && 'Keep MelonLoader mods in Mods/: Quartz.dll',
        ].filter(Boolean),
        ...(back && { moveChoice: { from: 'UMMMods', to: 'Mods', names: back.names } }),
        warnings: script ? [] : ["MelonLoader mods in Mods/ won't load under UMM: Quartz.dll"],
      });
    },
    reportPreview: (id) => reply(id, {
      meta: {
        gui: '3.0.0', os: 'macos', osVersion: 'Version 15.1 (Build 24B83)', arch: 'macos_arm64',
        game: { version: state.version, path: '~/Library/Application Support/Steam/steamapps/common/A Dance of Fire and Ice', found: true },
        loader: state.loader, launchOptions: '"~/…/setup_helper.sh" %command%',
        mods: installed.on.map((m) => ({ name: m.name, version: m.version })),
        pending, history: history.slice(0, 3).map(({ description, created, status }) => ({ description, created, status })),
        note: '', discord: '',
      },
      logs: {
        'Player.log': 'Mono path[0] = \'~/…/Resources/Data/Managed\'\n[MelonLoader] Loading UMMBridge\n[UMMBridge] Loaded 4 UMM mods',
        'loader.log': '[12:01:44.120] MelonLoader v0.6.6\n[12:01:45.002] [ERROR] Sapphire: could not load dependency PrismLib',
      },
    }),
  };

  // Each job plays a short script of events, then changes the fake state.
  let sends = 0;
  function job(id, op, a) {
    reply(id, { job: id });
    const steps = [];
    const log = (level, text, key, args) => steps.push({ event: 'log', level, text, ...(key && { key, args }) });
    const progress = (label) => {
      steps.push({ event: 'progress', label, fraction: null });
      for (const f of [0.15, 0.4, 0.7, 1]) steps.push({ event: 'progress', label, fraction: f });
    };
    let code = 0;
    let after = () => {};
    const on = (ref) => installed.on.find((m) => m.ref === ref);

    switch (op) {
      case 'loaderUpdate':
        a = { method: state.current };
        // falls through
      case 'loaderInstall':
      case 'loaderReinstall': {
        const [loader, name] = kindOf(a.method);
        log('info', `Installing ${name}…`, 'installing', { name });
        steps.push({ event: 'subtitle', text: `Downloading ${name}…` });
        progress(`Downloading ${name}`);
        log('detail', `Extracted to ${game}`);
        if (a.moveMods) log('ok', 'Moved 2 mod(s).', 'movedMods', { n: '2' });
        log('ok', `${name} installed.`, 'installed', { name });
        if (loader !== 'umm') log('ok', 'Steam launch options set.', 'launchOptionsSet', {});
        const swap = state.current !== a.method;
        if (swap) log('ok', 'Cleaned up after MelonLoader.', 'cleanedUp', { names: 'MelonLoader' });
        after = () => {
          Object.assign(state, {
            loader, current: a.method, loaderCopy: state.copies[a.method],
            loaderVersion: op === 'loaderUpdate' ? newerLoader : { ml: '0.7.3', celestine: '0.1.0', native: '0.34.0', rosetta: '0.34.0' }[a.method],
          });
          doctor = doctor.filter((x) => (x === stranded ? !a.moveMods : x === leftovers && !swap));
        };
        break;
      }
      case 'loaderUninstall': {
        const name = kindOf(state.current)[1];
        log('info', `Uninstalling ${name}…`, 'uninstalling', { name });
        progress('Removing files');
        log('ok', `${name} uninstalled.`, 'uninstalled', { name });
        if (state.loader !== 'umm') log('ok', 'Cleared Steam launch options.', 'launchOptionsCleared', {});
        after = () => {
          Object.assign(state, { loader: 'none', current: null, loaderVersion: null, loaderCopy: null });
          doctor = [];
        };
        break;
      }
      case 'modInstall': {
        progress(a.slug);
        if (a.slug === 'keylimiter') {
          log('error', 'keylimiter: Download failed (HTTP 404).');
          code = 1;
          break;
        }
        const e = catalog.entries.find((x) => x.slug === a.slug);
        const version = a.branch ? branches[a.slug].find((b) => b.name === a.branch).version
          : a.version ? versions[a.slug].find((v) => v.tag === a.version).version : e.version;
        log('ok', `${a.slug} ${version}`);
        after = () => {
          // A reinstall (another build) replaces the row.
          installed.on = installed.on.filter((m) => m.slug !== a.slug);
          installed.on.push({ slug: a.slug, ref: a.slug, recorded: true, name: e.name, version, branch: a.branch });
          record(`Install ${a.slug} ${version}`);
        };
        break;
      }
      case 'modFollow':
        after = () => { installed.on.find((m) => m.slug === a.slug).branch = a.branch ?? undefined; };
        break;
      case 'modUpgrade': {
        const todo = installed.on.filter((m) => m.latest && (a.slugs.length === 0 || a.slugs.includes(m.slug)));
        for (const m of todo) {
          progress(m.slug);
          log('ok', `${m.slug} ${m.latest}`);
        }
        after = () => todo.forEach((m) => {
          record(`Upgrade ${m.slug} ${m.version} → ${m.latest}`);
          m.version = m.latest;
          delete m.latest;
          delete m.advice;
        });
        break;
      }
      case 'modOff': {
        const k = a.slug ?? a.name;
        const m = on(k) ?? installed.on.find((x) => x.name.toLowerCase() === k.toLowerCase());
        if (!m) {
          log('error', `No installed mod matches "${k}".`);
          code = 1;
          break;
        }
        if (live && m.live) {
          log('ok', `${k}: switched off in game`);
          after = () => { m.offInGame = true; };
          break;
        }
        if (live) {
          log('info', `ADOFAI is running, so this waits: \`mr ${k} --keep\` is queued.`);
          after = () => pending.push({ command: 'mr', args: [k, '--keep'] });
          break;
        }
        log('ok', `${k}: archived Mods/${m.ref}`);
        after = () => {
          installed.on.splice(installed.on.indexOf(m), 1);
          installed.off.push({ key: `${m.ref.toLowerCase()}-${now}`, name: m.name, slug: m.slug, ref: m.ref, version: m.version });
          record(`Turn off ${k}`);
        };
        break;
      }
      case 'modOn': {
        const inGame = a.name && installed.on.find((m) => m.ref === a.name);
        if (inGame) {
          log('ok', `${a.name}: ${inGame.live ? 'switched on in game' : 'turned on in Celestine'}`);
          after = () => delete inGame.offInGame;
          break;
        }
        const x = installed.off.find((o) => o.key === a.key);
        if (live) {
          log('info', `ADOFAI is running, so this waits: \`restore ${a.key}\` is queued.`);
          after = () => pending.push({ command: 'restore', args: [a.key] });
          break;
        }
        log('ok', `${x.name}: restored`);
        after = () => {
          installed.off.splice(installed.off.indexOf(x), 1);
          installed.on.push({ ...(['facet', 'quartz', 'sapphire'].includes(x.slug) && { prism: x.slug }), slug: x.slug, ref: x.ref ?? x.slug, recorded: x.ref === x.slug, name: x.name, version: x.version });
          record(`Turn on ${x.slug ?? x.name}`);
        };
        break;
      }
      case 'modDelete': {
        const x = installed.off.find((o) => o.key === a.key);
        log('ok', `${x.name}: deleted`);
        after = () => installed.off.splice(installed.off.indexOf(x), 1);
        break;
      }
      case 'modRemove': {
        const k = a.slug ?? a.name;
        if (!on(k)) {
          log('error', `No installed mod matches "${k}".`);
          code = 1;
          break;
        }
        log('ok', `${k}: removed Mods/${k}`);
        after = () => {
          installed.on = installed.on.filter((m) => m.ref !== k);
          record(`Remove ${k}`);
        };
        break;
      }
      case 'revert': {
        const x = history.find((y) => y.id === a.id);
        log('ok', `Undid: ${x.description}`);
        after = () => history.forEach((y) => { if (y.id >= a.id) y.status = 'reverted'; });
        break;
      }
      case 'doctorFix':
        steps.push({ event: 'subtitle', text: a.key });
        after = () => { doctor = doctor.filter((x) => x.key !== a.key); };
        break;
      case 'gameVersion': {
        const fromBranch = gameVersions.branchBuilds.find((x) => x.id === a.build);
        const b = fromBranch ? { id: fromBranch.id, label: fromBranch.label, follows: fromBranch.branch }
          : gameVersions.builds.find((x) => x.id === a.build) ?? gameVersions.instances.find((x) => x.id === a.build);
        log('info', `Steam is downloading ADOFAI ${b.label}. Keep Steam open; it can take a few minutes.`, 'versionDownloading', { build: b.label });
        log('detail', 'Downloading depot 977952 (393 files, 621 MB) ...');
        progress(`Downloading ADOFAI ${b.label} from Steam`);
        log('ok', `ADOFAI ${b.label} is in. Your mods, saves and settings were not changed.`, 'versionIn', { build: b.label });
        after = () => {
          if (a.replaces) gameVersions.instances = gameVersions.instances.filter(x => x.id !== a.replaces);
          if (!gameVersions.instances.some(x => x.id === b.id)) gameVersions.instances.push(b);
          gameVersions.older = b.label; gameVersions.olderId = b.id; state.version = b.label.split(' ')[0]; };
        break;
      }
      case 'gameVersionProfile': {
        const p = gameVersions.profiles[a.build];
        after = () => {
          if (a.delete) {
            const i = p.names.indexOf(a.name);
            p.active = p.names[i === 0 ? 1 : i - 1];
            p.names = p.names.filter((n) => n !== a.name);
          } else if (a.renameFrom) {
            p.names = p.names.map((n) => (n === a.renameFrom ? a.name : n)); p.active = a.name;
          } else {
            if (a.create) p.names.push(a.name);
            p.active = a.name;
          }
        };
        break;
      }
      case 'gameVersionRemove': {
        const b = gameVersions.instances.find((x) => x.id === a.build);
        log('ok', `ADOFAI ${b?.label} was removed from this Mac. Your saves, mods and profiles were kept.`, 'versionRemoved', { build: b?.label });
        after = () => {
          gameVersions.instances = gameVersions.instances.filter(x => x.id !== a.build);
          if (a.active) {
            gameVersions.older = gameVersions.olderId = null;
            state.version = '3.4.0';
          }
        };
        break;
      }
      case 'gameVersionKeep':
        log('ok', 'Kept a copy of ADOFAI 3.4.0 r150 (awc2027). It stays on this Mac when Steam changes branch.', 'versionKept',
          { build: '3.4.0 r150', branch: 'awc2027' });
        after = () => { gameVersions.keep = false; };
        break;
      case 'gameVersionBack':
        log('ok', 'ADOFAI is back to the version Steam installed.', 'versionBack');
        after = () => { gameVersions.older = gameVersions.olderId = null; state.version = '3.4.0'; };
        break;
      case 'play':
        after = () => {
          pending = [];
          if (mode !== 'stuck') setTimeout(() => { state.gameRunning = true; }, 4000);
        };
        break;
      case 'restartSteam':
        after = () => { state.steam = null; doctor = []; };
        break;
      case 'quitGame':
        if (mode === 'stayopen' && !a.force) {
          log('error', 'ADOFAI is still open. It may be asking to save a level: check the game.', 'gameStillOpen');
          code = 1;
        } else {
          after = () => { state.gameRunning = false; };
        }
        break;
      case 'pendingApply':
        steps.push({ event: 'progress', label: 'Waiting for ADOFAI to close', fraction: null });
        log('ok', 'install keyviewer');
        after = () => {
          pending = [];
          installed.on.push({ slug: 'keyviewer', ref: 'keyviewer', name: 'KeyViewer', version: '4.2.0', recorded: true });
        };
        break;
      case 'pendingCancel':
        after = () => { if (a.n) pending.splice(a.n - 1, 1); else pending = []; };
        break;
      case 'update':
        progress('Downloading Celestine Client 3.0.1');
        log('info', 'Celestine Client will restart to finish the update.');
        break;
      case 'reportSend':
        // The first send fails, so both outcomes can be seen.
        if (sends++ === 0) {
          log('error', 'failure:offline');
          code = 1;
        } else {
          log('ok', 'Report sent. Your report ID is K7Q2XM.');
        }
        break;
      case 'reportSave':
        log('ok', `Report saved to ${home}/Downloads/cmm-report-20261210-142233.json.gz`);
        break;
      default:
        log('error', `unknown op: ${op}`);
        code = 2;
    }

    steps.forEach((s, i) => out({ job: id, ...s }, 300 + i * 250));
    setTimeout(() => {
      after();
      running = false;
      window.amm.receive({ v: 1, event: 'done', job: id, code });
    }, 300 + steps.length * 250 + 100);
  }

  const jobs = new Set([
    'doctorFix', 'loaderInstall', 'loaderReinstall', 'loaderUpdate', 'loaderUninstall', 'modInstall', 'modFollow', 'modUpgrade', 'modRemove',
    'play', 'modOff', 'modOn', 'modDelete', 'revert', 'update', 'reportSend', 'reportSave', 'pendingApply', 'pendingCancel', 'quitGame', 'restartSteam',
    'gameVersion', 'gameVersionBack', 'gameVersionRemove', 'gameVersionKeep', 'gameVersionProfile',
  ]);
  let running = false;

  window.webkit = {
    messageHandlers: {
      shell: { postMessage: (what) => console.log(`shell: ${what}`) },
      amm: {
        postMessage(json) {
          const { id, op, args } = JSON.parse(json);
          if (jobs.has(op)) {
            if (running) return fail(id, 'busy');
            running = true;
            return job(id, op, args);
          }
          const q = queries[op];
          if (q) q(id, args);
          else fail(id, `unknown op: ${op}`);
        },
      },
    },
  };

  out({ event: 'hello', version: '3.0.0', protocol: 1 }, 10);
})();
