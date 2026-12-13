import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'mod_store.dart';

/// Mods switched off in Celestine's own menu: `celestine/mods-off.json`, a
/// list of mod ids that Celestine reads at launch and rewrites on each switch.
class CelestineOff {
  static File _file(String game) => File(p.join(game, 'celestine', 'mods-off.json'));

  static List<String> _read(String game) {
    try {
      return (jsonDecode(_file(game).readAsStringSync()) as List).cast<String>();
    } catch (_) {
      return const [];
    }
  }

  /// The ids switched off, lower-cased: Celestine compares them ignoring case.
  static Set<String> read(String game) => {for (final id in _read(game)) id.toLowerCase()};

  /// The ids, lower-cased, Celestine may know the mod at [paths] by: what its
  /// last launch reported for that path (a loose MelonLoader DLL goes by its
  /// MelonInfo name), and a folder's Info.json Id.
  static Set<String> idsAt(String game, Iterable<String> paths) {
    final ids = <String>{for (final at in paths) ?ModStore.infoField(at, 'Id')};
    try {
      final r = jsonDecode(File(p.join(game, 'celestine', 'load-report.json')).readAsStringSync());
      for (final m in r['mods'] as List) {
        if (m case {'id': final String id, 'path': final String at} when paths.any((x) => p.equals(x, at))) ids.add(id);
      }
    } catch (_) {}
    return {for (final id in ids) id.toLowerCase()};
  }

  /// Takes [ids] (lower-cased) off the list; false when none was on it.
  static bool clear(String game, Set<String> ids) {
    final all = _read(game);
    final kept = [for (final id in all) if (!ids.contains(id.toLowerCase())) id];
    if (kept.length == all.length) return false;
    final tmp = File('${_file(game).path}.tmp')..writeAsStringSync(const JsonEncoder.withIndent('  ').convert(kept));
    tmp.renameSync(_file(game).path);
    return true;
  }
}
