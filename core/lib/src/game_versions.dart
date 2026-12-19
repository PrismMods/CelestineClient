import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'compat.dart';
import 'platform/game_paths.dart';
import 'platform/steam_config.dart';

/// Public builds the game can be switched to, newest first: the last build of each game release on the public branch,
/// leaving out the installed release and the one the public branch is on now. Never a beta, alpha or event build: only
/// what every player once had.
List<Build> switchable(ModCompat c, InstalledBuild? installed) {
  final now = c.builds.where((b) => b.id == installed?.buildId).firstOrNull;
  final seen = {if (now != null) gameLabel(now), ...c.builds.where((b) => b.id == c.branches['public']).map(gameLabel)};
  return [
    for (final b in c.builds.reversed)
      if (b.branch == 'public' && b.manifest != null && seen.add(gameLabel(b))) b,
  ];
}

/// The picker groups versions numerically. Both r61 and r67 report 1.11.0.
/// Keep the chronological index and the order used for mod advice intact.
List<Build> releaseChoices(ModCompat c, InstalledBuild installed) {
  final choices = switchable(c, installed);
  final parts = {
    for (final b in choices) b: b.version.split('.').map((v) => int.tryParse(v) ?? 0).toList(),
  };
  return choices..sort((a, b) {
    final x = parts[a]!, y = parts[b]!;
    for (var i = 0; i < min(x.length, y.length); i++) {
      final order = y[i].compareTo(x[i]);
      if (order != 0) return order;
    }
    return x.length == y.length ? b.release.compareTo(a.release) : y.length.compareTo(x.length);
  });
}

/// Each public Steam branch's current build that Steam's own install isn't, as an instance to download: public first,
/// then by name; a build two branches share once, under the first. Private branches are never here: Steam refuses
/// their manifests to download_depot.
List<Build> branchBuilds(ModCompat c, InstalledBuild? steam) {
  final names = c.branches.keys.toList()..sort((a, b) => a == 'public' ? -1 : b == 'public' ? 1 : a.compareTo(b));
  final seen = {if (steam != null) steam.buildId};
  return [
    for (final name in names)
      if (c.builds.where((b) => b.id == c.branches[name]).firstOrNull case final b?)
        if (b.manifest != null && seen.add(b.id)) Build(b.id, b.version, b.release, name, b.manifest),
  ];
}

/// The newest of [switchable] that mod release [r] fits, or null. Only of the installed major version: another one
/// takes another mod loader, so mod advice never sends a player there.
Build? olderFit(ModCompat c, CompatResult r, InstalledBuild installed) {
  final major = c.builds.where((b) => b.id == installed.buildId).firstOrNull?.version.split('.').first;
  return switchable(c, installed)
      .where((b) => b.version.split('.').first == major && (r.fitsBuild(c.builds.indexOf(b)) || b.id == r.recommended))
      .firstOrNull;
}

/// An older public build swapped into the game folder by [swapIn]. The files it replaced wait in [dir] until [back]
/// puts them back. Only the build's own files move, so mods, saves (User/), loader files and launch options stay.
class VersionSwap {
  /// The older build's id and label ("3.3.0 r147").
  final String build, label;

  /// Steam's build id at the swap. Steam still records it, so it updates nothing until a new game build comes out.
  final String steamBuild;

  /// What the older build brought, relative to the game folder; [had]: those of them the game folder had before.
  final List<String> files, had;

  /// The Steam branch the game is told it is on: public, or the private branch a [keepSteam] copy came from.
  final String branch;

  const VersionSwap(this.build, this.label, this.steamBuild, this.files, this.had, [this.branch = 'public']);

  static String dir(String game) => p.join(game, '.celestine-version');
  static bool hasState(String game) => _state(game).existsSync();
  static File _state(String game) => File(p.join(dir(game), 'state.json'));

  // Separate from the rollback journal, which Steam updates can invalidate.
  static String _instances(String game) => p.join(game, '.celestine-instances');

