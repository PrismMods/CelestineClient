import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'journal.dart';
import 'load_report.dart';
import 'mod_store.dart';
import 'net.dart';
import 'pending.dart';
import 'platform/steam_config.dart';
import 'game_state.dart';
import 'record.dart';
import 'version.dart';

enum ReportFailure { notSetUp, offline, tooLarge, rateLimited, server }

class ReportException implements Exception {
  final ReportFailure failure;
  const ReportException(this.failure);

  @override
  String toString() => 'ReportException(${failure.name})';
}

/// What a player sends the owner: environment facts and logs, redacted.
class Report {
  static const maxBytes = 5 * 1024 * 1024;
  static const playerLogLines = 2000;

  final Map<String, Object?> meta;
  final Map<String, String> logs;

  Report(this.meta, this.logs);

  // Letters, digits and `_` on either side mean "part of a longer word". Dart's
  // \b is ASCII-only, so a Korean name needs explicit lookarounds.
  static const _word = r'[\p{L}\p{N}_]';

  static String redact(String s, {required String home, required String user}) {
    var r = s;
    final h = home.replaceFirst(RegExp(r'/+$'), '');
    if (h.isNotEmpty) {
      r = r.replaceAll(
        RegExp(
          '${RegExp.escape(h)}(?!$_word)',
          unicode: true,
          caseSensitive: false,
        ),
        '~',
      );
    }
    r = r.replaceAll(RegExp(r'userdata/\d+'), 'userdata/<steamid>');
    // A SteamID64: 17 digits starting 7656119, not inside a longer number.
    r = r.replaceAll(RegExp(r'(?<!\d)7656119\d{10}(?!\d)'), '<steamid>');
    if (user.isNotEmpty) {
      r = r.replaceAll(
        RegExp(
          '(?<!$_word)${RegExp.escape(user)}(?!$_word)',
          unicode: true,
          caseSensitive: false,
        ),
        '<user>',
      );
    }
    return r;
  }

  static Object? _redactAll(Object? v, String Function(String) f) =>
      switch (v) {
        final String s => f(s),
        final Map m => {
          for (final e in m.entries) e.key: _redactAll(e.value, f),
        },
        final List l => [for (final e in l) _redactAll(e, f)],
        _ => v,
      };

  static String? _tail(File f, int lines) {
    if (!f.existsSync()) return null;
    final all = const LineSplitter().convert(
      utf8.decode(f.readAsBytesSync(), allowMalformed: true),
    );
    return all.skip(all.length > lines ? all.length - lines : 0).join('\n');
  }

