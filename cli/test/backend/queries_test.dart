import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cmm/src/backend/jobs.dart';
import 'package:cmm/src/backend/queries.dart';
import 'package:cmm/src/backend/server.dart';
import 'package:cmm/src/context.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../helpers.dart';

/// mod-compat.json for these tests: Foo 1.0 fits only public build 2; alpha build 3 is current on alpha.
final compatJson = jsonEncode({
  'builds': [
    {'id': '1', 'version': '2.9.8', 'release': 136, 'branch': 'public'},
    {'id': '2', 'version': '3.3.2', 'release': 140, 'branch': 'public'},
    {'id': '3', 'version': '3.4.0', 'release': 150, 'branch': 'alpha'},
  ],
  'branches': {'public': '2', 'alpha': '3'},
  'mods': {
    'foo': {
      'default': {
        '1.0': {'fits': [[1, 1]], 'recommended': '2', 'checked': 4, 'unchecked': 1, 'missing': []},
      },
    },
    'past': {
      'default': {
        '1.0': {'fits': [[0, 0]], 'recommended': '1', 'checked': 4, 'unchecked': 0, 'missing': []},
      },
    },
    'old': {
      'default': {
        '1': {'fits': [], 'recommended': null, 'checked': 4, 'unchecked': 0, 'missing': ['F:A::b']},
        '2': {'fits': [], 'recommended': null, 'checked': 0, 'unchecked': 3, 'missing': []},
      },
    },
    'melonly': {
      'melon': {
        '2': {'fits': [[1, 2]], 'recommended': '3', 'checked': 4, 'unchecked': 0, 'missing': []},
      },
    },
  },
});

const _gh = Mod(
  id: 'Gh',
  slug: 'gh',
  url: 'https://x/gh.zip',
  version: '2.0',
  repo: 'o/gh',
  asset: r'^gh-.*\.zip$',
);
final _releases = jsonEncode([
  {
    'tag_name': 'v2.0',
    'body': '## Fixes\n- **Faster** start',
    'assets': [
      {
        'name': 'gh-2.0.zip',
        'browser_download_url':
            'https://github.com/o/gh/releases/download/v2.0/gh-2.0.zip',
      },
    ],
  },
  {
    'tag_name': 'v1.0',
    'prerelease': true,
    'assets': [
      {
        'name': 'gh-1.0.zip',
        'browser_download_url':
            'https://github.com/o/gh/releases/download/v1.0/gh-1.0.zip',
      },
    ],
  },
]);

