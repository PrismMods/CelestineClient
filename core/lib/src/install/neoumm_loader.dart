import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:path/path.dart' as p;

import '../journal.dart';
import '../mod_store.dart';
import '../net.dart';
import '../release.dart';
import 'celestine_loader.dart';
import 'mod_downloader.dart';

/// One change NeoUMM will make: [from] is moved to [to], or removed when [to]
/// is null. Paths are relative to the game folder.
class NeoStep {
  final String from;
  final String? to;
  final String why;
  const NeoStep(this.from, this.to, this.why);
}

/// Installs and removes NeoUMM (github.com/modlist-org/NeoUMM). Its own
/// command line program does the work and runs as a separate process: NeoUMM is
/// AGPL, so none of its code is in this app.
class NeoUmmLoader {
  static const _repo = 'modlist-org/NeoUMM';

  /// Only NeoUMM brings a BepInEx of its own here.
  static const _mark = 'UnityModManager/BepInEx.dll';

  static bool _marked(String gameRoot) => File(p.join(gameRoot, _mark)).existsSync();

  /// Whether `run.sh`, a name Celestine uses too, is NeoUMM's. Without the
  /// file, whether NeoUMM is the one that left something here.
  static bool ownsScript(String gameRoot) {
    if (!_marked(gameRoot)) return false;
    try {
      return File(
        p.join(gameRoot, 'run.sh'),
      ).readAsStringSync().contains('UnityModManager/UnityModManager.dll');
    } on FileSystemException {
      return !CelestineLoader.present(gameRoot);
    }
  }

  /// Installed and able to start; its files alone are leftovers.
  static bool present(String gameRoot) =>
      File(p.join(gameRoot, 'run.sh')).existsSync() && ownsScript(gameRoot);

  /// Where the program is kept between runs, and its settings: not where
  /// NeoUMM's own app keeps them. Tests swap it.
  static String cacheDir = p.join(
    Platform.environment['XDG_CACHE_HOME'] ??
        p.join(
          Platform.environment['HOME'] ?? Directory.systemTemp.path,
          Platform.isMacOS ? 'Library/Caches' : '.cache',
        ),
    'celestine-client',
    'neoumm',
  );

  /// The program's name in a NeoUMM release; null when this machine has none.
  static final String? asset = switch (Abi.current()) {
    Abi.macosArm64 => 'neoumm-macos-arm64',
    Abi.macosX64 => 'neoumm-macos-x64',
    Abi.linuxX64 => 'neoumm-linux-x64',
    _ => null,
  };

  /// The newest version. Throws when GitHub can't be reached.
  static Future<String> latest() async =>
      (await GithubRelease.latest(_repo)).tag.replaceFirst(RegExp('^v'), '');

