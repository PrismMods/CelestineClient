import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import 'install/neoumm_loader.dart';
import 'models.dart';

/// One mod recorded as installed by amm.
class RecordEntry {
  /// `'mods.json'` or `'modlist.org'`.
  final String source;
  final String? version;

  /// Relative to the game root, `/`-separated.
  final List<String> paths;

  /// SHA-256 (hex) of the download it was installed from.
  final String? sha256;

  /// The modlist.org branch it follows (e.g. `alpha`); null for the default.
  final String? branch;

  const RecordEntry(
      {required this.source,
      this.version,
      required this.paths,
      this.sha256,
      this.branch});

  factory RecordEntry.fromJson(Map<String, dynamic> e) => RecordEntry(
        source: e['source'] as String,
        version: e['version'] as String?,
        paths: (e['paths'] as List).cast<String>(),
        sha256: e['sha256'] as String?,
        branch: e['branch'] as String?,
      );

  RecordEntry withPaths(List<String> paths) => RecordEntry(
      source: source, version: version, paths: paths, sha256: sha256, branch: branch);

  RecordEntry withBranch(String? branch) => RecordEntry(
      source: source, version: version, paths: paths, sha256: sha256, branch: branch);

  Map<String, dynamic> toJson() => {
        'source': source,
        'version': version,
        'paths': paths,
        'sha256': ?sha256,
        'branch': ?branch,
      };

  /// Whether [relPath] is one of [paths] or inside one.
  bool owns(String relPath) =>
      paths.any((q) => relPath == q || relPath.startsWith('$q/'));
}

/// `<game>/.amm/installed.json`: the loader method and mods amm installed.
class AmmRecord {
  Method? method;
  final Map<String, RecordEntry> mods = {};

  static String _file(String gameRoot) =>
      p.join(gameRoot, '.amm', 'installed.json');

  /// Reads the record; a missing file gives an empty one, a corrupt file is
  /// renamed to `installed.json.bad` and an empty one is returned. Entries
  /// none of whose paths exist under [gameRoot] are dropped (the next [save]
  /// persists that).
  static AmmRecord load(String gameRoot, {bool readOnly = false, bool strict = false}) {
    final f = File(_file(gameRoot));
    final rec = AmmRecord();
    if (!f.existsSync()) return rec;
    try {
      final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      final m = j['method'] as String?;
      rec.method = m == null ? null : Method.parse(m);
      (j['mods'] as Map<String, dynamic>? ?? {}).forEach((slug, v) {
        final e = RecordEntry.fromJson(v as Map<String, dynamic>);
        if (!e.paths.any((q) => _exists(gameRoot, q))) return;
        rec.mods[slug] = e;
      });
      return rec;
    } catch (_) {
      if (strict) rethrow;
      try {
        if (!readOnly) f.renameSync('${f.path}.bad');
      } catch (_) {}
      return AmmRecord();
    }
  }

  static bool _exists(String gameRoot, String rel) {
    final abs = p.normalize(p.join(gameRoot, rel));
    return p.isWithin(gameRoot, abs) &&
        FileSystemEntity.typeSync(abs) != FileSystemEntityType.notFound;
  }

  void save(String gameRoot) {
    final f = File(_file(gameRoot));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
      'method': method?.name,
      'mods': {for (final e in mods.entries) e.key: e.value.toJson()},
    }));
  }

  /// Rewrites recorded `fromDir/<name>` path prefixes to `toDir/<name>`.
  void movePaths(String fromDir, String toDir, List<String> names) {
    for (final slug in mods.keys.toList()) {
      final e = mods[slug]!;
      mods[slug] = e.withPaths([
        for (final path in e.paths)
          names.any((n) => path == '$fromDir/$n' || path.startsWith('$fromDir/$n/'))
              ? '$toDir${path.substring(fromDir.length)}'
              : path,
      ]);
    }
  }

  /// Follows mods NeoUMM moved. A loose DLL that got a folder of its own is
  /// recorded as that folder, so what it keeps there goes with it.
  void follow(List<NeoStep> steps) {
    for (final s in steps) {
      final to = s.to;
      if (to == null) continue;
      final loose = p.posix.dirname(s.from) == 'Mods' && p.posix.dirname(p.posix.dirname(to)) == 'Mods';
      mods.updateAll((_, e) => e.withPaths([
            for (final path in e.paths)
              if (path == s.from)
                loose ? p.posix.dirname(to) : to
              else if (p.posix.isWithin(s.from, path))
                p.posix.join(to, p.posix.relative(path, from: s.from))
              else
                path,
          ]));
    }
  }

  /// The slug of the entry that owns [relPath] (equal to, or inside, one of
  /// its paths).
  String? ownerSlug(String relPath) =>
      mods.keys.where((k) => mods[k]!.owns(relPath)).firstOrNull;

  /// The entry that owns [relPath].
  RecordEntry? ownerOf(String relPath) => mods[ownerSlug(relPath)];
}
