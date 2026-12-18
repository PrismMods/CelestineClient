import 'dart:async';
import 'dart:io';
import '../compat.dart';
import 'package:path/path.dart' as p;

/// Locates the ADOFAI install and loader state per platform.
///
/// [detect] runs the async discovery (registry / Steam library folders) once at
/// startup and caches the result; the sync getters read the cache.
class GamePaths {
  static const _gameDirName = 'A Dance of Fire and Ice';
  static const _gameExeWindows = 'A Dance of Fire and Ice.exe';

  static String? _cachedGamePath;

  /// Whether the game's files are the Linux build's (ADanceOfFireAndIce, ADanceOfFireAndIce_Data/), not the macOS
  /// .app: what instances keep and swap. Tests set it.
  static bool linuxBuild = Platform.isLinux;

  /// The folder loaders patch, which instances and profiles keep whole: the .app, or the _Data folder on Linux.
  static String get appUnit => linuxBuild ? 'ADanceOfFireAndIce_Data' : 'ADanceOfFireAndIce.app';

  /// The game's executable, relative to the game folder.
  static String get gameExe =>
      linuxBuild ? 'ADanceOfFireAndIce' : 'ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce';

  /// Managed (the game's assemblies) in [app], an [appUnit] folder.
  static String managedIn(String app) =>
      linuxBuild ? p.join(app, 'Managed') : p.join(app, 'Contents', 'Resources', 'Data', 'Managed');

  static String get _home =>
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      '';

  /// Discovers the game directory: [custom] (the folder the player chose)
  /// first, then every Steam library. A chosen folder that is gone stays the
  /// path, so "not found" names it rather than Steam's default.
  static Future<void> detect({String? custom}) async {
    if (editor != null) return;
    _cachedGamePath = (custom == null ? null : gameFolderIn(custom)) ??
        await _detectGamePath() ??
        custom;
  }

  /// [dir] when it holds the game, else the game folder inside it when [dir]
  /// is a Steam library or its `steamapps/common`; null when neither.
  static String? gameFolderIn(String dir) {
    for (final d in [
      dir,
      p.join(dir, _gameDirName),
      p.join(dir, 'steamapps', 'common', _gameDirName),
    ]) {
      final ok = Platform.isMacOS
          ? Directory(p.join(d, 'ADanceOfFireAndIce.app')).existsSync()
          : Platform.isWindows
              ? File(p.join(d, _gameExeWindows)).existsSync()
              : findDataDir(d) != null;
      if (ok) return d;
    }
    return null;
  }

  /// Sets the cached game path (for tests); null clears it.
  static void overrideGamePath(String? path) => _cachedGamePath = path;

  // Scope legacy path getters to one request. Other queries and the live game
  // can keep using the Steam installation while a snapshot is being edited.
  static final _scope = Object();
  static ({String game, String path, InstalledBuild build})? get editor => Zone.current[_scope];
  static T inProfile<T>(String game, String path, InstalledBuild build, T Function() body) =>
      runZoned(body, zoneValues: {_scope: (game: game, path: path, build: build)});

  static String get gamePath => editor?.path ?? _cachedGamePath ?? defaultGamePath;

  /// Best-guess default used before [detect] runs or if discovery fails.
  static String get defaultGamePath {
    if (Platform.isMacOS) {
      return p.join(_home, 'Library/Application Support/Steam', 'steamapps',
          'common', _gameDirName);
    }
    if (Platform.isWindows) {
      return p.join(r'C:\Program Files (x86)\Steam', 'steamapps', 'common',
          _gameDirName);
    }
    return p.join(_home, '.steam/steam', 'steamapps', 'common', _gameDirName);
  }

  // MARK: - Discovery

