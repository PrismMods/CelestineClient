import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'platform/game_paths.dart';

/// Builds before per-device calibration (1.8.0 r51 and older) have one input offset ("offset", in seconds) for every
/// audio device. The client keeps one per device for them: each Play files the offset the last session left under the
/// device that session started with, then puts in the offset of the device in use now.
class LegacyOffset {
  final String game;
  const LegacyOffset(this.game);

  File get _store => File(p.join(game, '.celestine-instances', 'device-offsets.json'));
  File get _save => File(p.join(game, 'User', 'data.sav'));
  String get _app => p.join(game, GamePaths.appUnit);

  /// Writes the offset where the game reads it at startup: Unity's own preferences, not the save. Tests replace it.
  static void Function(String app, double seconds) setPreference = _setPreference;

  /// Whether the build in the game folder has the single offset: from 1.16.0 r88 the game keeps one per device itself.
  bool get applies {
    final dll = File(p.join(GamePaths.managedIn(_app), 'Assembly-CSharp.dll'));
    return dll.existsSync() && !latin1.decode(dll.readAsBytesSync()).contains('get_calibration_i');
  }

  /// Before a launch, with the output device in use now (null when unknown). Never stops a launch.
  // ponytail: a session started from Steam rather than Play is filed under the device of the last Play.
  void beforeLaunch(String? device) {
    try {
      final state = _store.existsSync() ? jsonDecode(_store.readAsStringSync()) as Map : const {};
      final offsets = Map<String, Object?>.of((state['offsets'] as Map?)?.cast<String, Object?>() ?? {});
      final text = _save.readAsStringSync();
      final now = (jsonDecode(text) as Map)['offset'];
      if (state['device'] case final String last when now is num) offsets[last] = now;
      // A device with none yet keeps the save's: 1.8.0 saves a calibration there but reads Unity's preferences.
      final want = (device == null ? null : offsets[device]) ?? now;
      if (want is num) {
        final seconds = want.toDouble();
        final pattern = RegExp(r'("offset"\s*:\s*)-?[0-9.]+(?:[eE][-+]?[0-9]+)?');
        if (want != now && pattern.allMatches(text).length == 1) {
          final bytes = _save.readAsBytesSync();
          final tmp = File('${_store.path}.tmp')
            ..parent.createSync(recursive: true)
            ..writeAsBytesSync([
              if (bytes.first == 0xef) ...[0xef, 0xbb, 0xbf],
              ...utf8.encode(text.replaceFirstMapped(pattern, (m) => '${m[1]}$seconds')),
            ], flush: true);
          tmp.renameSync(_save.path);
        }
        setPreference(_app, seconds);
      }
      (_store..parent.createSync(recursive: true)).writeAsStringSync(jsonEncode({'device': device, 'offsets': offsets}));
    } on Exception {
      // A launch goes on with the offset the game has.
    } on TypeError {
      // A save or store this does not understand.
    }
  }

  static void _setPreference(String app, double seconds) {
    if (Platform.isMacOS) {
      final id = Process.runSync('/usr/bin/defaults', ['read', p.join(app, 'Contents', 'Info'), 'CFBundleIdentifier']);
      if (id.exitCode != 0) return;
      Process.runSync('/usr/bin/defaults', ['write', (id.stdout as String).trim(), 'offset', '-float', '$seconds']);
      return;
    }
    // Linux: ~/.config/unity3d/<company>/<product>/prefs, the names in the data folder's app.info.
    final info = File(p.join(app, 'app.info'));
    final home = Platform.environment['HOME'];
    if (!info.existsSync() || home == null) return;
    final names = info.readAsLinesSync();
    if (names.length < 2) return;
    final prefs = File(p.join(home, '.config', 'unity3d', names[0], names[1], 'prefs'));
    final pref = '<pref name="offset" type="float">$seconds</pref>';
    final xml = prefs.existsSync()
        ? prefs.readAsStringSync()
        : '<unity_prefs version_major="1" version_minor="1">\n</unity_prefs>\n';
    final old = RegExp(r'<pref name="offset" type="float">[^<]*</pref>');
    (prefs..parent.createSync(recursive: true)).writeAsStringSync(old.hasMatch(xml)
        ? xml.replaceFirst(old, pref)
        : xml.replaceFirst('</unity_prefs>', '\t$pref\n</unity_prefs>'));
  }

  /// The system's default audio output, named as the game names it on macOS. Null when it cannot tell.
  static Future<String?> outputDevice() async {
    try {
      if (Platform.isMacOS) {
        final r = await Process.run('/usr/sbin/system_profiler', ['SPAudioDataType', '-json']);
        for (final group in (jsonDecode(r.stdout as String) as Map)['SPAudioDataType'] as List) {
          for (final d in (group as Map)['_items'] as List? ?? const []) {
            if ((d as Map)['coreaudio_default_audio_output_device'] != 'spaudio_yes') continue;
            // A built-in device that switches between speakers and headphones names the one in use here.
            final source = d['coreaudio_output_source'];
            return source is String && !source.startsWith('spaudio') ? source : d['_name'] as String?;
          }
        }
      } else if (Platform.isLinux) {
        final r = await Process.run('pactl', ['info'], environment: {'LC_ALL': 'C'});
        return RegExp(r'^Default Sink: (.+)$', multiLine: true).firstMatch(r.stdout as String)?[1];
      }
    } on Exception {
      // No system_profiler or pactl, or output it cannot read.
    } on TypeError {
      // Output in another shape.
    }
    return null;
  }
}
