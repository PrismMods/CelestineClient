import 'package:amm_core/amm_core.dart';
import 'package:path/path.dart' as p;

import 'context.dart';
import 'msg.dart';

String _loaderName(Method m) => MigrationPlan.loaderName(m);

/// Prints what installing [to] over [from] will do; true when [dryRun],
/// which stops there.
bool _showPlan(Ctx c, GameFacts f, Method? from, Method to, bool dryRun) {
  final plan = MigrationPlan.of(f.gamePath, from: from, to: to);
  c.out.line(dryRun ? 'Would:' : 'This will:');
  for (final (i, s) in plan.steps.indexed) {
    c.out.log(LogLevel.detail, '${i + 1}. $s');
  }
  for (final w in plan.warnings) {
    c.out.log(LogLevel.info, w);
  }
  if (dryRun) c.out.line('Nothing changed (--dry-run).');
  return dryRun;
}

/// The installed loader's method: the recorded one unless the loader on
/// disk contradicts it.
Method currentMethod(GameFacts f) => installedMethod(
  recorded: AmmRecord.load(f.gamePath).method,
  loader: f.loader,
  isV2: f.isV2,
  appleSilicon: f.appleSilicon,
  hasArm64Slice: f.hasArm64Slice,
);

/// Prints the not-found error; true when the game is there.
bool gameFound(Ctx c, GameFacts f) {
  if (!f.found) {
    c.out.log(LogLevel.error, 'ADOFAI not found (looked in ${f.gamePath}).');
  }
  return f.found;
}

/// [f]'s load problems, from the loader that runs: Celestine writes its own
/// report, the others only logs.
LoadReport loadReport(GameFacts f) => f.loader == LoaderKind.celestine
    ? LoadReport.celestine(f.gamePath)
    : LoadReport.read(f.gamePath);

/// `cmm install [--ml|--native|--rosetta] [--dry-run]`. With a loader
/// present it only prints the status.
Future<int> install(Ctx c, {Method? method, bool dryRun = false}) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  if (f.loader != LoaderKind.none) {
    final current = currentMethod(f);
    printStatus(c, f, current);
    if (method != null && method != current) {
      c.out.line('To switch, run: final reinstall --${method.name}');
    }
    return 0;
  }
  final d = resolveInstall(
    f,
    requested: method,
    fallback: c.config.defaultMethod,
  );
  switch (d) {
    case Refuse(:final message):
      c.out.log(LogLevel.error, message);
      return 1;
    case Proceed(:final method, :final confirm):
      if (_showPlan(c, f, null, method, dryRun)) return 0;
      if (confirm != null && !c.out.confirm(confirm, yes: c.yes)) return 1;
      return _swap(c, f, null, method);
  }
}

/// `cmm reinstall [--ml|--native|--rosetta] [--dry-run]`: the same loader
/// again, or a switch to another one.
Future<int> reinstall(Ctx c, {Method? method, bool dryRun = false}) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  if (f.loader == LoaderKind.none) {
    c.out.line('No loader installed; installing.');
    return install(c, method: method, dryRun: dryRun);
  }
  final current = currentMethod(f);
  final target = method ?? current;
  if (target == current) {
    if (_showPlan(c, f, current, current, dryRun)) return 0;
    if (!c.out.confirm(
      'Reinstall ${_loaderName(current)} (${current.name})? Mods stay in place.',
      yes: c.yes,
    )) {
      return 1;
    }
    return _swap(c, f, current, current);
  }
  // Rosetta strips the arm64 slice, so ml/native can't go on until Steam
  // restores it; resolveInstall would refuse, so this comes first.
  if (current == Method.rosetta &&
      !f.isV2 &&
      f.appleSilicon &&
      !f.hasArm64Slice) {
    if (dryRun) {
      c.out.line(
        'Would uninstall ${current.name}; you then verify game files in Steam '
        'and run `cmm install --${target.name}`. Nothing changed (--dry-run).',
      );
      return 0;
    }
    if (!c.out.confirm(
      'Switch from ${current.name} to ${target.name}? This uninstalls '
      '${current.name}; you then verify game files in Steam.',
      yes: c.yes,
    )) {
      return 1;
    }
    final code = await _uninstallCurrent(c, f, current);
    if (code != 0) return code;
    c.out.line(
      'Verify game files in Steam to restore the arm64 slice: '
      'steam://validate/${SteamConfig.appId}',
    );
    c.out.line('Then run: final install --${target.name}');
    return 0;
  }
  // Resolve before uninstalling so a refusal changes nothing.
  final d = resolveInstall(
    f,
    requested: target,
    fallback: c.config.defaultMethod,
  );
  switch (d) {
    case Refuse(:final message):
      c.out.log(LogLevel.error, message);
      return 1;
    case Proceed(:final method, :final confirm):
      if (_showPlan(c, f, current, method, dryRun)) return 0;
      final extra = confirm == null ? '' : ' $confirm';
      if (!c.out.confirm(
        'Switch from ${current.name} to ${method.name}? This uninstalls '
        '${current.name}, installs ${method.name}, then offers to move your '
        'mods.$extra',
        yes: c.yes,
      )) {
        return 1;
      }
      return _swap(c, f, current, method);
  }
}

