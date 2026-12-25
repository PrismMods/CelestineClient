import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;

import '../context.dart';
import '../doctor.dart';
import '../history_commands.dart';
import '../loader_commands.dart';
import '../mod_commands.dart';
import '../msg.dart';
import '../pending_commands.dart';
import '../report_command.dart';
import '../update_command.dart';
import 'server.dart';

/// An argument that is missing or the wrong type.
class _BadArg implements Exception {
  final String message;
  _BadArg(this.message);
}

String _str(Map<String, Object?> a, String k) {
  final v = a[k];
  if (v is String && v.isNotEmpty) return v;
  throw _BadArg('"$k" must be a non-empty string.');
}

/// `slug`, else `name`.
String _slugOrName(Map<String, Object?> a) =>
    _str(a, a['slug'] != null ? 'slug' : 'name');

bool? _optBool(Map<String, Object?> a, String k) => switch (a[k]) {
  null => null,
  final bool b => b,
  _ => throw _BadArg('"$k" must be true or false.'),
};

List<String> _strings(Map<String, Object?> a, String k) => switch (a[k]) {
  final List l when l.every((e) => e is String) => l.cast<String>(),
  _ => throw _BadArg('"$k" must be a list of strings.'),
};

Method _method(Map<String, Object?> a) =>
    Method.parse(_str(a, 'method')) ??
    (throw _BadArg('"method" must be ml, native, rosetta, umm, celestine or neoumm.'));

/// Bad arguments log an error and give code 2; they never throw out.
Job _job(Future<int> Function(Ctx c, Map<String, Object?> a) body) =>
    (c, a) async {
      try {
        return await body(c, a);
      } on _BadArg catch (e) {
        c.out.log(LogLevel.error, e.message);
        return 2;
      }
    };

/// Says the first key, runs [run], then reads the game again: [ok] when
/// [landed] holds, [failed] on a non-zero code, nothing when the command
/// finished without the change (it printed what to do next).
Future<int> _announced(
  Ctx c,
  String loader,
  (Msg, Msg, Msg) keys,
  bool Function(GameFacts) landed,
  Future<int> Function() run,
) async {
  final name = {'name': loader};
  c.out.say(LogLevel.info, keys.$1, name);
  final code = await run();
  final now = await c.facts();
  // So Unity Mod Manager can switch mods while the game runs; also after a failure, which may have changed the loader.
  if (now.found && !await Awc.active(now.gamePath)) UmmLink.ensure(now.gamePath, now.loader);
  if (code != 0) {
    c.out.say(LogLevel.error, keys.$3, name);
  } else if (landed(now)) {
    c.out.say(LogLevel.ok, keys.$2, name);
  }
  return code;
}

Future<int> _loaderInstall(
  Ctx c,
  Map<String, Object?> a, {
  required bool re,
}) async {
  final m = _method(a);
  final cc = c.copyWith(moveMods: _optBool(a, 'moveMods'));
  final name = MigrationPlan.loaderName(m);
  final f = await c.facts();
  if (f.found) {
    if (m != Method.native && await Awc.active(f.gamePath)) {
      c.out.log(LogLevel.error,'AWC requires native Unity Mod Manager.');
      return 1;
    }
    // A plain install over a loader only prints the status.
    if (!re && f.loader != LoaderKind.none) {
      c.out.say(LogLevel.info, switch (f.loader) {
        LoaderKind.melonLoader => Msg.skipMelon,
        LoaderKind.celestine => Msg.skipCelestine,
        LoaderKind.neoumm => Msg.skipNeoUmm,
        _ => Msg.skipUmm,
      });
      final code = await install(cc, method: m);
      // The old GUI pointed Steam at the helper again over an existing one.
      if (code == 0) await applyLaunchOptions(c, f, currentMethod(f));
      return code;
    }
    if (m != Method.celestine &&
        m != Method.neoumm &&
        InstallScripts.install(m, os: f.os, gamePath: f.gamePath) == null) {
      c.out.say(LogLevel.error, Msg.unsupported, {'name': name});
      return 1;
    }
  }
  return _announced(
    c,
    name,
    (Msg.installing, Msg.installed, Msg.installFailed),
    (f) => f.loader != LoaderKind.none,
    () => re ? reinstall(cc, method: m) : install(cc, method: m),
  );
}

