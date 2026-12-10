import 'dart:convert';

import 'mod_registry.dart';
import 'net.dart';

/// A mod listed on The Universal Forums (tuforums.com).
class TufMod {
  final String slug;
  final String name;
  final String summary;
  final String? version;
  final String? downloadUrl;
  final String? projectUrl;
  final String? author;
  final int downloads;
  final bool deprecated;

  const TufMod({
    required this.slug,
    required this.name,
    this.summary = '',
    this.version,
    this.downloadUrl,
    this.projectUrl,
    this.author,
    this.downloads = 0,
    this.deprecated = false,
  });

  factory TufMod.fromJson(Map<String, dynamic> j) => TufMod(
        slug: j['slug'] as String,
        name: j['name'] as String,
        summary: _firstLine(j['description'] as String? ?? ''),
        version: j['version'] as String?,
        downloadUrl: j['downloadUrl'] as String?,
        projectUrl: j['projectUrl'] as String?,
        author: j['creatorUsername'] as String?,
        downloads: (j['downloadCount'] as num?)?.toInt() ?? 0,
        deprecated: j['deprecatedAfter'] != null,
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

  /// Whether [downloadUrl] is a file amm can fetch: a `.zip`, or a file on
  /// TUF's own CDN. Many entries link a release page or a repo instead.
  bool get installable {
    final u = Uri.tryParse(downloadUrl ?? '');
    if (u == null || u.scheme != 'https') return false;
    return u.path.toLowerCase().endsWith('.zip') ||
        (u.host == 'api.tuforums.com' && u.path.startsWith('/cdn/'));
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
}
