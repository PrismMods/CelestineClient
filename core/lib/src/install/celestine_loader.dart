import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../journal.dart';
import '../net.dart';
import '../release.dart';
import 'mod_downloader.dart';

/// Installs and removes the Celestine mod loader: `celestine/`, its start
/// script and Doorstop's library in the game folder. Steam's launch options
/// start it.
class CelestineLoader {
  static const _repo = 'PrismMods/Celestine';
  static const _core = 'celestine/Celestine.Core.dll';
  static const _rootFiles = {'run.sh', 'libdoorstop.dylib', 'libdoorstop.so'};

  /// Kept on uninstall: mod settings and which mods are switched off.
  static const _kept = {'Settings', 'mods-off.json'};

  static bool present(String gameRoot) => File(p.join(gameRoot, _core)).existsSync();

  /// The newest release's zip for [os] and its SHA-256, or null when there is
  /// no public one.
  static Future<({String url, String? digest})?> _asset(String os) async {
    try {
      final r = await GithubRelease.latest(_repo);
      final url = r.assets['celestine-$os.zip'];
      return url == null ? null : (url: url, digest: r.digests[url]);
    } on HttpException catch (e) {
      if (e.message == 'HTTP 404') return null;
      rethrow;
    }
  }

  /// Whether [download] has something to fetch.
  static Future<bool> available(String os) async => await _asset(os) != null;

  /// Downloads the newest release for [os]; null when there is no public one.
  static Future<List<int>?> download(String os, {void Function(double)? onProgress}) async {
    final a = await _asset(os);
    if (a == null) return null;
    final bytes = await ModDownloader.download(a.url, onProgress: onProgress);
    final digest = a.digest;
    if (digest != null && digest != sha256Hex(bytes)) {
      throw ModDownloadException("Celestine's download doesn't match its checksum.");
    }
    return bytes;
  }

  /// Unpacks Celestine's zip over whatever copy is there, as one undoable
  /// change. A zip holding anything else is refused and changes nothing.
  static void install(String gameRoot, List<int> zip) {
    final Map<String, List<int>> files;
    try {
      files = {
        for (final f in ZipDecoder().decodeBytes(zip))
          if (f.isFile) f.name.replaceAll(r'\', '/'): f.content as List<int>,
      };
    } on FormatException catch (e) {
      throw ModDownloadException('Not a valid zip: ${e.message}');
    }
    if (!files.containsKey(_core) ||
        !files.containsKey('run.sh') ||
        files.keys.any((n) => !_rootFiles.contains(n) && !p.posix.isWithin('celestine', n))) {
      throw ModDownloadException("The download isn't the Celestine mod loader.");
    }
    final tmp = Directory.systemTemp.createTempSync('celestine_');
    final tx = Journal.begin(gameRoot, 'Install Celestine');
    try {
      for (final MapEntry(key: name, value: bytes) in files.entries) {
        final src = File(p.join(tmp.path, name))
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes);
        tx.put(src.path, p.join(gameRoot, name));
      }
      final r = Process.runSync('chmod', ['755', p.join(gameRoot, 'run.sh')]);
      if (r.exitCode != 0) throw FileSystemException('${r.stderr}', 'run.sh');
      tx.commit();
    } catch (_) {
      tx.rollback();
      rethrow;
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }

  /// Removes the loader as one undoable change; settings stay.
  static void uninstall(String gameRoot) {
    final dir = Directory(p.join(gameRoot, 'celestine'));
    final tx = Journal.begin(gameRoot, 'Remove Celestine');
    try {
      for (final path in [
        if (dir.existsSync())
          for (final e in dir.listSync())
            if (!_kept.contains(p.basename(e.path))) e.path,
        for (final n in [..._rootFiles, 'run_dev.sh', 'run_x64.sh']) p.join(gameRoot, n),
      ]) {
        tx.remove(path);
      }
      tx.commit();
    } catch (_) {
      tx.rollback();
      rethrow;
    }
  }
}