/// `cmm uninstall`: removes the loader, leaves the mods where they are.
Future<int> uninstall(Ctx c) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  if (f.loader == LoaderKind.none) {
    c.out.line('No mod loader installed.');
    return 0;
  }
  final current = currentMethod(f);
  if (!c.out.confirm(
    'Remove ${_loaderName(current)} from ${f.gamePath}? Mods stay in place.',
    yes: c.yes,
  )) {
    return 1;
  }
  return _uninstallCurrent(c, f, current);
}

/// `cmm status`: reads the disk only.
Future<int> status(Ctx c) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  printStatus(c, f, currentMethod(f));
  return 0;
}

/// `cmm failed`: mods the last launch's loader logs say failed to load.
Future<int> failed(Ctx c) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  final r = loadReport(f);
  if (r.sources.isEmpty) {
    c.out.line(
      'No loader logs found. Launch the game once with mods installed.',
    );
    return 0;
  }
  c.out.line('From ${r.sources.map(p.basename).join(', ')}:');
  if (r.problems.isEmpty) c.out.log(LogLevel.ok, 'No load problems.');
  for (final x in r.problems) {
    c.out.log(LogLevel.error, x.toString());
  }
  if (r.umm case final u?) {
    c.out.line('UMM loaded ${u.loaded} of ${u.total} mod(s).');
  }
  return 0;
}

/// What `cmm status` prints, and `cmm install` when a loader is already there.
void printStatus(Ctx c, GameFacts f, Method current) {
  final missing = missingLoaderFiles(f);
  final launch = SteamConfig.launchOptionsSet(f.loader);
  final archived = ModStore.scanArchived().length;
  final queued = PendingQueue.load(f.gamePath).length;
  final problems = f.loader == LoaderKind.none
      ? 0
      : loadReport(f).problems.length;
  final rows = [
    ('Game:', f.gamePath),
    (
      'Version:',
      f.version ??
          (f.major != null ? 'v${f.major} (exact version unknown)' : 'unknown'),
    ),
    (
      'Loader:',
      switch (f.loader) {
        LoaderKind.none => 'none',
        LoaderKind.melonLoader => 'MelonLoader (ml)',
        LoaderKind.celestine => 'Celestine (celestine)',
        // Linux has no UMM methods to tell apart.
        LoaderKind.umm when f.os == 'linux' => 'Unity Mod Manager',
        LoaderKind.umm => 'Unity Mod Manager (${current.name})',
      },
    ),
    ('Files:', missing.isEmpty ? 'complete' : 'missing: ${missing.join(', ')}'),
    if (f.loader == LoaderKind.melonLoader || f.loader == LoaderKind.celestine)
      (
        'Launch options:',
        launch == null
            ? 'Steam config not found'
            : (launch ? 'set' : 'not set'),
      ),
    if (f.appleSilicon)
      ('arm64 slice:', f.hasArm64Slice ? 'present' : 'stripped'),
    (
      'Mods:',
      '${ModStore.scanInstalled().length} installed'
          '${archived > 0 ? ', $archived archived' : ''}',
    ),
    if (queued > 0)
      ('Queued:', '$queued change(s) for when the game closes (final pending)'),
    if (problems > 0)
      ('Load problems:', '$problems in the last launch (final failed)'),
  ];
  final w = rows.map((r) => r.$1.length).reduce((a, b) => a > b ? a : b);
  for (final (label, value) in rows) {
    c.out.line('${label.padRight(w)} $value');
  }
}