/// The current loader again, in its newest version; mods stay where they are.
Future<int> _loaderUpdate(Ctx c, Map<String, Object?> a) async {
  final f = await c.facts();
  if (!gameFound(c, f) || f.loader == LoaderKind.none) return 1;
  return _loaderInstall(c, {
    'method': currentMethod(f).name,
    'moveMods': false,
  }, re: true);
}

Future<int> _loaderUninstall(Ctx c, Map<String, Object?> a) async {
  final f = await c.facts();
  if (!f.found || f.loader == LoaderKind.none) return uninstall(c);
  final m = currentMethod(f);
  final name = MigrationPlan.loaderName(m);
  if (m != Method.celestine &&
      m != Method.neoumm &&
      InstallScripts.uninstall(m, os: f.os, gamePath: f.gamePath) == null) {
    c.out.say(LogLevel.error, Msg.unsupported, {'name': name});
    return 1;
  }
  return _announced(
    c,
    name,
    (Msg.uninstalling, Msg.uninstalled, Msg.uninstallFailed),
    // Another loader's files may have sat beside it, idle.
    (now) => now.loader != f.loader,
    () => uninstall(c),
  );
}

/// Turns a mod off: archives it. While the game runs, switched off in game when
/// Celestine can do that live, else queued.
Future<int> _modOff(Ctx c, Map<String, Object?> a) async {
  final name = _slugOrName(a);
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  if (await switchLive(c, f, name, on: false)) return 0;
  if (queueIfRunning(c, f.gamePath, PendingOp('mr', [name, '--keep']))) {
    return 0;
  }
  return remove(c, [name], keep: true);
}

/// Deletes a turned-off mod's archive entry for good, as the old GUI's
/// Archived view did: not journaled, and never queued, since the archive is
/// outside Mods/.
Future<int> _modDelete(Ctx c, Map<String, Object?> a) async {
  final key = _str(a, 'key');
  final entry = ModStore.scanArchived().where((x) => x.key == key).firstOrNull;
  if (entry == null) {
    c.out.log(LogLevel.error, 'Nothing archived as "$key".');
    return 1;
  }
  ModStore.deleteArchived(entry);
  c.out.log(LogLevel.ok, '${entry.name}: deleted');
  return 0;
}

/// Home's Play: makes the queued changes, then starts the game through Steam
/// so its launch options apply, or by itself when `steam` is false. A change
/// that fails keeps the game closed, so its error is seen. A job, so it never
/// starts the game halfway through another change.
Future<int> _play(Ctx c, Map<String, Object?> a) async {
  final steam = _optBool(a, 'steam') ?? true;
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  if (GameProcess.isRunning()) return 0;
  if (PendingQueue.load(f.gamePath).isNotEmpty) {
    final code = await pending(c, 'apply');
    if (code != 0) return code;
  }
  if (!await Awc.active(f.gamePath)) UmmLink.ensure(f.gamePath, f.loader);
  // macOS would end it without a word.
  if (CamDisplay.signatureBroken && await repairSignature(c) != 0) return 1;
  // A Steam update or verify brings 7th Beat's signature back.
  _sign(c, f.gamePath, create: false);
  final legacy = LegacyOffset(f.gamePath);
  try {
    if (legacy.applies) legacy.beforeLaunch(await LegacyOffset.outputDevice());
  } on FileSystemException {
    // Plays with the offset the game has.
  }
  if (steam
      ? await GameProcess.launch()
      : await GameProcess.launchDirect(f.gamePath, f.loader)) {
    return 0;
  }
  c.out.say(
    LogLevel.error,
    steam ? Msg.launchFailed : Msg.launchDirectFailed,
  );
  return 1;
}

