import 'dart:io';

import 'package:cmm/src/doctor.dart';
import 'package:cmm/src/loader_commands.dart';
import 'package:cmm/src/msg.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late TestEnv env;
  setUp(() => env = testEnv());
  File file(String rel) => File('${env.game.path}/$rel');
  void write(List<String> files) {
    for (final f in files) {
      file(f).createSync(recursive: true);
    }
  }

  late File cfg;
  void steam([String options = '']) =>
      cfg = File('${env.tmp.path}/steam/userdata/1/config/localconfig.vdf')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" '
          '{ "977950" { "LaunchOptions" "$options" } } } } } }',
        );
  String options() => SteamConfig.resolveHub(SteamConfig.readLaunchOptions(cfg.readAsStringSync())!);

  /// A sound Celestine install.
  void celestine() {
    write([
      'celestine/Celestine.Core.dll',
      'celestine/0Harmony.dll',
      'libdoorstop.dylib',
      'run.sh',
    ]);
    Process.runSync('chmod', ['755', file('run.sh').path]);
    steam();
    SteamConfig.setLaunchOptions(file('run.sh').path);
  }

  GameFacts facts([LoaderKind l = LoaderKind.celestine]) => env.facts(loader: l);
  Map<Msg, Map<String, String>> found([GameFacts? f]) => {
    for (final x in examine(f ?? facts())) x.msg: x.args,
  };
  Future<int> fix({GameFacts? f}) => doctor(env.ctx(facts: f ?? facts()), fix: true);

  test('a sound install, no loader and no game have no findings', () async {
    expect(found(facts(LoaderKind.none)), isEmpty);
    expect(found(env.facts(found: false)), isEmpty);
    celestine();
    expect(found(), isEmpty);
    expect(await doctor(env.ctx(facts: facts())), 0);
    expect(env.sink.toString(), contains('No problems found.'));
  });

  test('missing files, an unrunnable script and the lost arm64 slice', () async {
    celestine();
    file('libdoorstop.dylib').deleteSync();
    Process.runSync('chmod', ['644', file('run.sh').path]);
    final f = env.facts(loader: LoaderKind.celestine, hasArm64Slice: false);
    expect(found(f), {
      Msg.docFiles: {'loader': 'Celestine', 'files': 'libdoorstop.dylib'},
      Msg.docArm64: {'loader': 'Celestine'},
      Msg.docScript: {'file': 'run.sh'},
    });
    expect(await fixOne(env.ctx(facts: f), 'docScript'), 0);
    expect(found(f).keys, isNot(contains(Msg.docScript)));
  });

  test('official UMM needs its script in Steam; a patched-in one has none', () async {
    final umm = env.facts(loader: LoaderKind.umm);
    const app = 'ADanceOfFireAndIce.app';
    steam('-x');
    expect(found(umm), isEmpty);
    await applyLaunchOptions(env.ctx(facts: umm), umm, Method.native);
    expect(options(), '-x', reason: 'no script to start');

    write(['$app/umm-run.sh', '$app/libdoorstop.dylib']);
    Process.runSync('chmod', ['755', file('$app/umm-run.sh').path]);
    expect(found(umm), {Msg.docLaunch: {'loader': 'Unity Mod Manager'}});
    expect(await fix(f: umm), 0);
    expect(options(), '"${file('$app/umm-run.sh').path}" %command% -x');
    expect(found(umm), isEmpty);

    file('$app/libdoorstop.dylib').deleteSync();
    expect(found(umm), {
      Msg.docFiles: {'loader': 'Unity Mod Manager', 'files': '$app/libdoorstop.dylib'},
    });
    expect(found(facts(LoaderKind.none))[Msg.docLaunchGone], {'loader': 'Unity Mod Manager'});
  }, testOn: 'mac-os');

  test('Steam not starting the loader, or starting one that is gone', () async {
    celestine();
    steam('-x');
    expect(found(), {Msg.docLaunch: {'loader': 'Celestine'}});
    expect(await fix(), 0);
    expect(options(), '"${file('run.sh').path}" %command% -x');
    // Celestine was deleted by hand: the game may not open at all.
    expect(found(facts(LoaderKind.none)).keys, [Msg.docLaunchGone, Msg.docLeftovers]);
    expect(await fixOne(env.ctx(facts: facts(LoaderKind.none)), 'docLaunchGone'), 0);
    expect(options(), '%command% -x');
  });

  test("Steam's settings not found is no finding", () {
    celestine();
    cfg.deleteSync();
    expect(found(), isEmpty);
  });

  test('mods the loader does not read are moved', () async {
    celestine();
    write(['UMMMods/A/Info.json']);
    expect(found(), {
      Msg.docStranded: {'from': 'UMMMods', 'loader': 'Celestine', 'names': 'A'},
    });
    expect(await fix(), 0);
    expect(file('Mods/A/Info.json').existsSync(), isTrue);
    // The emptied folder went too, though it only became a finding then.
    write(['Mods/S/mod.json', 'Mods/M.dll']);
    expect(found(facts(LoaderKind.umm))[Msg.docOther], {
      'loader': 'Unity Mod Manager',
      'names': 'M.dll, S',
    });
  });

  test('leftovers are no problem, but --fix takes them out', () async {
    celestine();
    write(['Plugins/UMMBridge.dll', 'MelonLoader/x']);
    final x = examine(facts()).single;
    expect((x.msg, x.problem), (Msg.docLeftovers, false));
    expect(await doctor(env.ctx(facts: facts())), 0);
    expect(file('MelonLoader/x').existsSync(), isTrue);
    expect(await fix(), 0);
    expect(examine(facts()), isEmpty);
  });

  test("UMM still patched in is found and unpatched by UMM's own script", () async {
    celestine();
    File(p.join(GamePaths.dataDir, 'Managed', 'UnityModManager', 'UnityModManager.dll'))
        .createSync(recursive: true);
    expect(found(), {Msg.docUmm: {'loader': 'Celestine'}});
    expect(await fixOne(env.ctx(facts: facts()), 'docUmm'), 0);
    expect(env.calls, [
      InstallScripts.uninstall(Method.native, os: 'macos', gamePath: env.game.path),
    ]);
  }, testOn: 'mac-os');

  test('a change that stopped halfway is undone only while it is the newest', () async {
    celestine();
    write(['Mods/A/Info.json']);
    final tx = Journal.begin(env.game.path, 'Upgrade a')..remove(file('Mods/A').path);
    expect(found(), isEmpty); // may still be under way
    final j = File(p.join(tx.dir, 'journal.json'));
    j.writeAsStringSync(j.readAsStringSync().replaceFirst(
      RegExp('"created": "[^"]*"'),
      '"created": "2026-01-01T00:00:00Z"',
    ));
    expect(found(), {Msg.docOpen: {'name': 'Upgrade a'}});
    Journal.begin(env.game.path, 'Later').commit();
    expect(examine(facts()).single.fix, isNull);
    Journal.revert(env.game.path, Journal.list(env.game.path).first.id);
    expect(await fix(), 0);
    expect(file('Mods/A/Info.json').existsSync(), isTrue);
  });

  test('nothing is repaired while the game runs', () async {
    celestine();
    write(['UMMMods/A/Info.json']);
    GameProcess.overrideRunning(true);
    expect(await fix(), 1);
    expect(await fixOne(env.ctx(facts: facts()), 'docStranded'), 1);
    expect(file('UMMMods/A/Info.json').existsSync(), isTrue);
    expect(env.sink.toString(), contains('Close ADOFAI before continuing.'));
  });

  test('two copies that both load are a problem; a turned-off one beside is not', () {
    celestine();
    void mod(String dir) => file('$dir/PrismLib/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"Id":"PrismLib","Version":"1.0"}');
    mod('Mods');
    expect(found(), isEmpty);
    // Turned off: archived, then installed again.
    ModOps.remove('Mods/PrismLib', AmmRecord(), env.game.path, keep: true);
    mod('Mods');
    final off = examine(facts()).single;
    expect((off.msg, off.problem), (Msg.docDuplicateOff, false));
    expect(off.args, {'names': 'PrismLib'});
    mod('UMMMods');
    expect(found()[Msg.docDuplicate], {'names': 'PrismLib'});
    expect(examine(facts()).firstWhere((x) => x.msg == Msg.docDuplicate).problem, isTrue);
  });

  test('a stuck Steam is found, and only restartSteam restarts it', () async {
    final c = env.ctx(facts: env.facts(loader: LoaderKind.umm));
    hangSteam(env);
    expect(await doctor(c, fix: true), 1);
    expect(env.sink.toString(), contains('Steam did not close properly'));
    expect(await fixOne(c, Msg.docSteamStuck.name), 0);
    expect(SteamConfig.exiting(), SteamExit.stuck);

    GameProcess.overrideRunning(true);
    expect(await restartSteam(c), 1);
    GameProcess.overrideRunning(false);
    expect(SteamConfig.exiting(), SteamExit.stuck);

    expect(await restartSteam(c), 0);
    expect(SteamConfig.exiting(), isNull);
    expect(await restartSteam(c), 0); // nothing left to do
  });

  group('CamDisplay on macOS', () {
    late Directory backup;
    String plist(String key) => '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>'
        '<key>CFBundleExecutable</key><string>game</string>'
        '<key>CFBundleIdentifier</key><string>test.game</string>$key</dict></plist>\n';
    const camera = '<key>NSCameraUsageDescription</key><string>x</string>';

    /// A signed game, and the original Info.plist the mod's script keeps.
    setUp(() {
      celestine();
      final info = file('ADanceOfFireAndIce.app/Contents/Info.plist')
        ..createSync(recursive: true)
        ..writeAsStringSync(plist(''));
      final exe = file('ADanceOfFireAndIce.app/Contents/MacOS/game')..parent.createSync();
      File('/usr/bin/true').copySync(exe.path);
      Process.runSync('codesign', ['--force', '--sign', '-', GamePaths.gameAppPath]);
      backup = Directory('${env.tmp.path}/backup')..createSync();
      info.copySync('${backup.path}/Info.plist');
      CamDisplay.backupOverride = backup.path;
      addTearDown(() => CamDisplay.backupOverride = null);
    });
    void damage() => file('ADanceOfFireAndIce.app/Contents/Info.plist').writeAsStringSync(plist(camera));

    /// The mod with its two files; the script only notes that it ran.
    void mod() {
      write(['Mods/CamDisplay/Info.json', 'Mods/CamDisplay/CamDisplayUmm.dll']);
      File('/usr/bin/true').copySync(file('Mods/CamDisplay/CamDisplayLaunch').path);
      file('Mods/CamDisplay/mac-camera-patch.sh').writeAsStringSync(
        'here=\$(dirname "\$0")\n'
        '[ "\$1" = status ] && { [ -f "\$here/done" ] && echo patched || echo stock; exit; }\n'
        '[ -f "\$here/fail" ] && { echo "no certificate" >&2; exit 1; }\n'
        // As the real one does; it must end.
        'LC_ALL=C tr -dc a-z </dev/urandom | head -c 8 > "\$here/done"\n',
      );
    }

    test('a damaged signature is found and repaired; patched DLLs are fine', () async {
      expect(found(), isEmpty);
      file('ADanceOfFireAndIce.app/Contents/Resources/extra.dll').createSync(recursive: true);
      expect(found(), isEmpty);
      damage();
      expect(found().keys, [Msg.docSignature]);
      expect(await fix(), 0);
      expect(file('ADanceOfFireAndIce.app/Contents/Info.plist').readAsStringSync(), plist(''));
    });

    test('without the right backup, only Steam can repair it', () async {
      damage();
      File('${backup.path}/Info.plist').writeAsStringSync(plist('<key>A</key><string>b</string>'));
      expect(await repairSignature(env.ctx(facts: facts())), 1);
      expect(env.sink.toString(), contains('Verify the game files in Steam'));
      expect(file('ADanceOfFireAndIce.app/Contents/Info.plist').readAsStringSync(), plist(camera));
      File('${backup.path}/Info.plist').deleteSync();
      expect(examine(facts()).single.fix, isNull);
    });

    test('the camera is set up: patch, launcher and launch options', () async {
      mod();
      expect(found().keys, [Msg.docCamera]);
      expect(await fix(), 0);
      final l = file('CamDisplayLaunch').path;
      expect(options(), '"$l" "${file('run.sh').path}" %command%');
      expect('${Process.runSync('codesign', ['-dv', l]).stderr}', contains('adhoc'));
      expect(found(), isEmpty);
      steam();
      expect(found().keys, [Msg.docLaunch, Msg.docCamera]);
      expect(await fix(), 0);
      expect(options(), startsWith('"$l" '));
    });

    test('repairing the signature brings the camera back', () async {
      mod();
      await fix();
      file('Mods/CamDisplay/done').deleteSync();
      damage();
      expect(found().keys, [Msg.docSignature]);
      expect(await fixOne(env.ctx(facts: facts()), 'docSignature'), 0);
      expect(found(), isEmpty);
    });

    test('a failed patch says why', () async {
      mod();
      write(['Mods/CamDisplay/fail']);
      expect(await fix(), 1);
      expect(env.sink.toString(), contains('no certificate'));
    });

    test('not offered before the mod has brought its files', () {
      mod();
      file('Mods/CamDisplay/CamDisplayLaunch').deleteSync();
      expect(found(), isEmpty);
    });

    test('a launcher that is gone leaves the launch options', () async {
      steam();
      SteamConfig.setLaunchOptions(file('run.sh').path, launcher: file('CamDisplayLaunch').path);
      expect(found().keys, [Msg.docCameraGone]);
      expect(await fix(), 0);
      expect(options(), '"${file('run.sh').path}" %command%');
    });
  }, skip: Platform.isMacOS ? false : 'macOS only');
}