  static List<Build> instances(String game) {
    final root = Directory(_instances(game));
    if (!root.existsSync()) return [];
    final result = <Build>[];
    for (final d in root.listSync(followLinks: false).whereType<Directory>()) {
      final id = p.basename(d.path);
      if (!RegExp(r'^[0-9]+$').hasMatch(id)) continue;
      final meta = File(p.join(d.path, 'label'));
      if (!meta.existsSync() || !Directory(p.join(d.path, 'files', GamePaths.appUnit)).existsSync()) continue;
      final label = meta.readAsStringSync();
      final match = RegExp(r'^(.+) r([0-9]+)$').firstMatch(label);
      final branch = File(p.join(d.path, 'branch'));
      result.add(Build(id, match?[1] ?? label, int.tryParse(match?[2] ?? '') ?? 0,
          branch.existsSync() ? branch.readAsStringSync() : 'public'));
    }
    return result..sort((a, b) => b.release.compareTo(a.release));
  }

  // Clone on APFS (and btrfs or XFS) so Steam can replace the live app without changing the stored instance.
  static void _copy(String from, String to) {
    Directory(p.dirname(to)).createSync(recursive: true);
    final r = Process.runSync('/bin/cp', [if (Platform.isMacOS) '-c', if (Platform.isLinux) '--reflink=auto', '-pR', from, to]);
    if (r.exitCode != 0) throw FileSystemException(r.stderr.toString(), from);
  }

  /// Instance id -> the public branch it follows: a newer build there is an update for it.
  static Map<String, String> followed(String game) => {
        for (final b in instances(game))
          if (File(p.join(_instances(game), b.id, 'follows')) case final f when f.existsSync()) b.id: f.readAsStringSync(),
      };

