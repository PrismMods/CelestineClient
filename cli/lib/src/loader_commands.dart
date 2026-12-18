import 'dart:io' show File, Platform;

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;

import 'context.dart';
import 'doctor.dart';
import 'msg.dart';

String _loaderName(Method m) => MigrationPlan.loaderName(m);

/// What installing [to] over [from] will do. NeoUMM's own program is
/// downloaded to ask it, and throws when it can't go in.
Future<MigrationPlan> planFor(
  GameFacts f,
  Method? from,
  Method to, {
  void Function(double)? onProgress,
}) async => MigrationPlan.of(
  f.gamePath,
  from: from,
  to: to,
  neo: to == Method.neoumm && from != to
      ? await NeoUmmLoader.plan(
          await NeoUmmLoader.program(onProgress: onProgress),
          f.gamePath,
        )
      : const [],
);

/// Prints what installing [to] over [from] will do. An exit code stops there:
/// with [dryRun], or when there is no plan to carry out.
Future<int?> _showPlan(
  Ctx c,
  GameFacts f,
  Method? from,
  Method to,
  bool dryRun,
) async {
  final MigrationPlan plan;
  try {
    if (to == Method.neoumm) c.out.subtitle('Downloading NeoUMM…');
    plan = await planFor(f, from, to, onProgress: (x) => c.out.progress('neoumm', x));
  } on Exception catch (e) {
    c.out.clearProgress();
    c.out.log(LogLevel.error, "Couldn't prepare ${_loaderName(to)}. Nothing changed.");
    c.out.log(LogLevel.detail, '$e');
    return 1;
  }
  c.out.clearProgress();
  c.out.line(dryRun ? 'Would:' : 'This will:');
  for (final (i, s) in plan.steps.indexed) {
    c.out.log(LogLevel.detail, '${i + 1}. $s');
  }
  for (final w in plan.warnings) {
    c.out.log(LogLevel.info, w);
  }
  if (!dryRun) return null;
  c.out.line('Nothing changed (--dry-run).');
  return 0;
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

/// Says to close the game first; true while it runs.
bool gameRuns(Ctx c) {
  if (!GameProcess.isRunning()) return false;
  c.out.say(LogLevel.error, Msg.closeGame);
  return true;
}

/// [f]'s load problems, from the loader that runs: Celestine writes its own
/// report, the others only logs.
LoadReport loadReport(GameFacts f) => f.loader == LoaderKind.celestine
    ? LoadReport.celestine(f.gamePath)
    : LoadReport.read(f.gamePath);

/// `cmm install [--ml|--native|--rosetta|--celestine|--neoumm] [--dry-run]`. With a loader
/// present it only prints the status.
Future<int> install(Ctx c, {Method? method, bool dryRun = false}) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  if (f.loader != LoaderKind.none) {
    final current = currentMethod(f);
    printStatus(c, f, current);
    if (method != null && method != current) {
      c.out.line('To switch, run: cmm reinstall --${method.name}');
    }
    return 0;
  }
  if (await Awc.active(f.gamePath)) {
    if (method != null && method != Method.native) {
      c.out.log(LogLevel.error,'AWC requires native Unity Mod Manager.');
      return 1;
    }
    method = Method.native;
  }
  var fallback = c.config.defaultMethod;
  if (method == null && f.major != 1 && !f.isV2 && fallback == Method.celestine) {
    fallback = await _celestineOr(c, f, Method.ml);
  }
  final d = resolveInstall(f, requested: method, fallback: fallback);
  switch (d) {
    case Refuse(:final message):
      c.out.log(LogLevel.error, message);
      return 1;
    case Proceed(:final method, :final confirm):
      if (await _showPlan(c, f, null, method, dryRun) case final code?) return code;
      if (confirm != null && !c.out.confirm(confirm, yes: c.yes)) return 1;
      return _swap(c, f, null, method);
  }
}

