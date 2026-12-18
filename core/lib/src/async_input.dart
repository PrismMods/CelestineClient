import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import 'game_versions.dart';
import 'load_report.dart';
import 'platform/game_paths.dart';

/// The game stores this option in its shared save. A saved preference
/// cannot tell us whether macOS granted the game Input Monitoring.
class AsyncInput {
  final String game;
  const AsyncInput(this.game);
  static const key = 'useAsynchronousInput';
  File get _save => File(p.join(game, 'User', 'data.sav'));

  bool get supported {
    final data =
        GamePaths.findDataDir(game) ??
        p.join(game, 'ADanceOfFireAndIce.app', 'Contents', 'Resources', 'Data');
    return File(p.join(data, 'Managed', 'SkyHook.Unity.dll')).existsSync();
  }

  String? get status {
    if (!supported) return null;
    try {
      final data = jsonDecode(_save.readAsStringSync());
      if (data is! Map) return 'unknown';
      final value = data[key];
      if (value is! bool) return 'unknown';
      return value ? 'enabled' : 'disabled';
    } on Exception {
      return 'unknown';
    }
  }

  bool get denied {
    if (!Platform.isMacOS) return false;
    final paths = LoadReport.pathsOverride ?? LoadReport.candidates(game);
    for (final path in paths.where((s) => p.basename(s) == 'Player.log')) {
      try {
        final log = File(path).openSync();
        try {
          final text = utf8.decode(
            log.readSync(512 * 1024),
            allowMalformed: true,
          );
          final release = RegExp(
            r'Startup: Version r(\d+)',
          ).firstMatch(text)?.group(1);
          final local = VersionSwap.read(game);
          if (local != null &&
              (release == null || !local.label.endsWith(' r$release'))) {
            return false;
          }
          return RegExp(r'SkyHookException:\s*NOT_PERMITTED').hasMatch(text);
        } finally {
          log.closeSync();
        }
      } on FileSystemException {
        continue;
      }
    }
    return false;
  }

  /// Keep the original encoding, BOM, line endings and unrelated save data.
  void enable() {
    final file = _save;
    if (!supported ||
        Link(file.path).existsSync() ||
        Link(file.parent.path).existsSync()) {
      throw StateError('No supported game save.');
    }
    final bytes = file.readAsBytesSync();
    final original = utf8.decode(bytes);
    final pattern = RegExp(r'("useAsynchronousInput"\s*:\s*)false\b');
    if (jsonDecode(original)[key] != false ||
        pattern.allMatches(original).length != 1) {
      throw StateError('Async input setting changed. Refresh and try again.');
    }
    final updated = original.replaceFirstMapped(pattern, (m) => '${m[1]}true');
    if (jsonDecode(updated)[key] != true) {
      throw const FormatException('Invalid save');
    }
    final backup = (Directory(
      VersionSwap.saveBackups(game),
    )..createSync(recursive: true)).createTempSync('before-async-input-');
    File(p.join(backup.path, 'data.sav')).writeAsBytesSync(bytes, flush: true);
    final tmp = File(p.join(backup.path, 'new.sav'));
    tmp.writeAsBytesSync([
      if (bytes.first == 0xef) ...[0xef, 0xbb, 0xbf],
      ...utf8.encode(updated),
    ], flush: true);
    if (file.readAsStringSync() != original) {
      throw StateError('Save changed while enabling async input.');
    }
    tmp.renameSync(file.path);
  }
}
