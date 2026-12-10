import 'dart:io';
import 'package:path/path.dart' as p;

import 'mod_store.dart';
import 'models.dart';

/// The mods to carry over when the loader becomes [to]: UMM mods live in
/// `UMMMods/` under MelonLoader (UMMBridge loads them) and in `Mods/` under
/// UMM.
class ModMove {
  /// `Mods` or `UMMMods`, relative to the game folder.
  final String from;
  final String to;
  final List<String> names;

  /// Left where they are: [to] already has a mod by that name.
  final List<String> clashes;

  /// Loose MelonLoader DLLs in `Mods/`, which UMM won't load.
  final List<String> melonDlls;

  const ModMove(this.from, this.to, this.names,
      {this.clashes = const [], this.melonDlls = const []});

  static ModMove forLoader(String gameRoot, Method to) {
    final ml = to == Method.ml;
    final (from, dest) = ml ? ('Mods', 'UMMMods') : ('UMMMods', 'Mods');
    final src = p.join(gameRoot, from);
    final all = ml ? ModStore.findUmmMods(src) : _folders(src);
    bool taken(String n) =>
        FileSystemEntity.typeSync(p.join(gameRoot, dest, n)) !=
        FileSystemEntityType.notFound;
    return ModMove(
      from,
      dest,
      [for (final n in all) if (!taken(n)) n],
      clashes: [for (final n in all) if (taken(n)) n],
      melonDlls: ml ? const [] : _dlls(p.join(gameRoot, 'Mods')),
    );
  }

  static List<String> _folders(String dir) => !Directory(dir).existsSync()
      ? []
      : ([
          for (final e in Directory(dir).listSync())
            if (e is Directory && !ModStore.isJunk(p.basename(e.path)))
              p.basename(e.path)
        ]..sort());

  static List<String> _dlls(String dir) => !Directory(dir).existsSync()
      ? []
      : ([
          for (final e in Directory(dir).listSync())
            if (e is File && p.extension(e.path).toLowerCase() == '.dll')
              p.basename(e.path)
        ]..sort());
}

/// What installing or switching the loader will do, worked out before
/// anything changes so it can be shown first.
class MigrationPlan {
  final List<String> steps;
  final List<String> warnings;
  final ModMove mods;

  const MigrationPlan(this.steps, this.warnings, this.mods);

  static String loaderName(Method m) =>
      m == Method.ml ? 'MelonLoader' : 'Unity Mod Manager';

  /// [from] is the installed loader's method, null when there is none.
  static MigrationPlan of(String gameRoot, {Method? from, required Method to}) {
    final mods = ModMove.forLoader(gameRoot, to);
    final helper = p.join(gameRoot, 'setup_helper.sh');
    return MigrationPlan(
      [
        if (from != null) 'Uninstall ${loaderName(from)} (${from.name})',
        if (from == Method.ml && to != Method.ml) 'Clear the Steam launch options',
        'Install ${loaderName(to)} (${to.name})',
        if (to == Method.ml) 'Set the Steam launch options to "$helper" %command%',
        if (mods.names.isNotEmpty)
          'Offer to move ${mods.names.length} mod(s) from ${mods.from}/ to '
              '${mods.to}/: ${mods.names.join(', ')}',
      ],
      [
        if (mods.clashes.isNotEmpty)
          'Left in ${mods.from}/, since ${mods.to}/ has them too: '
              '${mods.clashes.join(', ')}',
        if (mods.melonDlls.isNotEmpty)
          "MelonLoader mods in Mods/ won't load under UMM: "
              '${mods.melonDlls.join(', ')}',
      ],
      mods,
    );
  }
}
