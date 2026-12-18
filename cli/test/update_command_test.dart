import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:cmm/src/backend/protocol.dart';
import 'package:cmm/src/backend/queries.dart';
import 'package:cmm/src/config.dart';
import 'package:cmm/src/gui_launch.dart';
import 'package:cmm/src/update_command.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'helpers.dart';

const runs = '#!/bin/sh\nexit 0\n';
const id = 'com.sbrothers.adofaiModInstaller';
final notMac = Platform.isMacOS ? false : 'macOS GUI';
final notLinux = Abi.current() == Abi.linuxX64 ? false : 'Linux x64 GUI';
final noGui = Platform.isMacOS || Abi.current() == Abi.linuxX64
    ? false
    : 'no GUI build for this machine';

// This Mac's app download (GithubRelease.guiAsset).
final macZip = GamePaths.isAppleSilicon() ? 'Installer-macos-apple-silicon.zip' : 'Installer-macos-intel.zip';

void main() {
  moveThenUpdate();
  late TestEnv env;
  late File bin;
  setUp(() {
    env = testEnv();
    bin = File('${env.tmp.path}/bin/amm')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    final exe = ammExecutable, apps = appFolders, webKit = webKitPresent;
    webKitPresent = () => true; // CI machines don't have it
    ammExecutable = () => bin.path;
    appFolders = () => ['${env.tmp.path}/Apps', '${env.tmp.path}/none'];
    addTearDown(() {
      webKitPresent = webKit;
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

  test('update accepts older releases with only amm assets', () async {
    final legacy = cmmAsset()!.replaceFirst('cmm-', 'amm-');
    release('v99.0.0', {legacy: utf8.encode(runs)});
    expect(await update(env.ctx()), 0);
    expect(bin.readAsStringSync(), runs);
  });

  test('update replaces cmm with a newer release', () async {
    release('v99.0.0', {cmmAsset()!: utf8.encode(runs)});
    expect(await update(env.ctx()), 0);
    expect(bin.readAsStringSync(), runs);
    expect(bin.statSync().mode & 0x40, isNot(0), reason: 'owner can run it');
    expect(env.sink.toString(), contains('cmm $appVersion → 99.0.0'));
    expect(leftovers(bin.parent.path), isEmpty);
  });

  test('update leaves a current amm alone', () async {
    release('v$appVersion', {cmmAsset()!: utf8.encode(runs)});
    expect(await update(env.ctx()), 0);
    expect(bin.readAsStringSync(), 'old');
    expect(env.sink.toString(), contains('cmm $appVersion is up to date.'));
  });

  test('update keeps amm when the download does not run', () async {
    release('v99.0.0', {cmmAsset()!: utf8.encode('not a program')});
    expect(await update(env.ctx()), 1);
    expect(bin.readAsStringSync(), 'old');
    expect(env.sink.toString(), contains("✗ Couldn't update cmm"));
    expect(leftovers(bin.parent.path), isEmpty);
  });

  test('update keeps amm when the download fails its checksum', () async {
    release(
      'v99.0.0',
      {cmmAsset()!: utf8.encode(runs)},
      digests: {cmmAsset()!: sha256Hex(utf8.encode('something else'))},
    );
    expect(await update(env.ctx()), 1);
    expect(bin.readAsStringSync(), 'old');
    expect(env.sink.toString(), contains("doesn't match its checksum"));
    expect(leftovers(bin.parent.path), isEmpty);
  });

  test('update refuses a release that lists no checksum', () async {
    release(
      'v99.0.0',
      {cmmAsset()!: utf8.encode(runs)},
      digests: {cmmAsset()!: null},
    );
    expect(await update(env.ctx()), 1);
    expect(bin.readAsStringSync(), 'old');
    expect(env.sink.toString(), contains('lists no checksum for cmm'));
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
        cmmAsset()!: utf8.encode(runs),
        macZip: File(zip).readAsBytesSync(),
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
    release('v99.0.0', {cmmAsset()!: utf8.encode(runs)});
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
      cmmAsset()!: utf8.encode(runs),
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
        cmmAsset()!: utf8.encode(runs),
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
    release('v99.0.0', {cmmAsset()!: utf8.encode(runs)});
    expect(await update(env.ctx()), 0);
    expect(env.sink.toString(), isNot(contains('GUI')));
  }, skip: notLinux);

  test('update keeps the GUI when the download has no app', () async {
    final apps = '${env.tmp.path}/Apps';
    final mine = '$apps/X.app';
    plist(mine, id, '1.0.0');
    release('v99.0.0', {
      cmmAsset()!: utf8.encode(runs),
      macZip: utf8.encode('not a zip'),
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
        cmmAsset()!: utf8.encode(runs),
        macZip: [0],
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
      'cmm-window',
      'cmm',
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
    release('v99.0.0', {cmmAsset()!: utf8.encode(runs)});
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
    release('v99.0.0', {macZip: File(zip).readAsBytesSync()});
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

  /// A GUI install for this platform at [app] reporting [version], with a
  /// [marker] file.
  void gui(String app, String version, String marker) {
    if (Platform.isMacOS) {
      plist(app, id, version);
      File('$app/Contents/MacOS/$marker').createSync(recursive: true);
    } else {
      linuxGui(app, version, marker);
    }
  }

  bool marked(String app, String marker) => File(
    Platform.isMacOS ? '$app/Contents/MacOS/$marker' : '$app/data/$marker',
  ).existsSync();

  final guiName = Platform.isMacOS ? macZip : 'Installer-linux.tar.gz';

  /// This platform's GUI asset: a v99.0.0 GUI holding a `new` marker.
  List<int> guiAsset() {
    final src = '${env.tmp.path}/src';
    final name = Platform.isMacOS ? 'Celestine Client.app' : 'adofai-mod-installer';
    gui('$src/$name', '99.0.0', 'new');
    final out = '${env.tmp.path}/gui.asset';
    Process.runSync(
      Platform.isMacOS ? 'ditto' : 'tar',
      Platform.isMacOS
          ? ['-c', '-k', '--keepParent', '$src/$name', out]
          : ['-czf', out, '-C', src, name],
    );
    return File(out).readAsBytesSync();
  }

  /// What [spawn] was asked to start, one string per call.
  List<String> spawns() {
    final old = spawn;
    addTearDown(() => spawn = old);
    final started = <String>[];
    spawn = (exe, args) async => started.add([exe, ...args].join(' '));
    return started;
  }

  String reopened(String app) =>
      Platform.isMacOS ? 'open $app' : '$app/adofai_mod_installer';

  /// The copy the GUI runs from, outside the places `cmm update` looks.
  String running() =>
      '${env.tmp.path}/run/Celestine Client${Platform.isMacOS ? '.app' : ''}';

  /// The backend inside the GUI at [app].
  String backendIn(String app) =>
      Platform.isMacOS ? '$app/Contents/Helpers/cmm-arm64' : '$app/cmm';

  for (final old in ['adofai_mod_installer.app', 'CelestineClient.app']) {
    test(
      'an app still named $old becomes Celestine Client.app',
      () async {
        final apps = '${env.tmp.path}/Apps';
        final oldName = '$apps/$old';
        gui(oldName, '1.0.0', 'old');
        release('v99.0.0', {guiName: guiAsset()});
        final started = spawns();
        expect(
          await update(env.ctx(), guiOnly: true, relaunch: true, app: oldName),
          0,
        );
        expect(Directory(oldName).existsSync(), isFalse);
        expect(marked('$apps/Celestine Client.app', 'new'), isTrue);
        expect(started, ['open $apps/Celestine Client.app']);
      },
      skip: notMac,
    );
  }

  test(
    'a renamed app keeps its name, and so does an old name beside a Celestine Client.app',
    () async {
      final apps = '${env.tmp.path}/Apps';
      Directory('$apps/Celestine Client.app').createSync(recursive: true);
      for (final old in ['adofai_mod_installer.app', 'CelestineClient.app']) {
        expect(guiDestination('$apps/$old'), '$apps/$old');
      }
      expect(guiDestination('$apps/My GUI.app'), '$apps/My GUI.app');
    },
    skip: notMac,
  );

  test('--app swaps only that copy and reopens it', () async {
    final run = running();
    final other = Platform.isMacOS
        ? '${env.tmp.path}/Apps/Celestine Client.app'
        : '${env.tmp.path}/opt/Celestine Client';
    if (!Platform.isMacOS) menuEntry(other);
    gui(run, '1.0.0', 'old');
    gui(other, '1.0.0', 'old');
    release('v99.0.0', {guiName: guiAsset()});
    final started = spawns();
    expect(await update(env.ctx(), guiOnly: true, relaunch: true, app: run), 0);
    expect(marked(run, 'new'), isTrue);
    expect(marked(run, 'old'), isFalse);
    expect(marked(other, 'old'), isTrue, reason: 'not the running copy');
    expect(started, [reopened(run)]);
  }, skip: noGui);

  test(
    '--relaunch reopens the --app copy even when nothing was swapped',
    () async {
      final run = running();
      gui(run, '1.0.0', 'old');
      final asset = guiAsset();
      final started = spawns();
      final cases = <String, void Function()>{
        'offline': () =>
            httpClient = MockClient((_) async => http.Response('', 500)),
        'current': () => release('v1.0.0', {guiName: asset}),
        'no checksum': () =>
            release('v99.0.0', {guiName: asset}, digests: {guiName: null}),
        'bad download': () =>
            release('v99.0.0', {guiName: utf8.encode('not an archive')}),
      };
      for (final MapEntry(key: why, value: serve) in cases.entries) {
        serve();
        started.clear();
        await update(env.ctx(), guiOnly: true, relaunch: true, app: run);
        expect(started, [reopened(run)], reason: why);
        expect(marked(run, 'old'), isTrue, reason: why);
      }
    },
    skip: noGui,
  );

  test('--app refuses a folder that is not the GUI', () async {
    final docs = Directory('${env.tmp.path}/Documents')..createSync();
    File('${docs.path}/thesis.txt').writeAsStringSync('mine');
    release('v99.0.0', {guiName: guiAsset()});
    final started = spawns();
    expect(
      await update(env.ctx(), guiOnly: true, relaunch: true, app: docs.path),
      1,
    );
    expect(File('${docs.path}/thesis.txt').readAsStringSync(), 'mine');
    expect(started, isEmpty);
  }, skip: noGui);

  test('a GUI-started update skips the WebKit check', () async {
    final run = running();
    gui(run, '1.0.0', 'old');
    release('v99.0.0', {guiName: guiAsset()});
    final webKit = webKitPresent, alive = pidAlive;
    addTearDown(() {
      webKitPresent = webKit;
      pidAlive = alive;
    });
    // The running GUI proved WebKit loads; the check can miss a custom path.
    webKitPresent = () => false;
    pidAlive = (_) => false;
    expect(await update(env.ctx(), guiOnly: true, waitPid: 7, app: run), 0);
    expect(marked(run, 'new'), isTrue);
  }, skip: notLinux);

  test('runningApp is the GUI the backend runs from', () {
    final run = running();
    gui(run, '1.0.0', 'old');
    ammExecutable = () => backendIn(run);
    expect(runningApp(null), run);
    // On Linux this process is not the shell, so its own folder decides.
    expect(runningApp('$pid'), run);
    ammExecutable = () => bin.path;
    expect(runningApp(null), isNull);
  }, skip: noGui);

  test('checkUpdate offers only an update the running app can apply', () async {
    final run = running();
    gui(run, '1.0.0', 'old');
    ammExecutable = () => backendIn(run);
    release('v99.0.0', {});
    Future<Object?> newer() async =>
        ((await queries['checkUpdate']!(env.ctx(), {})) as Map)['newer'];
    expect(await newer(), isTrue);
    // Translocated or read-only: the swap beside the app would fail.
    final parent = File(run).parent.path;
    Process.runSync('chmod', ['555', parent]);
    addTearDown(() => Process.runSync('chmod', ['755', parent]));
    expect(await newer(), isFalse);
    Process.runSync('chmod', ['755', parent]);
    ammExecutable = () => bin.path;
    expect(await newer(), isFalse, reason: 'not run from an app');
  }, skip: noGui);

  test('the update job copies the binary and starts it detached', () async {
    final run = running();
    gui(run, '1.0.0', 'old');
    final exe = File(backendIn(run))
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    ammExecutable = () => exe.path;
    final old = spawn;
    addTearDown(() => spawn = old);
    final started = <List<String>>[];
    spawn = (exe, args) async => started.add([exe, ...args]);
    quitAfterJob = false;
    expect(await startGuiUpdate(env.ctx(), shellPid: '123'), 0);
    expect(quitAfterJob, isTrue);
    quitAfterJob = false;
    final copy = started.single.first;
    addTearDown(() => File(copy).parent.deleteSync(recursive: true));
    expect(File(copy).parent.parent.path, Directory.systemTemp.path);
    expect(copy, endsWith('/cmm-update-bin'));
    expect(File(copy).readAsStringSync(), 'old');
    expect(started.single, [
      copy,
      'update',
      '--gui-only',
      '--wait-pid',
      '123',
      '--app',
      run,
      '--relaunch',
      '-y',
    ]);
    started.clear();
    expect(await startGuiUpdate(env.ctx()), 0);
    quitAfterJob = false;
    addTearDown(
      () => File(started.single.first).parent.deleteSync(recursive: true),
    );
    expect(started.single, isNot(contains('--wait-pid')));
  }, skip: noGui);

  test('the update job refuses outside an app, and does not quit', () async {
    final started = spawns();
    quitAfterJob = false;
    expect(await startGuiUpdate(env.ctx(), shellPid: '123'), 1);
    expect(quitAfterJob, isFalse);
    expect(started, isEmpty);
    expect(env.sink.toString(), contains('cmm update'));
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
      release('v99.0.0', {cmmAsset()!: utf8.encode(runs)});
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
      release('v$appVersion', {cmmAsset()!: utf8.encode(runs)});
      expect(await autoUpdate(env.ctx()), isFalse);
      expect(bin.readAsStringSync(), 'old');
      expect(env.sink.toString(), isEmpty);
    });

    test('is quiet offline and tries again the next day', () async {
      httpClient = MockClient((_) async => http.Response('', 500));
      expect(await autoUpdate(env.ctx()), isFalse);
      expect(env.sink.toString(), isEmpty);
      release('v99.0.0', {cmmAsset()!: utf8.encode(runs)});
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
  test('update right after the move writes cmm, not a new amm', () async {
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
    expect(moveToCmm((_) {}), isTrue);
    final bytes = utf8.encode(runs);
    httpClient = MockClient((req) async {
      if (req.url.host == 'api.github.com') {
        return http.Response(
          jsonEncode({
            'tag_name': 'v99.0.0',
            'assets': [
              {
                'name': cmmAsset(),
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
    expect(File('${env.tmp.path}/bin/cmm').readAsStringSync(), runs);
    expect(File('${env.tmp.path}/bin/amm').existsSync(), isFalse);
  });
}
