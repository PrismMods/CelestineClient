import 'dart:convert';
import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:test/test.dart';

void main() {
  // Tests build the macOS layout unless they say otherwise, on a Linux runner too.
  GamePaths.linuxBuild = false;
  test('macOS launch option restart stays behind the current app and preserves visibility', () {
    expect(SteamConfig.macOpenArgs(hidden: false), ['-g', '-a', 'Steam']);
    expect(SteamConfig.macOpenArgs(hidden: true), ['-g', '-j', '-a', 'Steam', '--args', '-silent']);
  });

  test('a cold download starts hidden, and Play only hides a cold launch', () {
    const args = ['+download_depot', '977950', '977952', '123'];
    expect(SteamConfig.macOpenArgs(hidden: true, args: args),
        ['-g', '-j', '-a', 'Steam', '--args', '-silent', ...args]);
    const url = 'steam://rungameid/977950';
    expect(SteamConfig.macOpenArgs(hidden: false, url: url), ['-g', url]);
    expect(SteamConfig.macOpenArgs(hidden: true, url: url), ['-g', '-j', url]);
  });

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

  group('hub and the branch library', () {
    late String game;
    setUp(() {
      final tmp = Directory.systemTemp.createTempSync('cmm_branch');
      game = '${tmp.path}/A Dance';
      Directory(game).createSync();
      File('${tmp.path}/libcelestine_branch.dylib').writeAsStringSync('shim');
      BranchShim.source = '${tmp.path}/libcelestine_branch.dylib';
      GamePaths.overrideGamePath(game);
      AppManifest.overridePath = (File('${tmp.path}/appmanifest_977950.acf')
            ..writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"2"\n\t"PrivateDepots"\n\t{\n\t\t"branches"\n\t\t{\n'
                '\t\t\t"alpha"\n\t\t\t{\n\t\t\t\t"buildid"\t\t"9"\n\t\t\t}\n\t\t}\n\t}\n}\n'))
          .path;
      addTearDown(() {
        AppManifest.overridePath = null;
        BranchShim.source = null;
        GamePaths.overrideGamePath(null);
        tmp.deleteSync(recursive: true);
      });
    });

    void swapped(String branch) => File('$game/.celestine-version/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'build': '1', 'label': '3.4.0 r150', 'steamBuild': '2', 'files': [], 'had': [], 'branch': branch}));

    // What the hub sets, printed by the shell itself: macOS drops DYLD_* before any system binary that could print them.
    // Builtins only, as NAME="value" for each one that is set: `export -p` prints a different format in each /bin/sh
    // (bash, macOS's sh, dash on Debian and Ubuntu).
    const printSet = r"""for v in CELESTINE_STEAM_BRANCH STEAM_DYLD_INSERT_LIBRARIES DYLD_INSERT_LIBRARIES; do """
        r"""eval "[ -z \"\${$v+x}\" ] || printf '%s=\"%s\"\n' $v \"\$$v\""; done""";
    String exported({String shell = '/bin/sh'}) {
      final text = File(SteamConfig.hubPath).readAsStringSync().replaceFirst(RegExp(r'^exec .*$', multiLine: true), printSet);
      final r = Process.runSync(shell, ['-c', text],
          environment: {'STEAM_DYLD_INSERT_LIBRARIES': '/o.dylib', 'PATH': '/usr/bin:/bin'}, includeParentEnvironment: false);
      return '${r.stdout}';
    }

    String shim() => '$game/${BranchShim.name}';

    test('a downloaded build in place: the game is told its branch, under a loader', () {
      swapped('awc2027');
      SteamConfig.writeHub('$game/run.sh');
      final env = exported();
      expect(env, contains('CELESTINE_STEAM_BRANCH="awc2027"'));
      expect(env, contains('STEAM_DYLD_INSERT_LIBRARIES="${shim()}:/o.dylib"'));
      expect(env, contains('DYLD_INSERT_LIBRARIES="${shim()}:/o.dylib"'));
      expect(File(shim()).readAsStringSync(), 'shim');
    });

    // Debian and Ubuntu run the hub with dash, macOS and Arch with bash.
    test('the hub sets the same under dash as under bash', () {
      swapped('awc2027');
      SteamConfig.writeHub('$game/run.sh');
      expect(exported(shell: '/usr/bin/dash'), exported(shell: '/bin/bash'));
      expect(exported(shell: '/usr/bin/dash'), contains('CELESTINE_STEAM_BRANCH="awc2027"'));
    }, skip: File('/usr/bin/dash').existsSync() ? false : 'no dash here');

    test("once Steam replaces the downloaded build, the hub stops answering for it", () {
      swapped('public');
      SteamConfig.writeHub('$game/run.sh');
      Directory('$game/.celestine-version').deleteSync(recursive: true);
      final env = exported();
      expect(env, isNot(contains('CELESTINE_STEAM_BRANCH')));
      expect(env, isNot(contains(BranchShim.name)));
    });

    test('once Steam updates past the build the swap was made on, the hub stops answering', () {
      swapped('awc2027');
      SteamConfig.writeHub('$game/run.sh');
      expect(exported(), contains('CELESTINE_STEAM_BRANCH="awc2027"'));
      final acf = File(AppManifest.overridePath!);
      acf.writeAsStringSync(acf.readAsStringSync().replaceFirst('"buildid"\t\t"2"', '"buildid"\t\t"9"'));
      expect(exported(), isNot(contains('CELESTINE_STEAM_BRANCH')), reason: "alpha's nested buildid 9 is not Steam's");
    });

    test('on Linux a downloaded build drops -force-wayland: older Unity gets no keyboard there', () {
      GamePaths.linuxBuild = true;
      addTearDown(() => GamePaths.linuxBuild = false);
      String args() {
        final text = File(SteamConfig.hubPath).readAsStringSync().replaceFirst(RegExp(r'^exec ', multiLine: true), r"printf '%s\n' ");
        return '${Process.runSync('/bin/sh', ['-c', text, 'hub', '$game/ADanceOfFireAndIce', '-force-wayland', 'a b']).stdout}';
      }
      SteamConfig.writeHub('$game/run.sh');
      expect(args(), contains('-force-wayland'), reason: "Steam's own build keeps it");
      swapped('public');
      SteamConfig.writeHub('$game/run.sh');
      expect(args(), '$game/run.sh\n$game/ADanceOfFireAndIce\na b\n');
      Directory('$game/.celestine-version').deleteSync(recursive: true);
      expect(args(), contains('-force-wayland'), reason: 'Steam has its build back');
    });

    test('a public build in place reports no branch', () {
      swapped('public');
      SteamConfig.writeHub(null);
      expect(exported(), contains('CELESTINE_STEAM_BRANCH=""'));
    });

    test("Steam's own build: no branch, and with no loader Steam's overlay still loads", () {
      SteamConfig.writeHub(null);
      final env = exported();
      expect(env, isNot(contains('CELESTINE_STEAM_BRANCH')));
      expect(env, contains('DYLD_INSERT_LIBRARIES="/o.dylib"'));
      SteamConfig.writeHub('$game/run.sh');
      expect(File(SteamConfig.hubPath).readAsStringSync(), isNot(contains('DYLD_INSERT_LIBRARIES')),
          reason: "a loader's own script keeps Steam's libraries");
    });

    test('without the library (run from source) the hub only starts the game', () {
      BranchShim.source = '$game/missing.dylib';
      swapped('awc2027');
      SteamConfig.writeHub('$game/run.sh');
      expect(exported(), isNot(contains('CELESTINE_STEAM_BRANCH')));
    });
  });

  test('Steam starts the hub, which runs the loader or the game alone', () {
    final tmp = Directory.systemTemp.createTempSync('amm_hub');
    final game = '${tmp.path}/A Dance';
    Directory(game).createSync();
    addTearDown(() {
      SteamConfig.overrideRoots(null);
      GamePaths.overrideGamePath(null);
      tmp.deleteSync(recursive: true);
    });
    GamePaths.overrideGamePath(game);
    final cfg = File('${tmp.path}/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('"UserLocalConfigStore" { "Software" { "Valve" { '
          '"Steam" { "apps" { "977950" { "LaunchOptions" "\\"$game/run.sh\\" %command% -x" } } } } } }');
    SteamConfig.overrideRoots([tmp.path]);
    String steam() => SteamConfig.readLaunchOptions(cfg.readAsStringSync())!;

    SteamConfig.writeHub('$game/setup_helper.sh', launcher: '$game/CamDisplayLaunch');
    expect(SteamConfig.launchOptionsReady(SteamConfig.hubPath), isFalse);
    expect(SteamConfig.setLaunchOptions(SteamConfig.hubPath).updated, 1);
    final once = steam();
    expect(once, '"$game/.celestine-launch.sh" %command% -x');
    expect(SteamConfig.resolveHub(once), '"$game/CamDisplayLaunch" "$game/setup_helper.sh" %command% -x');
    expect(SteamConfig.launchLoader(), LoaderKind.melonLoader);
    expect(SteamConfig.launchesWith('CamDisplayLaunch'), isTrue);
    expect(SteamConfig.startsHub(), isTrue);

    // Another loader, then none: only the hub changes.
    SteamConfig.writeHub('$game/run.sh');
    expect(SteamConfig.launchOptionsReady(SteamConfig.hubPath), isTrue);
    expect(SteamConfig.launchLoader(), LoaderKind.celestine);
    expect(SteamConfig.launchesWith('CamDisplayLaunch'), isFalse);
    SteamConfig.writeHub(null);
    expect(SteamConfig.launchLoader(), isNull);
    expect(SteamConfig.resolveHub(steam()), '%command% -x');
    expect(steam(), once);
    final run = Process.runSync(SteamConfig.hubPath, ['/bin/echo', 'it ran']);
    expect('${run.stdout}'.trim(), 'it ran');
    if (Platform.isMacOS) {
      // Steam passes the .app; the hub runs the executable its Info.plist names.
      final app = '$game/Game.app';
      File('$app/Contents/Info.plist')
        ..createSync(recursive: true)
        ..writeAsStringSync('<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
            '<key>CFBundleExecutable</key><string>Inner</string></dict></plist>');
      File('$app/Contents/MacOS/Inner')
        ..createSync(recursive: true)
        ..writeAsStringSync(r'#!/bin/sh' '\n' r'echo "game ran $*"' '\n');
      Process.runSync('/bin/chmod', ['755', '$app/Contents/MacOS/Inner']);
      final game2 = Process.runSync(SteamConfig.hubPath, [app, '-x']);
      expect('${game2.stdout}'.trim(), 'game ran -x', reason: '${game2.stderr}');
    }

    expect(SteamConfig.withoutHelper(once), '%command% -x');
    expect(SteamConfig.clearLaunchOptions().updated, 1);
    expect(steam(), '%command% -x');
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
