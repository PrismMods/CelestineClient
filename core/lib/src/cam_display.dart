import 'dart:io';

import 'package:path/path.dart' as p;

import 'game_signing.dart';
import 'mod_store.dart';
import 'platform/game_paths.dart';
import 'platform/steam_config.dart';

/// What CamDisplay, the hand-cam mod, needs on macOS. Its own script adds the
/// camera permission to the game and signs the game again; its launcher has
/// macOS ask the game, not Steam, for the camera. Both files are the mod's.
class CamDisplay {
  static const launcher = 'CamDisplayLaunch';
  static const _script = 'mac-camera-patch.sh';

  /// For tests: where the mod's script keeps the game's original files.
  static String? backupOverride;
  static String get _backup => p.join(
      backupOverride ??
          p.join(Platform.environment['HOME'] ?? '',
              'Library/Application Support/CamDisplay/sig-backup'),
      'Info.plist');

  static String get _app => GamePaths.gameAppPath;
  static String get launcherPath => p.join(GamePaths.gamePath, launcher);

  /// Whether the mod is in use, not turned off.
  static bool get installed => ModStore.scanInstalled().any(
      (m) => p.basenameWithoutExtension(m.path).toLowerCase() == 'camdisplay');

  /// [name] beside the mod, or in the data folder it has under MelonLoader.
  static String? _find(String name) => [
        for (final dir in [GamePaths.ummModsPath, GamePaths.melonModsPath, p.join(GamePaths.gamePath, 'UserData')])
          p.join(dir, 'CamDisplay', name),
      ].where((f) => File(f).existsSync()).firstOrNull;

  static bool get _hasLauncher => File(launcherPath).existsSync();

  /// Whether the launcher belongs in Steam's launch options.
  static bool get wantsLauncher => Platform.isMacOS && _hasLauncher && installed;

  /// Whether the mod can't use the camera yet, and has what it takes to set
  /// that up. An older CamDisplay brings the files only once it has run.
  static bool get needsCamera {
    if (!Platform.isMacOS || !installed) return false;
    final script = _find(_script);
    if (script == null || !(_hasLauncher || _find(launcher) != null)) return false;
    return !_hasLauncher ||
        SteamConfig.launchesWith(launcher) == false ||
        '${_bash([script, 'status', _app]).stdout}'.trim() == 'stock';
  }

  /// Whether macOS refuses to start the game: its Info.plist is not the one it
  /// was signed with. Steam leaves the script's edit in place when an update
  /// or a branch brings back everything else. DLLs patched by a loader are
  /// resources, which macOS doesn't check at launch.
  static bool get signatureBroken {
    if (!Platform.isMacOS || !Directory(_app).existsSync()) return false;
    final r = _run('/usr/bin/codesign', ['--verify', '--ignore-resources', _app]);
    return r.exitCode != 0 &&
        RegExp('invalid (Info.plist|signature)').hasMatch('${r.stderr}');
  }

  static bool get hasBackup => File(_backup).existsSync();

  /// Puts back the Info.plist the script saved. False, with nothing changed,
  /// when the game's signature doesn't match that one either.
  static bool restore() {
    if (!hasBackup) return false;
    final plist = File(p.join(_app, 'Contents', 'Info.plist'));
    final now = plist.readAsBytesSync();
    plist.writeAsBytesSync(File(_backup).readAsBytesSync());
    if (!signatureBroken) return true;
    plist.writeAsBytesSync(now);
    return false;
  }

  /// Installs the launcher and has the mod's script patch the game, which must
  /// not be running. Null when done, else what went wrong.
  static String? enableCamera() {
    final script = _find(_script);
    if (script == null) return '$_script is missing.';
    if (!_hasLauncher) {
      final from = _find(launcher);
      if (from == null) return '$launcher is missing.';
      File(from).copySync(launcherPath);
      // Apple Silicon runs nothing unsigned.
      for (final c in [
        ['/bin/chmod', '755', launcherPath],
        ['/usr/bin/codesign', '--force', '--sign', '-', launcherPath],
      ]) {
        final r = _run(c.first, c.sublist(1));
        if (r.exitCode == 0) continue;
        File(launcherPath).deleteSync(); // Steam must never be sent to it
        return '${r.stderr}'.trim();
      }
    }
    final r = _bash([script, 'apply', _app]);
    return r.exitCode == 0 ? null : '${r.stderr}'.trim();
  }

  /// The camera patch on [app], any game build, unless it has it. Null when done, else what went wrong (the script
  /// refuses a build that is ad hoc or unsigned).
  static String? patch(String app) {
    final script = _find(_script);
    if (script == null) return '$_script is missing.';
    if ('${_bash([script, 'status', app]).stdout}'.trim() != 'stock') return null;
    final r = _bash([script, 'apply', app]);
    return r.exitCode == 0 ? null : '${r.stderr}'.trim();
  }

  // Dart has its children ignore SIGPIPE, which bash can't take back. The script
  // makes a password with `tr </dev/urandom | head`, and that would never end.
  // The script takes only a game signed by 7th Beat; one signed with the certificate it shares with [GameSigning] is
  // as good: what it keeps for undo is then that.
  static ProcessResult _bash(List<String> args) => Process.runSync(
      '/usr/bin/perl', ['-e', r'$SIG{PIPE} = "DEFAULT"; exec @ARGV', '/bin/bash', ...args],
      environment: {'CAMPATCH_STOCK_RE': '^Authority=\\(Developer ID Application\\|${GameSigning.name}\\)'});

  static ProcessResult _run(String exe, List<String> args) => Process.runSync(exe, args);
}