bool _profileReady(Ctx c, String game) {
  if (GameProcess.isRunning()) {
    c.out.say(LogLevel.error, Msg.closeGame);
    return false;
  }
  if (PendingQueue.load(game).isNotEmpty) {
    c.out.log(LogLevel.error,'Apply or cancel queued changes before switching profiles.');
    return false;
  }
  return true;
}

Future<void> _profileLaunch(Ctx c) async {
  if (!SteamDepot.supported || AppManifest.overridePath != null) return;
  final f = await c.facts();
  if (f.loader != LoaderKind.none && MigrationPlan.installedScript(f.gamePath,currentMethod(f)) != null) {
    await applyLaunchOptions(c,f,currentMethod(f));
  } else {
    await refreshUnmoddedLaunch(c);
  }
}

Future<int> _instanceFiles(Ctx c, Map<String, Object?> args) async {
  final game = (await c.facts()).gamePath;
  final id = _str(args, 'build');
  final restore = _optBool(args, 'restore') ?? false;
  final steam = await AppManifest.readSteam(game);
  final swap = VersionSwap.read(game);
  if (!SteamDepot.supported || swap == null || swap.build != id || swap.steamBuild != steam?.buildId ||
      InstanceProfiles(game, id).active != _str(args, 'profile')) {
    c.out.log(LogLevel.error, 'The active instance or profile changed. Reopen Instances.');
    return 1;
  }
  if (!_profileReady(c, game)) return 1;
  try {
    final build = {'build': swap.label};
    if (!restore) {
      final same = swap.matchesSavedFiles(game);
      c.out.say(same ? LogLevel.ok : LogLevel.info, same ? Msg.filesMatch : Msg.filesDiffer, build);
    } else {
      final path = swap.restoreSavedFiles(game);
      c.out.say(LogLevel.ok, Msg.filesRestored, {...build, 'path': path});
    }
    return 0;
  } on FileSystemException catch (e) {
    c.out.log(LogLevel.error, e.toString());
    return 1;
  }
}

Future<int> _moveMods(Ctx c, Map<String, Object?> a) async {
  final f = await c.facts();
  final game = GamePaths.editor?.game ?? f.gamePath;
  if (!gameFound(c, f) || !SteamDepot.supported || !_profileReady(c, game)) return 1;
  final steam = await AppManifest.readSteam(game);
  final current = await AppManifest.read(f.gamePath);
  final live = await AppManifest.read(game);
  final source = _str(a, 'build'), target = _str(a, 'target');
  final local = VersionSwap.instances(game).where((b) => b.id == target).firstOrNull;
  if (steam == null || current?.buildId != source || source == target || Awc.matches(current) ||
      (target == steam.buildId ? Awc.matches(steam) : local == null || local.branch.toLowerCase().startsWith('awc'))) {
    c.out.log(LogLevel.error, 'Unavailable instance. Reopen Instances.');
    return 1;
  }
  final toLive = target == live?.buildId;
  if (toLive && GameProcess.liveRunning()) {
    c.out.say(LogLevel.error, Msg.closeGame);
    return 1;
  }
  final dest = InstanceProfiles(game, target);
  if (InstanceProfiles(game, source).active != _str(a, 'profile') || dest.active != _str(a, 'destinationProfile')) {
    c.out.log(LogLevel.error, 'Profile changed. Reopen Instances.');
    return 1;
  }
  try {
    if (!toLive) dest.editSnapshot(local: target != steam.buildId);
    moveInstanceMods(f.gamePath, dest, f.loader, _strings(a, 'refs'), _strings(a, 'archives'), toLive: toLive);
    return 0;
  } on StateError catch (e) {
    c.out.log(LogLevel.error, e.message);
    return 1;
  }
}

