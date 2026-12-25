import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import '../game_state.dart';
import '../game_versions.dart';
import 'app_manifest.dart';
import '../install/neoumm_loader.dart';
import '../pending.dart';
import '../playtime.dart';
import 'game_paths.dart';

class SteamLaunchOptionsOutcome {
  final int updated;
  final bool steamRunning;
  final bool noConfig;
  final String? error;
  const SteamLaunchOptionsOutcome({
    this.updated = 0,
    this.steamRunning = false,
    this.noConfig = false,
    this.error,
  });
}

/// A Steam that was told to quit: on its way out, or hung there. A hung one
/// starts no game until it is killed.
enum SteamExit { closing, stuck }

/// Sets/clears the per-user Steam Launch Options for ADOFAI (appid 977950) by a
/// targeted edit of each `userdata/<id>/config/localconfig.vdf`. Ported from the
/// macOS Swift implementation (brace-matched, backed up, byte-preserving).
///
/// Not needed on Windows (MelonLoader injects via a proxy version.dll there).
/// Celestine's libcelestine_branch.dylib, which the hub inserts while a downloaded build is in place: it answers the
/// game's Steam beta-branch question from CELESTINE_STEAM_BRANCH, under any loader or none.
class BranchShim {
  static const name = '.celestine-branch.dylib';

  /// The copy this app carries (Contents/Resources); tests point it elsewhere.
  static String? source;
  static String get _source =>
      source ?? p.join(p.dirname(p.dirname(Platform.resolvedExecutable)), 'Resources', 'libcelestine_branch.dylib');

