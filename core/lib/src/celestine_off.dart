import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'game_state.dart';
import 'mod_store.dart';
import 'umm_link_dll.dart';

/// Mods switched off in the game but still in Mods/: `mods-off.json`, a list
/// of mod ids, in Celestine's folder or, under Unity Mod Manager, in
/// [UmmLink]'s. The loader reads it at launch and rewrites it on each switch;
/// while the game runs it follows an edit of it, and `switches.json` beside it
/// says which mods switch live.
class CelestineOff {
  /// The folder of [loader]'s list; null for a loader without one.
  static String? dir(String game, LoaderKind loader) => switch (loader) {
    LoaderKind.celestine => p.join(game, 'celestine'),
    LoaderKind.umm => UmmLink.dir(game),
    _ => null,
  };

  static File _file(String dir) => File(p.join(dir, 'mods-off.json'));

  static List<String> _read(String dir) {
    try {
      return (jsonDecode(_file(dir).readAsStringSync()) as List).cast<String>();
    } catch (_) {
      return const [];
    }
  }

  /// The ids switched off, lower-cased: the loaders compare them ignoring case.
  static Set<String> read(String dir) => {for (final id in _read(dir)) id.toLowerCase()};

  /// The ids, lower-cased, a loader may know the mod at [paths] by: what
  /// Celestine's last launch reported for that path (a loose MelonLoader DLL
  /// goes by its MelonInfo name), and a folder's Info.json Id.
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

  /// The ids, as the loader spells them, of the mod at [paths] when
  /// [switches] knows it and says each id switches live; null otherwise.
  static List<String>? liveIds(
    String game,
    Iterable<String> paths,
    Map<String, ({String id, bool on, bool live})> switches,
  ) {
    final known = [for (final id in idsAt(game, paths)) ?switches[id]];
    return known.isEmpty || known.any((s) => !s.live) ? null : [for (final s in known) s.id];
  }

  /// Takes [ids] (lower-cased) off the list; false when none was on it.
  static bool clear(String dir, Set<String> ids) {
    final all = _read(dir);
    final kept = [for (final id in all) if (!ids.contains(id.toLowerCase())) id];
    if (kept.length == all.length) return false;
    _write(dir, kept);
    return true;
  }

  /// Puts [ids] on the list, as the loader spells them.
  static void add(String dir, Iterable<String> ids) {
    final all = _read(dir);
    final have = {for (final id in all) id.toLowerCase()};
    _write(dir, [...all, for (final id in ids) if (have.add(id.toLowerCase())) id]);
  }

  static void _write(String dir, List<String> ids) {
    final tmp = File('${_file(dir).path}.tmp')..writeAsStringSync(const JsonEncoder.withIndent('  ').convert(ids));
    tmp.renameSync(_file(dir).path);
  }

  /// What the running loader says of each mod, by lower-cased id:
  /// `switches.json`, which it writes while the game runs and removes at quit.
  /// [live]: switching it applies in game now, through the list; [id] as the
  /// loader spells it. Empty when there is none (a crash may leave one
  /// behind: ask only while the game runs).
  static Map<String, ({String id, bool on, bool live})> switches(String dir) {
    try {
      final r = jsonDecode(File(p.join(dir, 'switches.json')).readAsStringSync());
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

/// Celestine Client's link into Unity Mod Manager (tools/UmmLink): a UMM mod
/// in a hidden folder of Mods/, which the Installed list skips, that keeps
/// [CelestineOff]'s files there so mods switch in the running game as under
/// Celestine.
class UmmLink {
  // ponytail: Mods/ is where the game's own UMM config puts mods; a UMM set up for UMMMods/ never loads the link.
  static String dir(String game) => p.join(game, 'Mods', '.celestine-client-link');

  static const _info = {
    'Id': 'CelestineHelper',
    'DisplayName': 'CelestineHelper',
    'Author': 'Celestine Client',
    'Version': '1.0.0',
    'AssemblyName': 'CelestineHelper.dll',
    'EntryMethod': 'CelestineHelper.Main.Load',
  };

  /// Puts the link in place under Unity Mod Manager, as this version ships
  /// it, and takes it away under any other loader. Only while the game is
  /// closed. Never throws: without it, switches wait for the game to close.
  static void ensure(String game, LoaderKind loader) {
    try {
      // Profiles that need only the mods explicitly installed by the player.
      if (File(p.join(game, '.amm', 'no-umm-link')).existsSync()) return;
      final d = Directory(dir(game));
      if (loader != LoaderKind.umm) {
        if (d.existsSync()) d.deleteSync(recursive: true);
        return;
      }
      final dll = File(p.join(d.path, _info['AssemblyName']!));
      final info = File(p.join(d.path, 'Info.json'));
      final manifest = const JsonEncoder.withIndent('  ').convert(_info);
      d.createSync(recursive: true);
      if (!dll.existsSync() || base64Encode(dll.readAsBytesSync()) != ummLinkDll) {
        dll.writeAsBytesSync(base64Decode(ummLinkDll));
      }
      if (!info.existsSync() || info.readAsStringSync() != manifest) {
        info.writeAsStringSync(manifest);
      }
      // Keep the existing directory and switch files across the rename.
      final old = File(p.join(d.path, 'CelestineClientLink.dll'));
      if (old.existsSync()) old.deleteSync();
    } catch (_) {}
  }
}
