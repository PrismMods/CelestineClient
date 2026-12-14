import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import 'platform/game_paths.dart';
import 'platform/steam_config.dart';

/// A mod that failed or complained while loading; [mod] is null for a
/// loader problem that names no mod.
class LoadProblem {
  final String? mod;
  final String message;
  const LoadProblem(this.mod, this.message);

  @override
  String toString() => mod == null ? message : '$mod: $message';
}

/// What the last game launch's logs say went wrong loading mods.
class LoadReport {
  final List<LoadProblem> problems;

  /// From UMM's "SUCCESSFUL LOADED a/b MODS." line, when there is one.
  final ({int loaded, int total})? umm;

  /// The log files read.
  final List<String> sources;

  const LoadReport(this.problems, {this.umm, this.sources = const []});

  static final _ansi = RegExp(r'\x1b\[[0-9;]*m');
  static final _time = RegExp(r'^\[\d{1,2}:\d{2}:\d{2}(\.\d+)?\] ');
  static final _tagged = RegExp(
    r'^\[([^\]]+)\] \[(Error|Exception|ERROR)\] (.*)$',
  );
  static final _bare = RegExp(r'^\[ERROR\] (.*)$');
  static final _dll = RegExp(
    r"'?\.?/?(?:Mods|UMMMods|Plugins)/([^/']+?)\.dll'?",
  );
  static final _missingFor = RegExp(
    r"^- '(.+)' is missing the following dependencies:$",
  );
  static final _missingDep = RegExp(r"^\s+- '(.+?)'");
  static final _finish = RegExp(r'SUCCESSFUL LOADED (\d+)/(\d+) MODS');

  /// Reads UMM and MelonLoader output, alone or mixed as in Unity's
  /// Player.log. UMM output before its last "[Manager] Initialize." is from
  /// an earlier launch and is dropped.
  static LoadReport parse(String text) {
    final lines = [
      for (final l in text.split('\n'))
        l.replaceAll(_ansi, '').replaceFirst(_time, '').trimRight(),
    ];
    final start = lines.lastIndexOf('[Manager] Initialize.');
    final problems = <LoadProblem>[];
    final seen = <String>{};
    void add(String? mod, String msg) {
      if (seen.add('$mod\n$msg')) problems.add(LoadProblem(mod, msg));
    }

    ({int loaded, int total})? umm;
    String? missingFor;
    for (final (i, l) in lines.indexed) {
      // MelonLoader writes `[ERROR]`; UMM `[Error]`, and only UMM's
      // earlier launches can precede the cut.
      final thisLaunch = i >= start;
      if (missingFor != null) {
        if (_missingDep.firstMatch(l) case final m?) {
          add(missingFor, 'needs ${m[1]}, which is not installed');
          continue;
        }
        missingFor = null;
      }
      if (_missingFor.firstMatch(l) case final m?) {
        missingFor = m[1];
      } else if (_finish.firstMatch(l) case final m? when thisLaunch) {
        umm = (loaded: int.parse(m[1]!), total: int.parse(m[2]!));
      } else if (_tagged.firstMatch(l) case final m?
          when thisLaunch || m[2] == 'ERROR') {
        final who = m[1]!;
        add(who == 'Manager' ? null : who, m[3]!);
      } else if (_bare.firstMatch(l) case final m?) {
        add(_dll.firstMatch(m[1]!)?[1], m[1]!);
      }
    }
    return LoadReport(problems, umm: umm);
  }

  /// Replaces [candidates] in [read] (for tests, which mustn't read the
  /// machine's real logs); null restores them.
  static List<String>? pathsOverride;

  /// Where UMM and MelonLoader leave their logs for [gameRoot].
  static List<String> candidates(String gameRoot) {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '';
    const company = '7th Beat Games';
    const game = 'A Dance of Fire and Ice';
    final data = GamePaths.findDataDir(gameRoot);
    return [
      if (Platform.isMacOS)
        p.join(home, 'Library', 'Logs', company, game, 'Player.log'),
      if (Platform.isLinux) ...[
        p.join(home, '.config', 'unity3d', company, game, 'Player.log'),
        // Proton: the prefix sits in the same library's compatdata.
        p.join(
          p.dirname(p.dirname(gameRoot)),
          'compatdata',
          SteamConfig.appId,
          'pfx',
          'drive_c',
          'users',
          'steamuser',
          'AppData',
          'LocalLow',
          company,
          game,
          'Player.log',
        ),
      ],
      if (Platform.isWindows)
        p.join(home, 'AppData', 'LocalLow', company, game, 'Player.log'),
      p.join(gameRoot, 'MelonLoader', 'Latest.log'),
      p.join(gameRoot, 'UserLibs', 'Log.txt'),
      p.join(gameRoot, 'UnityModManager', 'Log.txt'), // NeoUMM
      if (data != null) p.join(data, 'Managed', 'UnityModManager', 'Log.txt'),
    ];
  }

  /// What Celestine's own report of its last launch says went wrong; it has no
  /// source when Celestine hasn't run here.
  static LoadReport celestine(String gameRoot) {
    final f = File(p.join(gameRoot, 'celestine', 'load-report.json'));
    try {
      final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      return LoadReport([
        for (final m in j['mods'] as List)
          if (m case {'id': final String id, 'state': final String state}
              when state != 'loaded' && state != 'off')
            LoadProblem(
              m['name'] as String? ?? id,
              // An exception comes with its stack; the first line says it.
              (m['error'] as String? ?? state).split('\n').first.trim(),
            ),
      ], sources: [f.path]);
    } catch (_) {
      return const LoadReport([]);
    }
  }

  /// Merges the logs in [paths] (default: [candidates]) written during the
  /// newest one's launch, so a log left from another loader doesn't count.
  static LoadReport read(String gameRoot, {List<String>? paths}) {
    final files = [
      for (final f in (paths ?? pathsOverride ?? candidates(gameRoot)).map(
        File.new,
      ))
        if (f.existsSync()) (f, f.lastModifiedSync()),
    ];
    if (files.isEmpty) return const LoadReport([]);
    final newest = files
        .map((f) => f.$2)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final problems = <LoadProblem>[];
    final sources = <String>[];
    ({int loaded, int total})? umm;
    for (final (f, at) in files) {
      // ponytail: one launch is assumed to write all its logs within 10 min.
      if (newest.difference(at) > const Duration(minutes: 10)) continue;
      final r = parse(f.readAsStringSync());
      sources.add(f.path);
      umm ??= r.umm;
      for (final x in r.problems) {
        if (!problems.any((y) => y.mod == x.mod && y.message == x.message)) {
          problems.add(x);
        }
      }
    }
    return LoadReport(problems, umm: umm, sources: sources);
  }
}
