import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const esc = '\x1b';

/// Shaped like a Player.log with MelonLoader, UMMBridge and UMM output.
final playerLog =
    '''
[$esc[38;2;50;205;50m22:25:48.486$esc[0m] Melon Assembly loaded: './Mods/Cam.dll'
[22:25:48.490] [ERROR] Failed to load Melon Assembly from './Mods/Broken.dll':
System.BadImageFormatException: bad
[22:25:48.494] [WARNING] Some Melons are missing dependencies, which you may have to install.
- 'Cam' is missing the following dependencies:
    - 'PrismLib' v1.0.0.0
[22:25:48.500] [Cam] [ERROR] Couldn't open the camera
[Manager] Initialize.
[Manager] [Error] Error parsing file 'old/Info.json'.
[Manager] FINISH. SUCCESSFUL LOADED 1/1 MODS.
[Manager] Initialize.
[Manager] [Error] Duplicate files found UserLibs/UnityModManager.dll.
[Manager] Loading mods.
[Good] Version '1.0'. Loading.
[Good] Active.
[Bad] Version '2.0'. Loading.
[Bad] [Error] Required mod 'Lib' missing.
[Bad] [Exception] System.NullReferenceException
[Manager] FINISH. SUCCESSFUL LOADED 1/2 MODS.
''';

void main() {
  test('parse reads MelonLoader and the last UMM launch', () {
    final r = LoadReport.parse(playerLog);
    expect(r.problems.map((x) => x.toString()), [
      "Broken: Failed to load Melon Assembly from './Mods/Broken.dll':",
      'Cam: needs PrismLib, which is not installed',
      "Cam: Couldn't open the camera",
      'Duplicate files found UserLibs/UnityModManager.dll.',
      "Bad: Required mod 'Lib' missing.",
      'Bad: System.NullReferenceException',
    ]);
    expect(r.umm, (loaded: 1, total: 2));
  });

  test('a clean log has no problems', () {
    final r = LoadReport.parse(
      '[Manager] Initialize.\n[A] Active.\n'
      '[Manager] FINISH. SUCCESSFUL LOADED 1/1 MODS.\n',
    );
    expect(r.problems, isEmpty);
    expect(r.umm, (loaded: 1, total: 1));
  });

  test("celestine reads the loader's own report", () {
    final d = Directory.systemTemp.createTempSync('amm_logs_');
    addTearDown(() => d.deleteSync(recursive: true));
    expect(LoadReport.celestine(d.path).sources, isEmpty);
    final f = File(p.join(d.path, 'celestine', 'load-report.json'))..createSync(recursive: true);
    f.writeAsStringSync('''
{"loader":"0.1.0","mods":[
 {"id":"A","name":"Alpha","state":"loaded","error":null},
 {"id":"B","name":"Beta","state":"off","error":null},
 {"id":"C","name":"Gamma","state":"failed","error":"System.Exception: boom\\n  at X.Y()"},
 {"id":"D","name":"Delta","state":"skipped","error":"needs C, which failed"},
 {"id":"E","name":null,"state":"unsupported","error":null}]}''');
    final r = LoadReport.celestine(d.path);
    expect(r.sources, [f.path]);
    expect([for (final x in r.problems) '$x'],
        ['Gamma: System.Exception: boom', 'Delta: needs C, which failed', 'E: unsupported']);
    f.writeAsStringSync('half a fi');
    expect(LoadReport.celestine(d.path).problems, isEmpty);
  });

  test('read merges logs from the newest launch and skips stale ones', () {
    final d = Directory.systemTemp.createTempSync('amm_logs_');
    addTearDown(() => d.deleteSync(recursive: true));
    final now = DateTime.now();
    File write(String name, String text, DateTime at) =>
        File(p.join(d.path, name))
          ..writeAsStringSync(text)
          ..setLastModifiedSync(at);
    final a = write(
      'Player.log',
      '[Manager] Initialize.\n[A] [Error] boom\n',
      now,
    );
    final b = write(
      'Latest.log',
      '[1:00:00.000] [ERROR] x in ./Mods/B.dll\n',
      now.subtract(const Duration(minutes: 2)),
    );
    final old = write(
      'Log.txt',
      '[Old] [Error] stale\n',
      now.subtract(const Duration(days: 3)),
    );
    final r = LoadReport.read(
      d.path,
      paths: [a.path, b.path, old.path, p.join(d.path, 'none.log')],
    );
    expect(r.problems.map((x) => x.mod), ['A', 'B']);
    expect(r.sources, [a.path, b.path]);
  });
}
