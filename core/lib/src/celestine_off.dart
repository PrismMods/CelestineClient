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

  /// The ids, as Celestine spells them, of the mod at [paths] when [switches]
  /// knows it and says each id switches live; null otherwise.
  static List<String>? liveIds(
    String game,
    Iterable<String> paths,
    Map<String, ({String id, bool on, bool live})> switches,
  ) {
    final known = [for (final id in idsAt(game, paths)) ?switches[id]];
    return known.isEmpty || known.any((s) => !s.live) ? null : [for (final s in known) s.id];
  }

  /// Takes [ids] (lower-cased) off the list; false when none was on it.
  static bool clear(String game, Set<String> ids) {
    final all = _read(game);
    final kept = [for (final id in all) if (!ids.contains(id.toLowerCase())) id];
    if (kept.length == all.length) return false;
    _write(game, kept);
    return true;
  }

  /// Puts [ids] on the list, as Celestine spells them.
  static void add(String game, Iterable<String> ids) {
    final all = _read(game);
    final have = {for (final id in all) id.toLowerCase()};
    _write(game, [...all, for (final id in ids) if (have.add(id.toLowerCase())) id]);
  }

  static void _write(String game, List<String> ids) {
    final tmp = File('${_file(game).path}.tmp')..writeAsStringSync(const JsonEncoder.withIndent('  ').convert(ids));
    tmp.renameSync(_file(game).path);
  }

  /// What the running Celestine says of each mod, by lower-cased id:
  /// `celestine/switches.json`, which it writes while the game runs and
  /// removes at quit. [live]: switching it applies in game now, through the
  /// list; [id] as Celestine spells it. Empty when there is none (a crash may
  /// leave one behind: ask only while the game runs).
  static Map<String, ({String id, bool on, bool live})> switches(String game) {
    try {
      final r = jsonDecode(File(p.join(game, 'celestine', 'switches.json')).readAsStringSync());
      return {
        for (final m in r['mods'] as List)
          if (m case {'id': final String id, 'on': final bool on, 'live': final bool live})
            id.toLowerCase(): (id: id, on: on, live: live),
      };
    } catch (_) {
      return const {};
    }
  }
}