Future<int> _profile(Ctx c,Map<String,Object?> a) async {
  final f=await c.facts();
  if (!gameFound(c,f) || !SteamDepot.supported || !_profileReady(c,f.gamePath)) return 1;
  final current=await AppManifest.read(f.gamePath);
  if (current?.buildId != _str(a,'build')) {
    c.out.log(LogLevel.error,'Active instance changed. Reopen Instances.');
    return 1;
  }
  if (Awc.matches(current)) {
    c.out.log(LogLevel.error, 'Profiles are disabled on the AWC branch.');
    return 1;
  }
  final editor = GamePaths.editor;
  final profiles=InstanceProfiles(editor?.game ?? f.gamePath,current!.buildId);
  final name=_str(a,'name').trim();
  if (_optBool(a, 'delete') == true) {
    try {
      profiles.delete(name, live: editor == null);
    } on ArgumentError catch (e) {
      c.out.log(LogLevel.error, '${e.message}');
      return 1;
    }
    if (editor == null) await _profileLaunch(c);
  } else if (a['renameFrom'] != null) {
    profiles.renameActive(_str(a, 'renameFrom'), name);
  } else if (editor != null) {
    final create = _optBool(a, 'create') == true;
    final blank = create && _optBool(a, 'blank') == true;
    profiles.editSnapshot(local: current.older, name: name, blank: blank, duplicate: create && !blank);
  } else if (_optBool(a,'create') == true) {
    if (_optBool(a, 'blank') == true) {
      profiles.createEmpty(name, local: current.older);
      await _profileLaunch(c);
    } else {
      profiles.save(duplicate:name);
    }
  } else if (name!=profiles.active) {
    profiles.save();
    profiles.restore(name:name);
    await _profileLaunch(c);
  }
  return 0;
}

