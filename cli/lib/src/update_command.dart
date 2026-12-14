import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:path/path.dart' as p;

import 'backend/protocol.dart';
import 'context.dart';

/// The binary `cmm update` replaces; tests point it elsewhere.
String Function() ammExecutable = () => Platform.resolvedExecutable;

/// Where `cmm update` looks for the GUI: the Applications folders on macOS,
/// the menu-entry folder the GUI writes to on Linux. Tests point it elsewhere.
List<String> Function() appFolders = () {
  final env = Platform.environment, home = env['HOME'] ?? '/';
  return Platform.isMacOS
      ? ['/Applications', p.join(home, 'Applications')]
      : [
          p.join(
            env['XDG_DATA_HOME'] ?? p.join(home, '.local', 'share'),
            'applications',
          ),
        ];
};

const guiBundleId = 'com.sbrothers.adofaiModInstaller';
// The GUI's Linux menu entry (Updater.linuxAppId) and executable.
const _linuxAppId = 'com.sbrothers.adofai_mod_installer';
const guiLinuxExe = 'adofai_mod_installer';

/// The macOS app's older file names; an update renames them to
/// [_macName].
const _oldMacNames = {
  'adofai_mod_installer.app',
  'FINAL.app',
  'CelestineClient.app',
};
const _macName = 'Celestine Client.app';

/// Where the updated [app] goes: [_macName] in its folder when [app] still
/// has an old default name and nothing is called [_macName] there yet; any name the user chose is kept.
String guiDestination(String app) {
  if (!Platform.isMacOS || !_oldMacNames.contains(p.basename(app))) return app;
  final dest = p.join(p.dirname(app), _macName);
  return FileSystemEntity.typeSync(dest) == FileSystemEntityType.notFound
      ? dest
      : app;
}

/// What the Linux release tarball's folder holds (`lib` and `data` are the
/// old Flutter app's, and `data` keeps the version stub).
const _linuxBundle = {
  guiLinuxExe,
  'final-window',
  'final',
  'web',
  'icon.png',
  'data',
  'lib',
};

/// What in the Linux folder [app] is not the app's own.
List<String> foreignFiles(String app) => [
  for (final e in Directory(app).listSync())
    if (!_linuxBundle.contains(p.basename(e.path))) p.basename(e.path),
];

/// Whether WebKitGTK 4.1 is installed; tests set it.
bool Function() webKitPresent = () => LinuxBundle.hasWebKit();

/// Starts [exe] and leaves it running; tests set it.
Future<void> Function(String exe, List<String> args) spawn = (exe, args) =>
    Process.start(exe, args, mode: ProcessStartMode.detached);

/// Whether process [pid] still runs; tests set it.
bool Function(int pid) pidAlive = (pid) =>
    Process.runSync('kill', ['-0', '$pid']).exitCode == 0;

/// Waits up to [timeout] for [pid] to exit; false if it never did.
Future<bool> waitForPid(
  int pid, {
  Duration timeout = const Duration(seconds: 30),
  Duration poll = const Duration(milliseconds: 200),
}) async {
  final end = DateTime.now().add(timeout);
  while (pidAlive(pid)) {
    if (DateTime.now().isAfter(end)) return false;
    await Future<void>.delayed(poll);
  }
  return true;
}

/// This machine's cmm release asset, or null when there is none.
String? cmmAsset() => switch (Abi.current()) {
  Abi.macosArm64 => 'cmm-darwin-arm64',
  Abi.macosX64 => 'cmm-darwin-x64',
  Abi.linuxX64 => 'cmm-linux-x64',
  _ => null,
};

class _UpdateException implements Exception {
  final String message;
  const _UpdateException(this.message);
  @override
  String toString() => message;
}

/// The clock automatic updates go by; tests set it.
DateTime Function() clock = DateTime.now;

/// How often amm looks for a release on its own.
const autoUpdateEvery = Duration(days: 1);