  static Future<String?> _detectGamePath() async {
    if (Platform.isMacOS) {
      for (final lib in _steamLibraries(p.join(_home, 'Library/Application Support/Steam'))) {
        final candidate = p.join(lib, 'steamapps', 'common', _gameDirName);
        if (Directory(p.join(candidate, 'ADanceOfFireAndIce.app')).existsSync()) return candidate;
      }
      return null;
    }
    if (Platform.isWindows) return _detectWindows();
    return _detectLinux();
  }

  static Future<String?> _detectWindows() async {
    final steam = await _windowsSteamPath();
    if (steam == null) return null;
    for (final lib in _steamLibraries(steam)) {
      final candidate = p.join(lib, 'steamapps', 'common', _gameDirName);
      if (File(p.join(candidate, _gameExeWindows)).existsSync()) return candidate;
    }
    return null;
  }

  static Future<String?> _detectLinux() async {
    final roots = <String>[
      p.join(_home, '.steam/steam'),
      p.join(_home, '.local/share/Steam'),
      p.join(_home, '.steam/root'),
      p.join(_home, '.steam/debian-installation'),
      p.join(_home, '.var/app/com.valvesoftware.Steam/.local/share/Steam'),
    ];
    for (final root in roots) {
      if (!Directory(root).existsSync()) continue;
      for (final lib in _steamLibraries(root)) {
        final candidate = p.join(lib, 'steamapps', 'common', _gameDirName);
        if (Directory(candidate).existsSync()) return candidate;
      }
    }
    return null;
  }

  static Future<String?> _windowsSteamPath() async {
    const queries = [
      [r'HKCU\Software\Valve\Steam', 'SteamPath'],
      [r'HKLM\SOFTWARE\WOW6432Node\Valve\Steam', 'InstallPath'],
      [r'HKLM\SOFTWARE\Valve\Steam', 'InstallPath'],
    ];
    for (final q in queries) {
      final v = await _regQuery(q[0], q[1]);
      if (v != null && Directory(v).existsSync()) return v;
    }
    const def = r'C:\Program Files (x86)\Steam';
    return Directory(def).existsSync() ? def : null;
  }