  /// Puts the library in [game]; false when this app has none (run from source).
  static bool ensure(String game) {
    final from = File(_source), to = File(p.join(game, name));
    if (!from.existsSync()) return false;
    final bytes = from.readAsBytesSync();
    if (!to.existsSync() || !_same(to.readAsBytesSync(), bytes)) to.writeAsBytesSync(bytes, flush: true);
    return true;
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class SteamConfig {
  static const appId = '977950';

  static String get _home =>
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      '';

  static List<String>? _rootsOverride;

  /// Replaces the Steam folders searched (for tests); null restores them.
  static void overrideRoots(List<String>? roots) => _rootsOverride = roots;

  static bool? _runningOverride;
  static DateTime? _startedOverride;
  static bool _hangs = false;

  /// Fakes whether Steam is running (for tests), so [closeSteam],
  /// [restartStuck] and [openSteam] flip it instead of touching the real
  /// client; null restores. [started] is when it started, and with [hangs] it
  /// doesn't close when asked.
  static void overrideRunning(bool? running,
      {DateTime? started, bool hangs = false}) {
    _runningOverride = running;
    _startedOverride = started;
    _hangs = hangs;
    _askedAt = null;
  }

  /// When [closeSteam] last asked, for a Steam that doesn't log it.
  static DateTime? _askedAt;

  static List<String> _steamRoots() {
    if (_rootsOverride != null) return _rootsOverride!;
    if (Platform.isMacOS) {
      return [p.join(_home, 'Library/Application Support/Steam')];
    }
    if (Platform.isLinux) {
      return [
        p.join(_home, '.steam/steam'),
        p.join(_home, '.local/share/Steam'),
        p.join(_home, '.steam/root'),
        p.join(_home, '.var/app/com.valvesoftware.Steam/.local/share/Steam'),
      ];
    }
    return const [];
  }

  static List<String> localConfigPaths() {
    final result = <String>[];
    // On Linux ~/.steam/steam and ~/.steam/root are usually links to
    // ~/.local/share/Steam: count each real folder once.
    final seen = <String>{};
    for (final root in _steamRoots()) {
      try {
        if (!seen.add(Directory(root).resolveSymbolicLinksSync())) continue;
      } catch (_) {
        continue;
      }
      final userdata = Directory(p.join(root, 'userdata'));
      if (!userdata.existsSync()) continue;
      for (final id in userdata.listSync()) {
        if (id is! Directory) continue;
        final cfg = p.join(id.path, 'config', 'localconfig.vdf');
        if (File(cfg).existsSync()) result.add(cfg);
      }
    }
    return result;
  }

  static bool isSteamRunning() {
    if (_runningOverride != null) return _runningOverride!;
    try {
      if (Platform.isWindows) {
        final r = Process.runSync('tasklist', const []);
        return (r.stdout as String).toLowerCase().contains('steam.exe');
      }
      return _clients().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Steam's client processes by pid, with how long each has run.
  static Map<int, Duration> _clients() {
    final r = Process.runSync('ps', ['-A', '-o', 'pid=,etime=,comm=']);
    return {
      for (final l in (r.stdout as String).split('\n'))
        if (clientProcess(l) case final c?) c.pid: c.age
    };
  }

  /// Reads a line of `ps -o pid=,etime=,comm=`; null unless it is Steam's
  /// client itself. Its helpers (`Steam Helper`, `steamwebhelper`,
  /// `ipcserver`) can outlive it.
  static ({int pid, Duration age})? clientProcess(String line) {
    final m = RegExp(r'^\s*(\d+)\s+(?:(?:(\d+)-)?(\d+):)?(\d+):(\d+)\s+(.+?)\s*$')
        .firstMatch(line);
    if (m == null || !const ['steam_osx', 'steam'].contains(p.basename(m[6]!))) {
      return null;
    }
    int n(int i) => int.parse(m[i] ?? '0');
    return (
      pid: n(1),
      age: Duration(days: n(2), hours: n(3), minutes: n(4), seconds: n(5)),
    );
  }

  /// A normal exit takes about 3 seconds, and one that is still syncing or
  /// updating keeps writing to its logs.
  static const _hungAfter = Duration(minutes: 1);

  /// Whether the running Steam was told to quit, by anyone, and how that goes.
  /// Null while the game runs, since Steam waits for it, and when nobody
  /// asked, Steam started again since, or the exit was cancelled.
  ///
  /// From Steam's logs: `console_log.txt` has each request to quit, and
  /// `connection_log.txt` the log-off, which a Steam that still asks or syncs
  /// hasn't reached and one in use undoes. Hung is when no log has been
  /// written to for [_hungAfter].
  static SteamExit? exiting({DateTime? now}) {
    now ??= DateTime.now();
    if (GameProcess.isRunning() || !isSteamRunning()) return null;
    for (final root in _steamRoots()) {
      try {
        final DateTime started;
        if (_runningOverride != null) {
          started = _startedOverride ?? now;
        } else {
          final ages = _clients().values;
          started = now.subtract(ages.reduce((a, b) => a < b ? a : b));
        }
        final logs = p.join(root, 'logs');
        // The first request counts: asking again changes nothing.
        DateTime? asked;
        for (final l in _tail(p.join(logs, 'console_log.txt'))) {
          if (l.contains('Console Log Start')) asked = null;
          if (!l.contains('steam://exit')) continue;
          final at = _stamp(l);
          if (at != null && !at.isBefore(started)) asked ??= at;
        }
        if (_askedAt case final at? when !at.isBefore(started)) {
          asked = asked == null || at.isBefore(asked) ? at : asked;
        }
        if (asked == null) continue;
        final session = _tail(p.join(logs, 'connection_log.txt'))
            .lastWhere((l) => RegExp(r'^\[[^\]]+\] \[[A-Z][^\]]*, \d').hasMatch(l));
        if (!session.contains('] [Logged Off,') ||
            _stamp(session)!.isBefore(asked)) {
          continue;
        }
        final last = [
          for (final f in Directory(logs).listSync())
            if (f is File) f.statSync().modified
        ].reduce((a, b) => a.isAfter(b) ? a : b);
        return now.difference(last) < _hungAfter
            ? SteamExit.closing
            : SteamExit.stuck;
      } catch (_) {
        // A log is missing or reads differently: don't guess.
      }
    }
    return null;
  }

  /// `[2026-12-12 21:48:49] …`, in local time.
  static DateTime? _stamp(String line) =>
      line.length < 20 ? null : DateTime.tryParse(line.substring(1, 20));

  /// The last 64 KB of a log, in lines: some grow to megabytes.
  static List<String> _tail(String path) {
    final f = File(path).openSync();
    try {
      final from = f.lengthSync() - 65536;
      if (from > 0) f.setPositionSync(from);
      return const LineSplitter()
          .convert(utf8.decode(f.readSync(65536), allowMalformed: true));
    } finally {
      f.closeSync();
    }
  }

  /// Kills a [SteamExit.stuck] Steam and starts it again; false when it isn't
  /// stuck or won't go. It cuts off downloads and other games: only for
  /// someone who was told so and chose it.
  static Future<bool> restartStuck() async {
    if (exiting() != SteamExit.stuck) return false;
    if (_runningOverride != null) {
      overrideRunning(true, started: DateTime.now());
      return true;
    }
    for (final pid in _clients().keys) {
      Process.killPid(pid, ProcessSignal.sigkill);
    }
    for (var i = 0; i < 20 && isSteamRunning(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (isSteamRunning()) return false;
    await openSteam();
    return true;
  }

  /// Asks a running Steam to quit and waits for it to exit. Steam keeps
  /// localconfig.vdf in memory and writes it back on exit, so launch options
  /// edited while it runs are lost. True once Steam is no longer running.
  /// Never asks while the game runs: that closes the game, and Steam can hang.
  static Future<bool> closeSteam({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (!isSteamRunning()) return true;
    if (GameProcess.isRunning()) return false;
    final already = exiting();
    if (already == SteamExit.stuck) return false;
    if (already == null) _askedAt = DateTime.now();
    if (_runningOverride != null) {
      if (!_hangs) _runningOverride = false;
      return !_hangs;
    }
    final attempts = already != null
        ? const <List<String>>[]
        : Platform.isMacOS
        ? const [
            ['osascript', '-e', 'quit app "Steam"'],
          ]
        : const [
            ['steam', '-shutdown'],
            ['flatpak', 'run', 'com.valvesoftware.Steam', '-shutdown'],
            ['xdg-open', 'steam://exit'],
          ];
    for (final cmd in attempts) {
      try {
        final r = await Process.run(cmd.first, cmd.sublist(1));
        if (r.exitCode == 0) break;
      } catch (_) {}
    }
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      if (!isSteamRunning()) {
        // Let it finish writing its config before we read it.
        await Future<void>.delayed(const Duration(seconds: 2));
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  /// Background maintenance and Play never ask Launch Services for focus.
  /// Only a cold start or a previously hidden client should be hidden.
  static List<String> macOpenArgs({required bool hidden, String? url, List<String> args = const []}) => [
    '-g',
    if (hidden) '-j',
    if (url != null) url else ...[
      '-a', 'Steam',
      if (hidden || args.isNotEmpty) '--args',
      if (hidden) '-silent',
      ...args,
    ],
  ];

  /// Starts Steam again, detached and hidden, after [closeSteam]: the player opens its window when they want it.
  static Future<void> openSteam() async {
    if (_runningOverride != null) {
      _runningOverride = true;
      return;
    }
    final cmd = Platform.isMacOS ? ['open', ...macOpenArgs(hidden: true)] : const ['steam', '-silent'];
    try {
      await Process.start(cmd.first, cmd.sublist(1),
          mode: ProcessStartMode.detached);
    } catch (_) {
      if (Platform.isLinux) {
        try {
          await Process.start('xdg-open', const ['steam://open/main'],
              mode: ProcessStartMode.detached);
        } catch (_) {}
      }
    }
  }

  /// Puts [setupHelperPath] in the launch options, behind [launcher] when one
  /// is given. Without a script, only [launcher].
  static SteamLaunchOptionsOutcome setLaunchOptions(String? setupHelperPath,
      {String? launcher}) {
    final paths = localConfigPaths();
    if (paths.isEmpty) return const SteamLaunchOptionsOutcome(noConfig: true);

    var updated = 0;
    for (final path in paths) {
      String text;
      try {
        text = File(path).readAsStringSync();
      } catch (_) {
        continue;
      }
      final newText = _apply(text, setupHelperPath, launcher);
      if (newText == null) continue;
      if (newText == text) {
        updated++;
        continue;
      }
      try {
        File('$path.adofai.bak').writeAsStringSync(text);
        File(path).writeAsStringSync(newText);
        updated++;
      } catch (e) {
        return SteamLaunchOptionsOutcome(error: e.toString());
      }
    }
    // No config had a Steam apps block to write into: the user sets it by hand.
    if (updated == 0) return const SteamLaunchOptionsOutcome(noConfig: true);
    return SteamLaunchOptionsOutcome(updated: updated, steamRunning: isSteamRunning());
  }

  /// Whether [setLaunchOptions] would change nothing, so Steam can stay open.
  static bool launchOptionsReady(String? setupHelperPath, {String? launcher}) {
    var ready = false;
    for (final path in localConfigPaths()) {
      final String text;
      try {
        text = File(path).readAsStringSync();
      } catch (_) {
        return false;
      }
      final wanted = _apply(text, setupHelperPath, launcher);
      if (wanted == null) continue;
      if (wanted != text) return false;
      ready = true;
    }
    return ready;
  }

  static SteamLaunchOptionsOutcome clearLaunchOptions() {
    final paths = localConfigPaths();
    if (paths.isEmpty) return const SteamLaunchOptionsOutcome(noConfig: true);

    var updated = 0;
    for (final path in paths) {
      String text;
      try {
        text = File(path).readAsStringSync();
      } catch (_) {
        continue;
      }
      final newText = _clear(text);
      if (newText == null || newText == text) continue;
      try {
        File('$path.adofai.bak').writeAsStringSync(text);
        File(path).writeAsStringSync(newText);
        updated++;
      } catch (e) {
        return SteamLaunchOptionsOutcome(error: e.toString());
      }
    }
    return SteamLaunchOptionsOutcome(updated: updated, steamRunning: isSteamRunning());
  }

  /// The unescaped Launch Options value for ADOFAI in [vdfText], or null.
  static String? readLaunchOptions(String vdfText) {
    final apps = _steamApps(vdfText);
    if (apps == null) return null;
    final block = _blockRange(vdfText, appId, apps[0], apps[1]);
    if (block == null) return null;
    final vr = _launchOptionsValueRange(vdfText, block[0], block[1]);
    if (vr == null) return null;
    return _unescape(vdfText.substring(vr[0] + 1, vr[1] - 1));
  }

  /// Steam's playtime of the game in seconds, from the account that played last; null when no account has one.
  static int? playtime() {
    int? seconds;
    var newest = -1;
    for (final path in localConfigPaths()) {
      try {
        final text = File(path).readAsStringSync();
        final apps = _steamApps(text);
        final block = apps == null ? null : _blockRange(text, appId, apps[0], apps[1]);
        if (block == null) continue;
        int? value(String key) {
          final r = _valueRange(text, key, block[0], block[1]);
          return r == null ? null : int.tryParse(text.substring(r[0] + 1, r[1] - 1));
        }

        final played = value('LastPlayed') ?? 0;
        if (value('Playtime') case final minutes? when played > newest) {
          newest = played;
          seconds = minutes * 60;
        }
      } on FileSystemException {
        continue;
      }
    }
    return seconds;
  }

  static String _unescape(String raw) =>
      raw.replaceAllMapped(RegExp(r'\\(["\\])'), (m) => m[1]!);

  static String _escape(String v) =>
      v.replaceAll(r'\', r'\\').replaceAll('"', r'\"');

  // A quoted or bare path to a script, and the space after it.
  static final _scriptRe = RegExp(r'(?:"([^"]*\.sh)"|(\S*\.sh))\s*');

  // CamDisplay's launcher, which goes in front of the loader's script.
  static final _launcherRe = RegExp(r'(?:"[^"]*/CamDisplayLaunch"|\S*/CamDisplayLaunch)\s*');

  // MARK: - The launch hub

  /// The script Steam's launch options start, in the game folder: it runs the active instance's loader. Switching
  /// instances or loaders rewrites it ([writeHub]) and leaves Steam's launch options alone, which Steam only takes
  /// while it is closed. Instance profiles and version swaps don't move it (see InstanceProfiles.paths).
  static const hubName = '.celestine-launch.sh';
  static String get hubPath => p.join(GamePaths.gamePath, hubName);
  static final _hubRe = RegExp(r'(?:"[^"]*/\.celestine-launch\.sh"|\S*/\.celestine-launch\.sh)\s*');

  /// Points the hub at [setupHelperPath], behind [launcher] when one is given; with neither, it starts the game alone.
  static void writeHub(String? setupHelperPath, {String? launcher}) {
    final run = [for (final x in [launcher, setupHelperPath]) if (x != null) _quoted(x), r'"$@"'].join(' ');
    // Steam on macOS passes the .app folder; with no loader to open it, run the executable inside, as Doorstop's run.sh does.
    const app = r'case $1 in *.app|*.app/) a=${1%/}; shift; '
        r'set -- "$a/Contents/MacOS/$(/usr/bin/defaults read "$a/Contents/Info" CFBundleExecutable)" "$@";; esac'
        '\n';
    final alone = launcher == null && setupHelperPath == null;
    // Steam hands its own libraries (the overlay) over as STEAM_DYLD_INSERT_LIBRARIES: /bin/sh drops DYLD_*. A loader's
    // script puts them back itself; the game alone needs the hub to. MelonLoader's helper reads the STEAM_ one first,
    // Doorstop's run.sh the other, so the branch library goes into both.
    final swap = VersionSwap.read(GamePaths.gamePath);
    final shim = swap != null && BranchShim.ensure(GamePaths.gamePath);
    final libs = [
      if (shim || alone) r's=${STEAM_DYLD_INSERT_LIBRARIES:-$DYLD_INSERT_LIBRARIES}',
      if (shim) ...[
        'if ${_inPlace(swap)}; then',
        "  export CELESTINE_STEAM_BRANCH='${swap.branch == 'public' ? '' : swap.branch.replaceAll("'", r"'\''")}'",
        '  s=${_quoted(p.join(GamePaths.gamePath, BranchShim.name))}' r'"${s:+:$s}"',
        r'  export STEAM_DYLD_INSERT_LIBRARIES="$s"',
        'fi',
      ],
      if (shim || alone) r'[ -z "$s" ] || export DYLD_INSERT_LIBRARIES="$s"',
      // ponytail: every downloaded build runs on X11, though only older ones need it: 3.1.0's Unity (6000.3.10) gets no
      // keyboard under -force-wayland, 3.4.0's (6000.3.25) does. Pick by Unity version if X11 ever falls short.
      if (swap != null && GamePaths.linuxBuild) ...[
        'if [ -f ${_quoted(p.join(VersionSwap.dir(GamePaths.gamePath), 'state.json'))} ]; then',
        r'  for a do shift; [ "$a" = -force-wayland ] || set -- "$@" "$a"; done',
        'fi',
      ],
    ];
    _saveHub('#!/bin/sh\n'
        '# Celestine Client: Steam starts ADOFAI through this file. Switching instances or loaders changes this\n'
        "# file, not Steam's launch options, so Steam can stay open.\n"
        '${libs.map((l) => '$l\n').join()}'
        '${alone ? app : ''}'
        '${_recording(swap)}'
        'exec $run\n');
  }

  static String _quoted(String s) => '"${s.replaceAllMapped(RegExp(r'[\\"$`]'), (m) => '\\${m[0]}')}"';

  static void _saveHub(String text) {
    final tmp = File('$hubPath.tmp')..writeAsStringSync(text);
    if (!Platform.isWindows) Process.runSync('/bin/chmod', ['755', tmp.path]);
    tmp.renameSync(hubPath);
  }

  /// The hub's test for [swap]'s build being the one it starts. Steam can replace it (an update, a verify) without the
  /// hub changing, and its record's own build id (the one at the top, one tab in) then moves past the one the swap was
  /// made on.
  static String _inPlace(VersionSwap swap) =>
      '[ -f ${_quoted(p.join(VersionSwap.dir(GamePaths.gamePath), 'state.json'))} ] && '
      '/usr/bin/grep -q \'^\t"buildid"[[:space:]]*"${swap.steamBuild}"\' ${_quoted(AppManifest.path(GamePaths.gamePath))}';

  /// The hub's lines that record the session (see [Playtime]). Everything the hub starts replaces it in turn, so its own
  /// process id is the game's.
  static String _recording(VersionSwap? swap) => 'k=${Playtime.steamKey}\n'
      '${swap == null ? '' : 'if ${_inPlace(swap)}; then k=${swap.build}; fi\n'}'
      '${Playtime.watcher(GamePaths.gamePath, key: r'$k', how: 'steam', pid: r'$$')}\n';

  /// Adds the recording to a hub an older version of this app wrote: only a switch of instance or loader writes a new one.
  static void refreshHub() {
    try {
      final hub = File(hubPath);
      if (!hub.existsSync()) return;
      final text = hub.readAsStringSync();
      if (text.contains(p.basename(Playtime.dir('')))) return;
      _saveHub(text.replaceFirstMapped(RegExp(r'^exec ', multiLine: true),
          (m) => '${_recording(VersionSwap.read(GamePaths.gamePath))}${m[0]}'));
    } on FileSystemException {
      // The game starts as before; it is only not recorded.
    }
  }

  /// Launch Options [value] with the hub replaced by what it runs, as if Steam started that itself.
  static String resolveHub(String value) => value.replaceAllMapped(_hubRe, (m) {
        try {
          return RegExp(r'^exec (.*)"\$@"$', multiLine: true).firstMatch(File(hubPath).readAsStringSync())?[1] ?? m[0]!;
        } catch (_) {
          return m[0]!;
        }
      });

  /// Whether Launch Options start the hub.
  static bool startsHub() => localConfigPaths().any((path) {
        try {
          return _hubRe.hasMatch(readLaunchOptions(File(path).readAsStringSync()) ?? '');
        } catch (_) {
          return false;
        }
      });

  /// Whether Launch Options name a program called [name]; null when no
  /// `localconfig.vdf` exists.
  static bool? launchesWith(String name) {
    final paths = localConfigPaths();
    if (paths.isEmpty) return null;
    return paths.any((path) {
      try {
        return resolveHub(readLaunchOptions(File(path).readAsStringSync()) ?? '').contains('/$name');
      } catch (_) {
        return false;
      }
    });
  }

  /// The loader script [path] starts; null for a script of the user's own.
  static LoaderKind? _loaderOf(String path) => switch (p.basename(path)) {
        'setup_helper.sh' => LoaderKind.melonLoader,
        // NeoUMM's script has the same name as Celestine's.
        // run_dev.sh and run_x64.sh come from Celestine's tools/ingame.sh.
        'run.sh' || 'run_dev.sh' || 'run_x64.sh'
            when p.equals(p.dirname(path), GamePaths.gamePath) =>
          p.basename(path) == 'run.sh' && NeoUmmLoader.ownsScript(GamePaths.gamePath)
              ? LoaderKind.neoumm
              : LoaderKind.celestine,
        'umm-run.sh' when p.equals(p.dirname(path), GamePaths.gameAppPath) => LoaderKind.umm,
        _ => null,
      };

  /// The loader the Launch Options [value] starts, or null.
  static LoaderKind? loaderIn(String value) => [
        for (final m in _scriptRe.allMatches(value)) ?_loaderOf(m[1] ?? m[2]!),
      ].firstOrNull;

  /// [existing] Launch Options with the helper put in front of `%command%`,
  /// keeping the user's own options (env vars before it, args after it).
  static String withHelper(String existing, String? setupHelperPath,
      {String? launcher}) {
    final rest = withoutHelper(existing);
    final helper = [
      for (final path in [launcher, setupHelperPath])
        if (path != null) '"$path"',
      '%command%',
    ].join(' ');
    if (rest.isEmpty) return helper;
    if (rest.contains('%command%')) {
      return rest.replaceFirst('%command%', helper);
    }
    // Without %command%, Steam appends the options to the game's command line.
    return '$helper $rest';
  }

  /// [existing] Launch Options with the helper taken out; empty when only
  /// `%command%` would be left.
  static String withoutHelper(String existing) {
    final rest = existing
        .replaceAll(_launcherRe, '')
        .replaceAll(_hubRe, '')
        .replaceAllMapped(_scriptRe, (m) => _loaderOf(m[1] ?? m[2]!) == null ? m[0]! : '')
        .trim();
    return rest == '%command%' ? '' : rest;
  }

  /// Whether Launch Options start [loader]; null when no `localconfig.vdf`
  /// exists.
  static bool? launchOptionsSet([LoaderKind loader = LoaderKind.melonLoader]) =>
      localConfigPaths().isEmpty ? null : launchLoader() == loader;

  /// The loader Launch Options start, from the first Steam account that names
  /// one; null when none does.
  static LoaderKind? launchLoader() {
    for (final path in localConfigPaths()) {
      try {
        final l = loaderIn(resolveHub(readLaunchOptions(File(path).readAsStringSync()) ?? ''));
        if (l != null) return l;
      } catch (_) {}
    }
    return null;
  }

  // MARK: - Targeted VDF edit

  static String? _apply(String text, String? setupHelperPath, String? launcher) {
    final apps = _steamApps(text);
    if (apps == null) return null;
    final escapedValue = _escape(withHelper('', setupHelperPath, launcher: launcher));
    final block = _blockRange(text, appId, apps[0], apps[1]);
    if (block != null) {
      final vr = _launchOptionsValueRange(text, block[0], block[1]);
      if (vr != null) {
        final old = _unescape(text.substring(vr[0] + 1, vr[1] - 1));
        return text.replaceRange(
            vr[0], vr[1], '"${_escape(withHelper(old, setupHelperPath, launcher: launcher))}"');
      }
      return text.replaceRange(
          block[0], block[0], '\n\t\t\t\t\t"LaunchOptions"\t\t"$escapedValue"');
    }
    return text.replaceRange(apps[0], apps[0],
        '\n\t\t\t\t"$appId"\n\t\t\t\t{\n\t\t\t\t\t"LaunchOptions"\t\t"$escapedValue"\n\t\t\t\t}');
  }

  /// Takes the helper out of LaunchOptions, leaving the user's own options.
  static String? _clear(String text) {
    final apps = _steamApps(text);
    if (apps == null) return null;
    final block = _blockRange(text, appId, apps[0], apps[1]);
    if (block == null) return null;
    final vr = _launchOptionsValueRange(text, block[0], block[1]);
    if (vr == null) return null;
    final old = _unescape(text.substring(vr[0] + 1, vr[1] - 1));
    if (loaderIn(old) == null && !_launcherRe.hasMatch(old) && !_hubRe.hasMatch(old)) return null;
    return text.replaceRange(vr[0], vr[1], '"${_escape(withoutHelper(old))}"');
  }

  /// The body of Software/Valve/Steam/apps, where Launch Options live. The
  /// file has another top-level "apps" block (cloud sync state) that Steam
  /// may write first, so the first "apps" in the file can be the wrong one.
  static List<int>? _steamApps(String s) {
    List<int>? r = [0, s.length];
    for (final key in const ['Software', 'Valve', 'Steam', 'apps']) {
      r = _blockRange(s, key, r![0], r[1]);
      if (r == null) return null;
    }
    return r;
  }

  static int _lc(int c) => (c >= 65 && c <= 90) ? c + 32 : c;
  static bool _ws(int c) => c == 32 || c == 9 || c == 10 || c == 13;

  /// Finds `"key"` (case-insensitive) within [lo,hi) followed by a `{…}` block;
  /// returns [bodyStart, bodyEnd) (exclusive of the braces).
  static List<int>? _blockRange(String s, String key, int lo, int hi) {
    final needle = '"$key"';
    final n = needle.length;
    var i = lo;
    while (i <= hi - n) {
      if (s.codeUnitAt(i) == 34) {
        var k = 0;
        while (k < n && _lc(s.codeUnitAt(i + k)) == _lc(needle.codeUnitAt(k))) {
          k++;
        }
        if (k == n) {
          var j = i + n;
          while (j < s.length && _ws(s.codeUnitAt(j))) {
            j++;
          }
          if (j < s.length && s.codeUnitAt(j) == 123) {
            final body = _matchBraces(s, j);
            if (body != null) return body;
          }
        }
      }
      i++;
    }
    return null;
  }

  static List<int>? _matchBraces(String s, int openBrace) {
    final bodyStart = openBrace + 1;
    var depth = 1, j = bodyStart;
    while (j < s.length) {
      final c = s.codeUnitAt(j);
      if (c == 34) {
        j = _skipQuoted(s, j);
        continue;
      }
      if (c == 123) {
        depth++;
      } else if (c == 125) {
        depth--;
        if (depth == 0) return [bodyStart, j];
      }
      j++;
    }
    return null;
  }

  static List<int>? _launchOptionsValueRange(String s, int lo, int hi) => _valueRange(s, 'LaunchOptions', lo, hi);

  /// Where [key]'s value is within [lo,hi), quotes included.
  static List<int>? _valueRange(String s, String key, int lo, int hi) {
    final needle = '"${key.toLowerCase()}"';
    final n = needle.length;
    var i = lo;
    while (i <= hi - n) {
      if (s.codeUnitAt(i) == 34) {
        var k = 0;
        while (k < n && _lc(s.codeUnitAt(i + k)) == needle.codeUnitAt(k)) {
          k++;
        }
        if (k == n) {
          var v = i + n;
          while (v < hi && (s.codeUnitAt(v) == 32 || s.codeUnitAt(v) == 9)) {
            v++;
          }
          if (v < hi && s.codeUnitAt(v) == 34) {
            return [v, _skipQuoted(s, v)];
          }
          return null;
        }
      }
      i++;
    }
    return null;
  }

  static int _skipQuoted(String s, int openQuote) {
    var i = openQuote + 1;
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c == 92) {
        i += 2;
        continue;
      }
      if (c == 34) return i + 1;
      i++;
    }
    return i;
  }
}
