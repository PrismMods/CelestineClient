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

  test('updatesFile_olderBuildOfOwnBranch_saysUpdateGame', () {
    final e = UpdatesFile.entries(
      report: const [ReportMod('New', '1.0', 'umm')],
      latest: const {},
      compat: ModCompat(c.builds, c.branches, const {
        'New': {'default': {'1.0': CompatResult([(3, 3)], '16010530', 9, 0, [])}},
      }),
      build: const InstalledBuild(buildId: '15900000', branch: 'alpha'),
    );
    expect(e['New'], {'game': '3.4.0 r150', 'branch': 'alpha', 'switch': false, 'updateGame': true});
  });

  test('updatesFile_newerReleaseKnownNotToFit_noDot', () {
    Map<String, Object>? of(String latest) => UpdatesFile.entries(
          report: const [ReportMod('A', '1.0', 'umm')],
          latest: {'A': latest},
          compat: ModCompat(c.builds, c.branches, const {
            'A': {
              'default': {
                '2.0': CompatResult([(0, 1)], '15800211', 9, 0, []),
                '2.1': CompatResult([(3, 3)], '16010530', 9, 0, []),
                '2.2': CompatResult([], null, 0, 4, []),
              },
            },
          }),
          build: alphaNow,
        )['A'];
    expect(of('2.0'), isNull);
    expect(of('2.1'), {'update': '2.1'});
    expect(of('2.2'), {'update': '2.2'}, reason: 'nothing known about it');
    expect(of('2.3'), {'update': '2.3'}, reason: 'not scanned');
  });

  test('latestById_modlistOnlyMod_usesTheIdOnDisk', () {
    // modlist.org has a display name and a slug, not the id the mod loads under.
    File(p.join(game.path, 'Mods', 'Foo', 'Info.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{"Id":"FooId","Version":"1.0"}');
    final entry = Catalog.merge([], [const ModlistMod(slug: 'foo', name: 'Foo Mod', version: '1.1')]).entries.single;
    expect(
      UpdatesFile.latestById(game.path, [
        Upgrade(entry: entry, from: '1.0', to: '1.1', oldPaths: const ['Mods/Foo']),
        Upgrade(entry: entry, from: '1.0', to: '1.1', oldPaths: const ['Mods/Gone.dll']),
      ]),
      {'FooId': '1.1', 'Foo Mod': '1.1'},
    );
  });
}
