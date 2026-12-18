import 'dart:async';
import 'dart:convert';

import 'package:cmm_core/cmm_core.dart';

import '../context.dart';
import '../out.dart';
import 'event_out.dart';
import 'protocol.dart';
import 'queries.dart';

/// A mutating operation. It runs one at a time and reports through events.
typedef Job = Future<int> Function(Ctx c, Map<String, Object?> args);

// Resolve the build on every request. A stale editor must never fall back
// to the live game, even if Steam changed builds while the editor was open.
Future<T> withEditor<T>(Ctx c, String op, Object? id, Future<T> Function(Ctx) body) async {
  if (id == null) return body(c);
  const allowed = {
    'state', 'catalog', 'installed', 'history', 'pending', 'versions', 'branches',
    'newerLoader', 'loaderVersions', 'celestineRelease', 'migrationPlan',
    'setLoaderSetting', 'openPath', 'loaderInstall', 'loaderReinstall',
    'loaderUpdate', 'loaderUninstall', 'modInstall', 'modFollow', 'modUpgrade',
    'modMove', 'modRemove', 'modOff', 'modOn', 'modDelete', 'revert', 'gameVersionProfile',
  };
  if (!allowed.contains(op) || id is! String || !RegExp(r'^[0-9]+$').hasMatch(id)) {
    throw StateError('Unavailable while editing a saved instance.');
  }
  // Only the installation root is needed here. Probing the live executable
  // and loader for each saved-profile query would delay every editor tab.
  final game = GamePaths.gamePath;
  final steam = await AppManifest.readSteam(game);
  final swap = VersionSwap.read(game);
  if (steam == null || (swap != null && steam.buildId != swap.steamBuild) ||
      id == (swap?.build ?? steam.buildId)) {
    throw StateError('Instance changed. Reopen Instances.');
  }
  final local = VersionSwap.instances(game).where((x) => x.id == id).firstOrNull;
  final build = id == steam.buildId ? steam : local == null ? null :
      InstalledBuild(buildId: id, branch: local.branch, older: true);
  if (build == null) throw StateError('Instance no longer installed.');
  final path = InstanceProfiles(game, id).editSnapshot(local: build.older);
  return GamePaths.inProfile(game, path, build, () => body(c.copyWith(facts: GameFacts.detect)));
}

/// Reads one JSON request per line from [input] and writes one JSON line per
/// reply or event to [output]. Returns 0 at EOF, once any running job is done.
Future<int> serve(
  Stream<String> input,
  void Function(String line) output, {
  required Ctx Function(Out out) makeCtx,
  Map<String, Job> jobs = const {},
  void Function()? onHello,
  Future<void> Function()? exit,
}) async {
  void write(Map<String, Object?> m) => output(jsonEncode(m));
  inputEnded = Completer();
  write(hello());
  onHello?.call();
  Future<void>? running;

  // A single refresh requests several views of the same installation.
  // Share only simultaneous reads, never a completed result or a job.
  final probes = <String, Future<GameFacts>>{};
  Ctx reading(Ctx c) {
    final key = GamePaths.gamePath;
    return c.copyWith(facts: () => probes.putIfAbsent(key, () =>
        c.facts().whenComplete(() { probes.remove(key); })));
  }

  void startJob(int id, String op, Job job, Map<String, Object?> args) {
    // Only the job that sets it ends the backend.
    quitAfterJob = false;
    write(reply(id, data: {'job': id}));
    running = () async {
      var code = 1;
      try {
        final c = makeCtx(EventOut(write, job: id));
        code = await withEditor(c, op, args.remove('editorBuild'), (target) => job(target, args));
      } catch (e) {
        write(event('log', {'job': id, 'level': 'error', 'text': '$e'}));
      }
      write(event('done', {'job': id, 'code': code}));
      running = null;
      if (quitAfterJob) await exit?.call();
    }();
  }

  Future<void> handle(String line) async {
    if (line.trim().isEmpty) return;
    var id = 0;
    try {
      final req = jsonDecode(line);
      if (req is! Map || req['id'] is! int) {
        return write(reply(0, error: 'bad request'));
      }
      id = req['id'] as int;
      if (req['v'] != protocolVersion) {
        return write(reply(id, error: 'protocol'));
      }
      final op = req['op'];
      final args = {...?(req['args'] as Map?)?.cast<String, Object?>()};
      if (jobs[op] case final job?) {
        if (running != null) return write(reply(id, error: 'busy'));
        return startJob(id, op as String, job, args);
      }
      final query = queries[op];
      if (query == null) return write(reply(id, error: 'unknown op: $op'));
      final c = makeCtx(EventOut(write, job: 0));
      final data = await withEditor(c, op as String, args.remove('editorBuild'), (target) => query(reading(target), args));
      write(reply(id, data: data));
    } catch (e) {
      write(reply(id, error: e.toString()));
    }
  }

  // Queries run concurrently so a slow one never delays the next request;
  // replies carry ids, so completion order is fine. The job start and the
  // busy check run synchronously inside handle.
  final inflight = <Future<void>>[];
  await for (final line in input) {
    inflight.add(handle(line));
  }
  inputEnded.complete();
  await Future.wait(inflight);
  await running;
  return 0;
}
