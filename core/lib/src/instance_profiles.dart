import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import 'platform/game_paths.dart';

/// The active profile is edited in place. Snapshot before leaving it, including
/// the app because native UMM installs into Managed. Saves stay outside profiles.
class InstanceProfiles {
  /// What native UMM patches, kept per profile: the .app on macOS; on Linux only Managed, not the whole 3 GB _Data.
  static String get app => GamePaths.linuxBuild ? GamePaths.managedIn(GamePaths.appUnit) : GamePaths.appUnit;
  static List<String> get paths => [
    app,
    'Mods',
    'UMMMods',
    '.adofai-archive',
    '.amm',
    'modlist_installed.json',
    'UserData',
    'UserLibs',
    'Plugins',
    'celestine',
    'UnityModManager',
    'MelonLoader',
    'MelonLoader.Bootstrap.dylib',
    'MelonLoader.Bootstrap.dylib.dSYM',
    'MelonLoader.Bootstrap.so',
    'libMelonLoader.dylib',
    'libMelonLoader.so',
    'setup_helper.sh',
    'melonloader-launch.sh',
    'run.sh',
    'run_dev.sh',
    'run_x64.sh',
    'Play without Steam.command',
    'libdoorstop.dylib',
    'libdoorstop.so',
    '.doorstop_version',
    'CamDisplayLaunch',
  ];
  final String game;
  final String build;
  InstanceProfiles(this.game, this.build) {
    if (!RegExp(r'^[0-9]+$').hasMatch(build)) {
      throw ArgumentError('Invalid build');
    }
  }
  String get root => p.join(game, '.celestine-profiles', build);

  /// Hands build [from]'s profiles to build [to] (an update of the same instance), each with the app now in the game
  /// folder, [to]'s own: a profile keeps the app because loaders patch it, but [from]'s app is another build. A patch
  /// inside the app (native UMM) is left behind. False, and nothing moves, when [from] has none or [to] has its own.
  static bool rename(String game, String from, String to, {String? source}) {
    final a = InstanceProfiles(game, from).root, b = InstanceProfiles(game, to).root;
    if (!Directory(a).existsSync() || _exists(b)) return false;
    // Prepare complete copies before retiring any original snapshot.
    final stage = Directory(p.dirname(b)).createTempSync('change-');
    final next = p.join(stage.path, 'profiles');
    try {
      _copy(a, next);
      for (final snap in Directory(next).listSync(followLinks: false).whereType<Directory>()) {
        if (!p.basename(snap.path).startsWith('copy-')) continue;
        final old = Directory(p.join(snap.path, app));
        if (old.existsSync()) old.deleteSync(recursive: true);
        _copy(p.join(source ?? game, app), old.path);
      }
      Directory(next).renameSync(b);
    } finally {
      stage.deleteSync(recursive: true);
    }
    Directory(a).deleteSync(recursive: true);
    return true;
  }
  File get index => File(p.join(root, 'profiles.json'));
  Map<String, dynamic> _read() => index.existsSync()
      ? jsonDecode(index.readAsStringSync()) as Map<String, dynamic>
      : {
          'active': 'Default',
          'profiles': <String, dynamic>{'Default': null},
        };
  String get active => _read()['active'] as String;
  Map<String, dynamic> get summary {
    final data = _read();
    return {
      'active': data['active'],
      'names': (data['profiles'] as Map).keys.toList(),
    };
  }

  void _write(Map<String, dynamic> data) {
    index.parent.createSync(recursive: true);
    (File(
      '${index.path}.tmp',
    )..writeAsStringSync(jsonEncode(data), flush: true)).renameSync(index.path);
  }

