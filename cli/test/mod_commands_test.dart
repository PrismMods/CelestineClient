import 'dart:convert';
import 'dart:io';

import 'package:cmm/src/config.dart';
import 'package:cmm/src/context.dart';
import 'package:cmm/src/mod_commands.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late TestEnv env;
  late String game;
  setUp(() {
    env = testEnv();
    game = env.game.path;
  });

  GameFacts facts({String os = 'macos', bool found = true, String? path}) =>
      env.facts(
        os: os,
        found: found,
        gamePath: path,
        loader: LoaderKind.melonLoader,
      );

  Ctx ctx(GameFacts f, {Catalog? catalog}) =>
      env.ctx(facts: f, catalog: catalog, yes: false);

  test('list without a game exits 1', () async {
    expect(await list(ctx(facts(found: false, path: '/nope'))), 1);
    expect(
      env.sink.toString(),
      contains('ADOFAI not found (looked in /nope).'),
    );
  });

  test('list shows recorded version and source', () async {
    Directory('$game/Mods/Alpha').createSync(recursive: true);
    File(
      '$game/Mods/Alpha/Info.json',
    ).writeAsStringSync(jsonEncode({'DisplayName': 'Alpha', 'Version': '9'}));
    Directory('$game/Mods/Beta').createSync(recursive: true);
    File(
      '$game/Mods/Beta/Info.json',
    ).writeAsStringSync(jsonEncode({'DisplayName': 'Beta', 'Version': '2.0'}));
    File('$game/UMMMods/Gamma.dll')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('x');
    File('$game/.adofai-archive/k/_archive.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({'name': 'K', 'origin': '/o', 'payload': 'p'}),
      );
    (AmmRecord()
          ..mods['alpha'] = const RecordEntry(
            source: 'mods.json',
            version: '1.2',
            paths: ['Mods/Alpha'],
          ))
        .save(game);
    expect(await list(ctx(facts())), 0);
    final lines = env.sink.toString().split('\n');
    expect(lines[0], 'Alpha      1.2  Mods     mods.json');
    expect(lines[1], 'Beta       2.0  Mods     -');
    expect(lines[2], 'Gamma.dll  -    UMMMods  -');
    expect(lines[3], '1 archived (restore with `cmm restore <name>`)');
  });

  test('list with no mods says so', () async {
    expect(await list(ctx(facts())), 0);
    expect(env.sink.toString(), 'No mods installed.\n');
  });

  Catalog cat() => Catalog.merge(
    [
      const Mod(id: 'Good', slug: 'good', url: 'u'),
      const Mod(id: 'Bad', slug: 'bad', url: 'u', jalib: true),
      const Mod(id: 'OnlyV2', slug: 'onlyv2', url: 'u', v3: false),
    ],
    [
      const ModlistMod(
        slug: 'good',
        name: 'Good',
        summary: 'nice',
        version: '1.0',
        loaders: {'melonloader'},
        gameVersions: ['3.4.0'],
      ),
    ],
    ['modlist.org unreachable: x'],
  );

  test('search marks JALib mods MelonLoader-on-macOS-only', () async {
    expect(await search(ctx(facts(), catalog: cat()), 'ba'), 0);
    expect(env.sink.toString(), contains('[JALib: MelonLoader on macOS only]'));
  });

  test('search with no query lists every mod with versions and game versions, '
      'hiding wrong-version mods', () async {
    expect(await search(ctx(facts(), catalog: cat()), ''), 0);
    expect(env.sink.toString().split('\n'), [
      'modlist.org unreachable: x',
      'SLUG  VERSION  GAME      LOADERS  SOURCE     NAME',
      'bad   -        2.x, 3.x  any      mods.json  Bad  [JALib: MelonLoader on macOS only]',
      'good  1.0      3.4.0     ml       mods.json  Good — nice',
      '',
    ]);
  });

  test('search with no match', () async {
    expect(await search(ctx(facts(), catalog: cat()), 'zzz'), 0);
    expect(env.sink.toString(), contains('No mods match "zzz".'));
  });

  test('default prints, saves, validates', () async {
    final c = ctx(facts());
    expect(await setDefault(c, null), 0);
    expect(env.sink.toString(), 'default: celestine\n');
    expect(await setDefault(c, 'rosetta'), 0);
    expect(Config.load(env: env.configEnv).defaultMethod, Method.rosetta);
    expect(await setDefault(c, 'bogus'), 2);
  });

  test('default refuses native on linux', () async {
    expect(await setDefault(ctx(facts(os: 'linux')), 'native'), 1);
    expect(Config.load(env: env.configEnv).defaultMethod, Method.celestine);
  });

  test('default accepts umm on linux as the classic UMM patch', () async {
    expect(await setDefault(ctx(facts(os: 'linux')), 'umm'), 0);
    expect(Config.load(env: env.configEnv).defaultMethod, Method.rosetta);
  });

  // --- modinstall / mr / upgrade ---

  ModlistMod mod(String slug, {List<String> deps = const [], String? v}) =>
      ModlistMod(slug: slug, name: slug, version: v, dependencies: deps);

  /// Serves a one-folder zip named after the requested slug; [offline] fails
  /// as a dropped connection.
  void serveZips({String? offline}) {
    httpClient = MockClient((req) async {
      final slug = req.url.pathSegments[req.url.pathSegments.length - 2];
      if (slug == offline) throw http.ClientException('offline');
      final a = Archive()
        ..addFile(ArchiveFile.string('$slug/Info.json', '{"Id":"$slug"}'))
        ..addFile(ArchiveFile.string('$slug/M.dll', 'a'));
      return http.Response.bytes(ZipEncoder().encodeBytes(a), 200);
    });
  }

  Ctx yesCtx(Catalog c, {GameFacts? f}) =>
      env.ctx(facts: f ?? facts(), catalog: c, yes: true);

  test('mi installs dependencies first and records both', () async {
    serveZips();
    final c = Catalog.merge([], [
      mod('main', deps: ['dep'], v: '1.0'),
      mod('dep', v: '2.0'),
    ]);
    expect(await modinstall(yesCtx(c), ['main']), 0);
    final s = env.sink.toString();
    expect(s, contains('Installing: dep (dependency), main'));
    expect(s, contains('✓ dep 2.0'));
    expect(s, contains('✓ main 1.0'));
    final r = AmmRecord.load(game);
    expect(r.mods.keys, containsAll(['main', 'dep']));
    expect(Directory('$game/UMMMods/dep').existsSync(), isTrue);
    expect(Directory('$game/UMMMods/main').existsSync(), isTrue);
  });

  test('a picked version swaps the copy put in by hand and keeps its settings', () async {
    Map<String, Object?> release(String tag) => {
      'tag_name': tag,
      'assets': [
        {
          'name': 'Main.zip',
          'browser_download_url': 'https://github.com/o/r/releases/download/$tag/Main.zip',
        },
      ],
    };
    httpClient = MockClient((req) async {
      if (!req.url.path.endsWith('.zip')) {
        return http.Response(jsonEncode([release('v2.0'), release('v1.0')]), 200);
      }
      final a = Archive()
        ..addFile(ArchiveFile.string('Main/Info.json', '{"Id":"Main","Version":"1.0"}'))
        ..addFile(ArchiveFile.string('Main/M.dll', req.url.path));
      return http.Response.bytes(ZipEncoder().encodeBytes(a), 200);
    });
    Directory('$game/UMMMods/Main_2.0').createSync(recursive: true);
    File('$game/UMMMods/Main_2.0/Info.json').writeAsStringSync('{"Id":"Main","Version":"2.0"}');
    File('$game/UMMMods/Main_2.0/Old.dll').writeAsStringSync('old');
    File('$game/UMMMods/Main_2.0/Settings.xml').writeAsStringSync('mine');
    Directory('$game/UMMMods/Main').createSync();
    File('$game/UMMMods/Main/Info.json').writeAsStringSync('{"Id":"Main","Version":"2.0"}');
    File('$game/UMMMods/Main/Settings.xml').writeAsStringSync('mine');
    final c = Catalog.merge([
      Mod(id: 'Main', slug: 'main', url: 'https://github.com/o/r/releases/download/v2.0/Main.zip',
          repo: 'o/r', asset: r'^Main\.zip$', version: '2.0'),
    ], []);
    expect(await modinstall(yesCtx(c), ['main'], version: 'v1.0'), 0);
    expect(AmmRecord.load(game).mods['main']!.version, '1.0');
    expect(File('$game/UMMMods/Main/M.dll').readAsStringSync(), contains('v1.0'));
    expect(File('$game/UMMMods/Main/Settings.xml').readAsStringSync(), 'mine');
    expect(Directory('$game/UMMMods/Main_2.0').existsSync(), isFalse);
  });

  test('mi with unknown slug installs nothing and exits 1', () async {
    serveZips();
    final c = Catalog.merge([], [mod('main')]);
    expect(await modinstall(yesCtx(c), ['main', 'nope']), 1);
    expect(
      env.sink.toString(),
      contains('Unknown mod(s): nope. Try `cmm search`.'),
    );
    expect(Directory('$game/UMMMods/main').existsSync(), isFalse);
  });

  test('mi without loader exits 1', () async {
    final c = Catalog.merge([], [mod('main')]);
    final f = env.facts(); // LoaderKind.none
    expect(await modinstall(yesCtx(c, f: f), ['main']), 1);
    expect(
      env.sink.toString(),
      contains('No mod loader installed. Run `cmm install` first.'),
    );
  });

  /// Serves modlist.org detail pages with a `main` and a beta `alpha` branch,
  /// and zips like [serveZips]; records download queries in [asked].
  void serveBranches(List<Map<String, String>> asked) {
    httpClient = MockClient((req) async {
      final seg = req.url.pathSegments;
      if (seg.last != 'download') {
        return http.Response(
          jsonEncode({
            'mod': {
              'branches': [
                {
                  '_id': 'm',
                  'name': 'main',
                  'isDefault': true,
                  'latestVersion': {'version': '1.0'},
                },
                {
                  '_id': 'a',
                  'name': 'alpha',
                  'isBeta': true,
                  'latestVersion': {'version': '2.0-a'},
                },
              ],
            },
          }),
          200,
        );
      }
      asked.add(req.url.queryParameters);
      final slug = seg[seg.length - 2];
      final a = Archive()
        ..addFile(ArchiveFile.string('$slug/Info.json', '{"Id":"$slug"}'));
      return http.Response.bytes(ZipEncoder().encodeBytes(a), 200);
    });
  }

  test('mi --beta installs the beta branch and list shows it', () async {
    final asked = <Map<String, String>>[];
    serveBranches(asked);
    final c = Catalog.merge([], [mod('main', v: '1.0')]);
    expect(await modinstall(yesCtx(c), ['main'], beta: true), 0);
    expect(asked.single['branch'], 'a');
    expect(env.sink.toString(), contains('Installing: main (alpha)'));
    expect(env.sink.toString(), contains('✓ main 2.0-a'));
    expect(AmmRecord.load(game).mods['main']!.branch, 'alpha');
    env.sink.clear();
    await list(yesCtx(c));
    expect(env.sink.toString(), contains('2.0-a (alpha)'));
  });

  test('mi --branch with an unknown name installs nothing', () async {
    serveBranches([]);
    final c = Catalog.merge([], [mod('main', v: '1.0')]);
    expect(await modinstall(yesCtx(c), ['main'], branch: 'nope'), 1);
    expect(
      env.sink.toString(),
      contains('main has no "nope" branch (branches: main, alpha).'),
    );
    expect(AmmRecord.load(game).mods, isEmpty);
  });

  test('upgrade keeps a mod on its branch', () async {
    final asked = <Map<String, String>>[];
    serveBranches(asked);
    Directory('$game/UMMMods/main').createSync(recursive: true);
    (AmmRecord()
          ..mods['main'] = const RecordEntry(
            source: 'modlist.org',
            version: '1.9-a',
            paths: ['UMMMods/main'],
            branch: 'alpha',
          ))
        .save(game);
    final c = Catalog.merge([], [mod('main', v: '1.0')]);
    expect(await upgrade(yesCtx(c), []), 0);
    expect(env.sink.toString(), contains('main 1.9-a → 2.0-a'));
    expect(asked.single['branch'], 'a');
    expect(AmmRecord.load(game).mods['main']!.branch, 'alpha');
  });

  test('follow changes only where updates come from', () async {
    final asked = <Map<String, String>>[];
    serveBranches(asked);
    Directory('$game/UMMMods/main').createSync(recursive: true);
    File('$game/UMMMods/main/Info.json').writeAsStringSync('{"Id":"main","Version":"1.0"}');
    final c = Catalog.merge([], [mod('main', v: '1.0')]);
    expect(await follow(yesCtx(c), 'main', 'alpha'), 0);
    final r = AmmRecord.load(game).mods['main']!;
    expect((r.branch, r.version, r.paths.single), ('alpha', '1.0', 'UMMMods/main'));
    expect(asked, isEmpty);
    expect(await follow(yesCtx(c), 'main', 'nope'), 1);
    expect(await upgrade(yesCtx(c), []), 0);
    expect(AmmRecord.load(game).mods['main']!.version, '2.0-a');
    expect(await follow(yesCtx(c), 'main', null), 0);
    expect(AmmRecord.load(game).mods['main']!.branch, isNull);
    expect(await follow(yesCtx(c), 'gone', null), 1);
  });

  test('mi keeps going after a failed mod and exits 1', () async {
    httpClient = MockClient((req) async => http.Response('boom', 500));
    final c = Catalog.merge([], [mod('main')]);
    expect(await modinstall(yesCtx(c), ['main']), 1);
    expect(env.sink.toString(), contains('✗ main: '));
  });

  test('mi continues after a ClientException on one mod', () async {
    serveZips(offline: 'aa');
    final c = Catalog.merge([], [mod('aa', v: '1'), mod('bb', v: '1')]);
    expect(await modinstall(yesCtx(c), ['aa', 'bb']), 1);
    final s = env.sink.toString();
    expect(s, contains('✗ aa: Download failed: offline'));
    expect(s, contains('✓ bb 1'));
    expect(Directory('$game/UMMMods/bb').existsSync(), isTrue);
  });

  void seedInstalled(String slug, String version) {
    Directory('$game/UMMMods/$slug').createSync(recursive: true);
    File('$game/UMMMods/$slug/M.dll').writeAsStringSync('old');
    final r = AmmRecord.load(game);
    r.mods[slug] = RecordEntry(
      source: 'modlist.org',
      version: version,
      paths: ['UMMMods/$slug'],
    );
    r.save(game);
  }

  test('mr asks before deleting', () async {
    seedInstalled('a', '1.0');
    final c = env.ctx(facts: facts(), yes: false);
    expect(await remove(c, ['a']), 1);
    expect(env.sink.toString(), contains('Pass -y'));
    expect(File('$game/UMMMods/a/M.dll').existsSync(), isTrue);
  });

  test('mr deletes with -y, reports a miss and exits 1', () async {
    seedInstalled('a', '1.0');
    expect(await remove(yesCtx(Catalog([])), ['a', 'zzz']), 1);
    final s = env.sink.toString();
    expect(s, contains('✗ No installed mod matches "zzz".'));
    expect(Directory('$game/UMMMods/a').existsSync(), isFalse);
    expect(AmmRecord.load(game).mods, isEmpty);
  });

  test('mr --keep archives', () async {
    seedInstalled('a', '1.0');
    expect(await remove(yesCtx(Catalog([])), ['a'], keep: true), 0);
    expect(Directory('$game/UMMMods/a').existsSync(), isFalse);
    expect(ModStore.scanArchived(), hasLength(1));
  });

  test('upgrade with one slug only touches that mod', () async {
    serveZips();
    seedInstalled('a', '1.0');
    seedInstalled('b', '1.0');
    final c = Catalog.merge([], [mod('a', v: '2.0'), mod('b', v: '2.0')]);
    expect(await upgrade(yesCtx(c), ['A']), 0);
    expect(env.sink.toString(), contains('Upgrading: a 1.0 → 2.0'));
    final r = AmmRecord.load(game);
    expect(r.mods['a']!.version, '2.0');
    expect(r.mods['b']!.version, '1.0');
  });

  test('upgrade of a mod that is not installed says so', () async {
    final c = Catalog.merge([], [mod('a', v: '1.0')]);
    expect(await upgrade(yesCtx(c), ['a']), 0);
    expect(
      env.sink.toString(),
      contains("a is not installed (or final can't tell where it came from)."),
    );
  });

  test('upgrade reports up to date', () async {
    seedInstalled('a', '1.0');
    final c = Catalog.merge([], [mod('a', v: '1.0')]);
    expect(await upgrade(yesCtx(c), ['a']), 0);
    expect(env.sink.toString(), contains('a is up to date.'));
    env.sink.clear();
    expect(await upgrade(yesCtx(c), []), 0);
    expect(env.sink.toString(), contains('All mods are up to date.'));
  });
}