  /// [env] stands in for the process environment (HOME, USER); tests inject it.
  static Future<Report> collect({
    required GameFacts facts,
    String note = '',
    String discord = '',
    Map<String, String>? env,
  }) async {
    env ??= Platform.environment;
    final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
    final user = env['USER'] ?? env['USERNAME'] ?? p.basename(home);
    String red(String s) => redact(s, home: home, user: user);

    final root = facts.gamePath;
    final found = facts.found;
    final record = found ? AmmRecord.load(root) : AmmRecord();
    final archived = found ? ModStore.scanArchived() : [];
    final mods = [
      for (final e in record.mods.entries)
        {
          'slug': e.key,
          'version': e.value.version,
          'sha256': e.value.sha256,
          'source': e.value.source,
          'enabled': true,
        },
      for (final a in archived)
        {
          'slug': a.slug ?? a.name,
          'version': a.record?.version,
          'sha256': a.record?.sha256,
          'source': a.record?.source,
          'enabled': false,
        },
      if (found)
        for (final m in ModStore.scanInstalled())
          if (!record.mods.values.any(
            (r) => r.owns(p.relative(m.path, from: root).replaceAll(r'\', '/')),
          ))
            {'name': m.name, 'enabled': true, 'recorded': false},
    ];

    String? launch;
    for (final path in SteamConfig.localConfigPaths()) {
      try {
        launch = SteamConfig.readLaunchOptions(File(path).readAsStringSync());
        if (launch != null) break;
      } catch (_) {}
    }

    final meta = <String, Object?>{
      'final': appVersion,
      'gui': appVersion,
      'os': facts.os,
      'osVersion': Platform.operatingSystemVersion,
      'arch': Abi.current().toString(),
      'game': {'version': facts.version, 'path': root, 'found': found},
      'loader': facts.loader.name,
      'launchOptions': launch,
      'mods': mods,
      'pending': found
          ? [
              for (final o in PendingQueue.load(root))
                {'command': o.command, 'args': o.args},
            ]
          : [],
      'history': found
          ? [
              for (final t in Journal.list(root).take(10))
                {
                  'description': t.description,
                  'created': t.created.toIso8601String(),
                  'status': t.status.name,
                },
            ]
          : [],
      'note': note,
      'discord': discord,
    };

    final logs = <String, String>{};
    final playerLog = switch (facts.os) {
      'macos' => p.join(
        home,
        'Library',
        'Logs',
        '7th Beat Games',
        'A Dance of Fire and Ice',
        'Player.log',
      ),
      _ => p.join(
        home,
        '.config',
        'unity3d',
        '7th Beat Games',
        'A Dance of Fire and Ice',
        'Player.log',
      ),
    };
    if (_tail(File(playerLog), playerLogLines) case final t?) {
      logs['Player.log'] = t;
    }
    if (found) {
      for (final path
          in [
            if (facts.loader == LoaderKind.celestine)
              p.join(root, 'celestine', 'Logs', 'latest.log'),
            ...LoadReport.pathsOverride ?? LoadReport.candidates(root),
          ]) {
        if (p.basename(path) == 'Player.log') continue;
        if (_tail(File(path), 1 << 30) case final t?) {
          logs['loader.log'] = t;
          break;
        }
      }
    }

    return Report(Map<String, Object?>.from(_redactAll(meta, red) as Map), {
      for (final e in logs.entries) e.key: red(e.value),
    });
  }

  /// Gzipped JSON `{meta, logs}`; over [maxBytes] it throws, unless
  /// [capped] is false (a saved file has no cap to fit).
  List<int> pack({bool capped = true}) {
    final out = GZipEncoder().encode(
      utf8.encode(jsonEncode({'meta': meta, 'logs': logs})),
    );
    if (capped && out.length > maxBytes) {
      throw const ReportException(ReportFailure.tooLarge);
    }
    return out;
  }

  /// POSTs [r] and returns the report ID.
  static Future<String> send(
    Report r, {
    http.Client? client,
    String endpoint = reportEndpoint,
  }) async {
    if (endpoint.isEmpty) {
      throw const ReportException(ReportFailure.notSetUp);
    }
    final body = r.pack();
    final http.Response res;
    try {
      res = await (client ?? httpClient)
          .post(
            Uri.parse(endpoint),
            headers: {'content-type': 'application/gzip'},
            body: body,
          )
          .timeout(const Duration(seconds: 30));
    } on FormatException {
      // A malformed endpoint is as good as none.
      throw const ReportException(ReportFailure.notSetUp);
    } on IOException {
      // Socket, TLS and certificate errors; their text may name the host.
      throw const ReportException(ReportFailure.offline);
    } on http.ClientException {
      throw const ReportException(ReportFailure.offline);
    } on TimeoutException {
      throw const ReportException(ReportFailure.offline);
    }
    if (res.statusCode == 429) {
      throw const ReportException(ReportFailure.rateLimited);
    }
    if (res.statusCode == 413) {
      throw const ReportException(ReportFailure.tooLarge);
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw const ReportException(ReportFailure.server);
    }
    try {
      final id = (jsonDecode(res.body) as Map)['id'];
      if (id is String && id.isNotEmpty) return id;
    } catch (_) {}
    throw const ReportException(ReportFailure.server);
  }
}
