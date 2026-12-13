import 'dart:io';

import 'package:path/path.dart' as p;

import '../game_state.dart';
import '../journal.dart';
import '../mod_store.dart';
import '../platform/game_paths.dart';
import 'celestine_loader.dart';
import 'neoumm_loader.dart';

/// Files loaders other than the running one left in the game folder. Mods,
/// settings and anything a loader didn't put there never count. UMM isn't
/// covered: it patches the game, so only its own uninstaller can undo it.
class Leftovers {
  static const names = {
    LoaderKind.melonLoader: 'MelonLoader',
    LoaderKind.celestine: 'Celestine',
    LoaderKind.umm: 'Unity Mod Manager',
    LoaderKind.neoumm: 'NeoUMM',
  };

  static const _melon = [
    'MelonLoader',
    'MelonLoader.Bootstrap.dylib',
    'MelonLoader.Bootstrap.dylib.dSYM',
    'MelonLoader.Bootstrap.so',
    'libMelonLoader.dylib',
    'libMelonLoader.so',
    'setup_helper.sh',
    'melonloader-launch.sh',
  ];

  static const _bridge = ['UMMBridge.LICENSE', 'UMMBridge.dll', 'UMMCompat.dll'];

  /// UMMBridge's copy of UMM. Params.xml holds which mods are on: it stays.
  static const _bridgeLibs = [
    '0Harmony.dll',
    'Config.xml',
    'Log.txt',
    'UnityModManager.dll',
    'UnityModManager.xml',
    'dnlib.dll',
  ];

  /// What each loader but [current] left, relative to [root].
  static Map<LoaderKind, List<String>> of(String root, LoaderKind current) {
    final melon = current == LoaderKind.melonLoader ? const <String>[] : _melonFiles(root);
    final celestine =
        current == LoaderKind.celestine ? const <String>[] : CelestineLoader.files(root);
    final neo = current == LoaderKind.neoumm ? const <String>[] : NeoUmmLoader.files(root);
    return {
      if (melon.isNotEmpty) LoaderKind.melonLoader: melon,
      if (celestine.isNotEmpty) LoaderKind.celestine: celestine,
      if (neo.isNotEmpty) LoaderKind.neoumm: neo,
    };
  }

  static List<String> _melonFiles(String root) {
    bool there(String rel) =>
        FileSystemEntity.typeSync(p.join(root, rel), followLinks: false) !=
        FileSystemEntityType.notFound;

    /// [files] of [dir], or [dir] itself when it holds nothing else.
    List<String> within(String dir, List<String> files) {
      final d = Directory(p.join(root, dir));
      if (!d.existsSync()) return const [];
      final all = [for (final e in d.listSync()) p.basename(e.path)];
      return all.every((n) => files.contains(n) || ModStore.isJunk(n))
          ? [dir]
          : [for (final n in files) if (all.contains(n)) '$dir/$n'];
    }

    // On Linux the bridge's UMM sits where a patched-in one would.
    final bundled = Platform.isLinux && there('MelonLoader')
        ? p.relative(p.join(GamePaths.dataDir, 'Managed', 'UnityModManager'), from: root)
        : null;
    return [
      for (final f in _melon) if (there(f)) f,
      ...within('UMMMods', const []),
      ...within('Plugins', _bridge),
      if (there('UserLibs/UnityModManager.dll')) ...within('UserLibs', _bridgeLibs),
      if (bundled != null && there(bundled)) bundled,
    ];
  }

  /// Takes [left] out as one undoable change.
  static void clean(String root, Map<LoaderKind, List<String>> left) {
    if (left.isEmpty) return;
    final tx = Journal.begin(root, 'Clean up after ${left.keys.map((k) => names[k]).join(' and ')}');
    try {
      for (final f in left.values.expand((e) => e)) {
        tx.remove(p.join(root, f));
      }
      tx.commit();
    } catch (_) {
      tx.rollback();
      rethrow;
    }
  }
}