/// `cmm update`: replaces this amm (the CLI and the TUI are one program) and
/// any GUI app (in an Applications folder, or the Linux copy behind its menu
/// entry) with the latest release.
///
/// [guiOnly] leaves amm alone (the GUI's backend is updated with the app);
/// [waitPid] first waits for that process (the GUI) to quit; [app] is the
/// one GUI to swap instead of every one found; [relaunch] opens the GUI
/// again: [app] whatever happened, else each one replaced.
Future<int> update(
  Ctx c, {
  bool guiOnly = false,
  int? waitPid,
  bool relaunch = false,
  String? app,
}) async => (await runUpdate(
  c,
  guiOnly: guiOnly,
  waitPid: waitPid,
  relaunch: relaunch,
  app: app,
)).code;

/// The GUI this backend belongs to: on macOS the .app whose Contents/Helpers
/// holds it; on Linux the folder of the shell process [shellPid] runs from,
/// else the backend's own. Null outside a GUI install.
String? runningApp(String? shellPid) {
  final exe = ammExecutable();
  final dirs = Platform.isMacOS
      ? [p.dirname(p.dirname(p.dirname(exe)))]
      : [if (shellPid != null) ?_shellDir(shellPid), p.dirname(exe)];
  return dirs.where(_isGui).firstOrNull;
}

String? _shellDir(String pid) {
  try {
    return p.dirname(File('/proc/$pid/exe').resolveSymbolicLinksSync());
  } catch (_) {
    return null;
  }
}

/// Whether the updater can swap [app]: it works in a folder beside it, so a
/// translocated or read-only copy can't be updated in place.
bool canSwap(String app) {
  try {
    Directory(p.dirname(app)).createTempSync('.amm-update-').deleteSync();
    return true;
  } catch (_) {
    return false;
  }
}

/// The backend's `update` job: copies this binary aside and starts the copy
/// to swap the GUI it runs in once the GUI has quit (it can't replace the
/// app it is running from), then reopen it. Flags [quitAfterJob] so `serve`
/// ends the process, which ends the GUI, right after it has sent `done`.
Future<int> startGuiUpdate(Ctx c, {String? shellPid}) async {
  final app = runningApp(shellPid);
  if (app == null) {
    // Quitting now would leave nothing to reopen.
    c.out.log(
      LogLevel.error,
      "Couldn't find the app to update. Update with `cmm update`.",
    );
    return 1;
  }
  try {
    // A fresh folder: a fixed /tmp path could be another user's file.
    final dir = Directory.systemTemp.createTempSync('final-update-');
    final copy = File(p.join(dir.path, 'final-update-bin'));
    File(ammExecutable()).copySync(copy.path);
    await Process.run('chmod', ['755', copy.path]);
    await spawn(copy.path, [
      'update',
      '--gui-only',
      if (shellPid != null) ...['--wait-pid', shellPid],
      '--app',
      app,
      '--relaunch',
      '-y',
    ]);
  } catch (e) {
    c.out.log(LogLevel.error, "Couldn't start the update: $e");
    return 1;
  }
  quitAfterJob = true;
  return 0;
}

