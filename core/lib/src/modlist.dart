import 'dart:convert';
import 'net.dart';
import 'mod_registry.dart';
import 'release.dart';

/// One file of a modlist.org version; a null field means it suits any.
/// [gameVersion] is free text: `3.4.0`, `>=3.1.0`, `2.9.8+`, `3.3.1-3.4.x`.
class ModlistFile {
  final String? loader;
  final String? platform;
  final String? gameVersion;

  const ModlistFile({this.loader, this.platform, this.gameVersion});

  /// The files of a `latestVersion` object.
  static List<ModlistFile> listOf(Map<String, dynamic>? latest) => [
        for (final f in (latest?['files'] as List?) ?? const [])
          if (f is Map<String, dynamic>)
            ModlistFile(
                loader: f['loader'] as String?,
                platform: _text(f['platform']),
                gameVersion: _text(f['gameVersion'])),
      ];

  // One odd file must not cost the whole listing.
  static String? _text(Object? v) => v is String ? v : null;

  /// The label of the file among [files] for [game], an installed version or
  /// only its major one (`3`); null when none covers it. Of several, the one
  /// starting nearest [game]. modlist.org gives a file only for its label
  /// verbatim, and for anything else the first file.
  static String? labelFor(List<ModlistFile> files, String game,
      {required String loader, required String platform}) {
    String? label, from;
    for (final f in files) {
      if ((f.loader ?? loader) != loader || (f.platform ?? platform) != platform) continue;
      final low = _start(f.gameVersion ?? '', game);
      if (low != null && (from == null || isNewerVersion(low, from))) {
        (label, from) = (f.gameVersion, low);
      }
    }
    return label;
  }

  static final _range = RegExp(
      r'^(>=)?\s*(\d+(?:\.\d+)*)(?:\.x)?\s*(?:(\+)|-\s*(\d+(?:\.\d+)*)(?:\.x)?)?$',
      caseSensitive: false);

  /// Where the range in [label] that covers [game] starts; null when none does.
  static String? _start(String label, String game) {
    // Compares only the parts both give: 3.4.12 is within 3.4.x.
    String cut(String v, String to) => v.split('.').take(to.split('.').length).join('.');
    for (final part in label.split(',')) {
      final m = _range.firstMatch(part.trim());
      if (m == null) continue;
      final low = m[2]!;
      final open = m[1] != null || m[3] != null;
      final high = m[4] ?? (open ? null : low);
      if (isNewerVersion(cut(low, game), game)) continue;
      if (high != null && isNewerVersion(cut(game, high), high)) continue;
      return low;
    }
    return null;
  }
}

/// A mod listed on modlist.org.
class ModlistMod {
  final String slug;
  final String name;
  final String summary;
  final String description; // Markdown, as the mod's page shows it
  final String? version; // latestVersion.version
  final List<String> dependencies; // slugs
  final Set<String> loaders; // empty means the file works with any loader
  final List<ModlistFile> files; // latestVersion.files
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
    this.description = '',
    this.version,
    this.dependencies = const [],
    this.loaders = const {},
    this.files = const [],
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
    final files = ModlistFile.listOf(latest);
    return ModlistMod(
      slug: j['slug'] as String,
      name: j['name'] as String,
      summary: j['summary'] as String? ?? '',
      description: j['description'] as String? ?? '',
      version: latest?['version'] as String?,
      dependencies: ((j['dependencies'] as List?) ?? const []).cast<String>(),
      loaders: {for (final f in files) ?f.loader},
      files: files,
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

  /// That version's files.
  final List<ModlistFile> files;

  /// That version's changelog, Markdown; '' when it has none.
  final String changelog;

  const ModlistBranch(
      {required this.id,
      required this.name,
      this.isDefault = false,
      this.isBeta = false,
      this.version,
      this.files = const [],
      this.changelog = ''});

  factory ModlistBranch.fromJson(Map<String, dynamic> j) => ModlistBranch(
        id: j['_id'] as String,
        name: j['name'] as String,
        isDefault: j['isDefault'] as bool? ?? false,
        isBeta: j['isBeta'] as bool? ?? false,
        version: (j['latestVersion'] as Map<String, dynamic>?)?['version'] as String?,
        files: ModlistFile.listOf(j['latestVersion'] as Map<String, dynamic>?),
        changelog: (j['latestVersion'] as Map<String, dynamic>?)?['changelog'] as String? ?? '',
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
  /// [gameVersion] is a file's label (see [ModlistFile.labelFor]).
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