  static void _keep(String game, String source, String id, String label, List<String> files,
      {String branch = 'public', String? follows}) {
    if (!RegExp(r'^[0-9]+$').hasMatch(id)) throw FileSystemException('Invalid build ID', id);
    final target = p.join(_instances(game), id);
    if (Directory(target).existsSync()) return;
    final tmp = (Directory(_instances(game))..createSync(recursive: true)).createTempSync('install-');
    try {
      for (final f in files) {
        _copy(p.join(source, f), p.join(tmp.path, 'files', f));
      }
      File(p.join(tmp.path, 'label')).writeAsStringSync(label);
      if (branch != 'public') File(p.join(tmp.path, 'branch')).writeAsStringSync(branch);
      if (follows != null) File(p.join(tmp.path, 'follows')).writeAsStringSync(follows);
      tmp.renameSync(target);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }

  /// The files without which [root] holds no game: its executable and its game code.
  static List<String> _needed(String root) =>
      [for (final f in [GamePaths.gameExe, p.join(GamePaths.managedIn(GamePaths.appUnit), 'Assembly-CSharp.dll')])
        if (!File(p.join(root, f)).existsSync()) f];

  // Updating an inactive build doesn't need a swap, save backup or Steam restart.
  static void keepDownload(String game, String source, Build build, {String? follows}) {
    final files = _units(source);
    if (!files.contains(GamePaths.appUnit) || _needed(source).isNotEmpty) throw FileSystemException('Missing game', source);
    _keep(game, source, build.id, gameLabel(build), files, follows: follows);
  }

  // Import a build activated before instances existed. Only copy its depot files.
  static void keepActive(String game) {
    final s = read(game);
    if (s != null && s.files.every((f) => _exists(p.join(game, f)) &&
        (!s.had.contains(f) || _exists(p.join(dir(game), 'current', f))))) {
      _keep(game, game, s.build, s.label, s.files, branch: s.branch);
    }
  }

  /// Keeps Steam's own build [b] (its branch in [Build.branch]) as an instance, so Steam can move to another branch
  /// without losing it: a private branch's build can't be downloaded again. Which files the build owns isn't recorded,
  /// so it takes the game folder's [_depotName]s.
  static void keepSteam(String game, Build b) {
    final names = [for (final e in Directory(game).listSync(followLinks: false)) p.basename(e.path)]..sort();
    _keep(game, game, b.id, gameLabel(b), [
      for (final n in names)
        if (_depotName(n))
          if (n != GamePaths.appUnit && FileSystemEntity.isDirectorySync(p.join(game, n))) ..._units(game, n) else n,
    ], branch: b.branch);
  }

  /// Whether a top-level name in the game folder is the game's own (Steam's depot), never a loader's or a mod's:
  /// on macOS the .app, on Linux the Unity player's files beside it.
  static bool _depotName(String n) =>
      n == GamePaths.appUnit || n == 'steam_appid.txt' || n == 'Bundles' ||
      (GamePaths.linuxBuild &&
          (n.startsWith('ADanceOfFireAndIce') || n.startsWith('UnityPlayer') || n.startsWith('LinuxPlayer') ||
              n.startsWith('libdecor') || n == 'ffmpeg'));

  /// Only the cached depot belongs to this operation. Profiles, the live
  /// installation and shared saves have independent lifetimes.
  static void removeInstance(String game, String id, String steamBuild) {
    final root = _instances(game);
    if (id == steamBuild || id == read(game)?.build || Link(root).existsSync() ||
        !instances(game).any((b) => b.id == id)) {
      throw FileSystemException('Not an inactive local instance', id);
    }
    Directory(p.join(root, id)).deleteSync(recursive: true);
  }

  static String stage(String game, Build b) {
    final root = _instances(game);
    final source = p.join(root, b.id, 'files');
    final tmp = Directory(root).createTempSync('activate-');
    try {
      for (final f in Directory(source).listSync(followLinks: false)) {
        _copy(f.path, p.join(tmp.path, p.basename(f.path)));
      }
      return tmp.path;
    } catch (_) {
      tmp.deleteSync(recursive: true);
      rethrow;
    }
  }

  /// The installed game's recorded units only. Never restore another profile,
  /// the parked Steam build, or anything outside this build's depot files.
  String _reference(String game) {
    final cached = instances(game).where((b) => b.id == build).firstOrNull;
    if (cached == null || gameLabel(cached) != label || cached.branch != branch) {
      throw FileSystemException('No matching saved copy of ADOFAI $label');
    }
    final root = p.join(_instances(game), build, 'files');
    final units = _units(root);
    if (!files.contains(GamePaths.appUnit) || units.length != files.length ||
        !units.toSet().containsAll(files) || files.toSet().length != files.length ||
        files.any((f) => !_depotName(p.split(f).first))) {
      throw FileSystemException('The saved file list for $label is incomplete or unexpected.');
    }
    if (_needed(root).firstOrNull case final path?) throw FileSystemException('The saved game is missing $path');
    for (final base in [root, game]) {
      for (final f in files) {
        for (var at = p.join(base, f); p.isWithin(game, at); at = p.dirname(at)) {
          if (Link(at).existsSync()) throw FileSystemException('Linked game file', at);
        }
      }
    }
    return root;
  }

  bool matchesSavedFiles(String game) {
    final root = _reference(game);
    for (final f in files) {
      final live = p.join(game, f);
      if (!_exists(live)) return false;
      final result = Process.runSync('/usr/bin/diff', ['-qr', '-x', '.DS_Store', p.join(root, f), live]);
      if (result.exitCode == 1) return false;
      if (result.exitCode != 0) throw FileSystemException(result.stderr.toString(), live);
    }
    final exe = GamePaths.gameExe;
    return File(p.join(root, exe)).statSync().mode & 0x49 == File(p.join(game, exe)).statSync().mode & 0x49;
  }

  /// Stage before touching the live files. A native loader may have patched
  /// the app, so retain the original for recovery even on success.
  String restoreSavedFiles(String game) {
    final root = _reference(game);
    final backup = Directory(game).createTempSync('.celestine-repair-$build-');
    final stage = p.join(backup.path, 'stage');
    final placed = <String>[], saved = <String>[];
    try {
      for (final f in files) {
        _copy(p.join(root, f), p.join(stage, f));
      }
      for (final f in files) {
        final live = p.join(game, f);
        if (_exists(live)) {
          _move(live, p.join(backup.path, f));
          saved.add(f);
        }
        _move(p.join(stage, f), live);
        placed.add(f);
      }
    } catch (_) {
      for (final f in placed.reversed) {
        _delete(p.join(game, f));
      }
      for (final f in saved.reversed) {
        _move(p.join(backup.path, f), p.join(game, f));
      }
      rethrow;
    } finally {
      _delete(stage);
    }
    return backup.path;
  }

  static VersionSwap? read(String game) {
    try {
      final j = jsonDecode(_state(game).readAsStringSync()) as Map<String, dynamic>;
      return VersionSwap(j['build'] as String, j['label'] as String, j['steamBuild'] as String,
          (j['files'] as List).cast<String>(), (j['had'] as List).cast<String>(), j['branch'] as String? ?? 'public');
    } catch (_) {
      return null;
    }
  }

  void _write(String game) => _state(game)
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode({'build': build, 'label': label, 'steamBuild': steamBuild, 'files': files, 'had': had, 'branch': branch}),
        flush: true);

