import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Celestine's settings that Celestine Client sets, in
/// `celestine/Settings/client.json`. Celestine only reads that file
/// (ClientSettings.cs), at launch and each time its menu opens: it rewrites its
/// own celestine.json while the game runs, so a change there could be lost.
class LoaderSettings {
  /// Every setting with its default, which is also Celestine's.
  static const defaults = <String, Object>{
    'animationMs': 150, // up to [slowest]; 0: no motion
    'loadingScreen': true,
    'detailedLoading': false,
    'openOnStart': true,
  };

  /// The end of the client's Animation slider, and of Celestine's range.
  static const slowest = 400;

  static File _file(String gamePath) =>
      File(p.join(gamePath, 'celestine', 'Settings', 'client.json'));

  static Map<String, Object?> _saved(String gamePath) {
    try {
      return (jsonDecode(_file(gamePath).readAsStringSync()) as Map).cast();
    } catch (_) {
      return {}; // missing or unreadable: the defaults, as in Celestine
    }
  }

  static bool _valid(String key, Object? value) => key == 'animationMs'
      ? value is int && value >= 0 && value <= slowest
      : defaults.containsKey(key) && value is bool;

  static Map<String, Object> read(String gamePath) {
    final saved = _saved(gamePath);
    return {
      for (final MapEntry(:key, value: def) in defaults.entries)
        key: _valid(key, saved[key]) ? saved[key]! : def,
    };
  }

  /// Saves one setting and keeps the rest, also any this version doesn't know.
  static void set(String gamePath, String key, Object? value) {
    if (!_valid(key, value)) throw ArgumentError('$key can\'t be $value');
    final f = _file(gamePath)..parent.createSync(recursive: true);
    // Written aside, then renamed: Celestine never reads half a file.
    File('${f.path}.tmp')
      ..writeAsStringSync(
        const JsonEncoder.withIndent(
          '  ',
        ).convert({..._saved(gamePath), key: value}),
      )
      ..renameSync(f.path);
  }
}