  static Future<String?> _regQuery(String key, String value) async {
    try {
      final r = await Process.run('reg', ['query', key, '/v', value]);
      if (r.exitCode != 0) return null;
      final m = RegExp('$value' r'\s+REG_\w+\s+(.+)')
          .firstMatch((r.stdout as String));
      if (m != null) return m.group(1)!.trim().replaceAll('/', r'\');
    } catch (_) {}
    return null;
  }

  /// Parses libraryfolders.vdf (same format on all platforms) for extra
  /// library roots, plus the Steam root itself.
  static List<String> _steamLibraries(String steamRoot) {
    final libs = <String>[steamRoot];
    final vdf = File(p.join(steamRoot, 'steamapps', 'libraryfolders.vdf'));
    if (vdf.existsSync()) {
      final re = RegExp(r'"(?:path|\d+)"\s+"(.+?)"');
      for (final line in vdf.readAsLinesSync()) {
        final m = re.firstMatch(line);
        if (m != null) libs.add(m.group(1)!.replaceAll(r'\\', r'\'));
      }
    }
    return libs;
  }

  // MARK: - Paths derived from the game directory

  static String get gameAppPath => p.join(gamePath, 'ADanceOfFireAndIce.app');

  /// The Unity data folder: `ADanceOfFireAndIce_Data` for the native Linux
  /// build, `A Dance of Fire and Ice_Data` for the Windows (Proton) one. The
  /// one holding globalgamemanagers wins, as a stray folder of the other name
  /// can be left beside it.
  static String get dataDir {
    if (Platform.isMacOS) return p.join(gameAppPath, 'Contents/Resources/Data');
    return findDataDir(gamePath) ??
        p.join(gamePath, 'ADanceOfFireAndIce_Data');
  }

  /// The data folder in [game] (see [dataDir]), or null when there is none.
  static String? findDataDir(String game) {
    const names = ['ADanceOfFireAndIce_Data', 'A Dance of Fire and Ice_Data'];
    for (final n in names) {
      if (File(p.join(game, n, 'globalgamemanagers')).existsSync()) {
        return p.join(game, n);
      }
    }
    for (final n in names) {
      if (Directory(p.join(game, n)).existsSync()) return p.join(game, n);
    }
    return null;
  }

  static String get _managedDir => p.join(dataDir, 'Managed');

  static String get ummModsPath => p.join(gamePath, 'Mods');
  static String get melonModsPath => p.join(gamePath, 'UMMMods');

  /// Persistent soft-delete archive (a dot-folder the game won't load).
  static String get archivePath => p.join(gamePath, '.adofai-archive');

  static bool hasMelonLoader() =>
      Directory(p.join(gamePath, 'MelonLoader')).existsSync();

  static bool isUMMInstalled() =>
      File(p.join(_managedDir, 'UnityModManager', 'UnityModManager.dll'))
          .existsSync();

  static bool gameExists() {
    if (Platform.isMacOS) return Directory(gameAppPath).existsSync();
    return Directory(gamePath).existsSync();
  }

  static bool isAppleSilicon() {
    if (!Platform.isMacOS) return false;
    try {
      final r = Process.runSync('sysctl', ['-n', 'hw.optional.arm64']);
      return (r.stdout as String).trim() == '1';
    } catch (_) {
      return false;
    }
  }

  /// Whether the game binary still has its arm64 slice. A previous v2 UMM
  /// install on Apple Silicon strips it (for Rosetta); the v3 native loader
  /// then needs the user to verify game files in Steam to restore it.
  static bool hasArm64Slice() {
    if (!Platform.isMacOS) return true;
    final exe = p.join(gameAppPath, 'Contents/MacOS/ADanceOfFireAndIce');
    if (!File(exe).existsSync()) return true; // can't tell — assume fine
    try {
      final r = Process.runSync('lipo', ['-info', exe]);
      return (r.stdout as String).contains('arm64');
    } catch (_) {
      return true;
    }
  }

  /// Reads CFBundleShortVersionString on macOS; null elsewhere for now.
  static Future<String?> detectGameVersion() async {
    if (Platform.isMacOS) {
      final plist = p.join(gameAppPath, 'Contents/Info.plist');
      if (!File(plist).existsSync()) return null;
      try {
        final r = await Process.run('/usr/libexec/PlistBuddy',
            ['-c', 'Print :CFBundleShortVersionString', plist]);
        if (r.exitCode == 0) {
          final v = (r.stdout as String).trim();
          return v.isEmpty ? null : v;
        }
      } catch (_) {}
      return null;
    }
    // TODO: Windows/Linux version detection.
    return null;
  }

  /// Maps the Unity version found in [header] to the game's major version:
  /// Unity 6000.x is game v3, Unity 2022.x is game v2, anything else null.
  static int? unityMajorToGameMajor(List<int> header) {
    final m = RegExp(
      r'\d{4}\.\d+\.\d+[a-z]\d+',
    ).firstMatch(String.fromCharCodes(header));
    if (m == null) return null;
    final v = m.group(0)!;
    if (v.startsWith('6')) return 3;
    if (v.startsWith('20')) return 2;
    return null;
  }

  /// The game's major version: from the app bundle on macOS, from the Unity
  /// version in globalgamemanagers on Linux; null when unreadable.
  static Future<int?> detectGameMajor() async {
    if (Platform.isMacOS) {
      final v = await detectGameVersion();
      return v == null
          ? null
          : int.tryParse(RegExp(r'^\d+').stringMatch(v) ?? '');
    }
    if (Platform.isLinux) {
      final f = File(p.join(dataDir, 'globalgamemanagers'));
      try {
        final raf = await f.open();
        try {
          return unityMajorToGameMajor(await raf.read(4096));
        } finally {
          await raf.close();
        }
      } catch (_) {}
    }
    return null;
  }
}