Future<int> _runLoaderScript(
  Ctx c,
  ScriptCall? call,
  Method m,
  String failed,
) async {
  if (call == null) {
    c.out.line("${m.name} isn't supported on this platform.");
    return 1;
  }
  final code = await c.runScript(
    call: call,
    onLog: c.out.log,
    onSubtitle: c.out.subtitle,
  );
  if (code != 0) {
    c.out.log(LogLevel.error, failed);
    return 1;
  }
  return 0;
}

/// Removes [from], when there is one, then installs [to].
Future<int> _swap(Ctx c, GameFacts f, Method? from, Method to) async {
  if (to == Method.celestine) return _installCelestine(c, f, from);
  if (from != null) {
    final code = await _uninstallCurrent(c, f, from, next: to);
    if (code != 0) return code;
  }
  return _installMethod(c, f, to);
}

/// Downloads Celestine before touching anything, so a failed download leaves
/// [from] in place. Files already in the game folder do when there is
/// nothing to download.
Future<int> _installCelestine(Ctx c, GameFacts f, Method? from) async {
  const m = Method.celestine;
  List<int>? zip;
  Object? why;
  try {
    c.out.subtitle('Downloading Celestine…');
    zip = await CelestineLoader.download(
      f.os,
      onProgress: (x) => c.out.progress('celestine', x),
    );
  } on Exception catch (e) {
    why = e;
  }
  c.out.clearProgress();
  if (zip == null) {
    final reason = why == null
        ? 'Celestine has no public download yet'
        : "Couldn't download Celestine";
    if (!CelestineLoader.present(f.gamePath)) {
      c.out.log(LogLevel.error, '$reason.');
      if (why != null) c.out.log(LogLevel.detail, '$why');
      return 1;
    }
    c.out.log(LogLevel.info, '$reason; using the copy in the game folder.');
  }
  if (from != null && from != m) {
    final code = await _uninstallCurrent(c, f, from, next: m);
    if (code != 0) return code;
  }
  if (zip != null) {
    c.out.line('Installing Celestine into ${f.gamePath}…');
    try {
      CelestineLoader.install(f.gamePath, zip);
    } on Exception catch (e) {
      c.out.log(LogLevel.error, 'Install failed.');
      c.out.log(LogLevel.detail, '$e');
      return 1;
    }
  }
  await _afterInstall(c, f, m);
  return 0;
}

Future<int> _installMethod(Ctx c, GameFacts f, Method m) async {
  c.out.line('Installing ${_loaderName(m)} (${m.name}) into ${f.gamePath}…');
  final code = await _runLoaderScript(
    c,
    InstallScripts.install(m, os: f.os, gamePath: f.gamePath),
    m,
    'Install failed.',
  );
  if (code != 0) return code;
  await _afterInstall(c, f, m);
  return 0;
}

/// Removes [current]. Its launch options stay when [next] is about to
/// replace them, which saves closing Steam twice.
Future<int> _uninstallCurrent(
  Ctx c,
  GameFacts f,
  Method current, {
  Method? next,
}) async {
  if (current == Method.celestine) {
    try {
      CelestineLoader.uninstall(f.gamePath);
    } on Exception catch (e) {
      c.out.log(LogLevel.error, 'Uninstall failed.');
      c.out.log(LogLevel.detail, '$e');
      return 1;
    }
  } else {
    final code = await _runLoaderScript(
      c,
      InstallScripts.uninstall(current, os: f.os, gamePath: f.gamePath),
      current,
      'Uninstall failed.',
    );
    if (code != 0) return code;
  }
  final script = MigrationPlan.launchScript(f.gamePath, current);
  final replaced =
      next != null && MigrationPlan.launchScript(f.gamePath, next) != null;
  if (script != null &&
      !replaced &&
      SteamConfig.launchOptionsSet(f.loader) == true) {
    final o = await _editLaunchOptions(c, SteamConfig.clearLaunchOptions);
    if (o == null) {
      c.out.log(
        LogLevel.info,
        'Remove ${p.basename(script)} from the game\'s Steam launch options, or '
        'it won\'t start.',
      );
    } else if (o.error != null) {
      c.out.log(LogLevel.error, 'Failed to clear Steam launch options.');
      c.out.log(LogLevel.detail, o.error!);
    } else if (o.updated > 0) {
      c.out.say(LogLevel.ok, Msg.launchOptionsCleared);
    }
  }
  AmmRecord.load(f.gamePath)
    ..method = null
    ..save(f.gamePath);
  return 0;
}