  /// Some historical Steam builds (including 2.0.0 r89) ship an ad hoc
  /// signature that does not cover the supplied Info.plist. Only repair
  /// that exact failure on a downloaded copy, before moving the live game.
  static void prepareDownload(String from) {
    if (!Platform.isMacOS) return;
    final app = p.join(from, 'ADanceOfFireAndIce.app');
    if (!Directory(app).existsSync()) return;
    ProcessResult sign(List<String> args) => Process.runSync('/usr/bin/codesign', [...args, app]);
    final check = sign(['--verify', '--ignore-resources']);
    if (check.exitCode == 0 || !check.stderr.toString().contains('invalid Info.plist')) return;
    final details = sign(['--display', '--verbose']);
    if (details.exitCode != 0 || !details.stderr.toString().contains('Signature=adhoc')) {
      throw FileSystemException('Unexpected signing identity on downloaded game', app);
    }
    // codesign treats every item in PlugIns as executable code.
    final notice = File(p.join(app, 'Contents', 'PlugIns', 'Steamworks.NET.txt'));
    final dest = p.join(app, 'Contents', 'Resources', 'Steamworks.NET.txt');
    if (notice.existsSync() && !File(dest).existsSync()) notice.renameSync(dest);
    for (final args in [
      ['--force', '--sign', '-', '--preserve-metadata=entitlements'],
      ['--verify', '--all-architectures'],
    ]) {
      final result = sign(args);
      if (result.exitCode != 0) throw FileSystemException(result.stderr.toString().trim(), app);
    }
  }

  /// Moves build [b], downloaded into [from], into [game]; what it replaces goes to [dir], and what is left of [from]
  /// is deleted. [steamBuild]: Steam's build id now. [follows]: the public branch a downloaded branch build tracks.
  static void swapIn(String game, String from, Build b, String steamBuild, {String? follows}) {
    final files = _units(from);
    // Steam can report a download complete with nothing in it (see [SteamDepot.download]): never swap that in.
    if (!files.contains(GamePaths.appUnit) || _needed(from).isNotEmpty) {
      throw FileSystemException('The download has no game in it', from);
    }
    _keep(game, from, b.id, gameLabel(b), files, branch: b.branch, follows: follows);
    final had = [for (final f in files) if (_exists(p.join(game, f))) f];
    _backUpSaves(game, gameLabel(b));
    keepCalibration(game);
    // Written first, so an interrupted swap can still go back.
    VersionSwap(b.id, gameLabel(b), steamBuild, files, had, b.branch)._write(game);
    for (final f in files) {
      final at = p.join(game, f);
      if (had.contains(f)) _move(at, p.join(dir(game), 'current', f));
      _move(p.join(from, f), at);
    }
    _delete(from);
  }

  /// Where [swapIn] copies the saves (User/) first: an older game may rewrite a newer save file.
  static String saveBackups(String game) => p.join(game, 'Save backups');

  static void _backUpSaves(String game, String label) {
    final user = Directory(p.join(game, 'User'));
    if (!user.existsSync()) return;
    String two(int n) => n.toString().padLeft(2, '0');
    final t = DateTime.now();
    final to = p.join(saveBackups(game),
        '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}-${two(t.minute)}-${two(t.second)} before $label');
    for (final f in user.listSync(recursive: true, followLinks: false).whereType<File>()) {
      f.copySync((File(p.join(to, p.relative(f.path, from: user.path)))..parent.createSync(recursive: true)).path);
    }
  }

