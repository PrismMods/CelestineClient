import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'net.dart';
import 'platform/game_paths.dart';
import 'version.dart';

/// The newest GitHub release: its tag and asset download URLs by file name.
class GithubRelease {
  static const repo = repoSlug;

  final String tag;
  final Map<String, String> assets;

  /// SHA-256 (hex) GitHub lists for each asset, by download URL.
  final Map<String, String> digests;

  /// Marked as a pre-release on GitHub.
  final bool prerelease;

  /// Its release notes, Markdown; '' when it has none.
  final String notes;

  const GithubRelease(this.tag, this.assets,
      {this.digests = const {}, this.prerelease = false, this.notes = ''});

  /// [slug]'s newest release that is no prerelease, as GitHub's "latest":
  /// from [proxy]'s list, or GitHub's API when it has none, fails or lists
  /// only prereleases. Throws on any network or decode failure.
  static Future<GithubRelease> latest([String slug = repo]) async {
    if (proxy.isNotEmpty) {
      try {
        final r = (await _list(Uri.parse('$proxy/$slug'))).where((r) => !r.prerelease).firstOrNull;
        if (r != null) return r;
      } on Exception {
        // GitHub may still answer.
      }
    }
    return _get(Uri.parse('https://api.github.com/repos/$slug/releases/latest'));
  }

  /// The release of `[owner]/[name]` tagged [tag]. Throws on any network or
  /// decode failure.
  static Future<GithubRelease> tagged(String owner, String name, String tag) =>
      _get(Uri(
          scheme: 'https',
          host: 'api.github.com',
          pathSegments: ['repos', owner, name, 'releases', 'tags', tag]));

  /// Where [all] and [latest] ask first (see [releasesProxy]); tests swap it.
  static String proxy = releasesProxy;

  /// The 30 newest published releases of [slug] (`owner/name`), newest
  /// first, drafts left out: from [proxy], or GitHub's API when it has none
  /// or fails. Throws on any network or decode failure.
  static Future<List<GithubRelease>> all(String slug) async {
    if (proxy.isNotEmpty) {
      try {
        return await _list(Uri.parse('$proxy/$slug'));
      } on Exception {
        // GitHub may still answer.
      }
    }
    return _list(Uri.parse('https://api.github.com/repos/$slug/releases?per_page=30'));
  }

  static Future<List<GithubRelease>> _list(Uri uri) async {
    final j = await _json(uri);
    if (j is! List) throw FormatException('Not a list of GitHub releases', uri);
    return [
      for (final r in j)
        if (r is Map && r['draft'] != true) _parse(r, uri),
    ];
  }

  static Future<Object?> _json(Uri uri) async {
    final resp = await httpClient
        .get(uri, headers: {'Accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode >= 400) {
      throw HttpException('HTTP ${resp.statusCode}', uri: uri);
    }
    return jsonDecode(resp.body);
  }

  static Future<GithubRelease> _get(Uri uri) async => _parse(await _json(uri), uri);

  // Anything but a release is a FormatException, never a TypeError.
  static GithubRelease _parse(Object? j, Uri uri) {
    if (j case {'tag_name': final String tag} when j['assets'] is List?) {
      final assets = [
        for (final a in (j['assets'] as List?) ?? const [])
          if (a case {'name': final String n, 'browser_download_url': final String u})
            (n, u, a['digest']),
      ];
      return GithubRelease(tag, {
        for (final (n, u, _) in assets) n: u,
      }, digests: {
        for (final (_, u, d) in assets)
          if (d case final String d when d.startsWith('sha256:'))
            u: d.substring(7).toLowerCase(),
      }, prerelease: j['prerelease'] == true, notes: j['body'] is String ? j['body'] as String : '');
    }
    throw FormatException('Not a GitHub release', uri);
  }

  /// This platform's GUI download (the macOS .zip for this kind of Mac, or the
  /// Linux .tar.gz), or null when the release has none for this machine. A Mac
  /// is asked what it is, so a copy run under Rosetta still gets the Apple
  /// Silicon app.
  String? get guiAsset {
    final suffix = switch (Platform.operatingSystem) {
      'macos' => GamePaths.isAppleSilicon() ? '-macos-apple-silicon.zip' : '-macos-intel.zip',
      // Only an x64 Linux build ships.
      'linux' => Abi.current() == Abi.linuxX64 ? '-linux.tar.gz' : null,
      _ => '-windows.zip',
    };
    if (suffix == null) return null;
    return [
      for (final MapEntry(:key, :value) in assets.entries)
        if (key.toLowerCase().endsWith(suffix)) value,
    ].firstOrNull;
  }
}

/// Whether version [remote] is newer than [local], comparing the numbers; a
/// leading `v` and anything after each number (`-beta`) are ignored.
bool isNewerVersion(String remote, String local) {
  List<int> parts(String s) => s
      .replaceAll(RegExp(r'^[vV\s]+'), '')
      .split('.')
      .map((e) => int.tryParse(RegExp(r'^\d+').stringMatch(e) ?? '') ?? 0)
      .toList();
  final r = parts(remote), l = parts(local);
  final n = r.length > l.length ? r.length : l.length;
  for (var i = 0; i < n; i++) {
    final a = i < r.length ? r[i] : 0;
    final b = i < l.length ? l[i] : 0;
    if (a != b) return a > b;
  }
  return false;
}