/// Celestine when it can be had, else [other]. An unreachable GitHub counts as
/// had, so its own error gets shown.
Future<Method> _celestineOr(Ctx c, GameFacts f, Method other) async {
  if (CelestineLoader.present(f.gamePath)) return Method.celestine;
  try {
    if (await CelestineLoader.available(f.os)) return Method.celestine;
  } on Exception {
    return Method.celestine;
  }
  c.out.log(
    LogLevel.info,
    'Celestine has no download for this system yet; using ${_loaderName(other)}.',
  );
  return other;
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
  if (target != Method.native && await Awc.active(f.gamePath)) {
    c.out.log(LogLevel.error,'AWC requires native Unity Mod Manager.');
    return 1;
  }
  if (target == current) {
    if (await _showPlan(c, f, current, current, dryRun) case final code?) return code;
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
    if (VersionSwap.hasState(f.gamePath) || f.major == 1) {
      c.out.log(LogLevel.error, 'This binary has no arm64 support. Check the saved build in the Loader tab.');
      return 1;
    }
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
    c.out.line('Then run: cmm install --${target.name}');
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
      if (await _showPlan(c, f, current, method, dryRun) case final code?) return code;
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
  final code = await _uninstallCurrent(c, f, current);
  if (code == 0) cleanUp(c, f, LoaderKind.none, only: f.loader);
  return code;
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
  final found = examine(f);
  final info = loaderInfo(f);
  final version = info.version == null ? '' : ' ${info.version}';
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
        LoaderKind.melonLoader => 'MelonLoader$version (ml)',
        LoaderKind.celestine => 'Celestine$version (celestine)',
        LoaderKind.neoumm => 'NeoUMM$version (neoumm)',
        // Linux has no UMM methods to tell apart.
        LoaderKind.umm when f.os == 'linux' => 'Unity Mod Manager$version',
        LoaderKind.umm => 'Unity Mod Manager$version (${current.name})',
      },
    ),
    if (info.copy case final copy?)
      (
        'Copy:',
        switch (copy) {
          LoaderCopy.official => 'official, by newman55',
          LoaderCopy.kkorenn => 'modified by koren',
          LoaderCopy.neoumm => 'official, by modlist.org',
          LoaderCopy.prism => 'by PrismMods',
        },
      ),
    ('Files:', missing.isEmpty ? 'complete' : 'missing: ${missing.join(', ')}'),
    if (f.loader != LoaderKind.none &&
        MigrationPlan.installedScript(f.gamePath, current) != null)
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
      ('Queued:', '$queued change(s) for when the game closes (cmm pending)'),
    if (problems > 0)
      ('Load problems:', '$problems in the last launch (cmm failed)'),
    if (found.isNotEmpty) ('Doctor:', '${found.length} to look at (cmm doctor)'),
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
  if (gameRuns(c)) return 1;
  final code = await _replace(c, f, from, to);
  if (code == 0) c.out.say(LogLevel.info, Msg.modsCanCrash);
  return code;
}

Future<int> _replace(Ctx c, GameFacts f, Method? from, Method to) async {
  if (to == Method.celestine) return _installCelestine(c, f, from);
  if (to == Method.neoumm) return _installNeoUmm(c, f, from);
  // Holds which mods are on; the classic patch's uninstaller deletes it. The
  // other install scripts replace the loader themselves and need no uninstall,
  // which would leave no loader if the download then failed.
  final params = File(
    p.join(GamePaths.dataDir, 'Managed', 'UnityModManager', 'Params.xml'),
  );
  final kept = from == to && to == Method.rosetta && params.existsSync()
      ? params.readAsBytesSync()
      : null;
  if (from != null && (from != to || to == Method.rosetta)) {
    final code = await _uninstallCurrent(c, f, from, next: to);
    if (code != 0) return code;
  }
  // Before: UMM can't go in beside an idle MelonLoader. After: moving the
  // mods may have emptied a folder.
  if (from != to) cleanUp(c, f, loaderOf(to));
  final code = await _installMethod(c, f, to);
  if (kept != null && !params.existsSync()) {
    params
      ..createSync(recursive: true)
      ..writeAsBytesSync(kept);
  }
  if (code == 0 && from != to) cleanUp(c, f, loaderOf(to));
  return code;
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
        ? 'Celestine has no download for this system yet'
        : "Couldn't download Celestine";
    if (!CelestineLoader.present(f.gamePath)) {
      c.out.log(LogLevel.error, '$reason.');
      if (why != null) c.out.log(LogLevel.detail, '$why');
      return 1;
    }
    c.out.log(LogLevel.info, '$reason; using the copy in the game folder.');
  }
  if (f.os == 'macos' && f.major == 1 && !CelestineLoader.supportsLegacy(f.gamePath, zip)) {
    c.out.log(LogLevel.error, 'This Celestine package lacks the compatibility libraries for ADOFAI 1.16.0.');
    return 1;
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
  if (from != m) {
    if (ummBeside(f, m)) await removeUmm(c, f);
    cleanUp(c, f, LoaderKind.celestine);
  }
  return 0;
}