  /// Every audio device's input offset the save has held (the game's "calibrationPresets"), kept outside the save.
  static File calibration(String game) => File(p.join(_instances(game), 'calibration.json'));

  /// Some older builds (1.8.0 r51, 1.10.0 r60) empty the save's per-device input offsets when they write it, so the
  /// newer game would need calibrating again. Remembers each device's preset in [calibration] and puts back the ones
  /// the save lost; for a device the save has, the save's offset wins. Never stops a swap.
  static void keepCalibration(String game) {
    try {
      final save = File(p.join(game, 'User', 'data.sav'));
      if (!save.existsSync() || Link(save.path).existsSync() || Link(save.parent.path).existsSync()) return;
      final bytes = save.readAsBytesSync();
      final text = utf8.decode(bytes); // drops a leading BOM
      final data = jsonDecode(text);
      if (data is! Map || data['calibrationPresets'] is! List) return;
      final had = _presets(data['calibrationPresets']);
      final store = calibration(game);
      final stored = store.existsSync() ? _presets(jsonDecode(store.readAsStringSync())) : _presetsInBackups(game);
      // The game takes the first preset of a device, so the first of each key stays.
      String key(Map m) => '${m['outputType']}\n${m['deviceName']}';
      final keys = had.map(key).toSet();
      final lost = [for (final m in stored) if (keys.add(key(m))) m];
      final merged = jsonEncode([...had, ...lost]);
      (store..parent.createSync(recursive: true)).writeAsStringSync(merged);
      if (lost.isEmpty) return;
      // ponytail: a device name with [ or ] in a save that still has it fails the check below and is skipped; scan
      // the JSON for the closing bracket if that ever matters.
      final pattern = RegExp(r'("calibrationPresets"\s*:\s*)\[[^\[\]]*\]');
      if (pattern.allMatches(text).length != 1) return;
      final updated = text.replaceFirstMapped(pattern, (m) => '${m[1]}$merged');
      if (jsonEncode((jsonDecode(updated) as Map)['calibrationPresets']) != merged) return;
      final tmp = File('${store.path}.tmp')
        ..writeAsBytesSync([if (bytes.length > 2 && bytes[0] == 0xef) ...[0xef, 0xbb, 0xbf], ...utf8.encode(updated)],
            flush: true);
      tmp.renameSync(save.path);
    } on FileSystemException {
      // A swap goes on without it.
    } on FormatException {
      // Not a save this can read.
    }
  }

  static List<Map> _presets(Object? list) => [if (list is List) for (final m in list) if (m is Map) m];

  // Before [calibration] existed: the backups' presets, newest first, so a device lost earlier comes back too.
  static List<Map> _presetsInBackups(String game) {
    final root = Directory(saveBackups(game));
    if (!root.existsSync()) return [];
    final saves = [
      for (final d in root.listSync(followLinks: false).whereType<Directory>())
        if (File(p.join(d.path, 'data.sav')) case final f when f.existsSync()) f
    ]..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return [
      for (final f in saves)
        ...() {
          try {
            final data = jsonDecode(f.readAsStringSync());
            return data is Map ? _presets(data['calibrationPresets']) : const <Map>[];
          } on FormatException {
            return const <Map>[];
          }
        }()
    ];
  }

  /// Puts the replaced files back, deletes the older build's, then [dir]. Safe to run again after an interruption, and
  /// with no swap.
  static void back(String game) {
    final s = read(game);
    for (final f in s?.files ?? const <String>[]) {
      final kept = p.join(dir(game), 'current', f), at = p.join(game, f);
      // Kept: [at] is the older build's. Not kept and not had: [at] can only be the older build's, if anything.
      final isKept = _exists(kept);
      if (isKept || !s!.had.contains(f)) _delete(at);
      if (isKept) _move(kept, at);
      // A folder only the older build had (Linux 3.1.0's ffmpeg/) goes with its last file.
      for (var d = p.dirname(at); p.isWithin(game, d) && Directory(d).existsSync() && Directory(d).listSync().isEmpty;
          d = p.dirname(d)) {
        Directory(d).deleteSync();
      }
    }
    _delete(dir(game));
    keepCalibration(game);
  }

