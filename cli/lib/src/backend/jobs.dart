import 'dart:io';

import 'package:amm_core/amm_core.dart';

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
  if (now.found) UmmLink.ensure(now.gamePath, now.loader);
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
  UmmLink.ensure(f.gamePath, f.loader);
  // macOS would end it without a word.
  if (CamDisplay.signatureBroken && await repairSignature(c) != 0) return 1;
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

/// The mutating operations the GUI can ask `serve` to run, one at a time.
final Map<String, Job> jobs = {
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
        startGuiUpdate(c, shellPid: Platform.environment['FINAL_SHELL_PID']),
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
  'restartSteam': _job((c, _) => restartSteam(c)),
  'quitGame': _job((c, a) => quitGame(c, force: _optBool(a, 'force') ?? false)),
  'doctorFix': _job((c, a) => fixOne(c, _str(a, 'key'))),
  'pendingApply': _job(
    (c, a) => pending(c, 'apply', restart: _optBool(a, 'restart') ?? false),
  ),
};