/// Has NeoUMM's own program replace the loader and move the mods. UMM and
/// Celestine go first, with their own uninstallers; MelonLoader is left to it,
/// since it looks there for the libraries each mod uses.
Future<int> _installNeoUmm(Ctx c, GameFacts f, Method? from) async {
  const m = Method.neoumm;
  try {
    final program = await NeoUmmLoader.program(
      onProgress: (x) => c.out.progress('neoumm', x),
    );
    c.out.clearProgress();
    final steps = from == m
        ? const <NeoStep>[]
        : await NeoUmmLoader.plan(program, f.gamePath);
    if (from != null && from != m && from != Method.ml) {
      final code = await _uninstallCurrent(c, f, from, next: m);
      if (code != 0) return code;
    }
    if (from != m && ummBeside(f, m)) {
      final code = await removeUmm(c, f);
      if (code != 0) return code;
    }
    c.out.line('Installing NeoUMM into ${f.gamePath}…');
    // Loaded first: loading drops mods whose files are gone.
    final record = AmmRecord.load(f.gamePath);
    await NeoUmmLoader.install(program, f.gamePath);
    record
      ..follow(steps)
      ..save(f.gamePath);
  } on Exception catch (e) {
    c.out.clearProgress();
    c.out.log(LogLevel.error, 'Install failed.');
    c.out.log(LogLevel.detail, '$e');
    return 1;
  }
  foldDlls(c, f);
  await _afterInstall(c, f, m);
  if (from != m) cleanUp(c, f, LoaderKind.neoumm);
  return 0;
}

/// Gives MelonLoader mods that lie loose in `Mods/` a folder of their own,
/// which NeoUMM needs. False when that failed.
bool foldDlls(Ctx c, GameFacts f) {
  final record = AmmRecord.load(f.gamePath);
  try {
    final steps = NeoUmmLoader.foldDlls(f.gamePath);
    if (steps.isEmpty) return true;
    record
      ..follow(steps)
      ..save(f.gamePath);
    c.out.say(LogLevel.ok, Msg.movedMods, {'n': '${steps.length}'});
    return true;
  } on Exception catch (e) {
    c.out.log(LogLevel.error, "Couldn't move the mods.");
    c.out.log(LogLevel.detail, '$e');
    return false;
  }
}

/// Takes out what loaders other than [current] left behind; nothing when the
/// folder is clean. A failure undoes itself and only gets reported: the
/// loader change before it worked.
bool cleanUp(Ctx c, GameFacts f, LoaderKind current, {LoaderKind? only}) {
  final left = Leftovers.of(f.gamePath, current)
    ..removeWhere((k, _) => only != null && k != only);
  if (left.isEmpty) return true;
  final names = {'names': left.keys.map((k) => Leftovers.names[k]).join(', ')};
  try {
    Leftovers.clean(f.gamePath, left);
  } on Exception catch (e) {
    c.out.say(LogLevel.error, Msg.cleanUpFailed, names);
    c.out.log(LogLevel.detail, '$e');
    return false;
  }
  c.out.say(LogLevel.ok, Msg.cleanedUp, names);
  return true;
}

/// Whether UMM is still patched into the game under [m]. On Linux UMMBridge
/// keeps its own copy of UMM in that place while MelonLoader is there.
bool ummBeside(GameFacts f, Method m) =>
    loaderOf(m) != LoaderKind.umm &&
    GamePaths.isUMMInstalled() &&
    !(f.os == 'linux' && GamePaths.hasMelonLoader());

