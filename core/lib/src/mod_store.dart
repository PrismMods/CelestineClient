import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import 'journal.dart';
import 'models.dart';
import 'platform/game_paths.dart';
import 'record.dart';

/// On-disk handling of installed and archived mods (Mods/, UMMMods/ and the
/// `.adofai-archive` folder).
class ModStore {
  /// Finder and zip leftovers (`.DS_Store`, `._x`, `__MACOSX`), never mods.
  static bool isJunk(String name) =>
      name.startsWith('.') || name == '__MACOSX';

  /// Scans the game's mods folders (Mods/ and UMMMods/) for installed mods:
  /// folders (UMM-style) and loose .dll files (MelonLoader-style).
  static List<InstalledMod> scanInstalled({String? gameRoot}) {
    final result = <InstalledMod>[];
    final seen = <String>{};
    final root = gameRoot ?? GamePaths.gamePath;
    for (final dirPath in [p.join(root, 'Mods'), p.join(root, 'UMMMods')]) {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) continue;
      for (final entity in dir.listSync()) {
        final name = p.basename(entity.path);
        if (isJunk(name)) continue;
        if (!seen.add(entity.path)) continue;
        if (entity is Directory) {
          // A folder that only holds other folders or loose files (a "temp"
          // for unused mods) is not a mod.
          if (!_looksLikeMod(entity)) continue;
          result.add(InstalledMod(
            name: infoField(entity.path, 'DisplayName') ?? name,
            path: entity.path,
            isDirectory: true,
          ));
        } else if (entity is File && name.toLowerCase().endsWith('.dll')) {
          result.add(InstalledMod(name: name, path: entity.path, isDirectory: false));
        }
      }
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  /// A UMM Info.json, a Celestine mod.json, or a DLL at the folder's top.
  static bool _looksLikeMod(Directory d) {
    final names = [
      for (final e in d.listSync())
        if (e is File) p.basename(e.path).toLowerCase()
    ];
    return names.contains('info.json') ||
        names.contains('mod.json') ||
        names.any((n) => n.endsWith('.dll')) && !isFilesOfDll(d.path);
  }

  /// Whether [dir] is an `XFiles/` next to its `X.dll`: what our MelonLoader
  /// builds ship beside the DLL.
  static bool isFilesOfDll(String dir) =>
      dir.endsWith('Files') &&
      File('${dir.substring(0, dir.length - 'Files'.length)}.dll').existsSync();

  // Profile snapshots move on save. Archive metadata always uses the stable
  // game folder, and only the in-memory restore target follows the editor.
  static String _origin(String path, {bool reading = false}) {
    final editor = GamePaths.editor;
    if (editor == null) return path;
    final from = reading ? editor.game : editor.path;
    final to = reading ? editor.path : editor.game;
    if (!p.isWithin(from, path)) throw FormatException('Invalid archive origin', path);
    return p.join(to, p.relative(path, from: from));
  }

  /// Mods soft-deleted into the archive, sorted by name.
  static List<ArchivedMod> scanArchived({String? gameRoot}) {
    final root = Directory(gameRoot == null ? GamePaths.archivePath : p.join(gameRoot, '.adofai-archive'));
    if (!root.existsSync()) return [];
    final result = <ArchivedMod>[];
    for (final entity in root.listSync()) {
      if (entity is! Directory) continue;
      final meta = File(p.join(entity.path, '_archive.json'));
      if (!meta.existsSync()) continue;
      try {
        final j = jsonDecode(meta.readAsStringSync()) as Map<String, dynamic>;
        final rec = j['record'] as Map<String, dynamic>?;
        result.add(ArchivedMod(
          name: j['name'] as String? ?? p.basename(entity.path),
          key: p.basename(entity.path),
          // A recorded mod lists every path; older entries hold one.
          items: [
            for (final i in (j['items'] as List?) ?? [j])
              (_origin((i as Map<String, dynamic>)['origin'] as String, reading: true),
                  p.join(entity.path, i['payload'] as String)),
          ],
          slug: j['slug'] as String?,
          record: rec == null ? null : RecordEntry.fromJson(rec),
        ));
      } catch (_) {}
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  /// Permanently removes a mod file or folder; errors are ignored.
  static void delete(String path) {
    try {
      if (FileSystemEntity.isDirectorySync(path)) {
        Directory(path).deleteSync(recursive: true);
      } else if (File(path).existsSync()) {
        File(path).deleteSync();
      }
    } catch (_) {}
  }

  /// "Keep Data": moves [mod] into the archive so it stops loading but can be
  /// restored later.
  static void archive(InstalledMod mod, {Tx? tx, String? archiveRoot}) {
    final base = p.basename(mod.path);
    final entryDir = _freshEntry(base, tx, archiveRoot);
    _move(tx, mod.path, p.join(entryDir, base));
    File(p.join(entryDir, '_archive.json')).writeAsStringSync(jsonEncode({
      'name': mod.name,
      'origin': _origin(mod.path),
      'isDirectory': mod.isDirectory,
      'payload': base,
    }));
  }

  /// "Keep Data" for a recorded mod: all of [paths] (absolute, inside
  /// [gameRoot]) go into one archive entry that also keeps [record], so the
  /// mod restores whole and recorded again.
  static void archiveRecorded(String name, String slug, RecordEntry record,
      List<String> paths, String gameRoot, {Tx? tx, String? archiveRoot}) {
    final entryDir = _freshEntry(slug, tx, archiveRoot);
    final items = <Map<String, String>>[];
    for (final abs in paths) {
      if (FileSystemEntity.typeSync(abs) == FileSystemEntityType.notFound) continue;
      final payload = p.join('files', p.relative(abs, from: gameRoot));
      Directory(p.dirname(p.join(entryDir, payload))).createSync(recursive: true);
      _move(tx, abs, p.join(entryDir, payload));
      items.add({'origin': _origin(abs), 'payload': payload});
    }
    File(p.join(entryDir, '_archive.json')).writeAsStringSync(jsonEncode({
      'name': name,
      'slug': slug,
      'record': record.toJson(),
      'items': items,
    }));
  }

  /// A new, empty archive entry named [base], or `base-2`, `base-3`… when an
  /// earlier archive already has the name (it must not be overwritten).
  static String _freshEntry(String base, Tx? tx, String? archiveRoot) {
    final root = archiveRoot ?? GamePaths.archivePath;
    var dir = p.join(root, base);
    for (var n = 2; FileSystemEntity.typeSync(dir) != FileSystemEntityType.notFound; n++) {
      dir = p.join(root, '$base-$n');
    }
    tx?.track(dir);
    Directory(dir).createSync(recursive: true);
    return dir;
  }

  /// A plain move, or one [tx] can undo.
  static void _move(Tx? tx, String from, String to) =>
      tx == null ? moveEntity(from, to) : tx.move(from, to);

  /// Puts an archived mod back at its original location(s), replacing
  /// whatever is there.
  static void restore(ArchivedMod a, {Tx? tx}) {
    for (final (origin, payload) in a.items) {
      Directory(p.dirname(origin)).createSync(recursive: true);
      if (tx != null) {
        // The transaction keeps whatever sat at [origin].
        if (FileSystemEntity.typeSync(payload) != FileSystemEntityType.notFound) {
          tx.move(payload, origin);
        }
      } else if (FileSystemEntity.typeSync(origin) != FileSystemEntityType.notFound) {
        if (FileSystemEntity.isDirectorySync(origin)) {
          Directory(origin).deleteSync(recursive: true);
        } else {
          File(origin).deleteSync();
        }
      }
      if (FileSystemEntity.typeSync(payload) != FileSystemEntityType.notFound) {
        moveEntity(payload, origin);
      }
    }
    if (tx != null) {
      // Undo brings the entry back before it moves the files in.
      tx.remove(p.join(GamePaths.archivePath, a.key));
    } else {
      deleteArchived(a);
    }
  }

  /// Removes an archive entry for good.
  static void deleteArchived(ArchivedMod a) {
    final entryDir = p.join(GamePaths.archivePath, a.key);
    if (Directory(entryDir).existsSync()) {
      Directory(entryDir).deleteSync(recursive: true);
    }
  }

  /// UMM mods are folders in [dir] that contain an info.json (any case).
  static List<String> findUmmMods(String dir) {
    if (!Directory(dir).existsSync()) return [];
    final result = <String>[];
    for (final entity in Directory(dir).listSync()) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (isJunk(name)) continue;
      final hasInfo = entity
          .listSync()
          .any((f) => p.basename(f.path).toLowerCase() == 'info.json');
      if (hasInfo) result.add(name);
    }
    result.sort();
    return result;
  }

  /// Moves the folders [names] from [from] to [to], returning those moved.
  /// A failure is passed to [onError] and the rest still move.
  static List<String> moveMods(List<String> names, String from, String to,
      {void Function(String name, Object error)? onError}) {
    Directory(to).createSync(recursive: true);
    final moved = <String>[];
    for (final name in names) {
      try {
        moveEntity(p.join(from, name), p.join(to, name));
        moved.add(name);
      } catch (e) {
        onError?.call(name, e);
      }
    }
    return moved;
  }

  /// A string field from a mod folder's `Info.json`/`info.json`, if non-empty.
  static String? infoField(String folder, String key) {
    for (final fname in const ['Info.json', 'info.json']) {
      final f = File(p.join(folder, fname));
      if (!f.existsSync()) continue;
      try {
        final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        final v = j[key] as String?;
        if (v != null && v.isNotEmpty) return v;
      } catch (_) {}
    }
    return null;
  }

  /// Moves a file or directory to [dst] (replacing it), falling back to
  /// copy + delete across volumes.
  static void moveEntity(String src, String dst) {
    final isDir = FileSystemEntity.isDirectorySync(src);
    if (isDir && Directory(dst).existsSync()) {
      Directory(dst).deleteSync(recursive: true);
    } else if (!isDir && File(dst).existsSync()) {
      File(dst).deleteSync();
    }
    try {
      if (isDir) {
        Directory(src).renameSync(dst);
      } else {
        File(src).renameSync(dst);
      }
    } on FileSystemException {
      _copyRecursive(src, dst);
      if (isDir) {
        Directory(src).deleteSync(recursive: true);
      } else {
        File(src).deleteSync();
      }
    }
  }

  static void _copyRecursive(String src, String dst) {
    if (FileSystemEntity.isDirectorySync(src)) {
      Directory(dst).createSync(recursive: true);
      for (final entity in Directory(src).listSync()) {
        _copyRecursive(entity.path, p.join(dst, p.basename(entity.path)));
      }
    } else {
      File(dst).parent.createSync(recursive: true);
      File(src).copySync(dst);
    }
  }
}
