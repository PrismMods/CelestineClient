import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import '../models.dart';
import '../platform/game_paths.dart';
import '../net.dart';
import 'install_scripts.dart';

/// Downloads a per-OS install script and runs it, streaming its output into the
/// log. Mirrors the macOS app's ScriptRunner: scripts emit `info:`/`ok:`/
/// `error:`/`detail:`/`subtitle:` prefixed lines that we route accordingly.
class ScriptRunner {
  static final _progress =
      RegExp(r'^[#\s]*\d{1,3}(\.\d+)?%[#\s]*$|^#{3,}\s*$');

  static Future<int> run({
    required ScriptCall call,
    required void Function(LogLevel, String) onLog,
    required void Function(String) onSubtitle,
  }) async {
    final isPs = Platform.isWindows;
    final ext = isPs ? 'ps1' : 'sh';
    final tmp = p.join(Directory.systemTemp.path,
        'adofai-script-${DateTime.now().millisecondsSinceEpoch}.$ext');
    // An instance being edited, or a Mac game outside Steam's main library.
    // Linux scripts take the folder as an argument instead.
    final retarget = GamePaths.editor != null ||
        (Platform.isMacOS && !p.equals(GamePaths.gamePath, GamePaths.defaultGamePath));

    try {
      final resp =
          await httpClient.get(Uri.parse(call.url)).timeout(const Duration(seconds: 20));
      if (resp.statusCode >= 400) {
        onLog(LogLevel.error, 'Failed to download script (HTTP ${resp.statusCode}).');
        return -1;
      }
      if (retarget) {
        // The macOS scripts hard-code Steam's main library. Require the
        // known assignment and pass the target as data, never shell source.
        const live = r'$HOME/Library/Application Support/Steam/steamapps/common/A Dance of Fire and Ice';
        const assignment = 'GAME_PATH="$live"';
        final script = utf8.decode(resp.bodyBytes);
        if (!script.split('\n').contains(assignment) || script.split(live).length != 2) {
          onLog(LogLevel.error, GamePaths.editor != null
              ? 'Installer does not support inactive instances.'
              : "Installer does not support a game outside Steam's main library folder.");
          return -1;
        }
        await File(tmp).writeAsString(script.replaceFirst(assignment, r'GAME_PATH="${CELESTINE_PROFILE:?}"'));
      } else {
        await File(tmp).writeAsBytes(resp.bodyBytes);
      }
    } catch (e) {
      onLog(LogLevel.error, 'Failed to download script.');
      onLog(LogLevel.detail, e.toString());
      return -1;
    }

    Process proc;
    try {
      if (isPs) {
        proc = await Process.start('powershell',
            ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', tmp, ...call.args]);
      } else {
        proc = await Process.start('/bin/bash', [tmp, ...call.args],
            environment: retarget ? {'CELESTINE_PROFILE': GamePaths.gamePath} : null);
      }
    } catch (e) {
      onLog(LogLevel.error, 'Failed to start script.');
      onLog(LogLevel.detail, e.toString());
      _tryDelete(tmp);
      return -1;
    }

    void handle(String raw) {
      var line = raw;
      // Collapse carriage-return animations to the final visible segment.
      if (line.contains('\r')) {
        final segs = line.split('\r').where((s) => s.isNotEmpty);
        line = segs.isEmpty ? '' : segs.last;
      }
      line = line.trim();
      if (line.isEmpty) return;
      if (_progress.hasMatch(line)) return; // drop progress meters

      final colon = line.indexOf(':');
      if (colon > 0) {
        final prefix = line.substring(0, colon).toLowerCase();
        final body = line.substring(colon + 1);
        switch (prefix) {
          case 'info':
            onLog(LogLevel.info, body);
            return;
          case 'ok':
            onLog(LogLevel.ok, body);
            return;
          case 'error':
            onLog(LogLevel.error, body);
            return;
          case 'detail':
            onLog(LogLevel.detail, body);
            return;
          case 'subtitle':
            onSubtitle(body);
            return;
          case 'complete':
          case 'failed':
            return;
        }
      }
      onLog(LogLevel.info, line);
    }

    final outDone = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach(handle);
    final errDone = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach(handle);

    final code = await proc.exitCode;
    await Future.wait([outDone, errDone]);
    _tryDelete(tmp);
    return code;
  }

  static void _tryDelete(String path) {
    try {
      File(path).deleteSync();
    } catch (_) {}
  }
}
