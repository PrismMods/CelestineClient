import 'catalog.dart';
import 'compat.dart';
import 'mod_store.dart';
import 'models.dart';
import 'platform/app_manifest.dart';

/// AWC 2027 published list. Match the active build, not the dormant Steam
/// branch beneath a locally activated public release.
class Awc {
  static const minimum = <String, String?>{
    'Multiplay': null,
    'CourseMod': '0.3.0',
    'AWCSubmissionHelper': '1.0.2',
    'AdofaiTweaks': '2.9.3',
    'KeyboardChatterBlocker': '0.1.3',
    'RainingKeys': '0.5.0',
  };

  // The bundled CourseMod build is an explicit exception to the stable floor.
  static const exceptions = {'CourseMod': '0.3.0-beta.2'};

  static bool matches(InstalledBuild? build) =>
      build != null &&
      !build.older &&
      RegExp(
        r'^awc(?:[-_]?\d{4})?$',
        caseSensitive: false,
      ).hasMatch(build.branch);

  static Future<bool> active(String game) async =>
      matches(await AppManifest.read(game));

  static bool allows(String? id, String? version) {
    if (id == null) return false;
    final key = minimum.keys
        .where((k) => k.toLowerCase() == id.toLowerCase())
        .firstOrNull;
    if (key == null) return false;
    final floor = minimum[key];
    if (floor == null) return true;
    final normalized = version?.trim().replaceFirst(RegExp(r'^[vV]'), '');
    if (normalized != null && exceptions[key] == normalized) return true;
    final match = RegExp(
      r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?(?:\+[\w.-]+)?$',
    ).firstMatch(version?.trim() ?? '');
    if (match == null) return false;
    final parts = floor.split('.').map(int.parse).toList();
    for (var i = 0; i < 3; i++) {
      final value = int.tryParse(match[i + 1]!);
      if (value == null) return false;
      if (value != parts[i]) return value > parts[i];
    }
    return true;
  }

  static bool entry(CatalogEntry e, String? version) =>
      allows(e.ours?.id ?? e.slug.replaceAll('-', ''), version);

  static bool folder(String path) => allows(
    ModStore.infoField(path, 'Id'),
    ModStore.infoField(path, 'Version'),
  );

  static bool archived(ArchivedMod mod) =>
      mod.items.isNotEmpty && mod.items.every((i) => folder(i.$2));
}