/// Has Steam download an older public game build with the account it is signed in to (see [SteamDepot]) and swaps it
/// into the game folder; the files it replaces are kept for [_gameVersionBack].
Future<int> _gameVersion(Ctx c, Map<String, Object?> a) async {
  final id = _str(a, 'build');
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  if (!SteamDepot.supported) {
    c.out.say(LogLevel.error, Msg.versionNotHere);
    return 1;
  }
  if (GameProcess.isRunning()) {
    c.out.say(LogLevel.error, Msg.closeGame);
    return 1;
  }
  final steam = await AppManifest.readSteam(f.gamePath);
  // Another older build in already goes back once this one is downloaded.
  final swapped = (await AppManifest.read(f.gamePath))?.older ?? false;
  final cached = VersionSwap.instances(f.gamePath).where((b) => b.id == id).firstOrNull;
  final compat = cached == null ? await ModCompat.load() : null;
  if (steam == null || (cached == null && compat == null)) {
    c.out.say(LogLevel.error, Msg.versionNoList);
    return 1;
  }
  // A public branch's build is followed, so a newer one on that branch shows as its update; the game is told public.
  final branch = cached == null ? branchBuilds(compat!, steam).where((b) => b.id == id).firstOrNull : null;
  final follows = branch?.branch;
  final b = cached ?? (branch != null ? Build(branch.id, branch.version, branch.release, 'public', branch.manifest)
      : switchable(compat!, steam).where((b) => b.id == id).firstOrNull);
  // Updating an instance: [replaces] is the build it had, whose profiles carry over and whose files go.
  final replaces = a['replaces'] == null ? null : _str(a, 'replaces');
  if (replaces != null && (cached != null || replaces == id || replaces == steam.buildId ||
      !VersionSwap.instances(f.gamePath).any((x) => x.id == replaces))) {
    c.out.log(LogLevel.error, 'Instance changed. Reopen Instances.');
    return 1;
  }
  if (b == null) {
    c.out.log(LogLevel.error, 'Not a public game version: $id');
    return 1;
  }
  bool conflict() {
    final local = VersionSwap.instances(f.gamePath);
    if (id == steam.buildId) return true;
    if (cached == null && steam.branch == 'public' && compat!.builds.any((x) => x.id == steam.buildId && gameLabel(x) == gameLabel(b))) return true;
    if (cached == null && local.any((x) => x.id == id || gameLabel(x) == gameLabel(b))) return true;
    if (replaces == null) return false;
    return Directory(InstanceProfiles(f.gamePath, id).root).existsSync() ||
        !local.any((x) => x.id == replaces && x.branch == 'public');
  }
  if (conflict()) {
    c.out.log(LogLevel.error, 'This version already has an instance or saved profiles. Reopen Instances.');
    return 1;
  }
  final build = {'build': gameLabel(b)};
  // A swap Steam has since replaced is out of date.
  if (!swapped && VersionSwap.read(f.gamePath) != null) VersionSwap.discard(f.gamePath);
  if (cached == null) c.out.say(LogLevel.info, Msg.versionDownloading, build);
  final String? dir;
  try {
    dir = cached != null ? VersionSwap.stage(f.gamePath, cached) : await SteamDepot.download(b,
        onLine: (l) => c.out.log(LogLevel.detail, l),
        onProgress: (x) => c.out.progress('Downloading ADOFAI ${gameLabel(b)} from Steam', x));
  } on FileSystemException catch (e) {
    c.out.log(LogLevel.error, '$e');
    return 1;
  } on SteamDepotException catch (e) {
    c.out.log(LogLevel.detail, '$e');
    c.out.say(LogLevel.error, e.started ? Msg.versionDownloadFailed : Msg.versionNoSteam, build);
    return 1;
  }
  if (dir == null) {
    c.out.say(LogLevel.info, Msg.versionStopped);
    return 1;
  }
  if (GameProcess.isRunning()) {
    c.out.say(LogLevel.error, Msg.closeGame);
    return 1;
  }
  try {
    if (!_profileReady(c,f.gamePath)) return 1;
    final live=await AppManifest.read(f.gamePath);
    if (live==null || (await AppManifest.readSteam(f.gamePath))?.buildId != steam.buildId || conflict()) return 1;
    VersionSwap.prepareDownload(dir);
    if (replaces != null && replaces != live.buildId) {
      final game = f.gamePath;
      VersionSwap.keepDownload(game, dir, b, follows: follows);
      try {
        if (Directory(InstanceProfiles(game, replaces).root).existsSync() &&
            !InstanceProfiles.rename(game, replaces, b.id, source: dir)) {
          throw const FileSystemException('Destination profiles changed.');
        }
      } catch (_) {
        if (!Directory(InstanceProfiles(game, b.id).root).existsSync()) {
          VersionSwap.removeInstance(game, b.id, steam.buildId);
        }
        rethrow;
      }
      VersionSwap.removeInstance(game, replaces, steam.buildId);
      Playtime.rename(game, replaces, b.id);
      c.out.say(LogLevel.ok, Msg.versionKept, {...build, 'branch': follows ?? b.branch});
      return 0;
    }
    InstanceProfiles(f.gamePath,live.buildId).save();
    if (swapped) VersionSwap.keepActive(f.gamePath);
  } on IOException catch (e) {
    c.out.log(LogLevel.detail, '$e');
    c.out.say(LogLevel.error, Msg.versionSwapFailed);
    return 1;
  }
  var carried = false;
  try {
    if (swapped) VersionSwap.back(f.gamePath);
    VersionSwap.swapIn(f.gamePath, dir, b, steam.buildId, follows: follows);
    if (replaces != null) {
      final source = InstanceProfiles(f.gamePath, replaces);
      carried = !Directory(source.root).existsSync() || InstanceProfiles.rename(f.gamePath, replaces, b.id);
      if (!carried) throw const FileSystemException('Destination profiles changed.');
    }
    InstanceProfiles(f.gamePath,b.id).restore();
  } on FileSystemException catch (e) {
    c.out.log(LogLevel.detail, '$e');
    VersionSwap.back(f.gamePath);
    InstanceProfiles(f.gamePath,steam.buildId).restore();
    await _profileLaunch(c);
    c.out.say(LogLevel.error, Msg.versionSwapFailed);
    return 1;
  }
  _sign(c, f.gamePath);
  await _profileLaunch(c);
  // The old build goes only once its profiles live on in the new one.
  if (replaces != null && carried) {
    Playtime.rename(f.gamePath, replaces, b.id);
    try {
      VersionSwap.removeInstance(f.gamePath, replaces, steam.buildId);
    } on FileSystemException catch (e) {
      c.out.log(LogLevel.detail, '$e');
    }
  }
  c.out.say(LogLevel.ok, Msg.versionIn, build);
  return 0;
}

