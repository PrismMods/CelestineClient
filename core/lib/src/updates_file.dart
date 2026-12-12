import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'compat.dart';
import 'mod_ops.dart';
import 'mod_store.dart';

/// One mod as Celestine loaded it (celestine/load-report.json).
class ReportMod {
  final String id, version, kind;
  const ReportMod(this.id, this.version, this.kind);
  @override
  bool operator ==(Object other) => other is ReportMod && other.id == id && other.version == version && other.kind == kind;
  @override
  int get hashCode => Object.hash(id, version, kind);
}

/// `<game>/celestine/updates.json`: what Celestine Client tells Celestine's menu (update dots, game-build advice).
class UpdatesFile {
  static String _dir(String gamePath) => p.join(gamePath, 'celestine');

  /// The mods Celestine loaded last run; empty when there's no readable report.
  static List<ReportMod> reportMods(String gamePath) {
    try {
      final j = jsonDecode(File(p.join(_dir(gamePath), 'load-report.json')).readAsStringSync()) as Map<String, dynamic>;
      return [
        for (final m in j['mods'] as List)
          if (m case {'id': final String id, 'version': final String version}) ReportMod(id, version, m['kind'] as String? ?? ''),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Mod id -> newer version, under the id each mod has on disk and the one the catalog knows: a mod only
  /// modlist.org lists has a display name there, and a .dll has no id on disk.
  static Map<String, String> latestById(String gamePath, List<Upgrade> ups) => {
        for (final u in ups) ...{
          u.entry.ours?.id ?? u.entry.name: u.to,
          for (final path in u.oldPaths) ?ModStore.infoField(p.join(gamePath, path), 'Id'): u.to,
        },
      };

  /// Per loaded mod, keyed by its id as Celestine reports it: `update` when [latest] (mod id -> newer version)
  /// names one not known to miss [build], and `game`/`branch`/`switch`/`updateGame` when its installed version was
  /// scanned and doesn't fit [build].
  static Map<String, Map<String, Object>> entries({
    required List<ReportMod> report,
    required Map<String, String> latest,
    required ModCompat? compat,
    required InstalledBuild? build,
  }) {
    final newer = {for (final e in latest.entries) e.key.toLowerCase(): e.value};
    final out = <String, Map<String, Object>>{};
    for (final m in report) {
      final e = <String, Object>{};
      Advice advice(String version) {
        final r = compat?.result(m.id, m.kind == 'melon' ? 'melon' : 'default', version);
        return r == null || build == null ? const NoAdvice() : adviceFor(compat!, r, build);
      }

      if (newer[m.id.toLowerCase()] case final u? when u != m.version) {
        if (advice(u) case Fits() || NoAdvice()) e['update'] = u;
      }
      switch (advice(m.version)) {
        case SwitchBranch(:final branch, build: final b):
          e.addAll({'game': gameLabel(b), 'branch': branch, 'switch': true});
        case UpdateGame(build: final b):
          e.addAll({'game': gameLabel(b), 'branch': b.branch, 'switch': false, 'updateGame': true});
        case WaitForUpdate(build: final b):
          e.addAll({'game': gameLabel(b), 'branch': b.branch, 'switch': false});
        case Fits() || NoAdvice():
      }
      if (e.isNotEmpty) out[m.id] = e;
    }
    return out;
  }

  /// Writes the file, or deletes it when nothing is listed. Without Celestine (no celestine folder) does nothing.
  static Future<void> write(String gamePath, Map<String, Map<String, Object>> mods) async {
    final dir = Directory(_dir(gamePath));
    if (!dir.existsSync()) return;
    final f = File(p.join(dir.path, 'updates.json'));
    if (mods.isEmpty) {
      if (f.existsSync()) await f.delete();
      return;
    }
    // Written aside, then renamed: Celestine never reads half a file.
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ')
        .convert({'checked': DateTime.now().toUtc().toIso8601String(), 'mods': mods}));
    await tmp.rename(f.path);
  }
}
