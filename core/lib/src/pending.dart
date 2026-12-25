import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import 'game_state.dart';
import 'platform/game_paths.dart';
import 'platform/steam_config.dart';
import 'playtime.dart';

/// Whether ADOFAI is running, from the process list, and quitting or
/// starting it.
class GameProcess {
  static bool? _override;
  static bool _refuses = false;

  static const _exe = 'A Dance of Fire and Ice.exe';

  /// Fixes the answer (for tests), so [quit] and [launch] flip it instead of
  /// touching the real game; null goes back to asking the system. With
  /// [refuses] the game stays open until [quit] forces it.
  static void overrideRunning(bool? running, {bool refuses = false}) {
    _override = running;
    _refuses = refuses;
  }

  static bool isRunning() => GamePaths.editor == null && liveRunning();

  static bool liveRunning() {
    if (_override case final o?) return o;
    try {
      if (Platform.isWindows) {
        final r = Process.runSync(
            // The default table cuts names to 25 characters, short of this one.
            'tasklist', ['/FI', 'IMAGENAME eq $_exe', '/NH', '/FO', 'CSV']);
        return (r.stdout as String).contains(_exe);
      }
      return _pids().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static List<int> _pids() {
    final r = Process.runSync('ps', ['-A', '-o', 'pid=,comm=']);
    if (r.exitCode != 0) return [];
    return [
      for (final l in (r.stdout as String).split('\n'))
        if (RegExp(r'^\s*(\d+) (.+)$').firstMatch(l) case final m?
            when isGameProcess(m[2]!))
          int.parse(m[1]!)
    ];
  }

  /// Asks the game to quit the way closing its window would, so it and its
  /// mods save their settings, and waits for it to exit. It may refuse: a
  /// level editor with unsaved work asks to save. True once the game isn't
  /// running. [force] ends it at once, losing unsaved work: only for someone
  /// who was told so and chose it.
  static Future<bool> quit({
    Duration timeout = const Duration(seconds: 30),
    bool force = false,
  }) async {
    if (!isRunning()) return true;
    try {
      if (_override != null) {
        if (force || !_refuses) _override = false;
      } else if (Platform.isWindows) {
        await Process.run('taskkill', [if (force) '/F', '/IM', _exe]);
      } else if (force) {
        for (final pid in _pids()) {
          Process.killPid(pid, ProcessSignal.sigkill);
        }
      } else if (Platform.isMacOS) {
        // The same quit event as `tell application … to quit`, but to this
        // process only, without macOS asking for permission to control the
        // game, and without waiting for its answer.
        for (final pid in _pids()) {
          await Process.run('osascript', [
            '-l',
            'JavaScript',
            '-e',
            r"ObjC.import('AppKit'); $.NSRunningApplication"
                '.runningApplicationWithProcessIdentifier($pid).terminate',
          ]);
        }
      } else {
        // ponytail: SIGTERM quits the native Linux build cleanly; under Proton
        // Wine may end the game without its quit handlers. No better signal.
        for (final pid in _pids()) {
          Process.killPid(pid);
        }
      }
    } catch (_) {}
    final end = DateTime.now().add(timeout);
    while (isRunning()) {
      if (!DateTime.now().isBefore(end)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return true;
  }

  /// Starts the game through Steam, so its launch options apply. False when
  /// nothing could be asked to open the Steam link.
  static Future<bool> launch() async {
    if (_override != null) {
      _override = true;
      return true;
    }
    const url = 'steam://rungameid/${SteamConfig.appId}';
    final cmd = Platform.isMacOS
        ? ['open', ...SteamConfig.macOpenArgs(hidden: !SteamConfig.isSteamRunning(), url: url)]
        : Platform.isWindows
            ? const ['cmd', '/c', 'start', '', url]
            : const ['xdg-open', url];
    try {
      await Process.start(cmd.first, cmd.sublist(1),
          mode: ProcessStartMode.detached);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// How to start the game in [gameRoot] itself, without Steam and with
  /// [loader] active. Null when there is nothing to start, such as the Windows
  /// build Steam runs through Proton. [mods] is false when the game starts but
  /// the loader wouldn't find its mods.
  ///
  /// On macOS it must go through `open`: for a child process macOS asks for
  /// Input Monitoring in this app's name. The variables are those of the
  /// loader's launch script, which Steam runs otherwise. A game opened so starts
  /// in `/`. MelonLoader and Celestine go to the game's folder themselves; UMM
  /// looks for `Mods` from the working folder, so it finds none. NeoUMM isn't
  /// started this way on macOS: its script also adds every mod's own libraries.
  static ({List<String> cmd, bool mods})? direct(
      String gameRoot, LoaderKind loader, {String? os}) {
    String at(String name) => p.join(gameRoot, name);
    switch (os ?? Platform.operatingSystem) {
      case 'macos':
        final app = at('ADanceOfFireAndIce.app');
        if (!Directory(app).existsSync() || loader == LoaderKind.neoumm) return null;
        final env = switch (loader) {
          LoaderKind.celestine => {
              'DOORSTOP_ENABLED': '1',
              'DOORSTOP_TARGET_ASSEMBLY': at('celestine/Celestine.Core.dll'),
              if (File(at('celestine/legacy/netstandard.dll')).existsSync() &&
                  !File(p.join(app, 'Contents/Resources/Data/Managed/netstandard.dll')).existsSync() &&
                  !File(p.join(app, 'Contents/Resources/Data/Managed/Newtonsoft.Json.dll')).existsSync())
                'DOORSTOP_MONO_DLL_SEARCH_PATH_OVERRIDE': at('celestine/legacy'),
              'DYLD_INSERT_LIBRARIES': at('libdoorstop.dylib'),
            },
          LoaderKind.melonLoader => {
              'DYLD_LIBRARY_PATH': gameRoot,
              'DYLD_INSERT_LIBRARIES': at('MelonLoader.Bootstrap.dylib'),
            },
          // UMM patched in by an older version of this app has no library.
          LoaderKind.umm when File(p.join(app, 'libdoorstop.dylib')).existsSync() => {
              'DOORSTOP_ENABLED': '1',
              'DOORSTOP_TARGET_ASSEMBLY': p.join(app, 'Contents/Resources/Data/Managed',
                  'UnityModManager/UnityModManager.dll'),
              'DYLD_INSERT_LIBRARIES': p.join(app, 'libdoorstop.dylib'),
            },
          _ => const <String, String>{},
        };
        return (
          cmd: [
            'open',
            for (final e in env.entries) ...['--env', '${e.key}=${e.value}'],
            app,
          ],
          mods: loader != LoaderKind.umm,
        );
      case 'windows':
        // Each loader's own DLL beside the .exe loads it.
        return File(at(_exe)).existsSync() ? (cmd: [at(_exe)], mods: true) : null;
      default:
        for (final name in const ['ADanceOfFireAndIce.x86_64', 'ADanceOfFireAndIce']) {
          if (!File(at(name)).existsSync()) continue;
          return (
            cmd: [
              ...switch (loader) {
                LoaderKind.celestine || LoaderKind.neoumm => [at('run.sh')],
                LoaderKind.melonLoader => [at('setup_helper.sh')],
                _ => const <String>[],
              },
              at(name),
            ],
            mods: true,
          );
        }
        return null;
    }
  }

  /// Starts the game as [direct] says. False when it couldn't.
  static Future<bool> launchDirect(String gameRoot, LoaderKind loader) async {
    final cmd = direct(gameRoot, loader)?.cmd;
    if (cmd == null) return false;
    if (_override != null) {
      _override = true;
      return true;
    }
    // Steam's own variables, such as SteamAppId, would tell the game and its
    // mods that Steam started it.
    final env = Map.of(Platform.environment)
      ..removeWhere((k, _) => k.startsWith('Steam'));
    try {
      if (Platform.isMacOS) {
        final r = await Process.run(cmd.first, cmd.sublist(1),
            environment: env, includeParentEnvironment: false);
        if (r.exitCode != 0) return false;
        unawaited(_recordDirect(gameRoot));
        return true;
      }
      await Process.start(cmd.first, cmd.sublist(1),
          workingDirectory: gameRoot,
          environment: env,
          includeParentEnvironment: false,
          mode: ProcessStartMode.detached);
      unawaited(_recordDirect(gameRoot));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Counts the playtime of a game [launchDirect] started, once its process is there.
  static Future<void> _recordDirect(String gameRoot) async {
    if (Platform.isWindows) return;
    for (var i = 0; i < 60; i++) {
      try {
        if (_pids().firstOrNull case final pid?) return await Playtime.record(gameRoot, pid);
      } catch (_) {
        return;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  /// [comm] as `ps -o comm=` prints it: the executable's path on macOS, its
  /// name cut to 15 characters on Linux (`ADanceOfFireAnd`), and under Proton
  /// the .exe's name, cut the same way (`A Dance of Fire`).
  static bool isGameProcess(String comm) {
    final b = p.basename(comm.trim());
    return b.startsWith('ADanceOfFireAnd') || b.startsWith('A Dance of Fire');
  }
}

/// A mod change asked for while the game was running, to make once it closes.
class PendingOp {
  /// `install`, `remove`, `mr` (args end in `--keep`), `restore` or `upgrade`.
  final String command;
  final List<String> args;
  final bool keep;
  final bool beta;
  final String? branch;

  /// The release tag to install, in place of the newest (see [ModOps.versions]).
  final String? version;

  const PendingOp(this.command, this.args,
      {this.keep = false, this.beta = false, this.branch, this.version});

  factory PendingOp.fromJson(Map<String, dynamic> j) => PendingOp(
        j['command'] as String,
        (j['args'] as List).cast<String>(),
        keep: j['keep'] as bool? ?? false,
        beta: j['beta'] as bool? ?? false,
        branch: j['branch'] as String?,
        version: j['version'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'command': command,
        'args': args,
        if (keep) 'keep': true,
        if (beta) 'beta': true,
        'branch': ?branch,
        'version': ?version,
      };

  @override
  String toString() => [
        command,
        ...args,
        if (keep) '(keep)',
        if (beta) '(beta)',
        if (branch != null) '(branch $branch)',
        if (version != null) '($version)',
      ].join(' ');
}

/// `<game>/.amm/pending.json`: changes waiting for the game to close.
class PendingQueue {
  static File _file(String gameRoot) =>
      File(p.join(gameRoot, '.amm', 'pending.json'));

  /// A missing or unreadable file is an empty queue.
  static List<PendingOp> load(String gameRoot) {
    try {
      return [
        for (final o in jsonDecode(_file(gameRoot).readAsStringSync()) as List)
          PendingOp.fromJson(o as Map<String, dynamic>)
      ];
    } catch (_) {
      return [];
    }
  }

  /// Writes [ops]; an empty queue removes the file.
  static void save(String gameRoot, List<PendingOp> ops) {
    final f = _file(gameRoot);
    if (ops.isEmpty) {
      if (f.existsSync()) f.deleteSync();
      return;
    }
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert([for (final o in ops) o.toJson()]));
  }

  static void add(String gameRoot, PendingOp op) =>
      save(gameRoot, [...load(gameRoot), op]);

  /// Runs each queued change through [run] (true when it worked), oldest
  /// first. Each leaves the queue once run, worked or not, since [run]
  /// reports its own failure; one that throws counts as failed. Returns how
  /// many failed.
  static Future<int> apply(
      String gameRoot, Future<bool> Function(PendingOp) run) async {
    var failed = 0;
    for (final o in load(gameRoot)) {
      var ok = false;
      try {
        ok = await run(o);
      } catch (_) {}
      if (!ok) failed++;
      save(gameRoot, load(gameRoot)..removeAt(0));
    }
    return failed;
  }

  /// The "apply now" of a running game: quits it ([GameProcess.quit]),
  /// [apply]s the queue, and starts it again through Steam. Changes nothing
  /// when the game won't close. Only relaunches a game that was running.
  static Future<({bool closed, int failed, bool relaunched})> applyWithRestart(
      String gameRoot, Future<bool> Function(PendingOp) run,
      {Duration timeout = const Duration(seconds: 30)}) async {
    final wasRunning = GameProcess.isRunning();
    if (!await GameProcess.quit(timeout: timeout)) {
      return (closed: false, failed: 0, relaunched: false);
    }
    final failed = await apply(gameRoot, run);
    final relaunched = wasRunning && await GameProcess.launch();
    return (closed: true, failed: failed, relaunched: relaunched);
  }
}
