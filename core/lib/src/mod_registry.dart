import 'dart:convert';
import 'net.dart';
import 'version.dart';

/// A mod entry from mods.json, mirroring the macOS app's `Mod`.
class Mod {
  final String id;
  final String slug; // lowercase handle used on the command line
  final String url;
  final String? urlV2; // download for the v2.x build (falls back to url)
  final String? urlMelon; // download to use when the loader is MelonLoader
  /// Set in mods.json: available on 1.x builds. Unset, a mod shows on 1.x when it does on 3.x, as before the field.
  final bool? v1Set;
  bool get v1 => v1Set ?? v3;
  final bool v2; // available on the v2.x (Unity 2022) build
  final bool v3; // available on the v3.x+ (Unity 6) build
  final bool jalib; // depends on JALib (MelonLoader on macOS only; hidden otherwise)
  final String? install; // special install handler key (e.g. "quartz")
  final String? version; // newest version of `url`, when the bot tracks it
  final String? versionMelon; // same for `urlMelon`
  final String? summary; // one line, shown when modlist.org has none
  final String? repo; // GitHub `owner/name` that `url` is a release of
  final String? asset; // pattern (Python's) for the release file `url` is
  final String? repoMelon; // same for `urlMelon` (falls back to repo)
  final String? assetMelon;

  const Mod({
    required this.id,
    required this.slug,
    required this.url,
    this.urlV2,
    this.urlMelon,
    this.v1Set,
    this.v2 = true,
    this.v3 = true,
    this.jalib = false,
    this.install,
    this.version,
    this.versionMelon,
    this.summary,
    this.repo,
    this.asset,
    this.repoMelon,
    this.assetMelon,
  });

  factory Mod.fromJson(Map<String, dynamic> j) => Mod(
        id: j['id'] as String,
        slug: j['slug'] as String? ?? (j['id'] as String).toLowerCase(),
        url: j['url'] as String,
        urlV2: j['urlV2'] as String?,
        urlMelon: j['urlMelon'] as String?,
        v1Set: j['v1'] as bool?,
        v2: j['v2'] as bool? ?? true,
        v3: j['v3'] as bool? ?? true,
        jalib: j['jalib'] as bool? ?? false,
        install: j['install'] as String?,
        version: j['version'] as String?,
        versionMelon: j['versionMelon'] as String?,
        summary: j['summary'] as String?,
        repo: j['repo'] as String?,
        asset: j['asset'] as String?,
        repoMelon: j['repoMelon'] as String?,
        assetMelon: j['assetMelon'] as String?,
      );

  String resolvedUrl({required bool isGameV2, required bool isMelonLoader}) {
    if (isMelonLoader && urlMelon != null) return urlMelon!;
    if (isGameV2 && urlV2 != null) return urlV2!;
    return url;
  }

  /// Version matching [resolvedUrl]; null for a `urlV2` pin, which isn't tracked.
  String? resolvedVersion({required bool isGameV2, required bool isMelonLoader}) {
    if (isMelonLoader && urlMelon != null) return versionMelon;
    if (isGameV2 && urlV2 != null) return null;
    return version;
  }

  /// The GitHub repo and release file pattern [resolvedUrl] comes from;
  /// null when it isn't a tracked release (a `urlV2` pin, or none listed).
  ({String repo, RegExp asset})? releaseSource(
      {required bool isGameV2, required bool isMelonLoader}) {
    final melon = isMelonLoader && urlMelon != null;
    if (!melon && isGameV2 && urlV2 != null) return null;
    final r = melon ? repoMelon ?? repo : repo;
    final a = melon ? assetMelon : asset;
    if (r == null || a == null) return null;
    // mods.json patterns are Python's, and Dart has no inline (?i).
    final i = a.startsWith('(?i)');
    return (repo: r, asset: RegExp(i ? a.substring(4) : a, caseSensitive: !i));
  }
}

class ModRegistryException implements Exception {
  final String message;
  ModRegistryException(this.message);
  @override
  String toString() => message;
}

class ModRegistry {
  /// Source of truth at runtime — edit mods.json in the repo to change the mod
  /// list without rebuilding the app.
  static const registryUrl =
      'https://raw.githubusercontent.com/$repoSlug/$contentBranch/mods.json';

  /// Fetches the mod list from the repo, with the GitHub download counts the bot keeps for every catalog mod that has a
  /// repo, by slug. Throws on any network/decode failure so the caller can surface the error rather than masking it.
  static Future<({List<Mod> mods, Map<String, int> downloads})> fetch() async {
    final resp = await httpClient
        .get(Uri.parse(registryUrl))
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode >= 400) {
      throw ModRegistryException("Couldn't fetch the mod list (HTTP ${resp.statusCode}).");
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final list = (decoded['mods'] as List)
        .map((e) => Mod.fromJson(e as Map<String, dynamic>))
        .toList();
    if (list.isEmpty) throw ModRegistryException('The mod list was empty.');
    final counts = decoded['downloads'];
    return (
      mods: list,
      downloads: {
        if (counts is Map)
          for (final c in counts.entries)
            if (c.value is int) (c.key as String).toLowerCase(): c.value as int,
      },
    );
  }
}
