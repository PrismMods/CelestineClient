import 'dart:convert';

import 'mod_registry.dart';
import 'net.dart';

/// A mod listed on The Universal Forums (tuforums.com).
class TufMod {
  final String slug;
  final String name;
  final String summary;
  final String description; // Markdown, as the mod's page shows it
  final String? version;
  final String? downloadUrl;
  final String? projectUrl;
  final String? author;
  final int downloads;
  final bool deprecated;

  /// When its latest version was posted, ISO 8601.
  final String? updated;

  /// Its tags' names, lower-cased like modlist.org's categories.
  final List<String> categories;

  const TufMod({
    required this.slug,
    required this.name,
    this.summary = '',
    this.description = '',
    this.version,
    this.downloadUrl,
    this.projectUrl,
    this.author,
    this.downloads = 0,
    this.deprecated = false,
    this.updated,
    this.categories = const [],
  });

  /// Its page on the site (the web app's `mods/:slug` route).
  String get page => 'https://tuforums.com/mods/$slug';

  factory TufMod.fromJson(Map<String, dynamic> j) => TufMod(
        slug: j['slug'] as String,
        name: j['name'] as String,
        summary: _firstLine(j['description'] as String? ?? ''),
        description: j['description'] as String? ?? '',
        version: j['version'] as String?,
        downloadUrl: j['downloadUrl'] as String?,
        projectUrl: j['projectUrl'] as String?,
        // Who made it: its assignees, else who posted it.
        author: switch ([
          for (final a in (j['assignees'] as List?) ?? const [])
            if (a case {'name': final String n} when n.trim().isNotEmpty) n.trim()
        ]) {
          final names when names.isNotEmpty => names.join(', '),
          _ => j['creatorUsername'] as String?,
        },
        downloads: (j['downloadCount'] as num?)?.toInt() ?? 0,
        deprecated: j['deprecatedAfter'] != null,
        updated: j['sourceUploadedAt'] as String?,
        categories: [
          for (final t in (j['tags'] as List?) ?? const [])
            if (t case {'name': final String n} when n.trim().isNotEmpty)
              n.trim().toLowerCase()
        ],
      );

  /// The description's first line of prose, without Markdown marks.
  static String _firstLine(String md) {
    for (final raw in md.split('\n')) {
      final l = raw.replaceAll(RegExp(r'[*_#>`]|-# '), '').trim();
      if (l.isEmpty || l.startsWith('http')) continue;
      return l.length > 120 ? '${l.substring(0, 117)}...' : l;
    }
    return '';
  }

  /// Whether [downloadUrl] is a file final can fetch: a `.zip`, a file on
  /// TUF's own CDN, or a GitHub release page (its .zip, found at install).
  /// Other entries link a repo or a site instead.
  bool get installable => fetchable(downloadUrl);

  /// [installable]'s test for any link.
  static bool fetchable(String? url) {
    final u = Uri.tryParse(url ?? '');
    if (u == null || u.scheme != 'https') return false;
    return u.path.toLowerCase().endsWith('.zip') ||
        (u.host == 'api.tuforums.com' && u.path.startsWith('/cdn/')) ||
        releasePage(url) != null;
  }

  /// The parts of a `https://github.com/<owner>/<repo>/releases/tag/<tag>`
  /// link; null for any other link.
  static ({String owner, String repo, String tag})? releasePage(String? url) {
    final u = Uri.tryParse(url ?? '');
    if (u == null || u.scheme != 'https' || u.host != 'github.com') return null;
    // A trailing slash leaves empty segments.
    final s = [...u.pathSegments];
    while (s.isNotEmpty && s.last.isEmpty) {
      s.removeLast();
    }
    return switch (s) {
      [final o, final r, 'releases', 'tag', final t, ...] when t.isNotEmpty =>
        (owner: o, repo: r, tag: s.skip(4).join('/')),
      _ => null,
    };
  }
}

class TufClient {
  static const base = 'https://api.tuforums.com/v2/mods';

  static final _safeSlug = RegExp(r'^[a-z0-9][a-z0-9._-]*$');

  /// Fetches every TUF mod, 100 at a time, skipping any whose slug isn't
  /// safe as a folder name. Throws on any failure.
  static Future<List<TufMod>> fetchAll() async {
    final mods = <TufMod>[];
    for (var offset = 0;; offset += 100) {
      final resp = await httpClient
          .get(Uri.parse('$base?offset=$offset&limit=100'))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode >= 400) {
        throw ModRegistryException("Couldn't fetch tuforums.com (HTTP ${resp.statusCode}).");
      }
      final body = jsonDecode(resp.body) as Map<String, dynamic>;
      final page = body['mods'] as List;
      mods.addAll(page
          .map((e) => TufMod.fromJson(e as Map<String, dynamic>))
          .where((m) => _safeSlug.hasMatch(m.slug)));
      if (body['hasMore'] != true || page.isEmpty) return mods;
    }
  }

  /// The download link the latest release of mod [slug] gives [platform]
  /// (`macos` or `linux`), or null when it gives none. Throws on any failure.
  static Future<String?> platformUrl(String slug, String platform) async {
    final resp = await httpClient
        .get(Uri.parse('$base/$slug'))
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode >= 400) {
      throw ModRegistryException("Couldn't fetch $slug from tuforums.com (HTTP ${resp.statusCode}).");
    }
    // `platformDownloadUrls` is null or maps windows|macos|linux to a link.
    if (jsonDecode(resp.body)
        case {'mod': {'latestVersion': {'platformDownloadUrls': final Map urls}}}) {
      if (urls[platform] case final String u when u.trim().isNotEmpty) {
        return u.trim();
      }
    }
    return null;
  }

  /// The `.zip` among a release's file [names] to install on [platform]: of
  /// those marked for the installed major game version (`v2` or `v3`), or of
  /// all when none is, the first naming the platform (mac/osx, or linux),
  /// else the first.
  static String? pickZip(Iterable<String> names, String platform, {required bool isV2}) {
    var zips = [
      for (final n in names)
        if (n.toLowerCase().endsWith('.zip')) n
    ];
    // Not `v3.1`, which is the mod's own version.
    final mark = RegExp('(?<![a-z0-9])v${isV2 ? 2 : 3}(?!\\.?[0-9])', caseSensitive: false);
    final marked = zips.where(mark.hasMatch).toList();
    if (marked.isNotEmpty) zips = marked;
    final words = platform == 'macos' ? const ['mac', 'osx'] : [platform];
    return zips
            .where((n) => words.any(n.toLowerCase().contains))
            .firstOrNull ??
        zips.firstOrNull;
  }
}
