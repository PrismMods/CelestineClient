import 'dart:convert';
import 'net.dart';
import 'mod_registry.dart';

/// A mod listed on modlist.org.
class ModlistMod {
  final String slug;
  final String name;
  final String summary;
  final String? version; // latestVersion.version
  final List<String> dependencies; // slugs
  final Set<String> loaders; // empty means the file works with any loader
  final List<String> gameVersions; // free text like "2.9.8+"; empty = unknown
  final String? author; // organization.name, else authorId.username
  final int downloads;
  final List<String> categories;
  final String? logo; // absolute URL
  final String? sourceUrl; // the project's page, e.g. its GitHub repo
  final String? updated; // when latestVersion came out, ISO 8601

  const ModlistMod({
    required this.slug,
    required this.name,
    this.summary = '',
    this.version,
    this.dependencies = const [],
    this.loaders = const {},
    this.gameVersions = const [],
    this.author,
    this.downloads = 0,
    this.categories = const [],
    this.logo,
    this.sourceUrl,
    this.updated,
  });

  factory ModlistMod.fromJson(Map<String, dynamic> j) {
    final latest = j['latestVersion'] as Map<String, dynamic>?;
    final files = (latest?['files'] as List?) ?? const [];
    return ModlistMod(
      slug: j['slug'] as String,
      name: j['name'] as String,
      summary: j['summary'] as String? ?? '',
      version: latest?['version'] as String?,
      dependencies: ((j['dependencies'] as List?) ?? const []).cast<String>(),
      loaders: {
        for (final f in files)
          if ((f as Map<String, dynamic>)['loader'] != null) f['loader'] as String
      },
      gameVersions: [
        for (final v in (latest?['availableGameVersions'] as List?) ??
            [?latest?['gameVersion']])
          if (v is String && v.isNotEmpty) v
      ],
      author: switch (j) {
        {'organization': {'name': final String n}} => n,
        {'authorId': {'username': final String n}} => n,
        _ => null,
      },
      downloads: (j['downloads'] as num?)?.toInt() ?? 0,
      categories: [
        for (final c in (j['categories'] as List?) ?? const [])
          if (c is String) c
      ],
      logo: switch (j['logo']) {
        final String s when s.isNotEmpty =>
          Uri.parse(ModlistClient.site).resolve(s).toString(),
        _ => null,
      },
      sourceUrl: j['sourceUrl'] as String?,
      updated: latest?['createdAt'] as String?,
    );
  }
}

/// A release line of a modlist.org mod: `main`, or e.g. an `alpha` beta.
class ModlistBranch {
  final String id;
  final String name;
  final bool isDefault;
  final bool isBeta;

  /// Its latest version; null when it has none yet.
  final String? version;

  const ModlistBranch(
      {required this.id,
      required this.name,
      this.isDefault = false,
      this.isBeta = false,
      this.version});

  factory ModlistBranch.fromJson(Map<String, dynamic> j) => ModlistBranch(
        id: j['_id'] as String,
        name: j['name'] as String,
        isDefault: j['isDefault'] as bool? ?? false,
        isBeta: j['isBeta'] as bool? ?? false,
        version: (j['latestVersion'] as Map<String, dynamic>?)?['version'] as String?,
      );

  /// The branch [want] names (any case), or the beta one when [want] is
  /// null; null when [branches] has no such branch.
  static ModlistBranch? pick(List<ModlistBranch> branches, String? want) =>
      branches.where((b) => want == null
          ? b.isBeta
          : b.name.toLowerCase() == want.toLowerCase()).firstOrNull;
}

class ModlistClient {
  static const site = 'https://modlist.org';
  static const base = '$site/api/mods';

  /// Slugs safe in a URL path and as a folder name (as update_mods.py checks).
  static final _safeSlug = RegExp(r'^[a-z0-9][a-z0-9._-]*$');

  /// Fetches every ADOFAI mod, following pagination, skipping any whose slug
  /// isn't [_safeSlug]. Throws on any failure.
  static Future<List<ModlistMod>> fetchAll() async {
    final mods = <ModlistMod>[];
    var page = 1;
    while (true) {
      final resp = await httpClient
          .get(Uri.parse('$base?game=adofai&limit=50&page=$page'))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode >= 400) {
        throw ModRegistryException("Couldn't fetch modlist.org (HTTP ${resp.statusCode}).");
      }
      final body = jsonDecode(resp.body) as Map<String, dynamic>;
      mods.addAll((body['mods'] as List)
          .map((e) => ModlistMod.fromJson(e as Map<String, dynamic>))
          .where((m) => _safeSlug.hasMatch(m.slug)));
      final total = (body['pagination'] as Map<String, dynamic>)['totalPages'] as int;
      if (page >= total) return mods;
      page++;
    }
  }

  /// The branches of mod [slug], from its detail page. Throws on any failure.
  static Future<List<ModlistBranch>> branches(String slug) async {
    if (!_safeSlug.hasMatch(slug)) throw ModRegistryException('Bad slug: $slug');
    final resp = await httpClient
        .get(Uri.parse('$base/$slug'))
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode >= 400) {
      throw ModRegistryException("Couldn't fetch $slug from modlist.org (HTTP ${resp.statusCode}).");
    }
    final mod = (jsonDecode(resp.body) as Map<String, dynamic>)['mod'] as Map<String, dynamic>;
    return [
      for (final b in (mod['branches'] as List?) ?? const [])
        ModlistBranch.fromJson(b as Map<String, dynamic>)
    ];
  }

  /// [branch] is a [ModlistBranch.id]; without one the default branch.
  static Uri downloadUri(String slug,
          {required String loader,
          required String platform,
          String? gameVersion,
          String? branch}) =>
      Uri.parse('$base/$slug/download').replace(queryParameters: {
        'loader': loader,
        'platform': platform,
        'gameVersion': ?gameVersion,
        'branch': ?branch,
      });
}