/// Keeps a copy of Steam's own private-branch build as an instance, so Steam can change branch without losing it.
Future<int> _gameVersionKeep(Ctx c, Map<String, Object?> a) async {
  final f = await c.facts();
  if (!gameFound(c, f) || !SteamDepot.supported) return 1;
  final steam = await AppManifest.readSteam(f.gamePath);
  final private = await AppManifest.privateBranches(f.gamePath);
  if (steam == null || !private.any((b) => b.name == steam.branch)) {
    c.out.log(LogLevel.error, 'Instance changed. Reopen Instances.');
    return 1;
  }
  // A downloaded build in place: the files there are not Steam's.
  if (VersionSwap.read(f.gamePath) != null) {
    c.out.say(LogLevel.error, Msg.versionKeepUseFirst);
    return 1;
  }
  final known = (await ModCompat.load())?.builds.where((b) => b.id == steam.buildId).firstOrNull;
  final b = Build(steam.buildId, known?.version ?? f.version ?? '?', known?.release ?? 0, steam.branch);
  try {
    VersionSwap.keepSteam(f.gamePath, b);
  } on FileSystemException catch (e) {
    c.out.log(LogLevel.detail, '$e');
    c.out.say(LogLevel.error, Msg.versionSwapFailed);
    return 1;
  }
  c.out.say(LogLevel.ok, Msg.versionKept, {'build': gameLabel(b), 'branch': steam.branch});
  return 0;
}

/// macOS ties the game's Input Monitoring grant to its signature: every build that comes into the game folder gets this
/// machine's (see [GameSigning]), so switching never costs the grant. A failure only costs that, so the change stands.
void _sign(Ctx c, String game, {bool create = true}) {
  final error = GameSigning.ensure(p.join(game, GamePaths.appUnit), create: create);
  if (error != null) c.out.log(LogLevel.detail, 'Could not sign the game: $error');
}

/// Stops waiting for a [_gameVersion] download; false when none runs.
bool stopGameVersion() => SteamDepot.stop();

/// Puts back the game files an older build replaced.
Future<int> _removeInstance(Ctx c, Map<String, Object?> a) async {
  final id = _str(a, 'build');
  final f = await c.facts();
  final game = f.gamePath;
  if (!gameFound(c, f) || !SteamDepot.supported || !_profileReady(c, game)) return 1;
  final steam = await AppManifest.readSteam(game);
  final active = VersionSwap.read(game)?.build == id;
  if (steam == null || id == steam.buildId || active != _optBool(a, 'active') ||
      (!active && !VersionSwap.instances(game).any((b) => b.id == id))) {
    c.out.log(LogLevel.error, 'Instance changed. Reopen Instances.');
    return 1;
  }
  final label = VersionSwap.instances(game).where((b) => b.id == id).map(gameLabel).firstOrNull ?? id;
  if (active && await _gameVersionBack(c, a) != 0) return 1;
  try {
    VersionSwap.removeInstance(game, id, steam.buildId);
    c.out.say(LogLevel.ok, Msg.versionRemoved, {'build': label});
    return 0;
  } on FileSystemException catch (e) {
    c.out.log(LogLevel.error, e.toString());
    return 1;
  }
}