  static bool _exists(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;
  static void _copy(String from, String to) {
    Directory(p.dirname(to)).createSync(recursive: true);
    final r = Process.runSync('/bin/cp', [
      if (Platform.isMacOS) '-c',
      '-pR',
      from,
      to,
    ]);
    if (r.exitCode != 0) throw FileSystemException(r.stderr.toString(), from);
  }

  static void _move(String from, String to) {
    Directory(p.dirname(to)).createSync(recursive: true);
    switch (FileSystemEntity.typeSync(from, followLinks: false)) {
      case FileSystemEntityType.directory:
        Directory(from).renameSync(to);
      case FileSystemEntityType.link:
        Link(from).renameSync(to);
      default:
        File(from).renameSync(to);
    }
  }

  /// The stored active profile of an instance that is not currently in use.
  String? get activeSnapshot {
    final data = _read();
    final id = (data['profiles'] as Map)[data['active']] as String?;
    return id == null ? null : _snapshot(id);
  }

  String _snapshot(String id) {
    if (!RegExp(r'^copy-[a-zA-Z0-9_-]+$').hasMatch(id)) {
      throw const FormatException('Invalid profile directory');
    }
    return p.join(root, id);
  }

  // Inactive instances own their snapshot directly. Never restore it into
  // Steam just to change the selected profile or duplicate its contents.
  String editSnapshot({required bool local, String? name, bool blank = false, bool duplicate = false}) {
    if (Link(root).existsSync() || Link(p.dirname(root)).existsSync() || Link(index.path).existsSync()) {
      throw FileSystemException('Cannot edit a linked profile', root);
    }
    final data = _read();
    final profiles = data['profiles'] as Map;
    final current = data['active'] as String;
    name ??= current;
    final creating = blank || duplicate;
    if (name.trim().isEmpty || name.length > 64 || (creating ? profiles.containsKey(name) : !profiles.containsKey(name))) {
      throw ArgumentError('Invalid profile choice');
    }
    final previous = profiles[duplicate ? current : name] as String?;
    final source = previous != null ? _snapshot(previous) : local
        ? p.join(game, '.celestine-instances', build, 'files')
        : p.join(game, '.celestine-version', 'current');
    if (!Directory(p.join(source, app)).existsSync() || Link(source).existsSync() ||
        Link(p.join(source, app)).existsSync()) {
      throw FileSystemException('Missing or linked profile', source);
    }
    // Older copies can share a snapshot until one is saved. Detach before editing.
    if (previous == null || duplicate || profiles.values.where((id) => id == previous).length > 1) {
      final dir = (Directory(root)..createSync(recursive: true)).createTempSync('copy-');
      try {
        for (final file in previous == null ? [app] : paths) {
          final from = p.join(source, file);
          if (_exists(from)) _copy(from, p.join(dir.path, file));
        }
        if (blank) _cleanApp(p.join(dir.path, app));
        profiles[name] = p.basename(dir.path);
        data['active'] = name;
        _write(data);
        return dir.path;
      } catch (_) {
        dir.deleteSync(recursive: true);
        rethrow;
      }
    }
    if (current != name) {
      data['active'] = name;
      _write(data);
    }
    return source;
  }

  void renameActive(String expected, String name) {
    final data = _read();
    final profiles = data['profiles'] as Map;
    if (expected != data['active'] || !profiles.containsKey(expected) ||
        name.trim().isEmpty || name.length > 64 || profiles.containsKey(name)) {
      throw ArgumentError('Profile changed or name already in use.');
    }
    data['profiles'] = {for (final k in profiles.keys) (k == expected ? name : k): profiles[k]};
    data['active'] = name;
    _write(data);
  }

  void save({String? duplicate}) {
    final data = _read();
    final profiles = data['profiles'] as Map;
    final name = data['active'] as String;
    if (duplicate != null &&
        (duplicate.trim().isEmpty ||
            duplicate.length > 64 ||
            profiles.containsKey(duplicate))) {
      throw ArgumentError('Choose a unique profile name (1–64 characters).');
    }
    if (!Directory(p.join(game, app)).existsSync()) {
      throw FileSystemException('Game missing', game);
    }
    final dir = (Directory(
      root,
    )..createSync(recursive: true)).createTempSync('copy-');
    final previous = profiles[name] as String?;
    try {
      for (final file in paths) {
        final from = p.join(game, file);
        if (_exists(from)) _copy(from, p.join(dir.path, file));
      }
      profiles[name] = p.basename(dir.path);
      if (duplicate != null) {
        profiles[duplicate] = profiles[name];
        data['active'] = duplicate;
      }
      _write(data);
    } catch (_) {
      dir.deleteSync(recursive: true);
      rethrow;
    }
    if (previous != null && !profiles.containsValue(previous)) {
      final old = Directory(_snapshot(previous));
      if (old.existsSync()) old.deleteSync(recursive: true);
    }
  }

  /// Deletes [name], which must be the active profile and not the only one. The profile next to it takes its place:
  /// with [live] its files go into the game folder, replacing the deleted profile's, which are not kept.
  void delete(String name, {required bool live}) {
    final data = _read();
    final names = (data['profiles'] as Map).keys.cast<String>().toList();
    if (name != data['active'] || names.length < 2) {
      throw ArgumentError('Profile changed or it is the only one.');
    }
    final i = names.indexOf(name);
    final next = names[i == 0 ? 1 : i - 1];
    if (live) {
      _activate(next);
    } else {
      data['active'] = next;
      _write(data);
    }
    final after = _read();
    final profiles = after['profiles'] as Map;
    final id = profiles.remove(name) as String?;
    _write(after);
    if (id != null && !profiles.containsValue(id)) {
      final old = Directory(_snapshot(id));
      if (old.existsSync()) old.deleteSync(recursive: true);
    }
  }

  /// On first use the build's own app stays in place with no inherited mods.
  void restore({String? name}) => _activate(name);

  /// Save first. Register the new name only once its files are in place.
  void createEmpty(String name, {required bool local}) {
    if (name.trim().isEmpty || name.length > 64 || (_read()['profiles'] as Map).containsKey(name)) {
      throw ArgumentError('Choose a unique profile name (1–64 characters).');
    }
    final source = local ? p.join(game, '.celestine-instances', build, 'files') : game;
    if (!Directory(p.join(source, app)).existsSync()) {
      throw FileSystemException('Missing game files for this instance', source);
    }
    save();
    _activate(name, cleanSource: source);
  }

  // Native UMM lives inside the app. Clean only the staged copy, never
  // the live game or the saved profile. Older patches require an original.
  static void _cleanApp(String path) {
    final managed = GamePaths.linuxBuild ? path : GamePaths.managedIn(path);
    final umm = Directory(p.join(managed, 'UnityModManager'));
    if (!umm.existsSync() && !File(p.join(path, 'umm-run.sh')).existsSync()) return;
    final core = p.join(managed, 'UnityEngine.CoreModule.dll');
    if (File(core).existsSync()) {
      final check = Process.runSync('/usr/bin/grep', ['-aq', 'UnityModManager', core]);
      if (check.exitCode == 0) {
        final original = File('$core.original_');
        if (!original.existsSync()) throw FileSystemException('Missing original game assembly', core);
        original.renameSync(core);
      } else if (check.exitCode != 1) {
        throw FileSystemException('Cannot check game assembly', core);
      }
    }
    if (umm.existsSync()) umm.deleteSync(recursive: true);
    for (final file in ['run.sh', 'umm-run.sh', 'libdoorstop.dylib']) {
      final f = File(p.join(path, file));
      if (f.existsSync()) f.deleteSync();
    }
  }

  void _activate(String? name, {String? cleanSource}) {
    final data = _read();
    final profiles = data['profiles'] as Map;
    name ??= data['active'] as String;
    if (cleanSource != null) {
      if (profiles.containsKey(name)) throw ArgumentError('Profile already exists');
      profiles[name] = null;
    }
    if (!profiles.containsKey(name)) throw ArgumentError('Unknown profile');
    final id = profiles[name] as String?;
    final source = cleanSource ?? (id == null ? null : _snapshot(id));
    if (source != null && !Directory(p.join(source, app)).existsSync()) {
      throw FileSystemException('Missing profile', source);
    }
    final tmp = (Directory(
      root,
    )..createSync(recursive: true)).createTempSync('stage-');
    final backup = Directory(p.join(tmp.path, 'old'))..createSync();
    final files = paths.where((f) => source != null || f != app);
    final moved = <String>[], placed = <String>[];
    bool safe = false;
    try {
      if (cleanSource != null) {
        final staged = p.join(tmp.path, app);
        _copy(p.join(cleanSource, app), staged);
        _cleanApp(staged);
      } else if (source != null) {
        for (final file in files) {
          final from = p.join(source, file);
          if (_exists(from)) _copy(from, p.join(tmp.path, file));
        }
      }
      for (final file in files) {
        final live = p.join(game, file);
        if (_exists(live)) {
          _move(live, p.join(backup.path, file));
          moved.add(file);
        }
        final next = p.join(tmp.path, file);
        if (_exists(next)) {
          _move(next, live);
          placed.add(file);
        }
      }
      data['active'] = name;
      _write(data);
      safe = true;
    } catch (_) {
      for (final file in placed.reversed) {
        _move(p.join(game, file), p.join(tmp.path, file));
      }
      for (final file in moved.reversed) {
        _move(p.join(backup.path, file), p.join(game, file));
      }
      safe = true;
      rethrow;
    } finally {
      if (safe) tmp.deleteSync(recursive: true);
    }
  }
}