  /// Steam replaced the older build (a game update, a verify, a branch switch): what [dir] keeps is out of date.
  static void discard(String game) => _delete(dir(game));

  // Whole .app bundles (Linux: the _Data folder), else single files: a folder like Bundles/ also holds the DLC's files,
  // which stay.
  static List<String> _units(String root, [String rel = '']) {
    final all = Directory(p.join(root, rel)).listSync(followLinks: false)..sort((a, b) => a.path.compareTo(b.path));
    return [
      for (final e in all)
        if (p.basename(e.path) != '.DS_Store')
          if (e is Directory && !e.path.endsWith('.app') && p.basename(e.path) != GamePaths.appUnit)
            ..._units(root, p.join(rel, p.basename(e.path)))
          else
            p.join(rel, p.basename(e.path)),
    ];
  }

  static bool _exists(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.notFound;

  static void _delete(String path) {
    if (_exists(path)) {
      FileSystemEntity.isDirectorySync(path) && !FileSystemEntity.isLinkSync(path)
          ? Directory(path).deleteSync(recursive: true)
          : File(path).deleteSync();
    }
  }

  static void _move(String from, String to) {
    Directory(p.dirname(to)).createSync(recursive: true);
    try {
      switch (FileSystemEntity.typeSync(from, followLinks: false)) {
        case FileSystemEntityType.directory:
          Directory(from).renameSync(to);
        case FileSystemEntityType.link:
          Link(from).renameSync(to);
        default:
          File(from).renameSync(to);
      }
    } on FileSystemException catch (e) {
      // EXDEV: Steam's download is on another disk than the game. mv copies it over, signatures included.
      if (e.osError?.errorCode != 18) rethrow;
      final r = Process.runSync('mv', [from, to]);
      if (r.exitCode != 0) throw FileSystemException('${r.stderr}'.trim(), from);
    }
  }
}

/// Steam itself downloads an older build, with the account it is signed in to: `+download_depot` on its command line
/// (an open Steam is handed it) fetches the depot into Steam's content folder, and console_log.txt says when that is
/// done. Nothing to sign in to here, no phone and no other program.
class SteamDepot {
  static const app = '977950';

  /// The game depot of this computer's build: macOS, or Linux (manifests in [linuxManifests]).
  static String get depot => GamePaths.linuxBuild ? '977954' : '977952';

  /// Whether this computer can switch versions: macOS and Linux. Tests set it.
  static bool supported = Platform.isMacOS || Platform.isLinux;

  /// Steam's own folder. Tests swap it.
  static String steam = p.join(Platform.environment['HOME'] ?? '',
      Platform.isLinux ? '.steam/steam' : 'Library/Application Support/Steam');

  /// Hands Steam a command line. Tests swap it.
  static Future<void> Function(List<String> args) run = _run;

  /// How long Steam has to start downloading: a closed Steam opens first, and may ask to sign in. Tests shorten it.
  static Duration startWithin = const Duration(minutes: 3);
  static Duration poll = const Duration(seconds: 1);

  static Future<void> _run(List<String> args) async {
    final open = SteamConfig.isSteamRunning();
    if (Platform.isLinux) {
      // An open Steam is handed the line and this one quits; a closed one starts with it and stays: Steam itself.
      await Process.start('steam', [if (!open) '-silent', ...args], mode: ProcessStartMode.detached);
      return;
    }
    // `open` only brings an open Steam forward; Steam's own program hands it the command line, then quits.
    final r = open
        ? await Process.run(p.join(steam, 'Steam.AppBundle/Steam/Contents/MacOS/steam_osx'), args)
        : await Process.run('open', SteamConfig.macOpenArgs(hidden: true, args: args));
    if (r.exitCode != 0) throw SteamDepotException('${r.stderr}'.trim(), started: false);
  }

  static bool _waiting = false, _stop = false;

  /// Stops waiting for [download]; false when nothing waits. Steam may still finish downloading.
  static bool stop() => _waiting && (_stop = true);