/// [update], also saying whether amm itself was replaced (a running TUI is
/// then the old version). [auto] keeps quiet about what is current and skips
/// an open GUI instead of failing on it.
Future<({int code, bool replacedAmm})> runUpdate(
  Ctx c, {
  GithubRelease? release,
  bool auto = false,
  bool guiOnly = false,
  int? waitPid,
  bool relaunch = false,
  String? app,
}) async {
  // The swap below renames whatever [app] names; only ever the GUI.
  if (app != null && !_isGui(app)) {
    c.out.log(LogLevel.error, 'Not updating $app: it is not the GUI app.');
    return (code: 1, replacedAmm: false);
  }
  // First, so that whatever happens below, the GUI is gone before reopening.
  if (waitPid != null) await waitForPid(waitPid);
  final swapped = <String>[];
  try {
    final GithubRelease r;
    try {
      r = release ?? await GithubRelease.latest();
    } catch (e) {
      c.out.log(LogLevel.error, "Couldn't check for updates: $e");
      return (code: 1, replacedAmm: false);
    }
    final to = r.tag.replaceFirst(RegExp('^v'), '');
    final cli = guiOnly ? null : await _updateCli(c, r, to, auto: auto);
    var ok = cli != false;
    for (final gui in app == null ? guiApps() : [app]) {
      ok &= await _updateGui(
        c,
        r,
        to,
        gui,
        auto: auto,
        swapped: swapped,
        // The GUI that started this ran, so WebKit loads.
        webKitKnown: waitPid != null,
      );
    }
    return (code: ok ? 0 : 1, replacedAmm: cli == true);
  } finally {
    // The GUI that quit for this comes back, swapped or not.
    if (relaunch) {
      // The swapped copy, which may have been renamed; else the --app one.
      for (final gui in swapped.isNotEmpty ? swapped : [?app]) {
        try {
          await (Platform.isMacOS
              ? spawn('open', [gui])
              : spawn(p.join(gui, guiLinuxExe), []));
        } catch (e) {
          c.out.log(LogLevel.error, "Couldn't reopen the GUI: $e");
        }
      }
    }
  }
}

bool _isInstalledAmm(String exe) =>
    const ['cmm', 'final', 'amm'].any(p.basename(exe).startsWith);

/// The newest release when it is newer than amm or a GUI app, else null.
Future<GithubRelease?> availableUpdate() async {
  final r = await GithubRelease.latest();
  final newer =
      isNewerVersion(r.tag, appVersion) ||
      guiApps().any((a) => isNewerVersion(r.tag, _guiVersion(a) ?? '0'));
  return newer ? r : null;
}

/// Before a command: at most once per [autoUpdateEvery], updates amm and the
/// GUI when a newer release is out. True when amm was replaced, so the
/// caller can rerun the command on the new version. Never fails the command:
/// being offline just means trying again next time.
Future<bool> autoUpdate(Ctx c) async {
  final cfg = c.config;
  if (!cfg.autoUpdate ||
      Platform.environment.containsKey('FINAL_NO_AUTO_UPDATE') ||
      Platform.environment.containsKey('AMM_NO_AUTO_UPDATE') ||
      !_isInstalledAmm(ammExecutable())) {
    return false;
  }
  final now = clock(), last = cfg.lastUpdateCheck;
  if (last != null &&
      !now.isBefore(last) &&
      now.difference(last) < autoUpdateEvery) {
    return false;
  }
  cfg.lastUpdateCheck = now;
  try {
    cfg.save();
  } catch (_) {}
  final GithubRelease? r;
  try {
    r = await availableUpdate();
  } catch (_) {
    return false;
  }
  if (r == null) return false;
  c.out.line(
    'Updating to ${r.tag}. (Turn this off with: final auto-update off)',
  );
  return (await runUpdate(c, release: r, auto: true)).replacedAmm;
}

/// Runs the freshly updated amm with [args] in place of this process and
/// returns its exit code. It skips the update check, as this one just ran.
Future<int> relaunch(List<String> args) async {
  final proc = await Process.start(
    ammExecutable(),
    args,
    mode: ProcessStartMode.inheritStdio,
    environment: {'FINAL_NO_AUTO_UPDATE': '1'},
  );
  return proc.exitCode;
}

/// `cmm auto-update [on|off]`: shows or sets [Config.autoUpdate].
Future<int> setAutoUpdate(Ctx c, String? value) async {
  if (value == null) {
    c.out.line('Automatic updates are ${c.config.autoUpdate ? 'on' : 'off'}.');
    return 0;
  }
  final on = switch (value) {
    'on' => true,
    'off' => false,
    _ => null,
  };
  if (on == null) {
    c.out.line('Use: final auto-update on|off');
    return 2;
  }
  c.config
    ..autoUpdate = on
    ..save();
  c.out.log(LogLevel.ok, 'Automatic updates turned $value.');
  return 0;
}

