import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

ModlistMod theirs(String slug,
        {List<String> deps = const [], String? version, List<String> loaders = const []}) =>
    ModlistMod(
        slug: slug,
        name: slug,
        version: version,
        dependencies: deps,
        loaders: loaders.toSet());

void main() {
  late http.Client saved;
  late Directory root;
  late String game;
  final requested = <Uri>[];

  setUp(() {
    saved = httpClient;
    requested.clear();
    root = Directory.systemTemp.createTempSync('mod_ops_test');
    game = p.join(root.path, 'game');
    Directory(game).createSync();
    GamePaths.overrideGamePath(game);
    httpClient = MockClient((req) async {
      requested.add(req.url);
      if (req.url.path.contains('fail')) return http.Response('boom', 500);
      return http.Response.bytes(
          zip({'Folder/Info.json': '{"Id":"Folder"}', 'Folder/M.dll': 'a'}), 200);
    });
  });
  tearDown(() {
    httpClient = saved;
    root.deleteSync(recursive: true);
  });

  ModTarget target({bool isV2 = false, bool melon = false, bool celestine = false, String platform = 'macos', String? gameVersion = '3.4.0'}) =>
      ModTarget(
          gameRoot: game,
          isV2: isV2,
          gameVersion: gameVersion,
          melon: melon,
          celestine: celestine,
          platform: platform);

  final catalog = Catalog.merge([
    const Mod(id: 'Ours', slug: 'ours', url: 'https://x/ours.zip', version: 'v1.0'),
    const Mod(id: 'J', slug: 'j', url: 'https://x/j.zip', jalib: true, version: '2'),
    const Mod(id: 'Old', slug: 'old', url: 'https://x/old.zip', v2: false),
    const Mod(id: 'Fail', slug: 'fail', url: 'https://x/fail.zip', version: '2'),
  ], [
    theirs('overlayer'),
    theirs('overlayer-module-adofai', deps: ['overlayer']),
    theirs('mlonly', loaders: ['melonloader'], version: '1'),
    theirs('both', loaders: ['umm'], version: '1'),
    theirs('orphan', deps: ['ghost']),
  ]);

  group('plan', () {
    test('orders dependencies first', () {
      final pl = ModOps.plan(catalog, ['overlayer-module-adofai'], AmmRecord());
      expect(pl.order.map((e) => e.slug), ['overlayer', 'overlayer-module-adofai']);
      expect(pl.missing, isEmpty);
    });

    test('skips recorded dependencies', () {
      final r = AmmRecord()
        ..mods['overlayer'] = const RecordEntry(source: 'modlist.org', paths: ['UMMMods/o']);
      final pl = ModOps.plan(catalog, ['overlayer-module-adofai', 'overlayer'], r);
      expect(pl.order.map((e) => e.slug), ['overlayer', 'overlayer-module-adofai']);
      final pl2 = ModOps.plan(catalog, ['overlayer-module-adofai'], r);
      expect(pl2.order.map((e) => e.slug), ['overlayer-module-adofai']);
    });

    test('reports unknown slugs', () {
      final pl = ModOps.plan(catalog, ['nope', 'orphan'], AmmRecord());
      expect(pl.missing, unorderedEquals(['nope', 'ghost']));
      expect(pl.order.map((e) => e.slug), ['orphan']);
    });
  });

  test('neededLoader names the loader a mod needs that the target lacks', () {
    String? need(String slug, {bool melon = false, String platform = 'macos'}) =>
        ModOps.neededLoader(
            catalog.find(slug)!, target(melon: melon, platform: platform));
    expect(need('j'), 'melonloader');
    expect(need('j', melon: true), isNull);
    expect(need('j', melon: true, platform: 'linux'), 'melonloader');
    expect(need('mlonly'), 'melonloader');
    expect(need('mlonly', melon: true), isNull);
    expect(need('mlonly', platform: 'linux'), 'melonloader');
    expect(need('both'), isNull);
    expect(need('overlayer'), isNull);
    expect(need('ours'), isNull);
  });

  group('install', () {
    test('records relative paths and version', () async {
      final e = await ModOps.install(catalog.find('ours')!, target());
      expect(e.source, 'mods.json');
      expect(e.version, 'v1.0');
      expect(e.paths, ['Mods/Folder']);
      expect(e.sha256, sha256Hex(zip({'Folder/Info.json': '{"Id":"Folder"}', 'Folder/M.dll': 'a'})));
      expect(File(p.join(game, 'Mods', 'Folder', 'M.dll')).existsSync(), isTrue);
    });

    test('installs a TUF zip into the mods folder; refuses a page link', () async {
      final c = Catalog.merge([], [], [], const [
        TufMod(slug: 'tz', name: 'TZ', version: '2', downloadUrl: 'https://g/tz.zip'),
        TufMod(slug: 'tp', name: 'TP', downloadUrl: 'https://github.com/o/r/releases'),
      ]);
      final e = await ModOps.install(c.find('tz')!, target(melon: true));
      expect(requested.last.toString(), 'https://g/tz.zip');
      expect(e.source, 'TUF');
      expect(e.version, '2');
      expect(e.paths, ['UMMMods/Folder']);
      expect(() => ModOps.install(c.find('tp')!, target()),
          throwsA(isA<ModOpsException>().having((x) => x.message, 'message',
              contains('no direct download on TUF'))));
    });

    group('a modlist.org file per game version', () {
      CatalogEntry listed(List<Map<String, String?>> files) => Catalog.merge([], [
            ModlistMod.fromJson({
              'slug': 'm',
              'name': 'M',
              'latestVersion': {'version': '1', 'files': files},
            }),
          ]).find('m')!;
      // The gameVersion the download asks for.
      Future<String?> asked(CatalogEntry e, ModTarget t, [ModlistBranch? branch]) async {
        await ModOps.install(e, t, branch: branch);
        return requested.last.queryParameters['gameVersion'];
      }

      // As modlist.org lists it (2026-12-13).
      final iridium = listed([
        {'gameVersion': '2.9.5-2.9.8'},
        {'gameVersion': '>=3.1.0'},
      ]);

      test("Iridium's listing gives each game its own file", () async {
        expect(await asked(iridium, target()), '>=3.1.0');
        expect(await asked(iridium, target(isV2: true, gameVersion: '2.9.8')), '2.9.5-2.9.8');
      });

      test("a branch goes by its own files' labels", () async {
        final beta = ModlistBranch.fromJson({
          '_id': 'b1',
          'name': 'beta',
          'latestVersion': {
            'version': '1-beta3',
            'files': [
              {'gameVersion': '2.9.5-2.9.8'},
              {'gameVersion': '3.1.0-3.4.0'},
            ],
          },
        });
        expect(await asked(iridium, target(), beta), '3.1.0-3.4.0');
      });

      for (final (label, covered, not) in [
        ('2.9.5-2.9.8', ['2.9.5', '2.9.7', '2.9.8'], ['2.9.4', '2.9.10', '3.4.0']),
        ('>=3.1.0', ['3.1.0', '3.4.0', '3.10.0', '4.0.0'], ['3.0.9', '2.9.8']),
        ('2.9.8+', ['2.9.8', '3.4.0'], ['2.9.7']),
        ('3.3.1-3.4.x', ['3.3.1', '3.4.0', '3.4.12'], ['3.3.0', '3.5.0']),
        ('3.4.0', ['3.4.0'], ['3.4.1', '3.3.0']),
        ('2.9.5-2.9.8, 3.1.0-3.4.0', ['2.9.6', '3.4.0'], ['3.0.0', '3.4.1']),
        ('any', [], ['3.4.0']),
      ]) {
        test('label $label', () async {
          final e = listed([
            {'gameVersion': '1.0.0'},
            {'gameVersion': label},
          ]);
          for (final v in covered) {
            expect(await asked(e, target(gameVersion: v)), label, reason: v);
          }
          // No file for this game: the version itself, as without labels.
          for (final v in not) {
            expect(await asked(e, target(gameVersion: v)), v, reason: v);
          }
        });
      }

      test('the label starting nearest the installed version wins', () async {
        for (final labels in [
          ['2.9.8+', '>=3.1.0'],
          ['>=3.1.0', '2.9.8+'],
        ]) {
          final e = listed([for (final l in labels) {'gameVersion': l}]);
          expect(await asked(e, target()), '>=3.1.0');
          expect(await asked(e, target(gameVersion: '3.0.0')), '2.9.8+');
        }
      });

      test("another loader's or platform's file doesn't count", () async {
        final e = listed([
          {'loader': 'melonloader', 'gameVersion': '3.4.0'},
          {'loader': 'umm', 'platform': 'windows', 'gameVersion': '3.3.0-3.4.0'},
          {'loader': 'umm', 'platform': 'macos', 'gameVersion': '>=3.1.0'},
        ]);
        expect(await asked(e, target()), '>=3.1.0');
        expect(await asked(e, target(melon: true)), '3.4.0');
        expect(await asked(e, target(platform: 'linux', gameVersion: '3.3.5')), '3.3.5');
      });

      // Linux tells only the major version.
      test('an unknown installed version goes by the major one', () async {
        expect(await asked(iridium, target(gameVersion: null)), '>=3.1.0');
        expect(await asked(iridium, target(isV2: true, gameVersion: null)), '2.9.5-2.9.8');
      });

      test('without labels nothing changes', () async {
        final e = listed([{'loader': 'umm'}]);
        expect(await asked(e, target()), '3.4.0');
        expect(await asked(e, target(gameVersion: null)), isNull);
      });
    });

    group('TUF links', () {
      // [platform]: the latest release's platformDownloadUrls; [assets]: the
      // GitHub release's file names, served from [host].
      const dl = 'https://github.com/o/r/releases/download/v1';
      void serveTuf(
              {Map<String, String>? platform,
              List<String> assets = const [],
              String host = dl}) =>
          httpClient = MockClient((req) async {
            requested.add(req.url);
            if (req.url.host == 'api.tuforums.com') {
              return http.Response(
                  jsonEncode({
                    'mod': {
                      'latestVersion': {'platformDownloadUrls': platform},
                    },
                  }),
                  200);
            }
            if (req.url.host == 'api.github.com') {
              return http.Response(
                  jsonEncode({
                    'tag_name': 'v1',
                    'assets': [
                      for (final a in assets)
                        {'name': a, 'browser_download_url': '$host/$a'},
                    ],
                  }),
                  200);
            }
            return http.Response.bytes(
                zip({'Folder/Info.json': '{"Id":"Folder"}', 'Folder/M.dll': 'a'}), 200);
          });
      final page = Catalog.merge([], [], [], const [
        TufMod(
            slug: 'tp',
            name: 'TP',
            version: '1',
            downloadUrl: 'https://github.com/o/r/releases/tag/v1'),
      ]).find('tp')!;

      test('a GitHub release page installs its zip for this platform', () async {
        serveTuf(assets: ['TP-windows.zip', 'TP-macOS.zip', 'TP-linux.zip', 'TP.pdb']);
        await ModOps.install(page, target());
        expect(requested.map((u) => u.toString()), [
          'https://api.tuforums.com/v2/mods/tp',
          'https://api.github.com/repos/o/r/releases/tags/v1',
          '$dl/TP-macOS.zip',
        ]);
        requested.clear();
        await ModOps.install(page, target(platform: 'linux'));
        expect(requested.last.toString(), '$dl/TP-linux.zip');
      });

      // Iridium's release on TUF: one zip per major game version.
      test("a release's zip for the installed major version wins", () async {
        const files = ['Iridium_2.1.1+adofai_v2.zip', 'Iridium_2.1.1+adofai_v3.zip'];
        for (final assets in [files, files.reversed.toList()]) {
          serveTuf(assets: assets);
          await ModOps.install(page, target());
          expect(requested.last.pathSegments.last, 'Iridium_2.1.1+adofai_v3.zip');
          await ModOps.install(page, target(isV2: true, gameVersion: '2.9.8'));
          expect(requested.last.pathSegments.last, 'Iridium_2.1.1+adofai_v2.zip');
        }
      });

      test('a release asset outside github.com is refused', () {
        serveTuf(assets: ['TP.zip'], host: 'https://elsewhere.example/v1');
        expect(ModOps.install(page, target()),
            throwsA(isA<ModOpsException>().having((x) => x.message, 'message',
                "TP's GitHub release links its .zip outside github.com.")));
        expect(requested.map((u) => u.host), isNot(contains('elsewhere.example')));
      });

      test('a GitHub release without a zip is refused plainly', () {
        serveTuf(assets: ['TP.dll']);
        expect(ModOps.install(page, target()),
            throwsA(isA<ModOpsException>().having(
                (x) => x.message, 'message', "No .zip in TP's GitHub release")));
      });

      test("a GitHub release that can't be read is refused plainly", () {
        httpClient = MockClient((req) async => req.url.host == 'api.github.com'
            ? http.Response('{"message":"Not Found"}', 404)
            : http.Response('{}', 200));
        expect(ModOps.install(page, target()),
            throwsA(isA<ModOpsException>().having((x) => x.message, 'message',
                "Couldn't read TP's GitHub release: HTTP 404.")));
      });

      // GitHub answering [respond] to the release request.
      void github(Future<http.Response> Function() respond) =>
          httpClient = MockClient((req) async =>
              req.url.host == 'api.github.com' ? respond() : http.Response('{}', 200));
      Matcher refused(String message) => throwsA(isA<ModOpsException>()
          .having((x) => x.message, 'message', message));

      test('GitHub rate-limiting is said plainly', () async {
        for (final code in [403, 429]) {
          github(() async => http.Response('{"message":"API rate limit exceeded"}', code));
          await expectLater(ModOps.install(page, target()),
              refused('GitHub is rate-limiting downloads; try again in a few minutes.'));
        }
      });

      test('a GitHub release that is not one is refused plainly', () async {
        for (final body in ['<html>oops</html>', '[]', '{"assets": 5}']) {
          github(() async => http.Response(body, 200));
          await expectLater(ModOps.install(page, target()),
              refused("Couldn't read TP's GitHub release."), reason: body);
        }
      });

      test('GitHub not answering is said plainly', () {
        github(() async => throw TimeoutException('slow'));
        expect(ModOps.install(page, target()), refused("GitHub didn't answer in time."));
      });

      test("the latest release's link for this platform wins", () async {
        serveTuf(platform: {'macos': 'https://cdn/tp-mac.zip', 'windows': 'https://cdn/w.zip'});
        await ModOps.install(page, target());
        expect(requested.last.toString(), 'https://cdn/tp-mac.zip');
        // No Linux link: the listed one, resolved as before.
        serveTuf(platform: {'macos': 'https://cdn/tp-mac.zip'}, assets: ['TP.zip']);
        await ModOps.install(page, target(platform: 'linux'));
        expect(requested.last.toString(), '$dl/TP.zip');
      });

      test("TUF's detail being down falls back to the listed link", () async {
        final tz = Catalog.merge([], [], [], const [
          TufMod(slug: 'tz', name: 'TZ', downloadUrl: 'https://g/tz.zip'),
        ]).find('tz')!;
        httpClient = MockClient((req) async {
          requested.add(req.url);
          return req.url.host == 'api.tuforums.com'
              ? http.Response('down', 503)
              : http.Response.bytes(zip({'Folder/M.dll': 'a'}), 200);
        });
        await ModOps.install(tz, target());
        expect(requested.last.toString(), 'https://g/tz.zip');
      });
    });

    test('refuses jalib on UMM', () {
      expect(
          ModOps.install(catalog.find('j')!, target()),
          throwsA(predicate((e) =>
              e.toString() ==
              'j depends on JALib, which works under Celestine or NeoUMM, or MelonLoader on macOS. '
                  'Switch with `cmm reinstall --celestine`.')));
    });

    // Not "switch to MelonLoader": that is the loader it is already under.
    test('refuses jalib under MelonLoader on Linux, pointing at Celestine', () {
      expect(
          ModOps.install(catalog.find('j')!, target(melon: true, platform: 'linux')),
          throwsA(predicate((e) =>
              e.toString() ==
              'j depends on JALib, which works under Celestine or NeoUMM. '
                  'Switch with `cmm reinstall --celestine`.')));
    });

    test('installs jalib under Celestine on Linux', () async {
      final e = await ModOps.install(catalog.find('j')!, target(celestine: true, platform: 'linux'));
      expect(e.paths, isNotEmpty);
    });

    test('installs jalib under MelonLoader into UMMMods', () async {
      final e = await ModOps.install(catalog.find('j')!, target(melon: true));
      expect(e.paths, ['UMMMods/Folder']);
    });

    test('refuses a v2:false mod on v2', () {
      expect(ModOps.install(catalog.find('old')!, target(isV2: true)),
          throwsA(predicate((e) => e.toString() == "old isn't available for game v2.")));
    });

    test('ml-only modlist mod refused on UMM', () {
      expect(
          ModOps.install(catalog.find('mlonly')!, target()),
          throwsA(predicate((e) =>
              e.toString() == 'mlonly needs MelonLoader. Switch with `cmm reinstall --ml`.')));
    });

    test('ml install of ml-native mod requests melonloader and lands in Mods', () async {
      final e = await ModOps.install(catalog.find('mlonly')!, target(melon: true));
      expect(requested.single.queryParameters['loader'], 'melonloader');
      expect(e.source, 'modlist.org');
      expect(e.version, '1');
      expect(File(p.join(game, 'Mods', 'Folder', 'M.dll')).existsSync(), isTrue);
    });

    test('ml install of umm-capable mod goes to UMMMods', () async {
      await ModOps.install(catalog.find('both')!, target(melon: true));
      expect(requested.single.queryParameters['loader'], 'umm');
      expect(Directory(p.join(game, 'UMMMods', 'Folder')).existsSync(), isTrue);
    });

    test('Celestine takes every kind, all in Mods/', () async {
      final t = target(celestine: true);
      for (final s in ['j', 'mlonly', 'both', 'ours']) {
        expect(ModOps.neededLoader(catalog.find(s)!, t), isNull);
      }
      expect((await ModOps.install(catalog.find('j')!, t)).paths, ['Mods/Folder']);
      requested.clear();
      expect((await ModOps.install(catalog.find('mlonly')!, t)).paths, ['Mods/Folder']);
      expect(requested.single.queryParameters['loader'], 'melonloader');
      requested.clear();
      // A mod with both builds comes as its UMM one.
      expect((await ModOps.install(catalog.find('both')!, t)).paths, ['Mods/Folder']);
      expect(requested.single.queryParameters['loader'], 'umm');
    });

    test('modlist-only loose-file mod lands in <modsDir>/<slug>', () async {
      httpClient = MockClient(
          (_) async => http.Response.bytes(zip({'Info.json': '{}', 'M.dll': 'a'}), 200));
      final c = Catalog.merge(
          [], [const ModlistMod(slug: 'loose', name: 'Loose / Mod', version: '1')]);
      final e = await ModOps.install(c.find('loose')!, target());
      expect(e.paths, ['Mods/loose']);
      expect(File(p.join(game, 'Mods', 'loose', 'M.dll')).existsSync(), isTrue);
    });
  });

  group('remove', () {
    void mod(String rel) {
      Directory(p.join(game, rel)).createSync(recursive: true);
      File(p.join(game, rel, 'M.dll')).writeAsStringSync('a');
    }

    test('deletes recorded paths and drops the entry', () {
      mod('Mods/Folder');
      final r = AmmRecord()
        ..mods['ours'] = const RecordEntry(source: 'mods.json', paths: ['Mods/Folder']);
      expect(ModOps.remove('ours', r, game), ['Mods/Folder']);
      expect(Directory(p.join(game, 'Mods', 'Folder')).existsSync(), isFalse);
      expect(r.mods, isEmpty);
    });

    test('also removes UserLibs only the removed mod used; revert restores', () {
      void dll(String rel, String text) => File(p.join(game, rel))
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      const z = '\x00';
      dll('Mods/Foo/Foo.dll',
          '${z}PrismLib$z${z}Shared$z${z}UnityModManager$z${z}0Harmony$z${z}Owned$z');
      dll('UMMMods/Bar/Bar.dll', '${z}Shared$z');
      for (final l in ['PrismLib', 'Shared', 'UnityModManager', '0Harmony', 'Owned']) {
        dll('UserLibs/$l.dll', 'lib');
      }
      final r = AmmRecord()
        ..mods['foo'] = const RecordEntry(source: 'mods.json', paths: ['Mods/Foo'])
        ..mods['owner'] =
            const RecordEntry(source: 'mods.json', paths: ['UserLibs/Owned.dll']);
      r.save(game);
      expect(ModOps.remove('foo', r, game), ['Mods/Foo', 'UserLibs/PrismLib.dll']);
      expect(File(p.join(game, 'UserLibs', 'PrismLib.dll')).existsSync(), isFalse);
      for (final l in ['Shared', 'UnityModManager', '0Harmony', 'Owned']) {
        expect(File(p.join(game, 'UserLibs', '$l.dll')).existsSync(), isTrue, reason: l);
      }
      Journal.revert(game, Journal.list(game).first.id);
      expect(File(p.join(game, 'UserLibs', 'PrismLib.dll')).existsSync(), isTrue);
      expect(File(p.join(game, 'Mods', 'Foo', 'Foo.dll')).existsSync(), isTrue);
    });

    test('--keep archives', () {
      mod('Mods/Folder');
      final r = AmmRecord()
        ..mods['ours'] = const RecordEntry(source: 'mods.json', paths: ['Mods/Folder']);
      ModOps.remove('ours', r, game, keep: true);
      expect(Directory(p.join(game, 'Mods', 'Folder')).existsSync(), isFalse);
      expect(ModStore.scanArchived().map((a) => a.name), isNotEmpty);
    });

    // A recorded mod with several paths (a MelonLoader dll plus UserLibs).
    AmmRecord multiPath() {
      File(p.join(game, 'Mods', 'B.dll'))
        ..createSync(recursive: true)
        ..writeAsStringSync('b');
      File(p.join(game, 'UserLibs', 'L.dll'))
        ..createSync(recursive: true)
        ..writeAsStringSync('l');
      return AmmRecord()
        ..mods['both'] = const RecordEntry(
            source: 'modlist.org', version: '1', paths: ['Mods/B.dll', 'UserLibs/L.dll']);
    }

    test('--keep archives a recorded mod as one entry that restores its record', () {
      final r = multiPath();
      ModOps.remove('both', r, game, keep: true, name: 'Both');
      expect(r.mods, isEmpty);
      expect(File(p.join(game, 'UserLibs', 'L.dll')).existsSync(), isFalse);
      final a = ModStore.scanArchived().single;
      expect(a.name, 'Both');

      final back = AmmRecord();
      ModOps.restore(a, back, game);
      expect(File(p.join(game, 'Mods', 'B.dll')).readAsStringSync(), 'b');
      expect(File(p.join(game, 'UserLibs', 'L.dll')).readAsStringSync(), 'l');
      expect(back.mods['both']!.version, '1');
      expect(back.mods['both']!.paths, ['Mods/B.dll', 'UserLibs/L.dll']);
      expect(ModStore.scanArchived(), isEmpty);
    });

    test('turnOff archives a recorded mod and history lists it', () {
      final r = multiPath();
      final paths = ModOps.turnOff('both', r, game);
      expect(paths, ['Mods/B.dll', 'UserLibs/L.dll']);
      expect(r.mods, isEmpty);
      expect(AmmRecord.load(game).mods, isEmpty);
      expect(File(p.join(game, 'Mods', 'B.dll')).existsSync(), isFalse);
      expect(ModStore.scanArchived().single.slug, 'both');
      expect(Journal.list(game).single.description, 'Turn off both');
      // Revert puts the files back and drops the archive entry.
      Journal.revert(game, Journal.list(game).first.id);
      expect(File(p.join(game, 'Mods', 'B.dll')).readAsStringSync(), 'b');
      expect(ModStore.scanArchived(), isEmpty);
    });

    test('turnOff archives an unrecorded mod', () {
      mod('Mods/Hand');
      ModOps.turnOff('hand', AmmRecord(), game);
      expect(Directory(p.join(game, 'Mods', 'Hand')).existsSync(), isFalse);
      expect(ModStore.scanArchived(), hasLength(1));
      Journal.revert(game, Journal.list(game).first.id);
      expect(File(p.join(game, 'Mods', 'Hand', 'M.dll')).existsSync(), isTrue);
      expect(ModStore.scanArchived(), isEmpty);
    });

    test('turnOn restores it and revert undoes the restore', () {
      final r = multiPath();
      ModOps.turnOff('both', r, game);
      final key = ModStore.scanArchived().single.key;
      final back = AmmRecord.load(game);
      ModOps.turnOn(key, back, game);
      expect(File(p.join(game, 'Mods', 'B.dll')).readAsStringSync(), 'b');
      expect(ModStore.scanArchived(), isEmpty);
      expect(AmmRecord.load(game).mods['both']!.version, '1');
      expect(Journal.list(game).first.description, 'Turn on both');
      Journal.revert(game, Journal.list(game).first.id);
      expect(File(p.join(game, 'Mods', 'B.dll')).existsSync(), isFalse);
      expect(ModStore.scanArchived().single.key, key);
      expect(AmmRecord.load(game).mods, isEmpty);
    });

    test('turnOn with an unknown key throws', () {
      expect(() => ModOps.turnOn('nope', AmmRecord(), game),
          throwsA(isA<ModOpsException>()));
    });

    test('restore refuses to overwrite a mod installed there since', () {
      final r = multiPath();
      ModOps.remove('both', r, game, keep: true);
      final a = ModStore.scanArchived().single;
      final now = multiPath();
      expect(() => ModOps.restore(a, now, game), throwsA(isA<ModOpsException>()));
      expect(ModStore.scanArchived(), hasLength(1));
      expect(File(p.join(game, 'Mods', 'B.dll')).existsSync(), isTrue);
    });

    test('matches unrecorded folder by name', () {
      mod('Mods/Quartz');
      expect(ModOps.remove('quartz', AmmRecord(), game), ['Mods/Quartz']);
      expect(Directory(p.join(game, 'Mods', 'Quartz')).existsSync(), isFalse);
    });

    test("an unrecorded DLL goes with the folder of its name beside it", () {
      File(p.join(game, 'Mods/X.dll')).createSync(recursive: true);
      File(p.join(game, 'Mods/X/lib.dll')).createSync(recursive: true);
      expect(ModOps.remove('x', AmmRecord(), game), unorderedEquals(['Mods/X', 'Mods/X.dll']));
    });

    test('remove by folder name drops the owning record entry', () {
      mod('Mods/Quartz');
      final r = AmmRecord()
        ..mods['quartz-ml'] =
            const RecordEntry(source: 'modlist.org', paths: ['Mods/Quartz'])
        ..mods['other'] = const RecordEntry(source: 'modlist.org', paths: ['Mods/Other']);
      expect(ModOps.remove('quartz', r, game), ['Mods/Quartz']);
      expect(r.mods.keys, ['other']);
    });

    test('remove refuses record paths outside the game folder', () {
      final f = File(p.join(root.path, 'outside.txt'))..writeAsStringSync('x');
      final r = AmmRecord()
        ..mods['ours'] = const RecordEntry(source: 'mods.json', paths: ['../outside.txt']);
      expect(() => ModOps.remove('ours', r, game),
          throwsA(isA<ModOpsException>()));
      expect(f.existsSync(), isTrue);
    });

    test('remove refuses absolute record paths', () {
      final f = File(p.join(root.path, 'outside.txt'))..writeAsStringSync('x');
      final r = AmmRecord()
        ..mods['ours'] = RecordEntry(source: 'mods.json', paths: [f.path]);
      expect(() => ModOps.remove('ours', r, game), throwsA(isA<ModOpsException>()));
      expect(f.existsSync(), isTrue);
    });

    test('a path removes that unrecorded copy, not the recorded mod of that name', () {
      mod('UMMMods/Quartz');
      mod('Mods/Quartz.dll'); // a folder, as mod() makes
      final r = AmmRecord()
        ..mods['quartz'] =
            const RecordEntry(source: 'modlist.org', paths: ['Mods/Quartz.dll']);
      expect(ModOps.remove('UMMMods/Quartz', r, game), ['UMMMods/Quartz']);
      expect(Directory(p.join(game, 'UMMMods', 'Quartz')).existsSync(), isFalse);
      expect(Directory(p.join(game, 'Mods', 'Quartz.dll')).existsSync(), isTrue);
      expect(r.mods.keys, ['quartz']);
    });

    test('a path a record owns, or nothing installed, is refused', () {
      mod('Mods/Quartz.dll');
      final r = AmmRecord()
        ..mods['quartz'] =
            const RecordEntry(source: 'modlist.org', paths: ['Mods/Quartz.dll']);
      expect(() => ModOps.remove('Mods/Quartz.dll', r, game), throwsA(isA<ModOpsException>()));
      expect(() => ModOps.remove('Mods/Nope', r, game), throwsA(isA<ModOpsException>()));
      expect(Directory(p.join(game, 'Mods', 'Quartz.dll')).existsSync(), isTrue);
    });

    test('turns off the mod a load report calls by its display name', () {
      mod('Mods/CourseMod');
      File(p.join(game, 'Mods', 'CourseMod', 'Info.json'))
          .writeAsStringSync('{"Id":"CourseMod","DisplayName":"Course Mod"}');
      expect(ModOps.turnOff('Course Mod', AmmRecord(), game), ['Mods/CourseMod']);
      expect(ModStore.scanArchived(), hasLength(1));
    });

    test('a recorded mod turned off by another of its names keeps its record', () {
      mod('Mods/B_1.0');
      File(p.join(game, 'Mods', 'B_1.0', 'Info.json'))
          .writeAsStringSync('{"Id":"BId","DisplayName":"The B"}');
      for (final name in ['The B', 'BId', 'b_1.0']) {
        final r = AmmRecord()
          ..mods['both'] = const RecordEntry(
              source: 'modlist.org', version: '1', paths: ['Mods/B_1.0']);
        ModOps.turnOff(name, r, game);
        expect(r.mods, isEmpty);
        final back = AmmRecord();
        ModOps.turnOn(ModStore.scanArchived().single.key, back, game);
        expect(back.mods['both']?.version, '1', reason: name);
      }
    });

    test('throws when nothing matches', () {
      expect(() => ModOps.remove('zzz', AmmRecord(), game),
          throwsA(predicate((e) => e.toString() == 'No installed mod matches "zzz".')));
    });
  });

  group('branches', () {
    const alpha = ModlistBranch(id: 'a1', name: 'alpha', isBeta: true, version: '3.0-a7');

    test('install on a branch asks for it and records it', () async {
      final e = await ModOps.install(catalog.find('both')!, target(), branch: alpha);
      expect(requested.last.queryParameters['branch'], 'a1');
      expect(e.version, '3.0-a7');
      expect(e.branch, 'alpha');
      expect(RecordEntry.fromJson(e.toJson()).branch, 'alpha');
    });

    test('a branch overrides mods.json for a mod modlist.org also lists', () async {
      final c = Catalog.merge(
          [const Mod(id: 'Q', slug: 'q', url: 'https://x/q.zip', version: '1')],
          [theirs('q', version: '1')]);
      final e = await ModOps.install(c.find('q')!, target(), branch: alpha);
      expect(requested.last.host, 'modlist.org');
      expect(e.source, 'modlist.org');
    });

    test('refuses a branch for a mod modlist.org does not list', () {
      final t = Catalog.merge([], [], [], const [TufMod(slug: 't', name: 'T')]).find('t')!;
      expect(() => ModOps.install(t, target(), branch: alpha),
          throwsA(isA<ModOpsException>()));
    });

    test('upgrades follows the recorded branch, and skips it when unknown', () {
      final r = AmmRecord()
        ..mods['both'] = const RecordEntry(
            source: 'modlist.org', version: '3.0-a6', paths: ['Mods/b'], branch: 'alpha');
      Directory(p.join(game, 'Mods', 'b')).createSync(recursive: true);
      expect(ModOps.upgrades(catalog, r, [], target()).upgrades, isEmpty);
      final ups = ModOps.upgrades(catalog, r, [], target(), branches: {'both': alpha}).upgrades;
      expect(ups.single.to, '3.0-a7');
      expect(ups.single.branch, alpha);
    });
  });

  group('versions', () {
    const gh = Mod(id: 'Gh', slug: 'gh', url: 'https://x/gh.zip', version: '2.0',
        repo: 'o/gh', asset: r'(?i)^gh-.*\.zip$');
    final releases = jsonEncode([
      {'tag_name': 'v2.0', 'prerelease': false, 'assets': [
        {'name': 'Gh-2.0.zip', 'browser_download_url': 'https://github.com/o/gh/releases/download/v2.0/Gh-2.0.zip'},
        {'name': 'notes.txt', 'browser_download_url': 'https://github.com/o/gh/releases/download/v2.0/notes.txt'},
      ]},
      {'tag_name': 'v2.1-b1', 'prerelease': true, 'assets': [
        {'name': 'gh-2.1-b1.zip', 'browser_download_url': 'https://github.com/o/gh/releases/download/v2.1-b1/gh-2.1-b1.zip'},
      ]},
      {'tag_name': 'v1.9', 'draft': true, 'assets': [
        {'name': 'gh-1.9.zip', 'browser_download_url': 'https://github.com/o/gh/releases/download/v1.9/gh-1.9.zip'},
      ]},
      {'tag_name': 'v1.8', 'assets': [
        {'name': 'gh-1.8.zip', 'browser_download_url': 'https://evil.example/gh-1.8.zip'},
      ]},
      {'tag_name': 'v1.0', 'assets': [{'name': 'other.zip', 'browser_download_url': 'https://github.com/o/gh/x/other.zip'}]},
    ]);
    setUp(() {
      GithubRelease.proxy = ''; // release_test covers the proxy
      addTearDown(() => GithubRelease.proxy = releasesProxy);
      httpClient = MockClient((req) async {
        requested.add(req.url);
        if (req.url.host == 'api.github.com') return http.Response(releases, 200);
        return http.Response.bytes(zip({'Gh/Info.json': '{"Id":"Gh"}', 'Gh/M.dll': 'a'}), 200);
      });
    });

    test('lists the releases with a matching github.com asset, drafts left out', () async {
      final c = Catalog.merge([gh], []);
      final v = await ModOps.versions(c.find('gh')!, target());
      expect(requested.single.path, '/repos/o/gh/releases');
      expect(v.map((x) => (x.tag, x.version, x.beta)), [('v2.0', '2.0', false), ('v2.1-b1', '2.1-b1', true)]);
      expect(v.first.url, 'https://github.com/o/gh/releases/download/v2.0/Gh-2.0.zip');
    });

    test('none for a mod with no repo, or pinned to its v2 link', () async {
      expect(await ModOps.versions(catalog.find('ours')!, target()), isEmpty);
      const pinned = Mod(id: 'P', slug: 'p', url: 'https://x/p.zip', urlV2: 'https://x/p2.zip',
          repo: 'o/p', asset: r'^p\.zip$');
      expect(await ModOps.versions(Catalog.merge([pinned], []).find('p')!, target(isV2: true)), isEmpty);
      expect(requested, isEmpty);
    });

    test('MelonLoader takes the Melon repo and asset', () async {
      const both = Mod(id: 'B', slug: 'b', url: 'https://x/b.zip', urlMelon: 'https://x/bm.zip',
          repo: 'o/b', asset: r'^nope$', repoMelon: 'o/gh', assetMelon: r'^gh-');
      final v = await ModOps.versions(Catalog.merge([both], []).find('b')!, target(melon: true));
      expect(requested.single.path, '/repos/o/gh/releases');
      expect(v.map((x) => x.tag), ['v2.1-b1']);
    });

    test('Celestine, which loads both, takes the newer build', () async {
      Mod two(String umm, String melon) => Mod(id: 'B', slug: 'b', url: 'https://x/b.zip', version: umm,
          urlMelon: 'https://x/bm.zip', versionMelon: melon,
          repo: 'o/b', asset: r'^nope$', repoMelon: 'o/gh', assetMelon: r'^gh-');
      final newer = Catalog.merge([two('1.7.0', '2.0.5')], [theirs('b', version: '2.0.4')]).find('b')!;
      final e = await ModOps.install(newer, target(celestine: true));
      expect((requested.single.path, e.version), ('/bm.zip', '2.0.5'));
      expect(ModOps.versionFor(newer, target(celestine: true)), '2.0.5');
      expect(ModOps.versionFor(newer, target()), '1.7.0', reason: 'what UMM gets, not what modlist.org has');
      expect((await ModOps.versions(newer, target(celestine: true))).map((x) => x.tag), ['v2.1-b1']);

      final same = Catalog.merge([two('3.0.2', '3.0.2')], []).find('b')!;
      requested.clear();
      await ModOps.install(same, target(celestine: true));
      expect(requested.single.path, '/b.zip');

      final r = AmmRecord()
        ..mods['b'] = const RecordEntry(source: 'mods.json', version: '1.7.0', paths: ['Mods/B_1.7.0']);
      final up = ModOps.upgrades(Catalog([newer]), r, [], target(celestine: true)).upgrades.single;
      expect((up.from, up.to), ('1.7.0', '2.0.5'));
      expect(ModOps.upgrades(Catalog([newer]), r, [], target()).upgrades, isEmpty);
    });

    test('install of a version fetches and records that one', () async {
      final c = Catalog.merge([gh], []);
      final v = (await ModOps.versions(c.find('gh')!, target())).last;
      final e = await ModOps.install(c.find('gh')!, target(), version: v);
      expect(requested.last.toString(), v.url);
      expect(e.version, '2.1-b1');
    });
  });

  group('upgrades', () {
    test('offers differing version only', () {
      final r = AmmRecord()
        ..mods['ours'] = const RecordEntry(
            source: 'mods.json', version: '1.0', paths: ['Mods/Folder'])
        ..mods['both'] = const RecordEntry(
            source: 'modlist.org', version: '0', paths: ['UMMMods/B'])
        ..mods['mlonly'] = const RecordEntry(
            source: 'modlist.org', version: '1', paths: ['Mods/ML']);
      final s = ModOps.upgrades(catalog, r, [], target());
      expect(s.upgrades.map((u) => u.entry.slug), ['both']);
      expect(s.upgrades.single.from, '0');
      expect(s.upgrades.single.to, '1');
      expect(s.upgrades.single.oldPaths, ['UMMMods/B']);
    });

    test('matches unrecorded folders and lists the rest as unknown', () {
      final a = Directory(p.join(game, 'Mods', 'OursDir'))..createSync(recursive: true);
      File(p.join(a.path, 'Info.json')).writeAsStringSync('{"Id":"ours","Version":"0.5"}');
      final b = Directory(p.join(game, 'Mods', 'Mystery'))..createSync(recursive: true);
      File(p.join(b.path, 'Info.json')).writeAsStringSync('{"Id":"mystery"}');
      final s = ModOps.upgrades(catalog, AmmRecord(), ModStore.scanInstalled(), target());
      expect(s.upgrades.map((u) => u.entry.slug), ['ours']);
      expect(s.unknown, ['Mystery']);
    });

    test('an older catalog version is not offered as an update', () {
      final a = Directory(p.join(game, 'Mods', 'OursDir'))..createSync(recursive: true);
      File(p.join(a.path, 'Info.json')).writeAsStringSync('{"Id":"ours","Version":"3.0.0-alpha-7"}');
      final r = AmmRecord()
        ..mods['both'] = const RecordEntry(
            source: 'modlist.org', version: '2', paths: ['UMMMods/B']);
      expect(ModOps.upgrades(catalog, r, ModStore.scanInstalled(), target()).upgrades, isEmpty);
    });

    /// The updates offered for a mod recorded at [recorded] whose own
    /// Info.json says [own], when the catalog has [latest].
    List<Upgrade> offered(String recorded, String own, String latest) {
      File(p.join(game, 'Mods', 'B', 'Info.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('{"Id":"B","Version":"$own"}');
      final r = AmmRecord()
        ..mods['both'] = RecordEntry(
            source: 'modlist.org', version: recorded, paths: ['Mods/B'], branch: 'alpha');
      return ModOps.upgrades(catalog, r, ModStore.scanInstalled(), target(), branches: {
        'both': ModlistBranch(id: 'a1', name: 'alpha', isBeta: true, version: latest)
      }).upgrades;
    }

    test('a version copied in by hand over a recorded mod is not offered again', () {
      expect(offered('1.0.0-a10', '1.0.0-a12', '1.0.0-a12'), isEmpty);
      expect(offered('1.0.0-a10', '1.0.0-a11', '1.0.0-a12').single.to, '1.0.0-a12');
    });

    test("a mod's own version that is vaguer or ahead hides no update", () {
      expect(offered('1.0.0-a12', '1.0.0', '1.0.0').single.to, '1.0.0');
      expect(offered('1.5', '2.0', '1.6').single.to, '1.6');
    });

    test('upgrades skips entries whose files are gone', () {
      (AmmRecord()
            ..mods['both'] = const RecordEntry(
                source: 'modlist.org', version: '0', paths: ['UMMMods/B']))
          .save(game);
      expect(ModOps.upgrades(catalog, AmmRecord.load(game), [], target()).upgrades,
          isEmpty);
    });

    test('an unrecorded JALib mod on disk is not offered', () {
      final d = Directory(p.join(game, 'Mods', 'JDir'))..createSync(recursive: true);
      File(p.join(d.path, 'Info.json')).writeAsStringSync('{"Id":"j","Version":"1"}');
      final s = ModOps.upgrades(catalog, AmmRecord(), ModStore.scanInstalled(), target());
      expect(s.upgrades, isEmpty);
    });

    test('upgrade keeps the old mod when the download fails', () async {
      final old = Directory(p.join(game, 'Mods', 'Old'))..createSync(recursive: true);
      final u = Upgrade(
          entry: catalog.find('fail')!, from: '1', to: '2', oldPaths: ['Mods/Old']);
      await expectLater(ModOps.upgrade(u, target()), throwsA(isA<ModDownloadException>()));
      expect(old.existsSync(), isTrue);
    });

    test('upgrade keeps the old mod when the download is not a zip', () async {
      httpClient = MockClient((_) async => http.Response('<html>nope</html>', 200));
      final old = Directory(p.join(game, 'Mods', 'Old'))..createSync(recursive: true);
      final f = File(p.join(old.path, 'M.dll'))..writeAsStringSync('a');
      final u = Upgrade(
          entry: catalog.find('ours')!, from: '0', to: 'v1.0', oldPaths: ['Mods/Old']);
      await expectLater(ModOps.upgrade(u, target()), throwsA(isA<ModDownloadException>()));
      expect(f.existsSync(), isTrue);
    });

    test('upgrade replaces old paths after download', () async {
      final old = Directory(p.join(game, 'Mods', 'Old'))..createSync(recursive: true);
      final u = Upgrade(
          entry: catalog.find('ours')!, from: '0', to: 'v1.0', oldPaths: ['Mods/Old']);
      final e = await ModOps.upgrade(u, target());
      expect(old.existsSync(), isFalse);
      expect(e.paths, ['Mods/Folder']);
    });

    void serve(Map<String, String> files) =>
        httpClient = MockClient((_) async => http.Response.bytes(zip(files), 200));
    String read(String rel) => File(p.join(game, rel)).readAsStringSync();
    void write(String rel, String s) => File(p.join(game, rel))
      ..createSync(recursive: true)
      ..writeAsStringSync(s);
    bool backupLeft() =>
        Directory(p.join(game, '.amm', 'backup', 'ours')).existsSync();

    test('upgrade keeps Settings.xml and drops the old dll', () async {
      write('UMMMods/X/Info.json', '{"Id":"X","Version":"0"}');
      write('UMMMods/X/X.dll', 'old');
      write('UMMMods/X/Gone.dll', 'old');
      write('UMMMods/X/Settings.xml', '<mine/>');
      serve({'X/Info.json': '{"Id":"X","Version":"1"}', 'X/X.dll': 'new'});
      final u = Upgrade(
          entry: catalog.find('ours')!, from: '0', to: 'v1.0', oldPaths: ['UMMMods/X']);
      final e = await ModOps.upgrade(u, target(melon: true));
      expect(e.paths, ['UMMMods/X']);
      expect(read('UMMMods/X/Settings.xml'), '<mine/>');
      expect(read('UMMMods/X/X.dll'), 'new');
      expect(read('UMMMods/X/Info.json'), contains('"1"'));
      expect(File(p.join(game, 'UMMMods/X/Gone.dll')).existsSync(), isFalse);
      expect(backupLeft(), isFalse);
    });

    test('upgrade keeps UserData files', () async {
      write('Mods/Q.dll', 'old');
      write('UserData/Q/config.json', 'mine');
      serve({'Mods/Q.dll': 'new', 'UserData/Q/config.json': 'default'});
      final u = Upgrade(
          entry: catalog.find('mlonly')!,
          from: '0',
          to: '1',
          oldPaths: ['Mods/Q.dll', 'UserData/Q']);
      final e = await ModOps.upgrade(u, target(melon: true));
      expect(e.paths, unorderedEquals(['Mods/Q.dll', 'UserData/Q']));
      expect(read('Mods/Q.dll'), 'new');
      expect(read('UserData/Q/config.json'), 'mine');
    });

    // PrismLib's PrismModHost layout: Mods/X.dll, Mods/XFiles/ (shipped), UserData/X/ (the player's).
    group('upgrade from a UMM folder to a MelonLoader build', () {
      const old = {
        'Info.json': '{"Id":"X","Version":"0"}',
        'X.dll': 'old',
        'X.dll.123.cache': 'old',
        'PrismLib.bundle': 'old',
        'Resources/a.ttf': 'old',
        'XLog.txt': 'log',
        'Settings.xml.tmp': 'half',
        'Settings.xml': '<mine/>',
        'keycounts.txt': '9',
        'Profiles/a.xml': 'a',
      };
      const build = {'Mods/X.dll': 'new', 'Mods/XFiles/Resources/a.ttf': 'new'};
      Future<RecordEntry> go(List<String> oldPaths) => ModOps.upgrade(
          Upgrade(entry: catalog.find('ours')!, from: '0', to: 'v1.0', oldPaths: oldPaths),
          target(melon: true));
      Map<String, String> under(String rel) => {
            if (Directory(p.join(game, rel)).existsSync())
              for (final f in Directory(p.join(game, rel)).listSync(recursive: true))
                if (f is File)
                  p.relative(f.path, from: p.join(game, rel)).replaceAll(r'\', '/'):
                      f.readAsStringSync()
          };
      void installOld([String at = 'UMMMods/X']) =>
          old.forEach((name, text) => write('$at/$name', text));

      test("the player's files move to UserData, and nothing else", () async {
        installOld();
        serve(build);
        final e = await go(['UMMMods/X']);
        expect(e.paths, unorderedEquals(['Mods/X.dll', 'Mods/XFiles']));
        expect(under('UserData/X'),
            {'Settings.xml': '<mine/>', 'keycounts.txt': '9', 'Profiles/a.xml': 'a'});
        expect(Directory(p.join(game, 'UMMMods/X')).existsSync(), isFalse);
      });

      test('found by the id in Info.json, whatever the folder is called', () async {
        installOld('UMMMods/OldName');
        serve(build);
        await go(['UMMMods/OldName']);
        expect(under('UserData/X')['Settings.xml'], '<mine/>');
      });

      test('settings already in UserData stay, unmixed', () async {
        installOld();
        write('UserData/X/Settings.xml', '<newer/>');
        serve(build);
        await go(['UMMMods/X']);
        expect(under('UserData/X'), {'Settings.xml': '<newer/>'});
      });

      test("another file already in UserData isn't overwritten", () async {
        installOld();
        write('UserData/X/keycounts.txt', '50');
        serve(build);
        await go(['UMMMods/X']);
        expect(under('UserData/X'),
            {'Settings.xml': '<mine/>', 'keycounts.txt': '50', 'Profiles/a.xml': 'a'});
      });

      test('undo brings the old folder back complete', () async {
        for (final had in [false, true]) {
          installOld();
          if (had) write('UserData/X/keycounts.txt', '50');
          serve(build);
          await go(['UMMMods/X']);
          Journal.revert(game, Journal.list(game).first.id);
          expect(under('UMMMods/X'), old);
          expect(under('UserData/X'), had ? {'keycounts.txt': '50'} : isEmpty);
          expect(under('Mods'), isEmpty);
        }
      });

      test('a build that keeps its files elsewhere gets nothing', () async {
        installOld();
        serve({'Mods/X.dll': 'new', 'UserData/Other/x': 'y'});
        await go(['UMMMods/X']);
        expect(under('UserData'), {'Other/x': 'y'});
      });

      test("the next MelonLoader build's own files are the new ones", () async {
        write('Mods/X.dll', 'old');
        write('Mods/XFiles/Resources/a.ttf', 'old');
        write('UserData/X/Settings.xml', '<mine/>');
        serve(build);
        await go(['Mods/X.dll', 'Mods/XFiles']);
        expect(under('Mods'), {'X.dll': 'new', 'XFiles/Resources/a.ttf': 'new'});
        expect(under('UserData/X'), {'Settings.xml': '<mine/>'});
      });
    });

    test('upgrade rolls back when install throws', () async {
      write('UMMMods/X/X.dll', 'old');
      write('UMMMods/X/Settings.xml', '<mine/>');
      serve({'../evil.txt': 'x'});
      final u = Upgrade(
          entry: catalog.find('ours')!, from: '0', to: 'v1.0', oldPaths: ['UMMMods/X']);
      await expectLater(
          ModOps.upgrade(u, target(melon: true)), throwsA(isA<ModDownloadException>()));
      expect(read('UMMMods/X/X.dll'), 'old');
      expect(read('UMMMods/X/Settings.xml'), '<mine/>');
      expect(backupLeft(), isFalse);
    });
  });

  group('installedItems', () {
    test('groups a recorded mod into one item with its record version', () {
      Directory(p.join(game, 'Mods', 'B')).createSync(recursive: true);
      File(p.join(game, 'Mods', 'B.dll')).writeAsStringSync('x');
      final r = AmmRecord()
        ..mods['both'] = const RecordEntry(
            source: 'modlist.org', version: '1', paths: ['Mods/B', 'Mods/B.dll']);
      final items = ModOps.installedItems(catalog, r, ModStore.scanInstalled(), game);
      expect(items, hasLength(1));
      expect(items.single.slug, 'both');
      expect(items.single.version, '1');
      expect(items.single.file, isNull);
    });

    test('shows the version copied in by hand over a recorded mod', () {
      String? shown(String own) {
        File(p.join(game, 'Mods', 'B', 'Info.json'))
          ..createSync(recursive: true)
          ..writeAsStringSync('{"Id":"B","Version":"$own"}');
        final r = AmmRecord()
          ..mods['both'] = const RecordEntry(
              source: 'modlist.org', version: '1.0.0-a10', paths: ['Mods/B']);
        return ModOps.installedItems(catalog, r, ModStore.scanInstalled(), game).single.version;
      }

      expect(shown('1.0.0-a12'), '1.0.0-a12');
      // Less than the record says, not another version.
      expect(shown('1.0.0'), '1.0.0-a10');
    });

    test('matches a hand-added folder by Id and keeps its path', () {
      final d = Directory(p.join(game, 'Mods', 'OursDir'))..createSync(recursive: true);
      File(p.join(d.path, 'Info.json')).writeAsStringSync('{"Id":"ours","Version":"0.5"}');
      final item =
          ModOps.installedItems(catalog, AmmRecord(), ModStore.scanInstalled(), game).single;
      expect(item.slug, 'ours');
      expect(item.entry, isNotNull);
      expect(item.version, '0.5');
      expect(item.file!.path, d.path);
    });

    test('lists a recorded mod with no path in the mods folders', () {
      File(p.join(game, 'UserLibs', 'L.dll'))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      final r = AmmRecord()
        ..mods['both'] = const RecordEntry(
            source: 'modlist.org', version: '1', paths: ['UserLibs/L.dll']);
      final item = ModOps.installedItems(catalog, r, ModStore.scanInstalled(), game).single;
      expect(item.slug, 'both');
      expect(item.version, '1');
      expect(item.file, isNull);
    });

    test('lists an unknown file with no slug', () {
      File(p.join(game, 'Mods', 'Mystery.dll'))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      final item =
          ModOps.installedItems(catalog, AmmRecord(), ModStore.scanInstalled(), game).single;
      expect(item.name, 'Mystery.dll');
      expect(item.slug, isNull);
      expect(item.entry, isNull);
    });

    test("knows PrismMods' mods by Id, file name or repo", () {
      void put(String path, String text) => File(p.join(game, 'Mods', path))
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      put('Gallery/Info.json', '{"Id":"Facet","DisplayName":"Facet Gallery"}');
      put('Quartz.dll', 'x');
      put('New/Info.json', '{"Id":"New"}');
      put('PrismLib/Info.json', '{"Id":"PrismLib"}');
      put('Other/Info.json', '{"Id":"Other","Author":"PrismMods"}');
      final c = Catalog.merge([
        const Mod(id: 'New', slug: 'new', url: 'u', repo: 'PrismMods/New'),
        const Mod(id: 'PrismLib', slug: 'prismlib', url: 'u', repo: 'PrismMods/PrismLib'),
        const Mod(id: 'Other', slug: 'other', url: 'u', repo: 'PrismModsFan/Other'),
      ], []);
      final items = ModOps.installedItems(c, AmmRecord(), ModStore.scanInstalled(), game);
      expect({for (final i in items) i.name: i.prism}, {
        'Facet Gallery': 'facet',
        'Quartz.dll': 'quartz',
        'New': 'new',
        'PrismLib': null,
        'Other': null,
      });
      // Recorded: no file of its own, so by its slug.
      expect(const InstalledItem(name: 'Topaz', slug: 'topaz').prism, 'topaz');
    });
  });
}
