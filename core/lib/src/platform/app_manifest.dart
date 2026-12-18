import 'dart:io';

import 'package:path/path.dart' as p;

import '../compat.dart';
import 'game_paths.dart';
import '../game_versions.dart';

/// Steam's record of the installed game: steamapps/appmanifest_977950.acf, two levels above the game folder.
class AppManifest {
  static final _buildId = RegExp(r'"buildid"\s+"(\d+)"');
  static final _betaKey = RegExp(r'"BetaKey"\s+"([^"]*)"');

  /// Tests point this at a file of their own.
  static String? overridePath;

  /// The installed game: while an older build is swapped in ([VersionSwap]) and Steam hasn't replaced it, that one.
  static Future<InstalledBuild?> read(String gamePath) async {
    final editor = GamePaths.editor;
    if (editor != null && gamePath == editor.path) return editor.build;
    final steam = await readSteam(gamePath);
    final swap = steam == null ? null : VersionSwap.read(gamePath);
    return swap != null && swap.steamBuild == steam!.buildId ? InstalledBuild(buildId: swap.build, branch: swap.branch, older: true) : steam;
  }

  /// The build Steam records, whatever is in the game folder.
  static Future<InstalledBuild?> readSteam(String gamePath) async {
    final f = _file(gamePath);
    try {
      final text = await f.readAsString();
      final id = _buildId.firstMatch(text)?.group(1); // the first is the app's; depots list their own later
      if (id == null) return null;
      // MountedConfig is the branch the files on disk came from; UserConfig is the one asked for.
      final branch = [_section(text, 'MountedConfig'), _section(text, 'UserConfig')]
          .map((s) => s == null ? null : _betaKey.firstMatch(s)?.group(1))
          .firstWhere((k) => k != null, orElse: () => null);
      return InstalledBuild(buildId: id, branch: branch == null || branch.isEmpty ? 'public' : branch);
    } catch (_) {
      return null;
    }
  }

  /// Steam's install record for the game in [gamePath].
  static String path(String gamePath) => _file(gamePath).path;

  static File _file(String gamePath) =>
      File(overridePath ?? p.join(p.dirname(p.dirname(gamePath)), 'appmanifest_977950.acf'));

  /// The password-protected branches this Steam account has unlocked for the game (PrivateDepots), so only a player
  /// who already has one ever sees it.
  static Future<List<({String name, String description, String buildId})>> privateBranches(String gamePath) async {
    try {
      final text = await _file(gamePath).readAsString();
      final at = text.indexOf('"PrivateDepots"');
      final list = at < 0 ? -1 : text.indexOf('"branches"', at);
      if (list < 0) return const [];
      final entry = RegExp(r'\s*"([^"]+)"\s*\{([^{}]*)\}');
      final out = <({String name, String description, String buildId})>[];
      for (var m = entry.matchAsPrefix(text, text.indexOf('{', list) + 1); m != null; m = entry.matchAsPrefix(text, m.end)) {
        final body = m[2]!;
        String field(String k) => RegExp('"$k"\\s+"([^"]*)"').firstMatch(body)?.group(1) ?? '';
        out.add((name: m[1]!, description: field('description'), buildId: field('buildid')));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  // ponytail: the section's text up to its first closing brace; these two sections hold no nested blocks.
  static String? _section(String text, String name) {
    final at = text.indexOf('"$name"');
    if (at < 0) return null;
    final end = text.indexOf('}', at);
    return text.substring(at, end < 0 ? text.length : end);
  }
}