/// Downloads [url] from release [r] and checks it against the SHA-256 GitHub
/// lists for it. A release without one is refused, not trusted.
Future<List<int>> _download(
  Ctx c,
  String what,
  String url,
  GithubRelease r,
) async {
  final want = r.digests[url];
  if (want == null) {
    throw _UpdateException('release ${r.tag} lists no checksum for $what');
  }
  c.out.progress('Downloading $what', null);
  try {
    final uri = Uri.parse(url);
    final resp = await httpClient.get(uri).timeout(const Duration(minutes: 5));
    if (resp.statusCode >= 400) {
      throw HttpException('HTTP ${resp.statusCode}', uri: uri);
    }
    if (sha256Hex(resp.bodyBytes) != want) {
      throw _UpdateException("the $what download doesn't match its checksum");
    }
    return resp.bodyBytes;
  } finally {
    c.out.clearProgress();
  }
}

/// True when amm was replaced, null when there was nothing to do, false on
/// failure.
Future<bool?> _updateCli(
  Ctx c,
  GithubRelease r,
  String to, {
  bool auto = false,
}) async {
  final exe = ammExecutable();
  // Under `dart run` the executable is the Dart VM.
  if (!_isInstalledAmm(exe)) {
    if (!auto) {
      c.out.line('Not running an installed cmm ($exe); skipping it.');
    }
    return null;
  }
  if (!isNewerVersion(r.tag, appVersion)) {
    if (!auto) c.out.line('cmm $appVersion is up to date.');
    return null;
  }
  final asset = cmmAsset();
  final url = r.assets[asset] ?? r.assets[asset?.replaceFirst('cmm-', 'amm-')];
  if (url == null) {
    c.out.log(
      LogLevel.error,
      'Release ${r.tag} has no cmm for this machine.',
    );
    return false;
  }
  // Beside the binary, so the swap is a rename on one disk.
  final tmp = File(p.join(p.dirname(exe), '.amm-update-$pid'));
  try {
    tmp.writeAsBytesSync(await _download(c, 'cmm', url, r));
    await Process.run('chmod', ['755', tmp.path]);
    // A truncated or wrong download must not replace a working cmm.
    if ((await Process.run(tmp.path, ['help'])).exitCode != 0) {
      throw const _UpdateException("the download doesn't run");
    }
    tmp.renameSync(exe);
  } catch (e) {
    c.out.log(LogLevel.error, "Couldn't update cmm: $e");
    return false;
  } finally {
    if (tmp.existsSync()) tmp.deleteSync();
  }
  c.out.log(LogLevel.ok, 'Updated cmm $appVersion → $to (CLI and TUI)');
  return true;
}

String? _plist(String app, String key) {
  final r = Process.runSync('plutil', [
    '-extract',
    key,
    'raw',
    p.join(app, 'Contents', 'Info.plist'),
  ]);
  return r.exitCode == 0 ? (r.stdout as String).trim() : null;
}

/// Whether [path] is the GUI: its bundle id on macOS (so a renamed app
/// counts), its executable on Linux.
bool _isGui(String path) => Platform.isMacOS
    ? _plist(path, 'CFBundleIdentifier') == guiBundleId
    : File(p.join(path, guiLinuxExe)).existsSync();

/// The GUI's version: Info.plist on macOS, Flutter's version.json on Linux.
String? _guiVersion(String app) {
  if (Platform.isMacOS) return _plist(app, 'CFBundleShortVersionString');
  try {
    final f = File(p.join(app, 'data', 'flutter_assets', 'version.json'));
    return (jsonDecode(f.readAsStringSync()) as Map)['version'] as String?;
  } catch (_) {
    return null;
  }
}

/// The folder a Linux menu entry runs the GUI from (its `Path=`), or null.
String? _entryPath(File entry) {
  if (!entry.existsSync()) return null;
  for (final line in entry.readAsLinesSync()) {
    if (line.startsWith('Path=')) return line.substring(5);
  }
  return null;
}