  /// The newest release's program, downloaded unless it is there already. Only
  /// a file that matches GitHub's checksum is ever run. Without a connection
  /// the last one downloaded does.
  static Future<String> program({void Function(double)? onProgress}) async {
    final name = asset;
    if (name == null) throw ModDownloadException('NeoUMM has no build for this computer.');
    final dir = Directory(p.join(cacheDir, 'bin'));
    final GithubRelease r;
    try {
      r = await GithubRelease.latest(_repo);
    } on Exception {
      final old = !dir.existsSync()
          ? null
          : dir
                .listSync()
                .map((d) => File(p.join(d.path, name)))
                .where((f) => f.existsSync())
                .firstOrNull;
      if (old == null) rethrow;
      return old.path;
    }
    final url = r.assets[name];
    final digest = r.digests[url];
    if (url == null || digest == null) {
      throw ModDownloadException("NeoUMM's newest release has no $name with a checksum.");
    }
    final file = File(p.join(dir.path, digest, name));
    if (file.existsSync() && sha256Hex(file.readAsBytesSync()) == digest) return file.path;
    final bytes = await ModDownloader.download(url, onProgress: onProgress);
    if (sha256Hex(bytes) != digest) {
      throw ModDownloadException("NeoUMM's download doesn't match its checksum.");
    }
    // Only the newest is kept.
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    file
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes, flush: true);
    final chmod = Process.runSync('chmod', ['755', file.path]);
    if (chmod.exitCode != 0) throw FileSystemException('${chmod.stderr}', file.path);
    return file.path;
  }

  static Future<String> _run(String program, String gameRoot, List<String> args) async {
    final r = await Process.run(
      program,
      ['--game', gameRoot, ...args],
      environment: {'NEOUMM_INSTALLER_HOME': p.join(cacheDir, 'home')},
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (r.exitCode == 0) return r.stdout as String;
    final said = '${r.stderr}'.trim();
    throw ProcessException('neoumm', args, said.isEmpty ? '${r.stdout}'.trim() : said, r.exitCode);
  }

  /// What NeoUMM will change in [gameRoot] when it goes in: it replaces the
  /// loader there and puts every mod in its own folder in `Mods/`. Changes
  /// nothing. Throws when it can't go in. Not for a game that has NeoUMM: the
  /// program may then update it.
  static Future<List<NeoStep>> plan(String program, String gameRoot) async {
    final j = jsonDecode(await _run(program, gameRoot, ['--json', 'migrate']));
    if (j case {'steps': final List steps}) {
      if (j['blocked'] case final why?) throw ModDownloadException('$why');
      return [
        for (final s in steps)
          if (s case {'op': 'move', 'from': final String from, 'to': final String to})
            NeoStep(from, to, '${s['why'] ?? ''}')
          else if (s case {'path': final String path})
            NeoStep(path, null, '${s['why'] ?? ''}')
          else
            throw FormatException('Unknown step in NeoUMM\'s plan: $s'),
      ];
    }
    throw const FormatException("NeoUMM's plan can't be read.");
  }

  /// Makes the changes [plan] lists and installs NeoUMM, or only puts its own
  /// files in again when it is installed already.
  static Future<void> install(String program, String gameRoot) async {
    await _run(program, gameRoot, present(gameRoot) ? ['runtime'] : ['migrate', '--yes']);
    if (!present(gameRoot)) throw ModDownloadException('NeoUMM put no files in the game folder.');
  }

  /// Its own files, relative to [gameRoot]; none when it was never here. The
  /// start script and library count only when they are NeoUMM's.
  static List<String> files(String gameRoot) => !_marked(gameRoot)
      ? const []
      : [
          for (final n in [
            'UnityModManager',
            'NeoUMM',
            if (ownsScript(gameRoot)) ...['run.sh', 'libdoorstop.dylib', 'libdoorstop.so'],
          ])
            if (FileSystemEntity.typeSync(p.join(gameRoot, n)) != FileSystemEntityType.notFound) n,
        ];

  /// Removes it as one undoable change; mods stay. NeoUMM's own `revert` would
  /// also undo every later change to the mods.
  static void uninstall(String gameRoot) {
    final tx = Journal.begin(gameRoot, 'Remove NeoUMM');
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

  /// Gives every loose DLL in `Mods/` its own folder, where NeoUMM looks for
  /// MelonLoader mods. Returns the steps taken.
  static List<NeoStep> foldDlls(String gameRoot) {
    final mods = Directory(p.join(gameRoot, 'Mods'));
    final steps = [
      if (mods.existsSync())
        for (final f in mods.listSync().whereType<File>())
          if (p.extension(f.path).toLowerCase() == '.dll' && !ModStore.isJunk(p.basename(f.path)))
            NeoStep(
              'Mods/${p.basename(f.path)}',
              'Mods/${p.basenameWithoutExtension(f.path)}/${p.basename(f.path)}',
              'NeoUMM loads it from its own folder',
            ),
    ];
    if (steps.isEmpty) return steps;
    final tx = Journal.begin(gameRoot, 'Put mods in their own folders');
    try {
      for (final s in steps) {
        tx.move(p.join(gameRoot, s.from), p.join(gameRoot, s.to!));
      }
      tx.commit();
    } catch (_) {
      tx.rollback();
      rethrow;
    }
    return steps;
  }
}