/// Unpatches UMM with its own uninstaller.
Future<int> removeUmm(Ctx c, GameFacts f) {
  final m = inferMethod(
    loader: LoaderKind.umm,
    isV2: f.isV2,
    appleSilicon: f.appleSilicon,
    hasArm64Slice: f.hasArm64Slice,
  );
  return _runLoaderScript(
    c,
    InstallScripts.uninstall(m, os: f.os, gamePath: f.gamePath),
    m,
    'Uninstall failed.',
  );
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
  if (gameRuns(c)) return 1;
  // Read first: without the files, NeoUMM's script looks like Celestine's.
  final started = SteamConfig.launchOptionsSet(f.loader) == true;
  if (current == Method.celestine || current == Method.neoumm) {
    try {
      current == Method.neoumm
          ? NeoUmmLoader.uninstall(f.gamePath)
          : CelestineLoader.uninstall(f.gamePath);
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
  if (script != null && !replaced && started) {
    await clearLaunchOptions(c);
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
    if (gameRuns(c)) return null;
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
  try {
    return edit();
  } finally {
    if (running) {
      if (Platform.isMacOS) c.out.steamRestart();
      await SteamConfig.openSteam();
      c.out.log(LogLevel.info, 'Reopened Steam.');
    }
  }
}

/// Even without a loader the launch script records the selected build's branch.
/// Leave unrelated Steam options alone on a clean Steam installation.
Future<void> refreshUnmoddedLaunch(Ctx c) async {
  if (SteamConfig.startsHub() ||
      VersionSwap.read(GamePaths.gamePath) != null ||
      SteamConfig.launchLoader() != null) {
    await clearLaunchOptions(c);
  }
}

/// Takes the loader's script out of Steam's launch options, or out of the hub when Steam starts that.
Future<void> clearLaunchOptions(Ctx c) async {
  if (GamePaths.editor != null) return;
  // Steam starts the hub: it starts the game alone from now on, and Steam stays open.
  if (SteamConfig.startsHub()) {
    SteamConfig.writeHub(null);
    return;
  }
  // A downloaded build in place still starts through the hub, which tells the game the branch it came from.
  if (VersionSwap.read(GamePaths.gamePath) != null) {
    SteamConfig.writeHub(null);
    return _startHub(c);
  }
  final o = await _editLaunchOptions(c, SteamConfig.clearLaunchOptions);
  if (o == null) {
    c.out.log(
      LogLevel.info,
      'Take the .sh script out of the game\'s Steam launch options, or it '
      'won\'t start.',
    );
  } else if (o.error != null) {
    c.out.log(LogLevel.error, 'Failed to clear Steam launch options.');
    c.out.log(LogLevel.detail, o.error!);
  } else if (o.updated > 0) {
    c.out.say(LogLevel.ok, Msg.launchOptionsCleared);
  }
}

/// Points Steam's launch options at [m]'s script, through CamDisplay's launcher
/// while that mod is in use; nothing to do without either.
Future<void> applyLaunchOptions(Ctx c, GameFacts f, Method m) async {
  if (GamePaths.editor != null) return;
  final helper = MigrationPlan.installedScript(f.gamePath, m);
  final launcher = CamDisplay.wantsLauncher ? CamDisplay.launcherPath : null;
  if (helper == null && launcher == null) return;
  // Steam's launch options start the hub, so the next switch of loader or instance only rewrites the hub.
  SteamConfig.writeHub(helper, launcher: launcher);
  await _startHub(c);
}

/// Points Steam's launch options at the hub, once.
Future<void> _startHub(Ctx c) async {
  final hub = SteamConfig.hubPath;
  if (SteamConfig.launchOptionsReady(hub)) return;
  final o = await _editLaunchOptions(c, () => SteamConfig.setLaunchOptions(hub));
  if (o == null || o.noConfig) {
    c.out.say(LogLevel.info, Msg.launchOptionsManual);
    c.out.log(LogLevel.detail, SteamConfig.withHelper('', hub));
  } else if (o.error != null) {
    c.out.say(LogLevel.error, Msg.launchOptionsFailed);
    c.out.log(LogLevel.detail, o.error!);
  } else if (o.updated > 0) {
    c.out.say(LogLevel.ok, Msg.launchOptionsSet);
  }
}

/// Launch options (ml, Celestine), moving mods between `Mods/` and `UMMMods/`,
/// and the record update.
Future<void> _afterInstall(Ctx c, GameFacts f, Method m) async {
  await applyLaunchOptions(c, f, m);
  final mv = offerMove(c, f, m);
  if (mv.melonDlls.isNotEmpty) {
    c.out.line(MigrationPlan.melonWarning(m, mv.melonDlls));
  }
  AmmRecord.load(f.gamePath)
    ..method = m
    ..save(f.gamePath);
}

/// Moves the mods [m] doesn't see to the folder it reads, the same list the
/// plan showed; clashes stay put rather than overwrite. MelonLoader runs no UMM
/// mod from `Mods/`, so it doesn't ask; the others do.
ModMove offerMove(Ctx c, GameFacts f, Method m) {
  final mv = ModMove.forLoader(f.gamePath, m);
  for (final n in mv.clashes) {
    c.out.log(
      LogLevel.info,
      'Left ${mv.from}/$n where it is: ${mv.to}/ has one too.',
    );
  }
  if (mv.names.isEmpty) return mv;
  final question = 'Move ${mv.names.length} mod(s) from UMMMods/ back to Mods/?';
  if (m != Method.ml && !(c.moveMods ?? c.out.confirm(question, yes: c.yes))) {
    return mv;
  }
  // Loaded first: loading drops mods whose files are gone.
  final record = AmmRecord.load(f.gamePath);
  final moved = ModStore.moveMods(
    mv.names,
    p.join(f.gamePath, mv.from),
    p.join(f.gamePath, mv.to),
    onError: (name, e) {
      c.out.say(LogLevel.error, Msg.moveFailed, {'name': name});
      c.out.log(LogLevel.detail, e.toString());
    },
  );
  record
    ..movePaths(mv.from, mv.to, moved)
    ..save(f.gamePath);
  c.out.say(LogLevel.ok, Msg.movedMods, {'n': '${moved.length}'});
  return mv;
}
