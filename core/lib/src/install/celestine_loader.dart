import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../journal.dart';
import '../mod_store.dart';
import '../net.dart';
import '../release.dart';
import 'mod_downloader.dart';
import 'neoumm_loader.dart';

/// Installs and removes the Celestine mod loader: `celestine/`, its start
/// script and Doorstop's library in the game folder. Steam's launch options
/// start it.
class CelestineLoader {
  static const _repo = 'PrismMods/Celestine';
  static const _core = 'celestine/Celestine.Core.dll';
  static const _scripts = {'run.sh', 'Play without Steam.command', 'Play without Steam.sh'};
  static const _rootFiles = {..._scripts, 'libdoorstop.dylib', 'libdoorstop.so'};

  /// Doorstop's own names, which NeoUMM uses too.
  static const _shared = {'run.sh', 'libdoorstop.dylib', 'libdoorstop.so'};

  /// Kept on uninstall: mod settings and which mods are switched off.
  static const _kept = {'Settings', 'mods-off.json'};

  static bool present(String gameRoot) => File(p.join(gameRoot, _core)).existsSync();

  /// The release's package: a tarball on Linux, a zip elsewhere.
  static String packageName(String os) => os == 'linux' ? 'celestine-linux.tar.gz' : 'celestine-$os.zip';

  /// A zip, or a gzipped tarball (gzip's magic number 1f 8b); UMM's zip too.
  static Archive unpack(List<int> package) => package.length > 1 && package[0] == 0x1f && package[1] == 0x8b
      ? TarDecoder().decodeBytes(GZipDecoder().decodeBytes(package))
      : ZipDecoder().decodeBytes(package);

  /// An older package crashes Mono before Celestine starts on 1.16.
  static bool supportsLegacy(String gameRoot, List<int>? package) {
    const required = ['celestine/legacy/netstandard.dll', 'celestine/legacy/Newtonsoft.Json.dll'];
    if (package == null) return required.every((name) => File(p.join(gameRoot, name)).existsSync());
    try {
      final archive = unpack(package);
      return required.every((name) => (archive.findFile(name)?.size ?? 0) > 0);
    } on Exception {
      return false;
    }
  }

  /// The newest release's package for [os] and its SHA-256, or null when
  /// there is no public one.
  static Future<({String url, String? digest})?> _asset(String os) async {
    try {
      final r = await GithubRelease.latest(_repo);
      final url = r.assets[packageName(os)];
      return url == null ? null : (url: url, digest: r.digests[url]);
    } on HttpException catch (e) {
      if (e.message == 'HTTP 404') return null;
      rethrow;
    }
  }

  /// Whether [download] has something to give.
  static Future<bool> available(String os) async => await _asset(os) != null;

  /// The newest release for [os]; null when there is no public one.
  static Future<List<int>?> download(String os, {void Function(double)? onProgress}) async {
    final a = await _asset(os);
    if (a == null) return null;
    final bytes = await ModDownloader.download(a.url, onProgress: onProgress);
    if (a.digest != null && a.digest != sha256Hex(bytes)) {
      throw ModDownloadException("Celestine's download doesn't match its checksum.");
    }
    return bytes;
  }

  /// Unpacks Celestine's package (zip or tarball) over whatever copy is
  /// there, as one undoable change. A package holding anything else is
  /// refused and changes nothing.
  static void install(String gameRoot, List<int> package) {
    final Map<String, List<int>> files;
    try {
      files = {
        for (final f in unpack(package))
          if (f.isFile) f.name.replaceAll(r'\', '/'): f.content as List<int>,
      };
    } on FormatException catch (e) {
      throw ModDownloadException('Not a valid Celestine package: ${e.message}');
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
      // Libraries of the version before that this one no longer has.
      for (final n in CelestineLoader.files(gameRoot)) {
        if (RegExp(r'^celestine/.*\.(dll|dylib|so)$').hasMatch(n) && !files.containsKey(n)) {
          tx.remove(p.join(gameRoot, n));
        }
      }
      final r = Process.runSync('chmod', [
        '755',
        for (final n in files.keys.where(_scripts.contains)) p.join(gameRoot, n),
      ]);
      if (r.exitCode != 0) throw FileSystemException('${r.stderr}', 'run.sh');
      tx.commit();
    } catch (_) {
      tx.rollback();
      rethrow;
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }

  /// The loader's own files, relative to [gameRoot]; none when only its
  /// settings are there. The start script and library carry Doorstop's
  /// names, so they may be NeoUMM's, or without `celestine/` anyone's.
  static List<String> files(String gameRoot) {
    final dir = Directory(p.join(gameRoot, 'celestine'));
    if (!dir.existsSync()) return const [];
    final own = [
      for (final e in dir.listSync())
        if (!_kept.contains(p.basename(e.path)) && !ModStore.isJunk(p.basename(e.path)))
          'celestine/${p.basename(e.path)}',
    ];
    return own.isEmpty
        ? const []
        : [
            ...own..sort(),
            for (final n in [..._rootFiles, 'run_dev.sh', 'run_x64.sh'])
              if (!(NeoUmmLoader.ownsScript(gameRoot) && _shared.contains(n)) &&
                  File(p.join(gameRoot, n)).existsSync()) n,
          ];
  }

  /// Removes the loader as one undoable change; settings stay.
  static void uninstall(String gameRoot) {
    final tx = Journal.begin(gameRoot, 'Remove Celestine');
    try {
      for (final n in files(gameRoot)) {
        tx.remove(p.join(gameRoot, n));
      }
      tx.commit();
    } catch (_) {
      tx.rollback();
      rethrow;
    }
  }
}