/// The GUI installs: .app bundles on macOS; on Linux, the copy the GUI's menu
/// entry points at (it rewrites the entry on each launch).
List<String> guiApps() => [
  for (final dir in appFolders())
    if (Platform.isMacOS) ...[
      if (Directory(dir).existsSync())
        for (final e in Directory(dir).listSync())
          if (e is Directory && e.path.endsWith('.app') && _isGui(e.path))
            e.path,
    ] else if (_entryPath(File(p.join(dir, '$_linuxAppId.desktop')))
        case final app? when _isGui(app))
      app,
];

Future<bool> _updateGui(
  Ctx c,
  GithubRelease r,
  String to,
  String app, {
  bool auto = false,
  List<String>? swapped,
  bool webKitKnown = false,
}) async {
  final from = _guiVersion(app) ?? '?';
  if (!isNewerVersion(r.tag, from)) {
    if (!auto) c.out.line('GUI $from is up to date ($app).');
    return true;
  }
  final url = r.guiAsset;
  if (url == null) {
    c.out.log(LogLevel.error, 'Release ${r.tag} has no GUI for this system.');
    return false;
  }
  if (Platform.isLinux && !webKitKnown && !webKitPresent()) {
    c.out.log(
      LogLevel.error,
      'Not updating the GUI ($app): Install WebKitGTK 4.1 first '
      '(libwebkit2gtk-4.1).',
    );
    return false;
  }
  final exe = Platform.isMacOS ? '$app/Contents/MacOS/' : '$app/$guiLinuxExe';
  if (Process.runSync('pgrep', ['-f', exe]).exitCode == 0) {
    if (auto) {
      // The GUI offers the update itself on its next launch.
      c.out.line('The GUI is open, so it was left at $from.');
      return true;
    }
    c.out.log(LogLevel.error, 'Quit the GUI first, then rerun ($app).');
    return false;
  }
  // The menu entry can point at a folder the user shares with other files;
  // the swap below replaces the whole folder, so only touch the app's own.
  if (Platform.isLinux) {
    final extra = foreignFiles(app);
    if (extra.isNotEmpty) {
      c.out.log(
        LogLevel.error,
        'Not replacing $app: it also holds ${extra.take(3).join(', ')}. '
        'Unpack the GUI into its own folder, then rerun.',
      );
      return false;
    }
  }
  final dest = guiDestination(app);
  // Beside the app, so the swaps are renames on one disk.
  final work = Directory(p.join(p.dirname(app), '.amm-update-$pid'));
  try {
    work.createSync();
    final archive = File(p.join(work.path, 'gui'))
      ..writeAsBytesSync(await _download(c, 'the GUI', url, r));
    final out = Directory(p.join(work.path, 'new'))..createSync();
    // ditto keeps the bundle's framework symlinks; tar the executable bit.
    final x = Platform.isMacOS
        ? await Process.run('ditto', ['-x', '-k', archive.path, out.path])
        : await Process.run('tar', ['-xzf', archive.path, '-C', out.path]);
    if (x.exitCode != 0) {
      throw _UpdateException('unpack failed: ${(x.stderr as String).trim()}');
    }
    final fresh = out
        .listSync()
        .whereType<Directory>()
        .where((d) => _isGui(d.path))
        .firstOrNull;
    if (fresh == null) {
      throw const _UpdateException('no GUI app in the download');
    }
    final old = p.join(work.path, 'old');
    Directory(app).renameSync(old);
    try {
      fresh.renameSync(dest);
    } catch (_) {
      Directory(old).renameSync(app);
      rethrow;
    }
  } catch (e) {
    c.out.log(LogLevel.error, "Couldn't update the GUI ($app): $e");
    return false;
  } finally {
    if (work.existsSync()) work.deleteSync(recursive: true);
  }
  swapped?.add(dest);
  c.out.log(LogLevel.ok, 'Updated the GUI $from → $to ($dest)');
  return true;
}