Future<int> _gameVersionBack(Ctx c, Map<String, Object?> a) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  if (GameProcess.isRunning()) {
    c.out.say(LogLevel.error, Msg.closeGame);
    return 1;
  }
  final steam = await AppManifest.readSteam(f.gamePath);
  final active = VersionSwap.read(f.gamePath);
  if (active == null || steam == null || active.steamBuild != steam.buildId) {
    c.out.say(LogLevel.error, Msg.versionSwapFailed);
    return 1;
  }
  if (!_profileReady(c,f.gamePath)) return 1;
  VersionSwap.keepActive(f.gamePath);
  InstanceProfiles(f.gamePath,active.build).save();
  VersionSwap.back(f.gamePath);
  InstanceProfiles(f.gamePath,steam.buildId).restore();
  _sign(c, f.gamePath);
  await _profileLaunch(c);
  c.out.say(LogLevel.ok, Msg.versionBack);
  return 0;
}

/// The mutating operations the GUI can ask `serve` to run, one at a time.
final Map<String, Job> jobs = {
  'enableAsyncInput': _job((c, a) async {
    final f = await c.facts();
    if (!gameFound(c, f) || !_profileReady(c, f.gamePath)) return 1;
    try {
      AsyncInput(f.gamePath).enable();
      return 0;
    } catch (e) {
      c.out.log(LogLevel.error, 'Could not enable async input: $e');
      return 1;
    }
  }),
  'loaderInstanceFiles': _job(_instanceFiles),
  'loaderInstall': _job((c, a) => _loaderInstall(c, a, re: false)),
  'loaderReinstall': _job((c, a) => _loaderInstall(c, a, re: true)),
  'loaderUpdate': _job(_loaderUpdate),
  'loaderUninstall': _job(_loaderUninstall),
  'modInstall': _job(
    (c, a) => modinstall(
      c,
      [_str(a, 'slug')],
      beta: _optBool(a, 'beta') ?? false,
      branch: a['branch'] == null ? null : _str(a, 'branch'),
      version: a['version'] == null ? null : _str(a, 'version'),
    ),
  ),
  'modFollow': _job(
    (c, a) => follow(
      c,
      _str(a, 'slug'),
      a['branch'] == null ? null : _str(a, 'branch'),
    ),
  ),
  'modUpgrade': _job((c, a) => upgrade(c, _strings(a, 'slugs'))),
  'modRemove': _job((c, a) => remove(c, [_slugOrName(a)])),
  'modOff': _job(_modOff),
  // An archived mod by key, or one Celestine's menu turned off by ref.
  'modOn': _job((c, a) => restore(c, _str(a, a['key'] != null ? 'key' : 'name'))),
  'modDelete': _job(_modDelete),
  'revert': _job(
    (c, a) => revert(c, a['id'] is int ? '${a['id']}' : _str(a, 'id')),
  ),
  'update': _job(
    (c, a) =>
        startGuiUpdate(c, shellPid: Platform.environment['CMM_SHELL_PID']),
  ),
  'reportSend': _job(
    (c, a) => reportSend(
      c,
      note: a['note'] as String? ?? '',
      discord: a['discord'] as String? ?? '',
    ),
  ),
  'reportSave': _job(
    (c, a) => reportSave(
      c,
      path: a['path'] as String?,
      note: a['note'] as String? ?? '',
      discord: a['discord'] as String? ?? '',
    ),
  ),
  'play': _job(_play),
  'modMove': _job(_moveMods),
  'gameVersionProfile': _job(_profile),
  'gameVersion': _job(_gameVersion),
  'gameVersionBack': _job(_gameVersionBack),
  'gameVersionRemove': _job(_removeInstance),
  'gameVersionKeep': _job(_gameVersionKeep),
  'restartSteam': _job((c, _) => restartSteam(c)),
  'quitGame': _job((c, a) => quitGame(c, force: _optBool(a, 'force') ?? false)),
  'doctorFix': _job((c, a) => fixOne(c, _str(a, 'key'))),
  'pendingApply': _job(
    (c, a) => pending(c, 'apply', restart: _optBool(a, 'restart') ?? false),
  ),
  // One queued change by its number in the `pending` list (from 1), or all.
  'pendingCancel': _job((c, a) => switch (a['n']) {
    null => pending(c, 'clear'),
    final int n => pending(c, 'cancel', which: '$n'),
    _ => throw _BadArg('"n" must be a number.'),
  }),
};
