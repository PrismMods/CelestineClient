import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:test/test.dart';

void main() {
  // Times and lines from the logs of a Steam that hung (2026-12-12), on an
  // earlier day so that they are past in every time zone.
  group('exiting', () {
    late Directory tmp;
    final started = DateTime(2026, 12, 1, 21, 18, 50);
    DateTime at(int h, int m, int s) => DateTime(2026, 12, 1, h, m, s);
    const start = '[2026-12-01 21:18:50] Console Log Start';
    const asked = '[2026-12-01 21:48:49] ExecuteSteamURL: "steam://open/steam://exit"';
    const on = '[2026-12-01 21:18:53] [Logged On, 4, 7] [U:1:1] RecvMsgClientLogOnResponse()';
    const off = '[2026-12-01 21:48:59] [Logged Off, 0, 0] [U:1:1] Sending SteamServersDisconnected_t';

    void logs(List<String> console, List<String> connection, DateTime last) {
      for (final (name, lines, t) in [
        ('console_log.txt', console, started),
        ('connection_log.txt', connection, started),
        ('cloud_log.txt', ['x'], last),
      ]) {
        File('${tmp.path}/logs/$name')
          ..createSync(recursive: true)
          ..writeAsStringSync('${lines.join('\n')}\n')
          ..setLastModifiedSync(t);
      }
    }

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('amm_steam');
      SteamConfig.overrideRoots([tmp.path]);
      SteamConfig.overrideRunning(true, started: started);
      GameProcess.overrideRunning(false);
      logs([start, asked], [on, off], at(21, 49, 3));
    });
    tearDown(() {
      SteamConfig.overrideRoots(null);
      SteamConfig.overrideRunning(null);
      GameProcess.overrideRunning(null);
      tmp.deleteSync(recursive: true);
    });

    test('normal exit: closing, then nothing once it is gone', () {
      expect(SteamConfig.exiting(now: at(21, 49, 5)), SteamExit.closing);
      SteamConfig.overrideRunning(false);
      expect(SteamConfig.exiting(now: at(21, 59, 0)), isNull);
    });

    test('stuck once no log was written for a minute', () {
      expect(SteamConfig.exiting(now: at(21, 50, 2)), SteamExit.closing);
      expect(SteamConfig.exiting(now: at(21, 50, 3)), SteamExit.stuck);
    });

    test('a slow exit that still writes to a log is not stuck', () {
      logs([start, asked], [on, off], at(21, 58, 30));
      expect(SteamConfig.exiting(now: at(21, 59, 0)), SteamExit.closing);
    });

    test('one that has not logged off yet may be asking or syncing', () {
      logs([start, asked], [on], at(21, 49, 3));
      expect(SteamConfig.exiting(now: at(21, 59, 0)), isNull);
    });

    test('a cancelled exit is not one', () {
      logs([start, asked], [
        on,
        off,
        '[2026-12-01 21:49:30] [Logged On, 4, 7] [U:1:1] RecvMsgClientLogOnResponse()',
      ], at(21, 49, 30));
      expect(SteamConfig.exiting(now: at(21, 59, 0)), isNull);
    });

    test('a log-off from before the request does not count', () {
      logs([start, asked],
          ['[2026-12-01 21:30:00] [Logged Off, 0, 0] [U:1:1] x'], at(21, 49, 3));
      expect(SteamConfig.exiting(now: at(21, 59, 0)), isNull);
    });

    test('restarted since: by its process, or by its log', () {
      SteamConfig.overrideRunning(true, started: at(21, 55, 7));
      expect(SteamConfig.exiting(now: at(21, 59, 0)), isNull);
      SteamConfig.overrideRunning(true, started: started);
      logs([start, asked, '[2026-12-01 21:55:08] Console Log Start'],
          [on, off], at(21, 49, 3));
      expect(SteamConfig.exiting(now: at(21, 59, 0)), isNull);
    });

    test('nothing while the game runs, and no request to quit either', () async {
      GameProcess.overrideRunning(true);
      expect(SteamConfig.exiting(now: at(21, 59, 0)), isNull);
      expect(await SteamConfig.closeSteam(), isFalse);
      expect(SteamConfig.isSteamRunning(), isTrue);
      expect(await SteamConfig.restartStuck(), isFalse);
    });

    test('nobody asked, or no logs to tell from', () {
      logs([start], [on, off], at(21, 49, 3));
      expect(SteamConfig.exiting(now: at(21, 59, 0)), isNull);
      Directory('${tmp.path}/logs').deleteSync(recursive: true);
      expect(SteamConfig.exiting(now: at(21, 59, 0)), isNull);
    });

    test('its own request counts when Steam does not log it', () async {
      logs([start], [on], started);
      SteamConfig.overrideRunning(true, started: started, hangs: true);
      expect(await SteamConfig.closeSteam(), isFalse);
      final now = DateTime.now().add(const Duration(seconds: 2));
      String two(int n) => '$n'.padLeft(2, '0');
      logs([start], [
        on,
        '[${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:'
            '${two(now.minute)}:${two(now.second)}] [Logged Off, 0, 0] [U:1:1] x',
      ], now);
      expect(SteamConfig.exiting(now: now.add(const Duration(minutes: 2))),
          SteamExit.stuck);
    });

    test('restartStuck restarts only a stuck Steam', () async {
      expect(await SteamConfig.restartStuck(), isTrue); // asked long before now
      expect(SteamConfig.exiting(), isNull);
      expect(await SteamConfig.restartStuck(), isFalse);
    });
  });

  test('clientProcess reads Steam itself, not its helpers', () {
    const app = '/Users/x/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents';
    expect(SteamConfig.clientProcess(' 6180    03:17 $app/MacOS/steam_osx'),
        (pid: 6180, age: const Duration(minutes: 3, seconds: 17)));
    expect(SteamConfig.clientProcess('77 2-01:02:03 steam'),
        (pid: 77, age: const Duration(days: 2, hours: 1, minutes: 2, seconds: 3)));
    for (final other in [
      '$app/Frameworks/Steam Helper.app/Contents/MacOS/Steam Helper',
      '$app/MacOS/ipcserver',
      'steamwebhelper',
      'steam <defunct>',
      '/Users/x/Library/Application Support/Steam/steamapps/common/'
          'A Dance of Fire and Ice/ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce',
    ]) {
      expect(SteamConfig.clientProcess(' 1 03:17 $other'), isNull, reason: other);
    }
  });

  test('readLaunchOptions unescapes the value for 977950', () {
    const vdf = r'"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "977950" { "LaunchOptions" "\"/g/setup_helper.sh\" %command%" } } } } } }';
    expect(SteamConfig.readLaunchOptions(vdf), '"/g/setup_helper.sh" %command%');
  });

  test('readLaunchOptions is null without the app block', () {
    const vdf = r'"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "1" { "LaunchOptions" "x" } } } } } }';
    expect(SteamConfig.readLaunchOptions(vdf), isNull);
  });

  // localconfig.vdf also keeps cloud-sync state in a top-level "apps" block,
  // which Steam may write before Software. Launch options live only under
  // Software/Valve/Steam/apps.
  const cloudFirst = '"UserLocalConfigStore" { "apps" { "977950" { "cloud" { "x" "1" } } } '
      '"Software" { "Valve" { "Steam" { "apps" { "977950" { "LastPlayed" "1" } } } } } }';

  test('setLaunchOptions writes under Software/Valve/Steam/apps, not the cloud block', () {
    final tmp = Directory.systemTemp.createTempSync('amm_steam');
    addTearDown(() {
      SteamConfig.overrideRoots(null);
      tmp.deleteSync(recursive: true);
    });
    final cfg = File('${tmp.path}/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync(cloudFirst);
    SteamConfig.overrideRoots([tmp.path]);

    expect(SteamConfig.setLaunchOptions('/g/setup_helper.sh').updated, 1);
    final text = cfg.readAsStringSync();
    expect(SteamConfig.readLaunchOptions(text), '"/g/setup_helper.sh" %command%');
    expect(text.indexOf('LaunchOptions'), greaterThan(text.indexOf('"Software"')));

    expect(SteamConfig.clearLaunchOptions().updated, 1);
    expect(SteamConfig.readLaunchOptions(cfg.readAsStringSync()), '');
  });

  test('setLaunchOptions reports noConfig when no config has the Steam apps block', () {
    final tmp = Directory.systemTemp.createTempSync('amm_steam');
    addTearDown(() {
      SteamConfig.overrideRoots(null);
      tmp.deleteSync(recursive: true);
    });
    File('${tmp.path}/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('"UserLocalConfigStore" { "apps" { } }');
    SteamConfig.overrideRoots([tmp.path]);
    expect(SteamConfig.setLaunchOptions('/g/setup_helper.sh').noConfig, isTrue);
  });

  test('overrideRoots replaces the Steam roots', () {
    final tmp = Directory.systemTemp.createTempSync('amm_steam');
    addTearDown(() {
      SteamConfig.overrideRoots(null);
      tmp.deleteSync(recursive: true);
    });
    final cfg = File('${tmp.path}/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true);
    SteamConfig.overrideRoots([tmp.path]);
    expect(SteamConfig.localConfigPaths(), [cfg.path]);
    SteamConfig.overrideRoots(null);
    expect(SteamConfig.localConfigPaths(), isNot(contains(cfg.path)));
  });

  group('withHelper / withoutHelper', () {
    const h = '/g/setup_helper.sh';
    test('empty options get the helper alone', () {
      expect(SteamConfig.withHelper('', h), '"$h" %command%');
    });
    test('the user\'s options are kept around %command%', () {
      expect(SteamConfig.withHelper('%command% -force-wayland', h),
          '"$h" %command% -force-wayland');
      expect(SteamConfig.withHelper('GAMEMODE=1 %command%', h),
          'GAMEMODE=1 "$h" %command%');
    });
    test('options without %command% go after it', () {
      expect(SteamConfig.withHelper('-force-wayland', h),
          '"$h" %command% -force-wayland');
    });
    test('an old helper is replaced, not doubled', () {
      expect(
          SteamConfig.withHelper('"/old/setup_helper.sh" %command% -x', h),
          '"$h" %command% -x');
    });
    test("CamDisplay's launcher goes in front of the script, once", () {
      const l = '/g g/CamDisplayLaunch';
      expect(SteamConfig.withHelper('', h, launcher: l), '"$l" "$h" %command%');
      expect(SteamConfig.withHelper('A=1 "$l" "/old/setup_helper.sh" %command% -x', h, launcher: l),
          'A=1 "$l" "$h" %command% -x');
      expect(SteamConfig.withHelper('', null, launcher: l), '"$l" %command%');
      expect(SteamConfig.withHelper('"$l" "$h" %command%', h), '"$h" %command%');
      expect(SteamConfig.withoutHelper('"$l" "$h" %command%'), '');
    });
    test('withoutHelper gives back the user\'s options', () {
      expect(SteamConfig.withoutHelper('"$h" %command% -force-wayland'),
          '%command% -force-wayland');
      expect(SteamConfig.withoutHelper('"$h" %command%'), '');
      expect(SteamConfig.withoutHelper('A=1 "$h" %command%'), 'A=1 %command%');
    });
  });

  group("Celestine's scripts", () {
    setUp(() => GamePaths.overrideGamePath('/g g'));
    tearDown(() => GamePaths.overrideGamePath(null));
    test("replace MelonLoader's helper, and the other way round", () {
      final c = SteamConfig.withHelper('A=1 "/g g/setup_helper.sh" %command% -x', '/g g/run.sh');
      expect(c, 'A=1 "/g g/run.sh" %command% -x');
      expect(SteamConfig.withHelper(c, '/g g/setup_helper.sh'),
          'A=1 "/g g/setup_helper.sh" %command% -x');
    });
    test('include the ones its dev tool writes', () {
      expect(SteamConfig.withoutHelper('"/g g/run_dev.sh" %command%'), '');
      expect(SteamConfig.loaderIn('"/g g/run_dev.sh" %command%'), LoaderKind.celestine);
    });
    test("a run.sh outside the game is the user's own", () {
      const own = '"/home/me/run.sh" %command%';
      expect(SteamConfig.withoutHelper(own), own);
      expect(SteamConfig.loaderIn(own), isNull);
    });
  });

  test('set then clear keeps existing launch options', () {
    final tmp = Directory.systemTemp.createTempSync('amm_steam');
    addTearDown(() {
      SteamConfig.overrideRoots(null);
      tmp.deleteSync(recursive: true);
    });
    final cfg = File('${tmp.path}/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('"UserLocalConfigStore" { "Software" { "Valve" { '
          '"Steam" { "apps" { "977950" { "LaunchOptions" "%command% -force-wayland" } } } } } }');
    SteamConfig.overrideRoots([tmp.path]);

    expect(SteamConfig.setLaunchOptions('/g g/setup_helper.sh').updated, 1);
    expect(SteamConfig.readLaunchOptions(cfg.readAsStringSync()),
        '"/g g/setup_helper.sh" %command% -force-wayland');
    expect(SteamConfig.launchOptionsSet(), isTrue);

    expect(SteamConfig.clearLaunchOptions().updated, 1);
    expect(SteamConfig.readLaunchOptions(cfg.readAsStringSync()),
        '%command% -force-wayland');
  });

  test('a Steam root linked to another is searched once', () {
    final tmp = Directory.systemTemp.createTempSync('amm_steam');
    addTearDown(() {
      SteamConfig.overrideRoots(null);
      tmp.deleteSync(recursive: true);
    });
    File('${tmp.path}/real/userdata/1/config/localconfig.vdf')
        .createSync(recursive: true);
    Link('${tmp.path}/link').createSync('${tmp.path}/real');
    SteamConfig.overrideRoots(['${tmp.path}/link', '${tmp.path}/real']);
    expect(SteamConfig.localConfigPaths(), hasLength(1));
  });
}
