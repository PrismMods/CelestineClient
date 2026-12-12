import 'dart:io';

import 'package:path/path.dart' as p;

import '../compat.dart';

/// Steam's record of the installed game: steamapps/appmanifest_977950.acf, two levels above the game folder.
class AppManifest {
  static final _buildId = RegExp(r'"buildid"\s+"(\d+)"');
  static final _betaKey = RegExp(r'"BetaKey"\s+"([^"]*)"');

  /// Tests point this at a file of their own.
  static String? overridePath;

  static Future<InstalledBuild?> read(String gamePath) async {
    final f = File(overridePath ?? p.join(p.dirname(p.dirname(gamePath)), 'appmanifest_977950.acf'));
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

  // ponytail: the section's text up to its first closing brace; these two sections hold no nested blocks.
  static String? _section(String text, String name) {
    final at = text.indexOf('"$name"');
    if (at < 0) return null;
    final end = text.indexOf('}', at);
    return text.substring(at, end < 0 ? text.length : end);
  }
}