  /// Has Steam download build [b]; the folder it is in, or null when [stop]ped. [onLine]: Steam's lines about it.
  static Future<String?> download(Build b,
      {void Function(String line)? onLine, void Function(double fraction)? onProgress}) async {
    final console = _Tail(File(p.join(steam, 'logs', 'console_log.txt')));
    final content = _Tail(File(p.join(steam, 'logs', 'content_log.txt')));
    // Where Steam writes it, file by file as the data comes, up to the total its content log states.
    // ponytail: Linux Steam from before 2025 used ubuntu12_32; only the progress bar reads this.
    final folder = p.join(steam, GamePaths.linuxBuild ? 'steamrt64' : 'Steam.AppBundle/Steam/Contents/MacOS',
        'steamapps/content/app_$app/depot_$depot');
    int? total;
    _stop = false;
    _waiting = true;
    try {
      // Steam keeps what it downloaded last in state_<app>_<depot>.patch beside the folder, and reports that manifest
      // complete at once even after the folder was moved into the game: start both afresh.
      for (final f in [folder, p.join(p.dirname(folder), 'state_${app}_$depot.patch')]) {
        if (FileSystemEntity.typeSync(f, followLinks: false) != FileSystemEntityType.notFound) {
          File(f).existsSync() ? File(f).deleteSync() : Directory(f).deleteSync(recursive: true);
        }
      }
      try {
        await run(['+download_depot', app, depot, b.manifest!]);
      } on ProcessException catch (e) {
        throw SteamDepotException(e.message, started: false);
      }
      final deadline = DateTime.now().add(startWithin);
      var started = false;
      while (true) {
        await Future<void>.delayed(poll);
        if (_stop) return null;
        for (final line in content.lines()) {
          // "AppID 977950 update started : download 0/651420608, ..., stage 0/3016736809": the files' whole size.
          final m = RegExp('^AppID $app update started :.* stage \\d+/(\\d+)').firstMatch(line);
          if (m != null) total = int.parse(m[1]!);
        }
        for (final line in console.lines()) {
          if (line.startsWith('Downloading depot $depot')) {
            // "Downloading depot 977952 (393 files, 621 MB) ..."
            started = true;
            onLine?.call(line);
          } else if (line.startsWith('Depot download failed')) {
            throw SteamDepotException(line);
          } else if (line.startsWith('Depot download complete') && line.contains(b.manifest!)) {
            // The path, which Steam writes with backslashes on a Mac too.
            final m = RegExp(r'"([^"]+)"').firstMatch(line);
            if (m != null) return m[1]!.replaceAll(r'\', '/');
          }
        }
        if (started && total != null && total > 0) onProgress?.call(min(1, _size(folder) / total));
        if (!started && DateTime.now().isAfter(deadline)) {
          throw const SteamDepotException('Steam did not start the download', started: false);
        }
      }
    } finally {
      _waiting = false;
    }
  }

  static int _size(String dir) => !Directory(dir).existsSync()
      ? 0
      : Directory(dir).listSync(recursive: true, followLinks: false).whereType<File>().fold(0, (n, f) => n + f.lengthSync());
}

/// The whole lines a log Steam appends to gains, without their "[2026-12-15 00:15:07]" stamps.
class _Tail {
  final File file;
  int _at;
  _Tail(this.file) : _at = file.existsSync() ? file.lengthSync() : 0;

  List<String> lines() {
    final len = file.existsSync() ? file.lengthSync() : 0;
    // ponytail: a log Steam starts anew is read from its start only once it is shorter than where reading was.
    if (len < _at) _at = 0;
    if (len == _at) return const [];
    final r = file.openSync();
    final List<int> bytes;
    try {
      r.setPositionSync(_at);
      bytes = r.readSync(len - _at);
    } finally {
      r.closeSync();
    }
    final end = bytes.lastIndexOf(10);
    if (end < 0) return const [];
    _at += end + 1;
    return [
      for (final l in const LineSplitter().convert(utf8.decode(bytes.sublist(0, end + 1), allowMalformed: true)))
        l.replaceFirst(RegExp(r'^\[[^\]]*\]\s*'), '').trim(),
    ];
  }
}

class SteamDepotException implements Exception {
  final String message;

  /// False: Steam never began, so it is closed, signed out or offline.
  final bool started;
  const SteamDepotException(this.message, {this.started = true});

  @override
  String toString() => message;
}