/// Runs [edit] on Steam's config with Steam closed: Steam writes its config
/// back from memory on exit, which would undo the edit. Asks before closing
/// Steam and reopens it after. Null when Steam stays open.
Future<SteamLaunchOptionsOutcome?> _editLaunchOptions(
  Ctx c,
  SteamLaunchOptionsOutcome Function() edit,
) async {
  final running = SteamConfig.isSteamRunning();
  if (running) {
    if (!c.out.confirm(
      'Steam has to close to save the launch options. Close and reopen it now?',
      yes: c.yes,
    )) {
      return null;
    }
    c.out.subtitle('Closing Steam…');
    if (!await SteamConfig.closeSteam()) {
      c.out.say(LogLevel.error, Msg.quitSteam);
      return null;
    }
  }
  final o = edit();
  if (running) {
    await SteamConfig.openSteam();
    c.out.log(LogLevel.info, 'Reopened Steam.');
  }
  return o;
}

/// Points Steam's launch options at [m]'s script; nothing to do without one.
Future<void> applyLaunchOptions(Ctx c, GameFacts f, Method m) async {
  final helper = MigrationPlan.launchScript(f.gamePath, m);
  if (helper == null) return;
  final o = await _editLaunchOptions(
    c,
    () => SteamConfig.setLaunchOptions(helper),
  );
  if (o == null || o.noConfig) {
    c.out.say(LogLevel.info, Msg.launchOptionsManual);
    c.out.log(LogLevel.detail, '"$helper" %command%');
  } else if (o.error != null) {
    c.out.say(LogLevel.error, Msg.launchOptionsFailed);
    c.out.log(LogLevel.detail, o.error!);
  } else if (o.updated > 0) {
    c.out.say(LogLevel.ok, Msg.launchOptionsSet);
  }
}

/// Launch options (ml, Celestine), the offer to move mods between `Mods/` and
/// `UMMMods/`, and the record update.
Future<void> _afterInstall(Ctx c, GameFacts f, Method m) async {
  final record = AmmRecord.load(f.gamePath);
  // The same list the plan showed; clashes stay put rather than overwrite.
  final mv = ModMove.forLoader(f.gamePath, m);

  void move(String question) {
    for (final n in mv.clashes) {
      c.out.log(
        LogLevel.info,
        'Left ${mv.from}/$n where it is: ${mv.to}/ has one too.',
      );
    }
    if (mv.names.isEmpty) return;
    if (!(c.moveMods ?? c.out.confirm(question, yes: c.yes))) return;
    final moved = ModStore.moveMods(
      mv.names,
      p.join(f.gamePath, mv.from),
      p.join(f.gamePath, mv.to),
      onError: (name, e) {
        c.out.say(LogLevel.error, Msg.moveFailed, {'name': name});
        c.out.log(LogLevel.detail, e.toString());
      },
    );
    record.movePaths(mv.from, mv.to, moved);
    c.out.say(LogLevel.ok, Msg.movedMods, {'n': '${moved.length}'});
  }

  await applyLaunchOptions(c, f, m);
  if (m == Method.ml) {
    move(
      'Move ${mv.names.length} UMM mod(s) from Mods/ to UMMMods/ so UMMBridge loads them?',
    );
  } else {
    move('Move ${mv.names.length} mod(s) from UMMMods/ back to Mods/?');
    if (mv.melonDlls.isNotEmpty) {
      c.out.line("MelonLoader mods in Mods/ won't load under UMM.");
    }
  }
  record.method = m;
  record.save(f.gamePath);
}