void main() {
  late TestEnv env;
  setUp(() => env = testEnv());

  Future<Map<String, dynamic>> ask(
    String op, {
    GameFacts? facts,
    Catalog? catalog,
    Object? catalogError,
    Map<String, Object?> args = const {},
  }) async {
    final out = <Map<String, dynamic>>[];
    await serve(
      Stream.value(jsonEncode({'v': 1, 'id': 1, 'op': op, 'args': args})),
      (l) => out.add(jsonDecode(l) as Map<String, dynamic>),
      makeCtx: (_) =>
          env.ctx(facts: facts, catalog: catalog, catalogError: catalogError),
    );
    expect(out[0]['event'], 'hello');
    return out[1];
  }

  test('openPath opens a log or a plain folder, nothing else', () async {
    final opened = <List<String>>[];
    openWith = (cmd) async => opened.add(cmd);
    final dir = Directory.systemTemp.createTempSync('open');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = File('${dir.path}/Latest.log')..writeAsStringSync('x');
    final app = Directory('${dir.path}/Evil.app')..createSync();
    final sh = File('${dir.path}/run.sh')..writeAsStringSync('x');

    expect((await ask('openPath', args: {'path': log.path}))['ok'], true);
    expect((await ask('openPath', args: {'path': dir.path}))['ok'], true);
    for (final bad in [
      app.path,
      sh.path,
      'relative.log',
      '${dir.path}/gone.log',
    ]) {
      expect(
        (await ask('openPath', args: {'path': bad}))['ok'],
        false,
        reason: bad,
      );
    }
    LoadReport.pathsOverride = [log.path];
    expect((await ask('openPath', args: {'kind': 'log'}))['ok'], true);
    expect((await ask('openPath', args: {'kind': 'mods'}))['ok'], true);
    expect(opened.map((c) => c.last), [log.path, dir.path, log.path, '${env.game.path}/Mods']);
  });

  test('checkUpdate reports the latest release', () async {
    httpClient = MockClient(
      (_) async => http.Response('{"tag_name":"v99.0.0","assets":[]}', 200),
    );
    expect((await ask('checkUpdate'))['data'], {
      'current': appVersion,
      'latest': '99.0.0',
      // The test runner is no app it could swap (update_command_test).
      'newer': false,
    });
  });

  test("versions lists a mod's GitHub releases", () async {
    httpClient = MockClient((_) async => http.Response(_releases, 200));
    final r = await ask(
      'versions',
      catalog: Catalog.merge([_gh], []),
      args: {'slug': 'gh'},
    );
    expect(r['data'], [
      // Release notes as Markdown, which the page renders.
      {'tag': 'v2.0', 'version': '2.0', 'beta': false, 'notes': '## Fixes\n- **Faster** start'},
      {'tag': 'v1.0', 'version': '1.0', 'beta': true, 'notes': ''},
    ]);
    expect((await ask('versions', args: {'slug': 'nope'}))['data'], isEmpty);
  });

  test('checkUpdate answers ok when GitHub is unreachable', () async {
    httpClient = MockClient((_) async => http.Response('', 500));
    final r = await ask('checkUpdate');
    expect(r['ok'], true);
    expect(r['data'], {'current': appVersion, 'newer': false});
  });

  test('state reports a missing game', () async {
    final r = await ask('state', facts: env.facts(found: false));
    expect(r['data']['found'], false);
    expect(r['data']['gamePath'], env.game.path);
  });

  test('state reports the loader and pending count', () async {
    final r = await ask('state', facts: env.facts(loader: LoaderKind.umm));
    expect(r['data'], containsPair('loader', 'umm'));
    expect(r['data'], containsPair('pendingCount', 0));
    expect(r['data'], containsPair('gameRunning', false));
  });

  test('state offers to play without Steam only while Steam is closed', () async {
    Future<Object?> offer(LoaderKind loader) async =>
        (await ask('state', facts: env.facts(loader: loader)))['data']['withoutSteam'];
    // Nothing to start by itself.
    expect(await offer(LoaderKind.celestine), null);

    fakeGame(env);
    for (final l in LoaderKind.values) {
      final want = !Platform.isMacOS
          ? 'mods'
          : switch (l) {
              LoaderKind.umm => 'noMods',
              LoaderKind.neoumm => null,
              _ => 'mods',
            };
      expect(await offer(l), want, reason: l.name);
    }
    SteamConfig.overrideRunning(true);
    expect(await offer(LoaderKind.celestine), null);
    hangSteam(env);
    final r = await ask('state', facts: env.facts(loader: LoaderKind.celestine));
    expect(r['data'], containsPair('steam', 'stuck'));
    expect(r['data'], containsPair('withoutSteam', null));
  });

  test('state gives the Loader tab its method and choices', () async {
    final none = (await ask('state'))['data'];
    expect(none['current'], null);
    expect(none['methods'], ['celestine', 'ml', 'neoumm', 'native', 'rosetta']);
    final ml = (await ask(
      'state',
      facts: env.facts(loader: LoaderKind.melonLoader),
    ))['data'];
    expect(ml['current'], 'ml');
  });

  test("setLoaderSetting saves one of Celestine's settings; state shows them", () async {
    final f = env.facts(loader: LoaderKind.celestine);
    expect((await ask('state', facts: f))['data']['loaderSettings'], LoaderSettings.defaults);
    final r = await ask('setLoaderSetting', facts: f, args: {'key': 'animationMs', 'value': 75});
    expect(r['data'], {...LoaderSettings.defaults, 'animationMs': 75});
    expect((await ask('state', facts: f))['data']['loaderSettings'], r['data']);
    expect((await ask('setLoaderSetting', facts: f, args: {'key': 'nope', 'value': 1}))['ok'], false);
    final ml = env.facts(loader: LoaderKind.melonLoader);
    expect((await ask('state', facts: ml))['data']['loaderSettings'], null);
    expect((await ask('setLoaderSetting', facts: ml, args: {'key': 'animationMs', 'value': 0}))['ok'], false);
  });

  test('catalog marks modlist mods', () async {
    final r = await ask(
      'catalog',
      catalog: Catalog.merge(
        [
          const Mod(id: 'Good', slug: 'good', url: 'u'),
          const Mod(id: 'Bad', slug: 'bad', url: 'u', jalib: true),
        ],
        [const ModlistMod(slug: 'good', name: 'Good', version: '1.0', updated: '2026-12-01T00:00:00Z')],
        [],
      ),
    );
    expect(
      {for (final e in r['data']['entries']) e['slug']: e['modlist']},
      {'good': true, 'bad': false},
    );
    expect(
      {for (final e in r['data']['entries']) e['slug']: e['updated']},
      {'good': '2026-12-01T00:00:00Z', 'bad': null},
    );
  });

  test('catalog shows the version the loader would get', () async {
    final cat = Catalog.merge(
      [
        const Mod(id: 'EER', slug: 'eer', url: 'u', version: '1.7.0', urlMelon: 'm', versionMelon: '2.0.5'),
      ],
      [const ModlistMod(slug: 'eer', name: 'EER', version: '2.0.4')],
    );
    Future<Object?> version(LoaderKind l) async =>
        (await ask('catalog', facts: env.facts(loader: l), catalog: cat))['data']['entries'].single['version'];
    expect(await version(LoaderKind.celestine), '2.0.5');
    expect(await version(LoaderKind.melonLoader), '2.0.5');
    expect(await version(LoaderKind.umm), '1.7.0');
    expect(await version(LoaderKind.none), '2.0.4', reason: 'no loader: what the sites list');
  });

  test('catalog lists loader-bound mods with the loader they need', () async {
    final cat = Catalog.merge(
      [
        const Mod(id: 'Good', slug: 'good', url: 'u'),
        const Mod(id: 'J', slug: 'j', url: 'u', jalib: true),
        const Mod(id: 'Old', slug: 'old', url: 'u', v3: false),
      ],
      [
        const ModlistMod(slug: 'ml', name: 'ML', loaders: {'melonloader'}),
      ],
      [],
    );
    Future<Map<String, dynamic>> entries(GameFacts f) async => {
      for (final e in (await ask(
        'catalog',
        facts: f,
        catalog: cat,
      ))['data']['entries'])
        e['slug'] as String: e,
    };
    String need(Map e) => '${e['needsLoader']}/${e['loaderFixable']}';
    String celestineFixes(Map e) => '${e['celestineFixes']}';

    // UMM on macOS v3: switching to MelonLoader fixes both.
    var es = await entries(env.facts(loader: LoaderKind.umm));
    expect(es['j']!['visible'], true);
    expect(es['old']!['visible'], false, reason: 'game version still hides');
    expect(need(es['j']!), 'melonloader/true');
    expect(need(es['ml']!), 'melonloader/true');
    expect(need(es['good']!), 'null/false');

    // MelonLoader on macOS takes both.
    es = await entries(env.facts(loader: LoaderKind.melonLoader));
    expect(need(es['j']!), 'null/false');
    expect(need(es['ml']!), 'null/false');

    expect(celestineFixes(es['j']!), 'false', reason: 'nothing to fix');

    // Linux: MelonLoader fixes a MelonLoader-only mod, never a JALib one; Celestine fixes both.
    es = await entries(env.facts(os: 'linux', loader: LoaderKind.umm));
    expect(need(es['j']!), 'melonloader/false');
    expect(need(es['ml']!), 'melonloader/true');
    expect(celestineFixes(es['j']!), 'true');
    expect(celestineFixes(es['ml']!), 'true');
    es = await entries(env.facts(os: 'linux', loader: LoaderKind.melonLoader));
    expect(need(es['j']!), 'melonloader/false');
    expect(celestineFixes(es['j']!), 'true');
    expect(es['j']!['jalib'], true);
    expect(es['ml']!['jalib'], false);

    // v2 on macOS offers no MelonLoader.
    es = await entries(env.facts(loader: LoaderKind.umm, major: 2));
    expect(need(es['ml']!), 'melonloader/false');

    // No loader yet: nothing to switch from.
    es = await entries(env.facts());
    expect(need(es['j']!), 'null/false');
  });

  // Before any test that gets the file: it's kept for the run once it loads.
  test('the game-build file loads alongside the catalog, not after it', () async {
    final acf = File('${env.tmp.path}/appmanifest.acf')..writeAsStringSync('"buildid" "3"');
    AppManifest.overridePath = acf.path;
    addTearDown(() => AppManifest.overridePath = null);
    final asked = Completer<void>();
    httpClient = MockClient((req) async {
      if (!asked.isCompleted) asked.complete();
      return http.Response('', 404);
    });
    final ctx = env.ctx();
    await queries['catalog']!(
      Ctx(
        out: ctx.out,
        config: ctx.config,
        facts: ctx.facts,
        catalog: () async {
          await asked.future.timeout(const Duration(seconds: 2));
          return Catalog([]);
        },
      ),
      const {},
    );
  });

  test('catalog query carries advice', () async {
    final acf = File('${env.tmp.path}/appmanifest_977950.acf')
      ..writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"3"\n\t"MountedConfig"\n\t{\n\t\t"BetaKey"\t\t"alpha"\n\t}\n}\n');
    AppManifest.overridePath = acf.path;
    addTearDown(() => AppManifest.overridePath = null);
    httpClient = MockClient((req) async => http.Response(compatJson, 200));
    final r = await ask(
      'catalog',
      facts: env.facts(loader: LoaderKind.umm),
      catalog: Catalog.merge(
        [
          const Mod(id: 'Foo', slug: 'foo', url: 'u', version: '1.0'),
          const Mod(id: 'Bar', slug: 'bar', url: 'u', version: '2.0'),
        ],
        [],
      ),
    );
    final byslug = {for (final e in r['data']['entries']) e['slug']: e};
    expect(byslug['foo']['advice'], {
      'kind': 'switch',
      'branch': 'public',
      'build': '3.3.2 r140 (public)',
      'installed': '3.4.0 r150 (alpha)',
      'checked': 4,
      'unchecked': 1,
    });
    expect(byslug['bar']['advice'], {'kind': 'unchecked'}, reason: 'a release nobody scanned');
  });

  test('a mod made for a newer game says so, not to wait', () async {
    final acf = File('${env.tmp.path}/appmanifest.acf');
    AppManifest.overridePath = acf.path;
    addTearDown(() => AppManifest.overridePath = null);
    httpClient = MockClient((req) async => http.Response(compatJson, 200));
    Future<Object?> advice(String build, String id) async {
      acf.writeAsStringSync('"buildid" "$build" "MountedConfig" { "BetaKey" "gone" }');
      final r = await ask(
        'catalog',
        facts: env.facts(loader: LoaderKind.umm),
        catalog: Catalog.merge([Mod(id: id, slug: id, url: 'u', version: '1.0')], []),
      );
      final a = r['data']['entries'][0]['advice'] as Map;
      return (a['kind'], a['newer']);
    }

    expect(await advice('1', 'foo'), ('wait', true));
    expect(await advice('3', 'past'), ('wait', null));
  });

  test('catalog advice covers mods only a site lists, by slug', () async {
    final acf = File('${env.tmp.path}/appmanifest.acf')..writeAsStringSync('"buildid" "3" "MountedConfig" { "BetaKey" "alpha" }');
    AppManifest.overridePath = acf.path;
    addTearDown(() => AppManifest.overridePath = null);
    httpClient = MockClient((req) async => http.Response(compatJson, 200));
    final r = await ask(
      'catalog',
      facts: env.facts(loader: LoaderKind.umm),
      catalog: Catalog.merge(
        [],
        [const ModlistMod(slug: 'foo', name: 'Foo Mod', version: '1.0')],
        [],
        [const TufMod(slug: 'melonly', name: 'Melonly', version: '2')],
      ),
    );
    final kinds = {for (final e in r['data']['entries']) e['slug']: e['advice']['kind']};
    expect(kinds, {'foo': 'switch', 'melonly': 'fits'}, reason: 'melonly was only scanned as a MelonLoader mod');
  });

  test('installed advice is for the version on disk', () async {
    final acf = File('${env.tmp.path}/appmanifest.acf')..writeAsStringSync('"buildid" "3" "MountedConfig" { "BetaKey" "alpha" }');
    AppManifest.overridePath = acf.path;
    addTearDown(() => AppManifest.overridePath = null);
    httpClient = MockClient((req) async => http.Response(compatJson, 200));
    final game = env.facts(loader: LoaderKind.umm);
    void put(String folder, String id, String version) => File('${game.gamePath}/Mods/$folder/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'Id': id, 'Version': version}));
    put('AnyFolder', 'Foo', '1.0');
    put('Newer', 'Bar', '9');
    put('Old', 'Old', '1');
    put('Blank', 'Old', '2');
    final r = await ask('installed', facts: game, catalog: Catalog([]));
    final kinds = {for (final m in r['data']['on']) m['version']: m['advice']['kind']};
    expect(kinds, {'1.0': 'switch', '9': 'unchecked', '1': 'misfit', '2': 'unchecked'});

    acf.writeAsStringSync('"buildid" "4"');
    final newer = await ask('installed', facts: game, catalog: Catalog([]));
    expect({for (final m in newer['data']['on']) m['advice']['kind']}, {'unchecked'}, reason: 'a game nobody scanned');
  });

  test('no update is offered that is known not to fit the game', () async {
    final acf = File('${env.tmp.path}/appmanifest.acf')..writeAsStringSync('"buildid" "3" "MountedConfig" { "BetaKey" "alpha" }');
    AppManifest.overridePath = acf.path;
    addTearDown(() => AppManifest.overridePath = null);
    httpClient = MockClient((req) async => http.Response(compatJson, 200));
    final game = env.facts(loader: LoaderKind.umm);
    for (final id in ['Foo', 'Old', 'Bar']) {
      File('${game.gamePath}/Mods/$id/Info.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'Id': id, 'Version': '0.1'}));
    }
    final r = await ask(
      'installed',
      facts: game,
      catalog: Catalog.merge(
        [
          const Mod(id: 'Foo', slug: 'foo', url: 'u', version: '1.0'), // fits another branch
          const Mod(id: 'Old', slug: 'old', url: 'u', version: '1'), // fits nothing
          const Mod(id: 'Bar', slug: 'bar', url: 'u', version: '2.0'), // not scanned
        ],
        [],
      ),
    );
    expect({for (final m in r['data']['on']) m['name']: m['latest']}, {'Foo': null, 'Old': null, 'Bar': '2.0'});
  });

  test('catalog lists every source and the TUF page', () async {
    final r = await ask(
      'catalog',
      catalog: Catalog.merge(
        [const Mod(id: 'Good', slug: 'good', url: 'u')],
        [const ModlistMod(slug: 'good', name: 'Good', version: '1.0')],
        [],
        [
          TufMod.fromJson({
            'slug': 'good',
            'name': 'Good',
            'version': '9',
            'tags': [
              {'name': 'Gameplay'},
            ],
          }),
          const TufMod(
            slug: 'solo',
            name: 'Solo',
            version: '2',
            projectUrl: 'https://github.com/o/solo',
          ),
        ],
      ),
    );
    final byslug = {for (final e in r['data']['entries']) e['slug']: e};
    expect(byslug['good'], containsPair('version', '1.0'));
    expect(byslug['good'], containsPair('source', 'mods.json'));
    expect(byslug['good']['sources'], ['mods.json', 'modlist.org', 'TUF']);
    expect(byslug['good']['categories'], ['gameplay']);
    expect(
      byslug['good'],
      containsPair('tufPage', 'https://tuforums.com/mods/good'),
    );
    expect(byslug['good'], containsPair('project', null));
    expect(byslug['solo']['sources'], ['TUF']);
    expect(byslug['solo'], containsPair('version', '2'));
    expect(
      byslug['solo'],
      containsPair('project', 'https://github.com/o/solo'),
    );
  });

  test(
    'catalog failure is an ok:false reply and installed still answers',
    () async {
      final err = StateError('offline');
      expect(
        await ask('catalog', catalogError: err),
        allOf(containsPair('ok', false), containsPair('error', err.toString())),
      );
      File('${env.game.path}/Mods/Foo/Info.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"Id":"Foo","Version":"1.0"}');
      final r = await ask(
        'installed',
        facts: env.facts(loader: LoaderKind.umm),
        catalogError: err,
      );
      expect(r['ok'], true);
      expect(r['data']['on'], [
        {'slug': null, 'name': 'Foo', 'ref': 'Mods/Foo', 'recorded': false, 'version': '1.0'},
      ]);
    },
  );

  test('installed says which branch a recorded mod follows', () async {
    File('${env.game.path}/Mods/Foo/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"Id":"Foo","Version":"1.1"}');
    (AmmRecord()
          ..mods['foo'] = const RecordEntry(
            source: 'modlist.org',
            version: '1.1',
            paths: ['Mods/Foo'],
            branch: 'alpha',
          ))
        .save(env.game.path);
    final on = (await ask(
      'installed',
      facts: env.facts(loader: LoaderKind.umm),
      catalogError: 'offline',
    ))['data']['on'];
    expect(on, [containsPair('branch', 'alpha')]);
  });

  test('an unrecorded copy of a recorded mod is its own row', () async {
    File('${env.game.path}/Mods/Quartz/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"Id":"quartz","Version":"1.0"}');
    File('${env.game.path}/Mods/Quartz.Bootstrap.dll').createSync();
    (AmmRecord()
          ..mods['quartz'] = const RecordEntry(
            source: 'modlist.org',
            version: '3.0.1',
            paths: ['Mods/Quartz.Bootstrap.dll'],
            branch: 'main',
          ))
        .save(env.game.path);
    httpClient = MockClient(
      (_) async => http.Response(
        '{"mod":{"branches":[{"_id":"m","name":"main","latestVersion":{"version":"3.0.2"}}]}}',
        200,
      ),
    );
    final on = (await ask(
      'installed',
      facts: env.facts(loader: LoaderKind.umm),
      catalog: Catalog.merge(
        [],
        [const ModlistMod(slug: 'quartz', name: 'Quartz', version: '2.1.1')],
      ),
    ))['data']['on'] as List;
    final old = on.singleWhere((m) => m['version'] == '1.0');
    final ours = on.singleWhere((m) => m['version'] == '3.0.1');
    // Remove on the old copy must not hit the recorded one.
    expect(old['ref'], 'Mods/Quartz');
    expect(old['recorded'], false);
    expect(old['latest'], '2.1.1');
    expect(old.containsKey('branch'), isFalse);
    expect(ours['ref'], 'quartz');
    expect(ours['recorded'], true);
    expect(ours['branch'], 'main');
    // From its branch, not the catalog's 2.1.1.
    expect(ours['latest'], '3.0.2');
  });

  test('installed tells Celestine about a newer release', () async {
    // Celestine loaded Foo 1.0; the catalog has 1.1. Game-build advice needs Steam's appmanifest, which this
    // temp game has none of (core's updates_file_test covers it), so mod-compat.json is fetched but says nothing.
    File('${env.game.path}/Mods/Foo/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"Id":"Foo","Version":"1.0"}');
    File('${env.game.path}/celestine/load-report.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"mods":[{"id":"Foo","version":"1.0","kind":"umm"}]}');
    httpClient = MockClient((req) async {
      expect(req.url.toString(), ModCompat.url);
      return http.Response(compatJson, 200);
    });
    await ask(
      'installed',
      facts: env.facts(loader: LoaderKind.umm),
      catalog: Catalog.merge(
        [],
        [const ModlistMod(slug: 'foo', name: 'Foo', version: '1.1')],
      ),
    );
    final j = jsonDecode(File('${env.game.path}/celestine/updates.json').readAsStringSync());
    expect(j['mods'], {
      'Foo': {'update': '1.1'},
    });
  });

  test('installed gives an off mod its version', () async {
    final facts = env.facts(loader: LoaderKind.umm);
    final foo = Directory('${env.game.path}/Mods/Foo')
      ..createSync(recursive: true);
    File(
      '${foo.path}/Info.json',
    ).writeAsStringSync('{"DisplayName":"Foo","Version":"1.0"}');
    ModStore.archive(
      InstalledMod(name: 'Foo', path: foo.path, isDirectory: true),
    );
    final bar = File('${env.game.path}/Mods/Bar.dll')
      ..createSync(recursive: true);
    ModStore.archiveRecorded(
      'Bar',
      'bar',
      const RecordEntry(
        source: 'mods.json',
        version: '2.0',
        paths: ['Mods/Bar.dll'],
      ),
      [bar.path],
      env.game.path,
    );
    final off = (await ask(
      'installed',
      facts: facts,
      catalogError: 'offline',
    ))['data']['off'];
    expect(
      [for (final m in off) (m['name'], m['version'])],
      [('Bar', '2.0'), ('Foo', '1.0')],
    );
  });

  test('a mod keeps its name when it is turned off', () async {
    final tweaks = Directory('${env.game.path}/Mods/AdofaiTweaks')
      ..createSync(recursive: true);
    File(
      '${tweaks.path}/Info.json',
    ).writeAsStringSync('{"Id":"AdofaiTweaks","DisplayName":"ADOFAI Tweaks"}');
    File('${env.game.path}/Mods/Quartz.dll').createSync(recursive: true);
    final record = AmmRecord();
    record.mods['quartz'] = const RecordEntry(
      source: 'modlist.org',
      version: '3.0.1',
      paths: ['Mods/Quartz.dll'],
    );
    record.save(env.game.path);
    final catalog = Catalog.merge(
      [],
      [const ModlistMod(slug: 'quartz', name: 'Quartz', version: '3.0.1')],
    );
    Future<List> names(String list) async => [
      for (final m in (await ask(
        'installed',
        facts: env.facts(loader: LoaderKind.umm),
        catalog: catalog,
      ))['data'][list])
        m['name'],
    ];
    expect(await names('on'), ['ADOFAI Tweaks', 'Quartz']);
    for (final ref in ['quartz', 'Mods/AdofaiTweaks']) {
      ModOps.remove(ref, record, env.game.path, keep: true);
    }
    expect(await names('on'), isEmpty);
    expect(await names('off'), unorderedEquals(['ADOFAI Tweaks', 'Quartz']));
  });

  test('history and pending are empty lists for a fresh game', () async {
    expect((await ask('history'))['data'], isEmpty);
    expect((await ask('pending'))['data'], isEmpty);
  });

  test('state tells whether Celestine is there; doctor what is wrong', () async {
    final f = env.facts(loader: LoaderKind.celestine);
    expect((await ask('state', facts: f))['data']['celestine'], false);
    File('${env.game.path}/celestine/Celestine.Core.dll').createSync(recursive: true);
    expect((await ask('state', facts: f))['data']['celestine'], true);
    File('${env.game.path}/UMMMods/A/Info.json').createSync(recursive: true);
    final found = (await ask('doctor', facts: f))['data'] as List;
    expect(found.last, {
      'key': 'docStranded',
      'args': {'from': 'UMMMods', 'loader': 'Celestine', 'names': 'A'},
      'problem': true,
      'fix': true,
    });
    expect((await ask('doctor', facts: env.facts(found: false)))['data'], isEmpty);
  });

  test("failed reads Celestine's report when Celestine runs", () async {
    File('${env.game.path}/celestine/load-report.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"mods":[{"id":"C","name":"Gamma","state":"failed","error":"boom"}]}');
    expect((await ask('failed', facts: env.facts(loader: LoaderKind.celestine)))['data']['problems'],
        [{'mod': 'Gamma', 'message': 'boom'}]);
    expect((await ask('failed', facts: env.facts(loader: LoaderKind.umm)))['data']['problems'], isEmpty);
  });

  test('no query shares its name with a job, which would run instead', () {
    expect(queries.keys.toSet().intersection(jobs.keys.toSet()), isEmpty);
  });

  test('loaderVersions gives each offered method the version it installs', () async {
    final f = env.facts(loader: LoaderKind.umm);
    httpClient = MockClient((r) async => r.url.path.endsWith('adofai-melonloader.sh')
        ? http.Response('MELON_VERSION="0.7.3"', 200)
        : http.Response('', 503));
    final v = (await ask('loaderVersions', facts: f))['data'] as Map;
    expect(v['ml'], '0.7.3');
    expect(v.keys, containsAll(['ml', 'celestine']));
    expect(v['celestine'], isNull, reason: 'one that fails is unknown, not an error');
  });

  test('newerLoader is null without a newer version or a network', () async {
    File('${env.game.path}/MelonLoader/net35/MelonLoader.dll')
      ..createSync(recursive: true)
      ..writeAsBytesSync([for (final c in 'FileVersion\x00\x000.7.3.0\x00'.codeUnits) ...[c, 0]]);
    final f = env.facts(loader: LoaderKind.melonLoader);
    httpClient = MockClient((_) async => http.Response('MELON_VERSION="0.7.4"', 200));
    expect((await ask('newerLoader', facts: f))['data'], '0.7.4');
    httpClient = MockClient((_) async => http.Response('MELON_VERSION="0.7.3"', 200));
    expect((await ask('newerLoader', facts: f))['data'], null);
    httpClient = MockClient((_) async => throw const SocketException('off'));
    expect((await ask('newerLoader', facts: f))['data'], null);
  });

  test('celestineRelease is false without a public release or a network', () async {
    httpClient = MockClient((_) async => http.Response('{}', 404));
    expect((await ask('celestineRelease'))['data'], false);
    httpClient = MockClient((_) async => throw const SocketException('off'));
    expect((await ask('celestineRelease'))['data'], false);
    httpClient = MockClient((_) async => http.Response(
        '{"tag_name":"v1","assets":[{"name":"celestine-macos.zip","browser_download_url":"https://github.com/x"}]}', 200));
    expect((await ask('celestineRelease'))['data'], true);
  });

  test('migrationPlan asks about moving mods only away from MelonLoader', () async {
    for (final d in ['Mods/A', 'UMMMods/B']) {
      File('${env.game.path}/$d/Info.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
    }
    final ml = (await ask('migrationPlan', args: {'to': 'ml'}))['data'];
    expect(ml['steps'], contains('Move UMM mods from Mods/ to UMMMods/: A'));
    expect(ml.containsKey('moveChoice'), isFalse);
    final umm = (await ask('migrationPlan', args: {'to': 'native'}))['data'];
    expect(umm['moveChoice']['names'], ['B']);
  });

  test('migrationPlan lists steps', () async {
    final r = await ask('migrationPlan', args: {'to': 'ml'});
    expect(r['data']['steps'], contains('Install MelonLoader (ml)'));
  });

  test('migrationPlan uninstalls the UMM method state reports', () async {
    (AmmRecord()..method = Method.native).save(env.game.path);
    final facts = env.facts(loader: LoaderKind.umm);
    expect((await ask('state', facts: facts))['data']['current'], 'native');
    final r = await ask('migrationPlan', facts: facts, args: {'to': 'ml'});
    expect(
      r['data']['steps'],
      contains('Uninstall Unity Mod Manager (native)'),
    );
  });
}
