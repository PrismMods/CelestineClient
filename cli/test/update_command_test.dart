import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:amm/src/backend/protocol.dart';
import 'package:amm/src/config.dart';
import 'package:amm/src/gui_launch.dart';
import 'package:amm/src/update_command.dart';
import 'package:amm_core/amm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'helpers.dart';

const runs = '#!/bin/sh\nexit 0\n';
const id = 'com.sbrothers.adofaiModInstaller';
final notMac = Platform.isMacOS ? false : 'macOS GUI';
final notLinux = Abi.current() == Abi.linuxX64 ? false : 'Linux x64 GUI';

void main() {
  moveThenUpdate();
  late TestEnv env;
  late File bin;
  setUp(() {
    env = testEnv();
    bin = File('${env.tmp.path}/bin/amm')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    final exe = ammExecutable, apps = appFolders;
    ammExecutable = () => bin.path;
    appFolders = () => ['${env.tmp.path}/Apps', '${env.tmp.path}/none'];
    addTearDown(() {
      ammExecutable = exe;
      appFolders = apps;
    });
  });

  /// Serves a release [tag] with [files] as its assets, each listed with its
  /// SHA-256 unless [digests] overrides it (null: none listed).
  void release(
    String tag,
    Map<String, List<int>> files, {
    Map<String, String?> digests = const {},
  }) {
    httpClient = MockClient((req) async {
      if (req.url.host == 'api.github.com') {
        return http.Response(
          jsonEncode({
            'tag_name': tag,
            'assets': [
              for (final MapEntry(key: n, value: bytes) in files.entries)
                {
                  'name': n,
                  'browser_download_url': 'https://dl/$n',
                  if ((digests.containsKey(n) ? digests[n] : sha256Hex(bytes))
                      case final d?)
                    'digest': 'sha256:$d',
                },
            ],
          }),
          200,
        );
      }
      final f = files[req.url.pathSegments.last];
      return f == null ? http.Response('', 404) : http.Response.bytes(f, 200);
    });
  }

  List<String> leftovers(String dir) => [
    for (final e in Directory(dir).listSync())
      if (e.path.contains('.amm-update')) e.path,
  ];

  test('update replaces amm with a newer release', () async {
    release('v99.0.0', {ammAsset()!: utf8.encode(runs)});
    expect(await update(env.ctx()), 0);
    expect(bin.readAsStringSync(), runs);
    expect(bin.statSync().mode & 0x40, isNot(0), reason: 'owner can run it');
    expect(env.sink.toString(), contains('final $appVersion → 99.0.0'));
    expect(leftovers(bin.parent.path), isEmpty);
  });

  test('update leaves a current amm alone', () async {
    release('v$appVersion', {ammAsset()!: utf8.encode(runs)});
    expect(await update(env.ctx()), 0);
    expect(bin.readAsStringSync(), 'old');
    expect(env.sink.toString(), contains('final $appVersion is up to date.'));
  });

  test('update keeps amm when the download does not run', () async {
    release('v99.0.0', {ammAsset()!: utf8.encode('not a program')});
    expect(await update(env.ctx()), 1);
    expect(bin.readAsStringSync(), 'old');
    expect(env.sink.toString(), contains("✗ Couldn't update final"));
    expect(leftovers(bin.parent.path), isEmpty);
  });

  test('update keeps amm when the download fails its checksum', () async {
    release(
      'v99.0.0',
      {ammAsset()!: utf8.encode(runs)},
      digests: {ammAsset()!: sha256Hex(utf8.encode('something else'))},
    );
    expect(await update(env.ctx()), 1);
    expect(bin.readAsStringSync(), 'old');
    expect(env.sink.toString(), contains("doesn't match its checksum"));
    expect(leftovers(bin.parent.path), isEmpty);
  });

  test('update refuses a release that lists no checksum', () async {
    release(
      'v99.0.0',
      {ammAsset()!: utf8.encode(runs)},
      digests: {ammAsset()!: null},
    );
    expect(await update(env.ctx()), 1);
    expect(bin.readAsStringSync(), 'old');
    expect(env.sink.toString(), contains('lists no checksum for final'));
  });

  test('update skips amm when not run from an amm binary', () async {
    ammExecutable = () => '${env.tmp.path}/bin/dart';
    release('v99.0.0', {});
    expect(await update(env.ctx()), 0);
    expect(env.sink.toString(), contains('skipping it'));
  });

  test('update says so when GitHub is unreachable', () async {
    httpClient = MockClient((_) async => http.Response('', 500));
    expect(await update(env.ctx()), 1);
    expect(env.sink.toString(), contains("✗ Couldn't check for updates"));
  });

  void plist(String app, String bundleId, String version) =>
      File('$app/Contents/Info.plist')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '<?xml version="1.0" encoding="UTF-8"?>\n'
          '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
          '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
          '<plist version="1.0"><dict>'
          '<key>CFBundleIdentifier</key><string>$bundleId</string>'
          '<key>CFBundleShortVersionString</key><string>$version</string>'
          '</dict></plist>\n',
        );

  String version(String app) => Process.runSync('plutil', [
    '-extract',
    'CFBundleShortVersionString',
    'raw',
    '$app/Contents/Info.plist',
  ]).stdout.toString().trim();

  test(
    'update swaps a GUI app in place, keeping its name, and skips others',
    () async {
      final apps = '${env.tmp.path}/Apps';
      final mine = '$apps/My GUI.app', other = '$apps/Other.app';
      plist(mine, id, '1.0.0');
      File('$mine/Contents/MacOS/old').createSync(recursive: true);
      plist(other, 'com.other', '1.0.0');
      final src = '${env.tmp.path}/src/adofai_mod_installer.app';
      plist(src, id, '99.0.0');
      File('$src/Contents/MacOS/new').createSync(recursive: true);
      final zip = '${env.tmp.path}/gui.zip';
      Process.runSync('ditto', ['-c', '-k', '--keepParent', src, zip]);
      release('v99.0.0', {
        ammAsset()!: utf8.encode(runs),
        'Installer-macos.zip': File(zip).readAsBytesSync(),
      });

      expect(await update(env.ctx()), 0);
      expect(version(mine), '99.0.0');
      expect(File('$mine/Contents/MacOS/new').existsSync(), isTrue);
      expect(File('$mine/Contents/MacOS/old').existsSync(), isFalse);
      expect(version(other), '1.0.0');
      expect(leftovers(apps), isEmpty);
      expect(env.sink.toString(), contains('GUI 1.0.0 → 99.0.0 ($mine)'));
    },
    skip: notMac,
  );

  test('update leaves a current GUI alone', () async {
    final mine = '${env.tmp.path}/Apps/X.app';
    plist(mine, id, '99.0.0');
    release('v99.0.0', {ammAsset()!: utf8.encode(runs)});
    expect(await update(env.ctx()), 0);
    expect(env.sink.toString(), contains('GUI 99.0.0 is up to date ($mine).'));
  }, skip: notMac);

  /// A Linux GUI folder at [dir] reporting [version], with a [marker] file
  /// in its data folder.
  void linuxGui(String dir, String version, String marker) {
    File('$dir/adofai_mod_installer').createSync(recursive: true);
    File('$dir/data/$marker').createSync(recursive: true);
    File('$dir/data/flutter_assets/version.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'version': version}));
  }

  void menuEntry(String path) =>
      File('${env.tmp.path}/Apps/com.sbrothers.adofai_mod_installer.desktop')
        ..createSync(recursive: true)
        ..writeAsStringSync('[Desktop Entry]\nExec="$path/x"\nPath=$path\n');

  test('update swaps the Linux GUI its menu entry points at', () async {
    final mine = '${env.tmp.path}/opt/My GUI';
    linuxGui(mine, '1.0.0', 'old');
    menuEntry(mine);
    linuxGui('${env.tmp.path}/src/adofai-mod-installer', '99.0.0', 'new');
    final tgz = '${env.tmp.path}/gui.tar.gz';
    final src = '${env.tmp.path}/src';
    Process.runSync('tar', ['-czf', tgz, '-C', src, 'adofai-mod-installer']);
    release('v99.0.0', {
      ammAsset()!: utf8.encode(runs),
      'Installer-linux.tar.gz': File(tgz).readAsBytesSync(),
    });

    expect(await update(env.ctx()), 0);
    expect(File('$mine/data/new').existsSync(), isTrue);
    expect(File('$mine/data/old').existsSync(), isFalse);
    expect(leftovers('${env.tmp.path}/opt'), isEmpty);
    expect(env.sink.toString(), contains('GUI 1.0.0 → 99.0.0 ($mine)'));
  }, skip: notLinux);

  test(
    'update leaves a Linux GUI folder that holds other files alone',
    () async {
      final mine = '${env.tmp.path}/Games';
      linuxGui(mine, '1.0.0', 'old');
      File('$mine/save.dat').writeAsStringSync('mine');
      menuEntry(mine);
      linuxGui('${env.tmp.path}/src/adofai-mod-installer', '99.0.0', 'new');
      final tgz = '${env.tmp.path}/gui.tar.gz';
      Process.runSync('tar', [
        '-czf',
        tgz,
        '-C',
        '${env.tmp.path}/src',
        'adofai-mod-installer',
      ]);
      release('v99.0.0', {
        ammAsset()!: utf8.encode(runs),
        'Installer-linux.tar.gz': File(tgz).readAsBytesSync(),
      });

      expect(await update(env.ctx()), 1);
      expect(File('$mine/save.dat').readAsStringSync(), 'mine');
      expect(File('$mine/data/old').existsSync(), isTrue);
      expect(env.sink.toString(), contains('save.dat'));
    },
    skip: notLinux,
  );

  test('update ignores a Linux menu entry whose folder is gone', () async {
    menuEntry('${env.tmp.path}/gone');
    release('v99.0.0', {ammAsset()!: utf8.encode(runs)});
    expect(await update(env.ctx()), 0);
    expect(env.sink.toString(), isNot(contains('GUI')));
  }, skip: notLinux);

  test('update keeps the GUI when the download has no app', () async {
    final apps = '${env.tmp.path}/Apps';
    final mine = '$apps/X.app';
    plist(mine, id, '1.0.0');
    release('v99.0.0', {
      ammAsset()!: utf8.encode(runs),
      'Installer-macos.zip': utf8.encode('not a zip'),
    });
    expect(await update(env.ctx()), 1);
    expect(version(mine), '1.0.0');
    expect(leftovers(apps), isEmpty);
    expect(env.sink.toString(), contains("✗ Couldn't update the GUI"));
  }, skip: notMac);

  test(
    'update and autoUpdate leave the GUI alone when none is installed',
    () async {
      final fetched = <String>[];
      release('v99.0.0', {
        ammAsset()!: utf8.encode(runs),
        'Installer-macos.zip': [0],
        'Installer-linux.tar.gz': [0],
      });
      final serve = httpClient;
      httpClient = MockClient((req) async {
        fetched.add(req.url.toString());
        return serve.get(req.url);
      });
      expect(await update(env.ctx()), 0);
      bin.writeAsStringSync('old');
      expect(await autoUpdate(env.ctx()), isTrue);
      expect(bin.readAsStringSync(), runs);
      expect(fetched.where((u) => u.contains('Installer')), isEmpty);
      expect(env.sink.toString(), isNot(contains('GUI')));
    },
  );

  test('new layout passes the allow-list', () {
    final dir = Directory('${env.tmp.path}/app')..createSync();
    for (final n in [
      'adofai_mod_installer',
      'final-window',
      'final',
      'icon.png',
    ]) {
      File('${dir.path}/$n').createSync();
    }
    for (final n in ['web', 'data', 'lib']) {
      Directory('${dir.path}/$n').createSync();
    }
    expect(foreignFiles(dir.path), isEmpty);
    File('${dir.path}/save.dat').createSync();
    File('${dir.path}/amm').createSync();
    expect(foreignFiles(dir.path), unorderedEquals(['save.dat', 'amm']));
  });

  test('wait-pid proceeds after the pid exits', () async {
    final old = pidAlive;
    addTearDown(() => pidAlive = old);
    var polls = 0;
    pidAlive = (pid) => pid == 42 && ++polls < 3;
    expect(await waitForPid(42, poll: const Duration(milliseconds: 1)), isTrue);
    expect(polls, 3);
  });

  test('wait-pid gives up after the timeout', () async {
    final old = pidAlive;
    addTearDown(() => pidAlive = old);
    pidAlive = (_) => true;
    expect(
      await waitForPid(
        1,
        timeout: const Duration(milliseconds: 20),
        poll: const Duration(milliseconds: 5),
      ),
      isFalse,
    );
  });

  test('--gui-only leaves amm alone', () async {
    release('v99.0.0', {ammAsset()!: utf8.encode(runs)});
    expect(await update(env.ctx(), guiOnly: true), 0);
    expect(bin.readAsStringSync(), 'old');
  });

  test('--wait-pid waits before swapping', () async {
    final old = pidAlive;
    addTearDown(() => pidAlive = old);
    var asked = 0;
    pidAlive = (_) => ++asked < 2;
    release('v99.0.0', {});
    expect(await update(env.ctx(), guiOnly: true, waitPid: 7), 0);
    expect(asked, 2);
  });

  test('--relaunch opens the swapped GUI app', () async {
    final apps = '${env.tmp.path}/Apps';
    final mine = '$apps/My GUI.app';
    plist(mine, id, '1.0.0');
    final src = '${env.tmp.path}/src/adofai_mod_installer.app';
    plist(src, id, '99.0.0');
    final zip = '${env.tmp.path}/gui.zip';
    Process.runSync('ditto', ['-c', '-k', '--keepParent', src, zip]);
    release('v99.0.0', {'Installer-macos.zip': File(zip).readAsBytesSync()});
    final old = spawn;
    addTearDown(() => spawn = old);
    final started = <List<String>>[];
    spawn = (exe, args) async => started.add([exe, ...args]);
    expect(await update(env.ctx(), guiOnly: true, relaunch: true), 0);
    expect(started, [
      ['open', mine],
    ]);
  }, skip: notMac);

  test('linux swap skipped without webkit', () async {
    final mine = '${env.tmp.path}/opt/GUI';
    linuxGui(mine, '1.0.0', 'old');
    menuEntry(mine);
    release('v99.0.0', {
      'Installer-linux.tar.gz': [0],
    });
    final old = webKitPresent;
    addTearDown(() => webKitPresent = old);
    webKitPresent = () => false;
    expect(await update(env.ctx(), guiOnly: true), 1);
    expect(File('$mine/data/old').existsSync(), isTrue);
    expect(env.sink.toString(), contains('Install WebKitGTK 4.1 first'));
  }, skip: notLinux);

  test('the update job copies the binary and starts it detached', () async {
    final old = spawn;
    addTearDown(() => spawn = old);
    final started = <List<String>>[];
    spawn = (exe, args) async => started.add([exe, ...args]);
    quitAfterJob = false;
    expect(await startGuiUpdate(env.ctx(), shellPid: '123'), 0);
    expect(quitAfterJob, isTrue);
    quitAfterJob = false;
    final copy = '${Directory.systemTemp.path}/final-update-bin';
    addTearDown(() => File(copy).deleteSync());
    expect(File(copy).readAsStringSync(), 'old');
    expect(started.single, [
      copy,
      'update',
      '--gui-only',
      '--wait-pid',
      '123',
      '--relaunch',
      '-y',
    ]);
    started.clear();
    expect(await startGuiUpdate(env.ctx()), 0);
    quitAfterJob = false;
    expect(started.single, isNot(contains('--wait-pid')));
  });

  test('the update job does not quit when the copy fails', () async {
    ammExecutable = () => '${env.tmp.path}/missing';
    quitAfterJob = false;
    expect(await startGuiUpdate(env.ctx()), 1);
    expect(quitAfterJob, isFalse);
  });

  group('autoUpdate', () {
    late DateTime now;
    setUp(() {
      now = DateTime.utc(2026, 11, 4, 12);
      final old = clock;
      clock = () => now;
      addTearDown(() => clock = old);
    });

    test('updates amm once a day and saves when it looked', () async {
      release('v99.0.0', {ammAsset()!: utf8.encode(runs)});
      final ctx = env.ctx();
      expect(await autoUpdate(ctx), isTrue);
      expect(bin.readAsStringSync(), runs);
      expect(env.sink.toString(), contains('Updating to v99.0.0.'));
      expect(Config.load(env: env.configEnv).lastUpdateCheck, now);

      // Within the day it doesn't look again.
      httpClient = MockClient((_) async => throw TestFailure('checked again'));
      now = now.add(const Duration(hours: 23));
      expect(await autoUpdate(env.ctx()), isFalse);
    });

    test('is quiet when everything is current', () async {
      release('v$appVersion', {ammAsset()!: utf8.encode(runs)});
      expect(await autoUpdate(env.ctx()), isFalse);
      expect(bin.readAsStringSync(), 'old');
      expect(env.sink.toString(), isEmpty);
    });

    test('is quiet offline and tries again the next day', () async {
      httpClient = MockClient((_) async => http.Response('', 500));
      expect(await autoUpdate(env.ctx()), isFalse);
      expect(env.sink.toString(), isEmpty);
      release('v99.0.0', {ammAsset()!: utf8.encode(runs)});
      now = now.add(const Duration(days: 1));
      expect(await autoUpdate(env.ctx()), isTrue);
    });

    test('does nothing when turned off', () async {
      httpClient = MockClient((_) async => throw TestFailure('checked'));
      final cfg = Config.load(env: env.configEnv)..autoUpdate = false;
      expect(await autoUpdate(env.ctx(config: cfg)), isFalse);
    });

    test('does nothing outside an installed amm', () async {
      ammExecutable = () => '${env.tmp.path}/bin/dart';
      httpClient = MockClient((_) async => throw TestFailure('checked'));
      expect(await autoUpdate(env.ctx()), isFalse);
    });
  });

  test('auto-update shows and sets the setting', () async {
    expect(await setAutoUpdate(env.ctx(), null), 0);
    expect(env.sink.toString(), contains('Automatic updates are on.'));
    expect(await setAutoUpdate(env.ctx(), 'off'), 0);
    expect(Config.load(env: env.configEnv).autoUpdate, isFalse);
    expect(await setAutoUpdate(env.ctx(), 'maybe'), 2);
  });
}

void moveThenUpdate() {
  test('update right after the move writes final, not a new amm', () async {
    final env = testEnv();
    final amm = File('${env.tmp.path}/bin/amm')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    final exe = ammExecutable, apps = appFolders;
    ammExecutable = () => amm.path;
    appFolders = () => ['${env.tmp.path}/none'];
    addTearDown(() {
      ammExecutable = exe;
      appFolders = apps;
    });
    expect(moveToFinal((_) {}), isTrue);
    final bytes = utf8.encode(runs);
    httpClient = MockClient((req) async {
      if (req.url.host == 'api.github.com') {
        return http.Response(
          jsonEncode({
            'tag_name': 'v99.0.0',
            'assets': [
              {
                'name': ammAsset(),
                'browser_download_url': 'https://dl/x',
                'digest': 'sha256:${sha256Hex(bytes)}',
              },
            ],
          }),
          200,
        );
      }
      return http.Response.bytes(bytes, 200);
    });
    expect(await update(env.ctx()), 0);
    expect(File('${env.tmp.path}/bin/final').readAsStringSync(), runs);
    expect(File('${env.tmp.path}/bin/amm').existsSync(), isFalse);
  });
}
