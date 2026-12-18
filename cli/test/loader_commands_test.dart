import 'dart:convert';
import 'dart:io';

import 'package:cmm/src/doctor.dart';
import 'package:cmm/src/loader_commands.dart';
import 'package:cmm/src/msg.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'helpers.dart';

ScriptCall inst(Method m) => InstallScripts.install(m, os: 'macos')!;
ScriptCall uninst(Method m) => InstallScripts.uninstall(m, os: 'macos')!;

void main() {
  late TestEnv env;
  setUp(() => env = testEnv());

  AmmRecord record() => AmmRecord.load(env.game.path);

  test('install with loader present prints status and runs nothing', () async {
    final f = env.facts(loader: LoaderKind.melonLoader);
    expect(await install(env.ctx(facts: f)), 0);
    expect(env.calls, isEmpty);
    expect(env.httpCalls, 0);
    final s = env.sink.toString();
    expect(s, contains('Loader:         MelonLoader (ml)'));
    expect(s, contains('Version:        3.4.0'));
    expect(s, contains('Launch options: Steam config not found'));
    expect(s, contains('arm64 slice:    present'));
    expect(s, isNot(contains('cmm reinstall')));
  });

  test('status shows the loader and mod counts and changes nothing', () async {
    final game = env.game.path;
    File('$game/Mods/Alpha/Info.json').createSync(recursive: true);
    File('$game/UMMMods/Beta.dll')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('x');
    File('$game/.adofai-archive/k/_archive.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({'name': 'K', 'origin': '/o', 'payload': 'p'}),
      );
    final f = env.facts(loader: LoaderKind.melonLoader);
    expect(await status(env.ctx(facts: f)), 0);
    expect(env.calls, isEmpty);
    expect(env.httpCalls, 0);
    final s = env.sink.toString();
    expect(s, contains('Game:           $game'));
    expect(s, contains('Loader:         MelonLoader (ml)'));
    expect(s, contains('Mods:           2 installed, 1 archived'));
  });

  test("status shows the installed loader's version and copy", () async {
    File('${env.game.path}/MelonLoader/net35/MelonLoader.dll')
      ..createSync(recursive: true)
      ..writeAsBytesSync([for (final c in 'FileVersion\x00\x000.7.3.0\x00'.codeUnits) ...[c, 0]]);
    File('${env.game.path}/MelonLoader/MelonLoader.version').writeAsStringSync('0.7.3\n');
    final f = env.facts(loader: LoaderKind.melonLoader);
    expect(await status(env.ctx(facts: f)), 0);
    final s = env.sink.toString();
    expect(s, contains('Loader:         MelonLoader 0.7.3 (ml)\n'));
    expect(s, contains('Copy:           modified by koren\n'));
  });

  test('status without a loader says none', () async {
    expect(await status(env.ctx()), 0);
    final s = env.sink.toString();
    expect(s, matches(RegExp(r'Loader: +none\n')));
    expect(s, matches(RegExp(r'Mods: +0 installed\n')));
  });

  test('status without a game exits 1', () async {
    final f = env.facts(found: false, gamePath: '/nope');
    expect(await status(env.ctx(facts: f)), 1);
    expect(
      env.sink.toString(),
      contains('ADOFAI not found (looked in /nope).'),
    );
  });

  test('install --native with a different loader suggests reinstall', () async {
    final f = env.facts(loader: LoaderKind.melonLoader);
    expect(await install(env.ctx(facts: f), method: Method.native), 0);
    expect(
      env.sink.toString(),
      contains('To switch, run: cmm reinstall --native'),
    );
  });

  test('install without a game exits 1', () async {
    final f = env.facts(found: false, gamePath: '/nope');
    expect(await install(env.ctx(facts: f)), 1);
    expect(
      env.sink.toString(),
      contains('ADOFAI not found (looked in /nope).'),
    );
  });

  test('install --rosetta on v3 needs confirmation', () async {
    expect(await install(env.ctx(yes: false), method: Method.rosetta), 1);
    expect(env.calls, isEmpty);
  });

  test('install uses saved default', () async {
    final c = env.ctx();
    c.config.defaultMethod = Method.native;
    expect(await install(c), 0);
    expect(env.calls, [inst(Method.native)]);
    expect(record().method, Method.native);
    expect(env.sink.toString(), contains(Msg.modsCanCrash.template));
  });

  test('install ml offers to move UMM mods and updates record paths', () async {
    File('${env.game.path}/Mods/A/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'DisplayName': 'A'}));
    (AmmRecord()
          ..mods['a'] = const RecordEntry(
            source: 'mods.json',
            version: '1',
            paths: ['Mods/A'],
          ))
        .save(env.game.path);
    expect(await install(env.ctx(), method: Method.ml), 0);
    expect(env.calls, [inst(Method.ml)]);
    expect(File('${env.game.path}/UMMMods/A/Info.json').existsSync(), isTrue);
    expect(Directory('${env.game.path}/Mods/A').existsSync(), isFalse);
    expect(record().mods['a']!.paths, ['UMMMods/A']);
    expect(record().method, Method.ml);
    expect(
      env.sink.toString(),
      contains('"${env.game.path}/setup_helper.sh" %command%'),
    );
  });

  test(
    'install umm moves UMMMods back to Mods and rewrites record paths',
    () async {
      File('${env.game.path}/UMMMods/A/Info.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      File('${env.game.path}/Mods/X.dll')
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      (AmmRecord()
            ..mods['a'] = const RecordEntry(
              source: 'mods.json',
              paths: ['UMMMods/A'],
            ))
          .save(env.game.path);
      expect(await install(env.ctx(), method: Method.native), 0);
      expect(env.calls, [inst(Method.native)]);
      expect(Directory('${env.game.path}/Mods/A').existsSync(), isTrue);
      expect(Directory('${env.game.path}/UMMMods/A').existsSync(), isFalse);
      expect(record().mods['a']!.paths, ['Mods/A']);
      expect(
        env.sink.toString(),
        contains("MelonLoader mods in Mods/ won't load under Unity Mod Manager: "),
      );
    },
  );

  test('reinstall --dry-run shows the plan and changes nothing', () async {
    final g = env.game.path;
    File('$g/Mods/A/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    File('$g/Mods/B/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    Directory('$g/UMMMods/B').createSync(recursive: true);
    File('$g/Mods/.DS_Store').createSync();
    File('$g/Mods/M.dll').createSync();
    final f = env.facts(loader: LoaderKind.umm);
    expect(
      await reinstall(env.ctx(facts: f), method: Method.ml, dryRun: true),
      0,
    );
    expect(env.calls, isEmpty);
    final s = env.sink.toString();
    expect(s, contains('1. Uninstall Unity Mod Manager (native)'));
    expect(s, contains('2. Install MelonLoader (ml)'));
    expect(s, contains('"$g/setup_helper.sh" %command%'));
    expect(s, contains('4. Move UMM mods from Mods/ to UMMMods/: A'));
    expect(s, contains('5. Keep MelonLoader mods in Mods/: M.dll'));
    expect(s, contains('Left in Mods/, since UMMMods/ has them too: B'));
    expect(s, contains('Nothing changed (--dry-run).'));
    expect(Directory('$g/Mods/A').existsSync(), isTrue);
  });

  test('switching to UMM leaves junk and clashing folders alone', () async {
    final g = env.game.path;
    File('$g/UMMMods/A/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    File('$g/UMMMods/B/new.txt').createSync(recursive: true);
    File('$g/UMMMods/B/Info.json').writeAsStringSync('{}');
    File('$g/Mods/B/mine.txt').createSync(recursive: true);
    Directory('$g/UMMMods/__MACOSX').createSync();
    Directory('$g/UMMMods/.hidden').createSync();
    expect(await install(env.ctx(), method: Method.native), 0);
    expect(Directory('$g/Mods/A').existsSync(), isTrue);
    expect(File('$g/Mods/B/mine.txt').existsSync(), isTrue);
    expect(File('$g/UMMMods/B/new.txt').existsSync(), isTrue);
    expect(Directory('$g/Mods/__MACOSX').existsSync(), isFalse);
    expect(Directory('$g/Mods/.hidden').existsSync(), isFalse);
    expect(
      env.sink.toString(),
      contains('Left UMMMods/B where it is: Mods/ has one too.'),
    );
  });

  test('failed lists log problems and status counts them', () async {
    final log = File('${env.tmp.path}/Player.log')
      ..writeAsStringSync(
        '[Manager] Initialize.\n'
        "[Bad] [Error] Required mod 'Lib' missing.\n"
        '[Manager] FINISH. SUCCESSFUL LOADED 1/2 MODS.\n',
      );
    LoadReport.pathsOverride = [log.path];
    final f = env.facts(loader: LoaderKind.umm);
    expect(await failed(env.ctx(facts: f)), 0);
    final s = env.sink.toString();
    expect(s, contains('From Player.log:'));
    expect(s, contains("Bad: Required mod 'Lib' missing."));
    expect(s, contains('UMM loaded 1 of 2 mod(s).'));
    env.sink.clear();
    expect(await status(env.ctx(facts: f)), 0);
    expect(
      env.sink.toString(),
      contains('1 in the last launch (cmm failed)'),
    );
  });

  test('failed without logs says so', () async {
    expect(await failed(env.ctx()), 0);
    expect(env.sink.toString(), contains('No loader logs found.'));
  });

  test('install says what it will change', () async {
    expect(await install(env.ctx(), method: Method.ml), 0);
    expect(
      env.sink.toString(),
      contains('Installing MelonLoader (ml) into ${env.game.path}…'),
    );
  });

  test('install ml sets Steam launch options when a config exists', () async {
    File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '"UserLocalConfigStore" { "Software" { "Valve" '
        '{ "Steam" { "apps" { "977950" { } } } } } }',
      );
    expect(await install(env.ctx(), method: Method.ml), 0);
    expect(env.sink.toString(), contains('The Steam launch options were set.'));
    expect(SteamConfig.launchLoader(), LoaderKind.melonLoader);
  });

  test(
    'install ml closes a running Steam around the edit and reopens it',
    () async {
      File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '"UserLocalConfigStore" { "Software" { "Valve" '
          '{ "Steam" { "apps" { "977950" { } } } } } }',
        );
      SteamConfig.overrideRunning(true);
      expect(await install(env.ctx(), method: Method.ml), 0);
      expect(env.sink.toString(), contains('Reopened Steam.'));
      expect(SteamConfig.isSteamRunning(), isTrue);
      expect(SteamConfig.launchLoader(), LoaderKind.melonLoader);
    },
  );

  test('loader changes wait for the game to close, and so does Steam', () async {
    SteamConfig.overrideRunning(true);
    GameProcess.overrideRunning(true);
    final ml = env.facts(loader: LoaderKind.melonLoader);
    expect(await install(env.ctx(), method: Method.ml), 1);
    expect(await reinstall(env.ctx(facts: ml)), 1);
    expect(await reinstall(env.ctx(facts: ml), method: Method.native), 1);
    expect(await uninstall(env.ctx(facts: ml)), 1);
    expect(env.calls, isEmpty);
    File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
        .createSync(recursive: true);
    await applyLaunchOptions(env.ctx(), ml, Method.ml);
    expect(env.sink.toString(), contains('Close ADOFAI before continuing.'));
    expect(env.sink.toString(), isNot(contains('Closing Steam')));
    expect(SteamConfig.isSteamRunning(), isTrue);
  });

  test('install ml leaves the config alone when Steam may not close', () async {
    final cfg = File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '"UserLocalConfigStore" { "Software" { "Valve" '
        '{ "Steam" { "apps" { "977950" { } } } } } }',
      );
    SteamConfig.overrideRunning(true);
    expect(await install(env.ctx(yes: false), method: Method.ml), 0);
    expect(env.sink.toString(), contains('Set them manually'));
    expect(cfg.readAsStringSync(), isNot(contains(SteamConfig.hubName)));
  });

  test('failed script exits 1 and records nothing', () async {
    env.scriptExit = 1;
    expect(await install(env.ctx(), method: Method.ml), 1);
    expect(env.sink.toString(), contains('Install failed.'));
    expect(env.sink.toString(), isNot(contains(Msg.modsCanCrash.template)));
    expect(File('${env.game.path}/.amm/installed.json').existsSync(), isFalse);
  });

  test('reinstall switching umm to ml runs uninstall then install', () async {
    final f = env.facts(loader: LoaderKind.umm);
    expect(await reinstall(env.ctx(facts: f), method: Method.ml), 0);
    expect(env.calls, [uninst(Method.native), inst(Method.ml)]);
    expect(record().method, Method.ml);
  });

  test('reinstall same method replaces it in place, so a failure leaves a loader', () async {
    final f = env.facts(loader: LoaderKind.melonLoader);
    expect(await reinstall(env.ctx(facts: f)), 0);
    expect(env.calls, [inst(Method.ml)]);
    expect(env.sink.toString(), isNot(contains('Uninstall MelonLoader')));
    env.calls.clear();
    expect(await reinstall(env.ctx(facts: env.facts(loader: LoaderKind.umm))), 0);
    expect(env.calls, [inst(Method.native)]);
  });

  test('reinstall of the classic UMM patch goes out first and keeps which mods are on', () async {
    final f = env.facts(loader: LoaderKind.umm, version: '2.9.8', major: 2, hasArm64Slice: false);
    final on = File('${GamePaths.dataDir}/Managed/UnityModManager/Params.xml')
      ..createSync(recursive: true)
      ..writeAsStringSync('on');
    // As the uninstall script does.
    env.onScript = () {
      if (on.parent.existsSync()) on.parent.deleteSync(recursive: true);
    };
    expect(await reinstall(env.ctx(facts: f)), 0);
    expect(env.calls, [uninst(Method.rosetta), inst(Method.rosetta)]);
    expect(on.readAsStringSync(), 'on');
  });

  test('a reinstall leaves Steam open when it starts the loader already', () async {
    File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '"UserLocalConfigStore" { "Software" { "Valve" '
        '{ "Steam" { "apps" { "977950" { } } } } } }',
      );
    SteamConfig.overrideRunning(true);
    final f = env.facts(loader: LoaderKind.melonLoader);
    expect(await reinstall(env.ctx(facts: f)), 0);
    expect(env.sink.toString(), contains('Reopened Steam.'));
    env.sink.clear();
    expect(await reinstall(env.ctx(facts: f)), 0);
    expect(env.sink.toString(), isNot(contains('Reopened Steam.')));
  });

  test('once Steam starts the hub, other loaders and none leave Steam open', () async {
    final cfg = File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '"UserLocalConfigStore" { "Software" { "Valve" '
        '{ "Steam" { "apps" { "977950" { } } } } } }',
      );
    SteamConfig.overrideRunning(true);
    await applyLaunchOptions(env.ctx(), env.facts(loader: LoaderKind.melonLoader), Method.ml);
    expect(env.sink.toString(), contains('Reopened Steam.'));
    final steam = cfg.readAsStringSync();
    env.sink.clear();
    await applyLaunchOptions(env.ctx(), env.facts(loader: LoaderKind.celestine), Method.celestine);
    expect(SteamConfig.launchLoader(), LoaderKind.celestine);
    await clearLaunchOptions(env.ctx());
    expect(SteamConfig.launchLoader(), isNull);
    expect(cfg.readAsStringSync(), steam);
    expect(env.sink.toString(), isNot(contains('Steam')));
  });

  test('a downloaded build with no loader still starts through the hub', () async {
    final cfg = File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '"UserLocalConfigStore" { "Software" { "Valve" '
        '{ "Steam" { "apps" { "977950" { "LaunchOptions" "-x" } } } } } }',
      );
    File('${GamePaths.gamePath}/.celestine-version/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"build":"1","label":"3.4.0 r150","steamBuild":"2","files":[],"had":[],"branch":"public"}');
    SteamConfig.overrideRunning(false);
    await clearLaunchOptions(env.ctx());
    expect(SteamConfig.startsHub(), isTrue, reason: 'the hub inserts the branch library');
    expect(SteamConfig.readLaunchOptions(cfg.readAsStringSync()), '"${SteamConfig.hubPath}" %command% -x');
    expect(SteamConfig.launchLoader(), isNull);
  });

  test('switching unmodded instances refreshes the branch without restarting Steam', () async {
    final cfg = File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('"UserLocalConfigStore" { "Software" { "Valve" '
          '{ "Steam" { "apps" { "977950" { "LaunchOptions" "-x" } } } } } }');
    BranchShim.source = (File('${env.tmp.path}/branch.dylib')..writeAsStringSync('test')).path;
    addTearDown(() => BranchShim.source = null);
    SteamConfig.overrideRunning(false);
    await refreshUnmoddedLaunch(env.ctx());
    expect(SteamConfig.startsHub(), isFalse);
    final state = File('${env.game.path}/.celestine-version/state.json')..createSync(recursive: true);
    void setBranch(String branch) => state.writeAsStringSync(
        '{"build":"1","label":"3.4.0 r150","steamBuild":"2","files":[],"had":[],"branch":"$branch"}');
    final hub = File(SteamConfig.hubPath);
    setBranch('public');
    await refreshUnmoddedLaunch(env.ctx());
    expect(SteamConfig.startsHub(), isTrue);
    final saved = cfg.readAsStringSync();
    SteamConfig.overrideRunning(true);
    setBranch('beta');
    await refreshUnmoddedLaunch(env.ctx());
    expect(hub.readAsStringSync(), contains("CELESTINE_STEAM_BRANCH='beta'"));
    state.deleteSync();
    await refreshUnmoddedLaunch(env.ctx());
    expect(hub.readAsStringSync(), isNot(contains('CELESTINE_STEAM_BRANCH')));
    expect(cfg.readAsStringSync(), saved);
    expect(env.sink.toString(), isNot(contains('Reopened Steam.')));
  });

  test('reinstall without confirmation changes nothing', () async {
    final f = env.facts(loader: LoaderKind.melonLoader);
    expect(await reinstall(env.ctx(facts: f, yes: false)), 1);
    expect(env.calls, isEmpty);
  });

  test('reinstall without a loader installs', () async {
    expect(await reinstall(env.ctx(), method: Method.ml), 0);
    expect(env.sink.toString(), contains('No loader installed; installing.'));
    expect(env.calls, [inst(Method.ml)]);
  });

  test('reinstall refused target changes nothing', () async {
    final f = env.facts(loader: LoaderKind.umm, major: 2);
    expect(await reinstall(env.ctx(facts: f), method: Method.ml), 1);
    expect(env.calls, isEmpty);
  });

  test(
    'reinstall rosetta to ml with stripped slice stops after uninstall',
    () async {
      final f = env.facts(loader: LoaderKind.umm, hasArm64Slice: false);
      expect(await reinstall(env.ctx(facts: f), method: Method.ml), 0);
      expect(env.calls, [uninst(Method.rosetta)]);
      final s = env.sink.toString();
      expect(s, contains('steam://validate/977950'));
      expect(s, contains('Then run: cmm install --ml'));
    },
  );

  GameFacts linuxUmm() =>
      env.facts(os: 'linux', loader: LoaderKind.umm, appleSilicon: false);

  test('linux status shows UMM without a method', () async {
    expect(await install(env.ctx(facts: linuxUmm())), 0);
    expect(env.sink.toString(), contains('Loader:  Unity Mod Manager\n'));
  });

  test(
    'linux reinstall --ml over UMM uninstalls UMM, then installs ml',
    () async {
      expect(await reinstall(env.ctx(facts: linuxUmm()), method: Method.ml), 0);
      expect(env.calls, [
        InstallScripts.uninstall(
          Method.rosetta,
          os: 'linux',
          gamePath: env.game.path,
        ),
        InstallScripts.install(Method.ml, os: 'linux', gamePath: env.game.path),
      ]);
      expect(record().method, Method.ml);
    },
  );

  test('linux uninstall with UMM runs the UMM uninstall script', () async {
    expect(await uninstall(env.ctx(facts: linuxUmm())), 0);
    expect(env.calls, [
      InstallScripts.uninstall(
        Method.rosetta,
        os: 'linux',
        gamePath: env.game.path,
      ),
    ]);
  });

  group('Celestine', () {
    late File cfg;
    setUp(() {
      cfg = File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '"UserLocalConfigStore" { "Software" { "Valve" '
          '{ "Steam" { "apps" { "977950" { "LaunchOptions" '
          r'"\"/old/setup_helper.sh\" %command% -x" } } } } } }',
        );
    });
    String options() => SteamConfig.resolveHub(SteamConfig.readLaunchOptions(cfg.readAsStringSync())!);
    void put() {
      for (final n in ['celestine/Celestine.Core.dll', 'run.sh']) {
        File('${env.game.path}/$n').createSync(recursive: true);
      }
    }

    void release(bool there) {
      final pack = Archive()
        ..addFile(ArchiveFile.string('celestine/Celestine.Core.dll', 'new'))
        ..addFile(ArchiveFile.string('run.sh', '#!/bin/bash'));
      httpClient = MockClient((r) async => r.url.host != 'api.github.com'
          ? http.Response.bytes(ZipEncoder().encodeBytes(pack), 200)
          : there
          ? http.Response(
              jsonEncode({
                'tag_name': 'v1',
                'assets': [
                  {'name': 'celestine-macos.zip', 'browser_download_url': 'https://github.com/c.zip'},
                ],
              }),
              200,
            )
          : http.Response('{}', 404));
    }

    test('switching from MelonLoader downloads it, then points Steam at it', () async {
      release(true);
      File('${env.game.path}/UMMMods/A/Info.json').createSync(recursive: true);
      final f = env.facts(loader: LoaderKind.melonLoader);
      expect(await reinstall(env.ctx(facts: f), method: Method.celestine), 0);
      expect(env.calls, [uninst(Method.ml)]);
      expect(CelestineLoader.present(env.game.path), isTrue);
      expect(options(), '"${env.game.path}/run.sh" %command% -x');
      expect(File('${env.game.path}/Mods/A/Info.json').existsSync(), isTrue);
      expect(record().method, Method.celestine);
    });

    test('without a release nothing is removed', () async {
      release(false);
      final f = env.facts(loader: LoaderKind.melonLoader);
      expect(await reinstall(env.ctx(facts: f), method: Method.celestine), 1);
      expect(env.calls, isEmpty);
      expect(options(), contains('setup_helper.sh'));
      expect(env.sink.toString(), contains('no download for this system yet'));
    });

    test('without a release its files in the game folder are used', () async {
      release(false);
      put();
      final f = env.facts(loader: LoaderKind.melonLoader);
      expect(await reinstall(env.ctx(facts: f), method: Method.celestine), 0);
      expect(options(), '"${env.game.path}/run.sh" %command% -x');
    });

    test('reinstall replaces it in place', () async {
      release(true);
      put();
      final f = env.facts(loader: LoaderKind.celestine);
      expect(await reinstall(env.ctx(facts: f)), 0);
      expect(File('${env.game.path}/celestine/Celestine.Core.dll').readAsStringSync(), 'new');
      expect(Journal.list(env.game.path), hasLength(1));
    });

    test('it is the default, unless it cannot be had', () async {
      release(true);
      expect(await install(env.ctx()), 0);
      expect(record().method, Method.celestine);
      CelestineLoader.uninstall(env.game.path);
      release(false);
      expect(await install(env.ctx()), 0);
      expect(env.calls, [inst(Method.ml)]);
      expect(env.sink.toString(), contains('no download for this system yet; using MelonLoader'));
    });

    test('a switch cleans up after the other loaders; a reinstall does not', () async {
      release(true);
      final idle = File('${env.game.path}/MelonLoader/x')..createSync(recursive: true);
      final bridge = File('${env.game.path}/Plugins/UMMBridge.dll')..createSync(recursive: true);
      expect(await reinstall(env.ctx(facts: env.facts(loader: LoaderKind.celestine))), 0);
      expect(idle.existsSync(), isTrue);
      // The fake uninstall script leaves everything.
      expect(await reinstall(env.ctx(facts: env.facts(loader: LoaderKind.umm)), method: Method.celestine), 0);
      expect((idle.existsSync(), bridge.existsSync()), (false, false));
      expect(env.sink.toString(), contains('Removed the remaining files of MelonLoader.'));
      expect(Journal.list(env.game.path).first.description, 'Clean up after MelonLoader');
    });

    test('a switch to UMM clears an idle MelonLoader first', () async {
      put();
      final idle = File('${env.game.path}/MelonLoader/x')..createSync(recursive: true);
      env.onScript = () => expect(idle.existsSync(), isFalse);
      expect(await reinstall(env.ctx(facts: env.facts(loader: LoaderKind.celestine)), method: Method.native), 0);
      expect(env.calls, [inst(Method.native)]);
    });

    test('uninstall takes it out of the Steam launch options', () async {
      put();
      SteamConfig.setLaunchOptions('${env.game.path}/run.sh');
      final f = env.facts(loader: LoaderKind.celestine);
      expect(await uninstall(env.ctx(facts: f)), 0);
      expect(CelestineLoader.present(env.game.path), isFalse);
      expect(options(), '%command% -x');
      expect(env.calls, isEmpty);
    });

    test('status names it and checks its launch options', () async {
      put();
      await status(env.ctx(facts: env.facts(loader: LoaderKind.celestine)));
      expect(env.sink.toString(), contains('Celestine (celestine)'));
      expect(env.sink.toString(), matches(RegExp('Launch options: +not set')));
    });
  });

  group('NeoUMM', () {
    late File cfg;
    final cache = NeoUmmLoader.cacheDir;
    tearDown(() => NeoUmmLoader.cacheDir = cache);

    /// A program that takes MelonLoader out, folds Mods/A.dll and puts itself in.
    const good = r"""#!/bin/sh
g=$2
case "$*" in
  *--json*) echo '{"steps":[{"op":"remove","path":"MelonLoader","why":"gone"},{"op":"move","from":"Mods/A.dll","to":"Mods/A/A.dll","why":"folder"}],"blocked":null}' ;;
  *) rm -rf "$g/MelonLoader"; mkdir -p "$g/UnityModManager" "$g/Mods/A"; echo x > "$g/UnityModManager/BepInEx.dll"
     [ -e "$g/Mods/A.dll" ] && mv "$g/Mods/A.dll" "$g/Mods/A/A.dll"
     echo 'target_assembly="UnityModManager/UnityModManager.dll"' > "$g/run.sh" ;;
esac
""";

    void release(String program) => httpClient = MockClient(
      (r) async => r.url.host != 'api.github.com'
          ? http.Response.bytes(utf8.encode(program), 200)
          : http.Response(
              jsonEncode({
                'tag_name': 'v26.1.5',
                'assets': [
                  {
                    'name': NeoUmmLoader.asset,
                    'browser_download_url': 'https://github.com/neoumm',
                    'digest': 'sha256:${sha256Hex(utf8.encode(program))}',
                  },
                ],
              }),
              200,
            ),
    );

    setUp(() {
      NeoUmmLoader.cacheDir = '${env.tmp.path}/cache';
      cfg = File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '"UserLocalConfigStore" { "Software" { "Valve" '
          '{ "Steam" { "apps" { "977950" { "LaunchOptions" '
          r'"%command% -x" } } } } } }',
        );
      for (final n in ['Mods/A.dll', 'MelonLoader/x']) {
        File('${env.game.path}/$n').createSync(recursive: true);
      }
      (AmmRecord()
            ..mods['a'] = const RecordEntry(source: 'modlist.org', paths: ['Mods/A.dll']))
          .save(env.game.path);
    });
    String options() => SteamConfig.resolveHub(SteamConfig.readLaunchOptions(cfg.readAsStringSync())!);

    test('a switch from MelonLoader is left to it, and uninstall takes it out', () async {
      release(good);
      final ml = env.facts(loader: LoaderKind.melonLoader);
      expect(await reinstall(env.ctx(facts: ml), method: Method.neoumm, dryRun: true), 0);
      expect(env.sink.toString(), contains('Remove MelonLoader (gone)'));
      expect(NeoUmmLoader.present(env.game.path), isFalse);

      expect(await reinstall(env.ctx(facts: ml), method: Method.neoumm), 0);
      expect(env.calls, isEmpty);
      expect(options(), '"${env.game.path}/run.sh" %command% -x');
      expect(SteamConfig.launchLoader(), LoaderKind.neoumm);
      expect(record().method, Method.neoumm);
      expect(record().mods['a']!.paths, ['Mods/A']);

      final neo = env.facts(loader: LoaderKind.neoumm);
      expect(await uninstall(env.ctx(facts: neo)), 0);
      expect(options(), '%command% -x');
      expect(File('${env.game.path}/Mods/A/A.dll').existsSync(), isTrue);
      expect(File('${env.game.path}/run.sh').existsSync(), isFalse);
    }, testOn: '!windows');

    test('when it refuses, the old loader stays', () async {
      release('#!/bin/sh\necho "{\\"steps\\":[],\\"blocked\\":\\"No\\"}"\n');
      File('${env.game.path}/celestine/Celestine.Core.dll').createSync(recursive: true);
      final f = env.facts(loader: LoaderKind.celestine);
      expect(await reinstall(env.ctx(facts: f), method: Method.neoumm), 1);
      expect(env.sink.toString(), contains("Couldn't prepare NeoUMM. Nothing changed."));
      expect(CelestineLoader.present(env.game.path), isTrue);
    }, testOn: '!windows');

    test('doctor gives a loose MelonLoader mod its folder', () async {
      for (final n in ['UnityModManager/BepInEx.dll', 'UnityModManager/UnityModManager.dll']) {
        File('${env.game.path}/$n').createSync(recursive: true);
      }
      final f = env.facts(loader: LoaderKind.neoumm);
      final x = examine(f).firstWhere((x) => x.msg == Msg.docOther);
      expect(x.args['names'], 'A.dll');
      expect(await x.fix!(env.ctx(facts: f)), 0);
      expect(record().mods['a']!.paths, ['Mods/A']);
    });
  });

  test('uninstall without loader exits 0', () async {
    expect(await uninstall(env.ctx()), 0);
    expect(env.sink.toString(), contains('No mod loader installed.'));
    expect(env.calls, isEmpty);
  });

  test('uninstall clears record method', () async {
    (AmmRecord()..method = Method.ml).save(env.game.path);
    final f = env.facts(loader: LoaderKind.melonLoader);
    expect(await uninstall(env.ctx(facts: f)), 0);
    expect(env.calls, [uninst(Method.ml)]);
    expect(record().method, isNull);
  });

  test('uninstall without -y on a non-terminal refuses', () async {
    final f = env.facts(loader: LoaderKind.melonLoader);
    expect(await uninstall(env.ctx(facts: f, yes: false)), 1);
    expect(env.calls, isEmpty);
  });
}
