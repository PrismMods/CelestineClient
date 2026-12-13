import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import 'game_state.dart';
import 'install/leftovers.dart';
import 'mod_store.dart';
import 'models.dart';

/// The mods to carry over when the loader becomes [to]: UMM mods live in
/// `UMMMods/` under MelonLoader (UMMBridge loads them) and in `Mods/` under
/// UMM and Celestine.
class ModMove {
  /// `Mods` or `UMMMods`, relative to the game folder.
  final String from;
  final String to;
  final List<String> names;

  /// Left where they are: [to] already has that mod.
  final List<String> clashes;

  /// Loose MelonLoader DLLs in `Mods/`, which UMM won't load.
  final List<String> melonDlls;

  /// Celestine's own mods in `Mods/`, which no other loader runs.
  final List<String> celestineMods;

  const ModMove(this.from, this.to, this.names,
      {this.clashes = const [], this.melonDlls = const [], this.celestineMods = const []});

  static ModMove forLoader(String gameRoot, Method to) {
    final ml = to == Method.ml;
    final (from, dest) = ml ? ('Mods', 'UMMMods') : ('UMMMods', 'Mods');
    final src = p.join(gameRoot, from);
    final all = ModStore.findUmmMods(src);
    // Celestine runs neither of two mods with one id, so a MelonLoader DLL of
    // the same mod counts too. MelonInfo holds the mod's name as its length,
    // then itself.
    final dlls = to != Method.celestine
        ? const <String>[]
        : [
            for (final n in _dlls(p.join(gameRoot, dest)))
              latin1.decode(File(p.join(gameRoot, dest, n)).readAsBytesSync())
          ];
    bool taken(String n) {
      final id = ModStore.infoField(p.join(src, n), 'Id') ?? n;
      final name = latin1.decode(utf8.encode(id));
      return FileSystemEntity.typeSync(p.join(gameRoot, dest, n)) !=
              FileSystemEntityType.notFound ||
          dlls.any((d) => d.contains('${String.fromCharCode(name.length)}$name'));
    }

    return ModMove(
      from,
      dest,
      [for (final n in all) if (!taken(n)) n],
      clashes: [for (final n in all) if (taken(n)) n],
      melonDlls: loaderOf(to) == LoaderKind.umm ? _dlls(p.join(gameRoot, 'Mods')) : const [],
      celestineMods: to == Method.celestine
          ? const []
          : [
              for (final n in _folders(p.join(gameRoot, 'Mods')))
                if (File(p.join(gameRoot, 'Mods', n, 'mod.json')).existsSync()) n
            ],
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

  static String loaderName(Method m) => switch (loaderOf(m)) {
        LoaderKind.melonLoader => 'MelonLoader',
        LoaderKind.celestine => 'Celestine',
        _ => 'Unity Mod Manager',
      };

  /// The script Steam has to start [m] with; null for UMM's classic patch,
  /// which needs none.
  static String? launchScript(String gameRoot, Method m) => switch (m) {
        Method.ml => p.join(gameRoot, 'setup_helper.sh'),
        Method.celestine => p.join(gameRoot, 'run.sh'),
        Method.native => p.join(gameRoot, 'ADanceOfFireAndIce.app', 'umm-run.sh'),
        Method.rosetta => null,
      };

  /// [launchScript] of the installed loader. Older versions of this app
  /// installed kkorenn's UMM, which patches the game and has no script.
  static String? installedScript(String gameRoot, Method m) {
    final script = launchScript(gameRoot, m);
    return m == Method.native && !File(script!).existsSync() ? null : script;
  }

  /// [from] is the installed loader's method, null when there is none.
  static MigrationPlan of(String gameRoot, {Method? from, required Method to}) {
    final mods = ModMove.forLoader(gameRoot, to);
    final script = launchScript(gameRoot, to);
    final melon = to == Method.ml ? ModMove._dlls(p.join(gameRoot, 'Mods')) : const <String>[];
    final left = {
      // Uninstalling Celestine leaves only its settings.
      for (final k in Leftovers.of(gameRoot, loaderOf(to)).keys)
        if (from == null || k != LoaderKind.celestine || loaderOf(from) != k) k
    };
    return MigrationPlan(
      [
        // Celestine is replaced in place, so its settings stay.
        if (from != null && !(from == to && to == Method.celestine))
          'Uninstall ${loaderName(from)} (${from.name})',
        if (from != null && installedScript(gameRoot, from) != null && script == null)
          'Clear the Steam launch options',
        'Install ${loaderName(to)} (${to.name})',
        if (script != null) 'Set the Steam launch options to "$script" %command%',
        if (mods.names.isNotEmpty && to == Method.ml)
          'Move UMM mods from ${mods.from}/ to ${mods.to}/: ${mods.names.join(', ')}'
        else if (mods.names.isNotEmpty)
          'Offer to move ${mods.names.length} mod(s) from ${mods.from}/ to '
              '${mods.to}/: ${mods.names.join(', ')}',
        if (melon.isNotEmpty) 'Keep MelonLoader mods in Mods/: ${melon.join(', ')}',
        if (from != to && left.isNotEmpty)
          "Clean up what's left of ${left.map((k) => Leftovers.names[k]).join(', ')} "
              '(settings stay, and you can undo it)',
      ],
      [
        if (mods.clashes.isNotEmpty)
          'Left in ${mods.from}/, since ${mods.to}/ has them too: '
              '${mods.clashes.join(', ')}',
        if (mods.melonDlls.isNotEmpty)
          "MelonLoader mods in Mods/ won't load under UMM: "
              '${mods.melonDlls.join(', ')}',
        if (mods.celestineMods.isNotEmpty)
          "Celestine mods in Mods/ won't load under ${loaderName(to)}: "
              '${mods.celestineMods.join(', ')}',
      ],
      mods,
    );
  }
}
