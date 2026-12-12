import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:test/test.dart';

void main() {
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
