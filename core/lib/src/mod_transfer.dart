import 'dart:io';

import 'package:path/path.dart' as p;

import 'catalog.dart';
import 'celestine_off.dart';
import 'game_state.dart';
import 'instance_profiles.dart';
import 'journal.dart';
import 'mod_ops.dart';
import 'mod_store.dart';
import 'record.dart';

/// Both profiles run from the same game root when activated, so archive
/// origins stay valid. A stored profile's copy-* path changes on each save.
void moveInstanceMods(
  String game,
  InstanceProfiles destination,
  LoaderKind loader,
  List<String> refs,
  List<String> archives, {
  bool toLive = false,
}) {
  final root = destination.game;
  bool exists(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;
  void check(String path) {
    if (!p.isWithin(root, path) || p.normalize(path) != path) {
      throw FormatException('Invalid mod path: $path');
    }
    for (var at = path; at != root; at = p.dirname(at)) {
      if (Link(at).existsSync()) {
        throw FormatException('Cannot transfer through a link: $at');
      }
    }
  }

  check(destination.index.path);
  final target = toLive ? root : destination.activeSnapshot;
  if (target == null ||
      !Directory(p.join(target, InstanceProfiles.app)).existsSync()) {
    throw StateError('Open the destination instance first.');
  }
  for (final root in [game, target]) {
    for (final name in [
      'Mods',
      'UMMMods',
      '.adofai-archive',
      '.amm/installed.json',
    ]) {
      check(p.join(root, name));
    }
  }
  final from = AmmRecord.load(game, strict: true);
  final to = AmmRecord.load(target, strict: true);
  final installed = ModOps.installedItems(
    Catalog([]),
    from,
    ModStore.scanInstalled(gameRoot: game),
    game,
  );
  final archived = ModStore.scanArchived(gameRoot: game);
  final moves = <String, String>{};
  final reserved = <String>{};
  final switches = CelestineOff.dir(game, loader);
  final disabled = switches == null ? <String>{} : CelestineOff.read(switches);
  final turnOff = <void Function(Tx)>[];
  final archiveRoot = p.join(target, '.adofai-archive');
  var recorded = false;

  void plan(String rel, {bool archive = false}) {
    final src = p.join(game, rel);
    check(src);
    var dst = p.join(target, rel);
    check(dst);
    if (!exists(src) || moves.containsKey(src)) {
      throw StateError('Mod changed: $rel');
    }
    if (archive) {
      for (
        var n = 2;
        exists(dst) || reserved.contains(dst.toLowerCase());
        n++
      ) {
        dst = '${p.join(target, rel)}-$n';
      }
    }
    if (exists(dst) || !reserved.add(dst.toLowerCase())) {
      throw StateError(
        'Destination already contains $rel. Deselect it and try again.',
      );
    }
    moves[src] = dst;
  }

  if (refs.toSet().length != refs.length ||
      archives.toSet().length != archives.length) {
    throw ArgumentError('Duplicate selection.');
  }
  for (final ref in refs) {
    final item = installed
        .where(
          (i) =>
              (i.file == null
                  ? i.slug
                  : p.relative(i.file!.path, from: game)) ==
              ref,
        )
        .single;
    final record = item.file == null ? from.mods.remove(ref)! : null;
    final paths = record?.paths ?? [ref];
    final absolute = paths.map((x) => p.join(game, x)).toList();
    final off =
        disabled.isNotEmpty &&
        CelestineOff.idsAt(game, absolute).any(disabled.contains);
    if (record != null &&
        (to.mods.containsKey(ref) ||
            ref != p.basename(ref) ||
            ref.startsWith('.'))) {
      throw StateError('Invalid or duplicate mod: $ref.');
    }
    for (final rel in paths) {
      final parts = p.split(rel);
      if (parts.length < 2 ||
          !const {
            'Mods',
            'UMMMods',
            'UserData',
            'UserLibs',
            'Plugins',
          }.contains(parts.first) ||
          parts.any((s) => s.startsWith('.')) ||
          from.ownerSlug(rel) != null ||
          to.ownerSlug(rel) != null) {
        throw StateError('Cannot move shared or unsupported path: $rel');
      }
      if (off) {
        check(p.join(game, rel));
      } else {
        plan(rel);
      }
    }
    if (record != null) {
      recorded = true;
      if (!off) to.mods[ref] = record;
    }
    // An in-game switch belongs to this profile. Carry disabled mods as
    // archives so the destination loader cannot unexpectedly start them.
    if (off) {
      turnOff.add((tx) {
        if (record == null) {
          ModStore.archive(item.file!, tx: tx, archiveRoot: archiveRoot);
        } else {
          ModStore.archiveRecorded(
            item.name,
            ref,
            record,
            absolute,
            game,
            tx: tx,
            archiveRoot: archiveRoot,
          );
        }
      });
    }
  }
  for (final key in archives) {
    final entry = archived.singleWhere((a) => a.key == key);
    plan(p.join('.adofai-archive', entry.key), archive: true);
  }
  if (moves.isEmpty && turnOff.isEmpty) {
    throw ArgumentError('Select mods to move.');
  }
  final tx = Journal.begin(root, 'Move mods between instances');
  try {
    for (final e in moves.entries) {
      if (exists(e.value)) throw StateError('Destination changed. Try again.');
      tx.move(e.key, e.value);
    }
    for (final archive in turnOff) {
      archive(tx);
    }
    if (recorded) {
      // The journal already backs up the live record.
      for (final folder in [game, target]) {
        if (folder == root) continue;
        final file = p.join(folder, '.amm', 'installed.json');
        tx.remove(file);
        tx.track(file);
      }
      to.save(target);
      from.save(game);
    }
    // The destination snapshot is temporary. Never expose stale paths in Undo.
    tx.finishTransfer();
  } catch (_) {
    tx.rollback();
    rethrow;
  }
}
