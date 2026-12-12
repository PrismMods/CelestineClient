import 'dart:convert';
import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final c = ModCompat.parse(File('test/fixtures/mod-compat.sample.json').readAsStringSync());
  const alphaNow = InstalledBuild(buildId: '16010530', branch: 'alpha');
  late Directory game;
  setUp(() {
    game = Directory.systemTemp.createTempSync('updates');
    Directory(p.join(game.path, 'celestine')).createSync();
  });
  tearDown(() => game.deleteSync(recursive: true));
  File file() => File(p.join(game.path, 'celestine', 'updates.json'));

  test('updatesFile_writesPinnedShape', () async {
    final entries = UpdatesFile.entries(
      report: const [
        ReportMod('XPerfect', '3.0.0', 'umm'),
        ReportMod('TUFHelper', '3.2.0', 'umm'),
        ReportMod('AdofaiTweaks', '2.6.0', 'umm'),
      ],
      latest: const {'XPerfect': '3.1.0'},
      compat: c,
      build: alphaNow,
    );
    await UpdatesFile.write(game.path, entries);
    final j = jsonDecode(file().readAsStringSync()) as Map<String, dynamic>;
    expect(j['checked'], isA<String>());
    expect(j['mods'], {
      'XPerfect': {'update': '3.1.0', 'game': '3.2.0 r130', 'branch': 'public', 'switch': false},
      'TUFHelper': {'game': '3.3.2 r140', 'branch': 'public', 'switch': true},
    });
  });

  test('updatesFile_deletesWhenEmpty', () async {
    file().writeAsStringSync('{"mods": {"Old": {"update": "1"}}}');
    await UpdatesFile.write(game.path, const {});
    expect(file().existsSync(), isFalse);
  });

  test('updatesFile_noCelestine_writesNothing', () async {
    Directory(p.join(game.path, 'celestine')).deleteSync();
    await UpdatesFile.write(game.path, const {'A': {'update': '1'}});
    expect(Directory(p.join(game.path, 'celestine')).existsSync(), isFalse);
  });

  test('updatesFile_usesLoadReportIds', () {
    // Review Focus 5: catalog id in another case than the loaded mod's.
    final e = UpdatesFile.entries(
      report: const [ReportMod('XPerfect', '3.0.0', 'umm')],
      latest: const {'xperfect': '3.1.0'},
      compat: null,
      build: null,
    );
    expect(e.keys, ['XPerfect']);
    expect(e['XPerfect'], {'update': '3.1.0'});
  });

  test('updatesFile_versionNotScanned_noGameAdvice', () {
    final e = UpdatesFile.entries(
      report: const [ReportMod('XPerfect', '2.9.0', 'umm')],
      latest: const {},
      compat: c,
      build: alphaNow,
    );
    expect(e, isEmpty);
  });

  test('reportMods_readsCelestineLoadReport', () {
    File(p.join(game.path, 'celestine', 'load-report.json')).writeAsStringSync(jsonEncode({
      'mods': [
        {'id': 'A', 'version': '1.0', 'kind': 'umm'},
        {'id': 'B', 'version': null, 'kind': 'melon'},
        'junk',
      ],
    }));
    expect(UpdatesFile.reportMods(game.path), [const ReportMod('A', '1.0', 'umm')]);
    File(p.join(game.path, 'celestine', 'load-report.json')).writeAsStringSync('{not json');
    expect(UpdatesFile.reportMods(game.path), isEmpty);
  });
}
