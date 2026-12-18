import 'dart:io';
import 'dart:convert';

import 'net.dart';
import 'platform/game_paths.dart';
import 'version.dart';

/// One Steam build of the game, as the game index labels it.
class Build {
  final String id, version, branch;
  final int release;

  /// This computer's game depot manifest (macOS 977952, Linux 977954): what Steam's download_depot fetches this
  /// build by. Null when it isn't known: that build can't be downloaded here.
  final String? manifest;
  const Build(this.id, this.version, this.release, this.branch, [this.manifest]);
}

/// "3.4.0 r150 (alpha)".
String buildLabel(Build b) => '${gameLabel(b)} (${b.branch})';

/// "3.4.0 r150", as Celestine shows the game.
String gameLabel(Build b) => b.release == 0 ? b.version : '${b.version} r${b.release}';

/// Which builds one mod release fits: inclusive index ranges into [ModCompat.builds].
class CompatResult {
  final List<(int, int)> fits;
  final String? recommended;
  final int checked, unchecked;
  const CompatResult(this.fits, this.recommended, this.checked, this.unchecked);

  bool fitsBuild(int i) => fits.any((r) => r.$1 <= i && i <= r.$2);
}

/// The installed game, from Steam's appmanifest.
class InstalledBuild {
  final String buildId, branch;

  /// An older build Celestine Client swapped in; Steam still records the newer one.
  final bool older;
  const InstalledBuild({required this.buildId, required this.branch, this.older = false});
}

/// The Linux game depot's (977954) manifests by build id; mod-compat.json has the macOS depot's only. From Steam's
/// logs/content_log.txt on a Linux PC: `finished update ... (BuildID <id>) : 977954 (<manifest>)`.
// ponytail: kept by hand, so a build reaches Linux only once it is added here; a linux column in builds.tsv and the
// game index would carry them with the macOS ones.
const linuxManifests = {
  '21638462': '9023192970703062894', // 2.9.8 r136
  '23439051': '5842529683606816858',
  '23481980': '1396493171113113494', // 3.1.0 r141
  '23514013': '6496906711683787867', // 3.1.1 r142
  '23751637': '8647076251465667293', // 3.1.2 r143
  '23805287': '4411502221839577904', // older-2.9.8 branch
  '23935606': '1205441995000949574', // 3.2.0 r145
  '24345264': '2140446484785026130', // 3.3.0 r147
  '24397494': '5224208323207550260', // 3.3.1 r148, older branch
  '26328570': '7583549690602952423',
  '26397875': '3935026877145861007', // 3.4.0 r150
};

/// compat/mod-compat.json: per mod, variant (default, melon) and version, the game builds it fits.
class ModCompat {
  final List<Build> builds;

  /// Branch -> its current build id.
  final Map<String, String> branches;
  final Map<String, Map<String, Map<String, CompatResult>>> _mods;
  ModCompat(this.builds, this.branches, Map<String, Map<String, Map<String, CompatResult>>> mods)
      : _mods = {for (final e in mods.entries) e.key.toLowerCase(): e.value};

  CompatResult? result(String modId, String variant, String version) => _mods[modId.toLowerCase()]?[variant]?[version];

  static const url = 'https://raw.githubusercontent.com/$repoSlug/$contentBranch/compat/mod-compat.json';

  /// Throws [FormatException] when the file isn't the pinned shape.
  static ModCompat parse(String text) {
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      final builds = [
        for (final b in j['builds'] as List)
          Build(b['id'] as String, b['version'] as String, b['release'] as int, b['branch'] as String,
              GamePaths.linuxBuild ? linuxManifests[b['id']] : b['manifest'] as String?),
      ];
      CompatResult res(Map<String, dynamic> r) => CompatResult(
            [for (final f in r['fits'] as List) ((f as List)[0] as int, f[1] as int)],
            r['recommended'] as String?,
            r['checked'] as int,
            r['unchecked'] as int,
          );
      return ModCompat(builds, (j['branches'] as Map).cast<String, String>(), {
        for (final m in (j['mods'] as Map<String, dynamic>).entries)
          m.key: {
            for (final v in (m.value as Map<String, dynamic>).entries)
              v.key: {for (final r in (v.value as Map<String, dynamic>).entries) r.key: res(r.value as Map<String, dynamic>)},
          },
      });
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('mod-compat.json: $e');
    }
  }

  /// Tests set it.
  static ModCompat? cache;

  /// Fetched once per run (a failure is tried again next time); null when unreachable or garbled: no advice
  /// anywhere, never an error.
  static Future<ModCompat?> load() async {
    if (cache != null) return cache;
    try {
      // Local macOS test builds can preview a new index before publication.
      if (const bool.fromEnvironment('CMM_LOCAL_COMPAT')) {
        final resource = File(Platform.resolvedExecutable).parent.parent.uri.resolve('Resources/mod-compat.json');
        return cache = parse(await File.fromUri(resource).readAsString());
      }
      final r = await httpClient.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
      return r.statusCode == 200 ? cache = parse(r.body) : null;
    } catch (_) {
      return null;
    }
  }
}

/// What to tell the player about one installed mod release and their game.
sealed class Advice {
  const Advice();
}

class Fits extends Advice {
  const Fits();
}

/// Another branch's current build fits: switch the game to it.
class SwitchBranch extends Advice {
  final String branch;
  final Build build;
  const SwitchBranch(this.branch, this.build);
}

/// The current build of the player's own branch fits, and theirs is an older one: let Steam update the game.
class UpdateGame extends Advice {
  final Build build;
  const UpdateGame(this.build);
}

/// No current build fits: [build] is what the mod was made for.
class WaitForUpdate extends Advice {
  final Build build;
  const WaitForUpdate(this.build);
}

/// Nothing known: not scanned, nothing checkable, or a game newer than the index.
class NoAdvice extends Advice {
  const NoAdvice();
}

Advice adviceFor(ModCompat c, CompatResult r, InstalledBuild b) {
  if (r.recommended == null) return const NoAdvice();
  final now = c.builds.indexWhere((x) => x.id == b.buildId);
  if (now < 0) return const NoAdvice(); // the game updated after the last index run
  // The recommended build fits by definition: a hand-written one in mods.json may name a build the scan didn't fit.
  bool fits(int i) => r.fitsBuild(i) || c.builds[i].id == r.recommended;
  if (fits(now)) return const Fits();
  int current(String branch) => c.builds.indexWhere((x) => x.id == c.branches[branch]);
  final own = current(b.branch);
  if (own >= 0 && fits(own)) return UpdateGame(c.builds[own]);
  // Game v2 and v3 take different loaders, so never from one to the other.
  String major(int i) => c.builds[i].version.split('.').first;
  // Public first: it's the branch every player can switch to.
  final names = c.branches.keys.toList()..sort((a, b) => a == 'public' ? -1 : b == 'public' ? 1 : a.compareTo(b));
  for (final name in names) {
    final i = current(name);
    if (i >= 0 && fits(i) && major(i) == major(now)) return SwitchBranch(name, c.builds[i]);
  }
  final rec = c.builds.where((x) => x.id == r.recommended);
  return rec.isEmpty ? const NoAdvice() : WaitForUpdate(rec.first);
}
