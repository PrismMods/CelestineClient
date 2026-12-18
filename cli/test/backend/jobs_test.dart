import 'dart:convert';
import 'dart:io';

import 'package:cmm/src/backend/jobs.dart';
import 'package:cmm/src/backend/server.dart';
import 'package:cmm/src/mod_commands.dart' show liveSwitchWait;
import 'package:cmm_core/cmm_core.dart';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../helpers.dart';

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
  late String game;
  setUp(() {
    env = testEnv();
    game = env.game.path;
  });

  /// Runs one job through `serve`; returns its events.
  Future<List<Map<String, dynamic>>> run(
    String op,
    Map<String, Object?> args, {
    Catalog? catalog,
    LoaderKind loader = LoaderKind.umm,
    LoaderKind? after,
    bool slice = true,
  }) async {
    final out = <Map<String, dynamic>>[];
    await serve(
      Stream.value(jsonEncode({'v': 1, 'id': 1, 'op': op, 'args': args})),
      (l) => out.add(jsonDecode(l) as Map<String, dynamic>),
      makeCtx: (o) => env
          .ctx(catalog: catalog)
          .copyWith(
            out: o,
            // The loader as it is once a script has run.
            facts: () async => env.facts(
              loader: env.calls.isEmpty ? loader : (after ?? loader),
              hasArm64Slice: slice,
            ),
          ),
      jobs: jobs,
    );
    return out;
  }

  test('modInstall streams progress then done code 0', () async {
    httpClient = MockClient((req) async {
      final a = Archive()
        ..addFile(ArchiveFile.string('main/Info.json', '{"Id":"main"}'))
        ..addFile(ArchiveFile.string('main/M.dll', 'a'));
      return http.Response.bytes(ZipEncoder().encodeBytes(a), 200);
    });
    final o = await run(
      'modInstall',
      {'slug': 'main'},
      catalog: Catalog.merge([], [
        ModlistMod(slug: 'main', name: 'main', version: '1.0'),
      ]),
    );
    expect(o.map((m) => m['event']), contains('progress'));
    expect(
      o.last,
      allOf(containsPair('event', 'done'), containsPair('code', 0)),
    );
    expect(AmmRecord.load(game).mods.keys, ['main']);
    expect(Directory('$game/Mods/main').existsSync(), isTrue);
  });

  test('modInstall with a version installs and records that release', () async {
    final got = <Uri>[];
    httpClient = MockClient((req) async {
      got.add(req.url);
      if (req.url.host == 'api.github.com') {
        return http.Response(_releases, 200);
      }
      final a = Archive()
        ..addFile(ArchiveFile.string('gh/Info.json', '{"Id":"gh"}'))
        ..addFile(ArchiveFile.string('gh/M.dll', 'a'));
      return http.Response.bytes(ZipEncoder().encodeBytes(a), 200);
    });
    final o = await run('modInstall', {
      'slug': 'gh',
      'version': 'v1.0',
    }, catalog: Catalog.merge([_gh], []));
    expect(
      o.last,
      allOf(containsPair('event', 'done'), containsPair('code', 0)),
    );
    expect(got.last.path, '/o/gh/releases/download/v1.0/gh-1.0.zip');
    expect(AmmRecord.load(game).mods['gh']!.version, '1.0');
  });

  test('loaderInstall events carry key installing', () async {
    final o = await run(
      'loaderInstall',
      {'method': 'ml'},
      loader: LoaderKind.none,
      after: LoaderKind.melonLoader,
    );
    final keyed = [
      for (final m in o)
        if (m['key'] != null) m,
    ];
    expect(keyed.first, containsPair('key', 'installing'));
    expect(keyed.first['args'], {'name': 'MelonLoader'});
    expect(keyed.last, containsPair('key', 'installed'));
    expect(o.last, containsPair('code', 0));
  });

  test('a failing loader script ends in installFailed and code 1', () async {
    env.scriptExit = 1;
    final o = await run('loaderInstall', {
      'method': 'ml',
    }, loader: LoaderKind.none);
    expect(o.where((m) => m['key'] == 'installFailed'), hasLength(1));
    expect(o.last, containsPair('code', 1));
  });

  test('loaderInstall over an installed loader says skip', () async {
    final o = await run('loaderInstall', {
      'method': 'ml',
    }, loader: LoaderKind.melonLoader);
    expect(o.where((m) => m['key'] == 'skipMelon'), hasLength(1));
    expect(env.calls, isEmpty);
    expect(o.last, containsPair('code', 0));
  });

  test('loaderUninstall emits uninstalling then uninstalled', () async {
    final o = await run('loaderUninstall', {}, after: LoaderKind.none);
    final keys = [
      for (final m in o)
        if (m['key'] != null) m['key'],
    ];
    expect(keys, ['uninstalling', 'uninstalled']);
  });

  test('loaderUninstall that leaves the loader emits no uninstalled', () async {
    final o = await run('loaderUninstall', {});
    expect(o.where((m) => m['key'] == 'uninstalled'), isEmpty);
    expect(o.last, containsPair('code', 0));
  });

  test('uninstalling Celestine beside an idle MelonLoader says uninstalled', () async {
    File('$game/celestine/Celestine.Core.dll').createSync(recursive: true);
    final out = <Map<String, dynamic>>[];
    await serve(
      Stream.value(jsonEncode({'v': 1, 'id': 1, 'op': 'loaderUninstall', 'args': {}})),
      (l) => out.add(jsonDecode(l) as Map<String, dynamic>),
      makeCtx: (o) => env.ctx().copyWith(
        out: o,
        facts: () async => env.facts(
          loader: CelestineLoader.present(game) ? LoaderKind.celestine : LoaderKind.melonLoader,
        ),
      ),
      jobs: jobs,
    );
    expect([for (final m in out) ?m['key']], ['uninstalling', 'uninstalled']);
    expect(env.calls, isEmpty);
    expect(out.last, containsPair('code', 0));
  });

  test('loaderUpdate installs the current loader again and leaves the mods where they are', () async {
    File('${env.game.path}/UMMMods/A/Info.json').createSync(recursive: true);
    final o = await run('loaderUpdate', {}, loader: LoaderKind.umm, after: LoaderKind.umm);
    expect([for (final m in o) ?m['key']], containsAll(['installing', 'installed']));
    expect(env.calls, [InstallScripts.install(Method.native, os: 'macos')]);
    expect(File('${env.game.path}/UMMMods/A/Info.json').existsSync(), isTrue);
    expect(o.last, containsPair('code', 0));
  });

  test('loaderUpdate without a loader installs none', () async {
    final o = await run('loaderUpdate', {}, loader: LoaderKind.none, after: LoaderKind.none);
    expect(env.calls, isEmpty);
    expect(o.last, containsPair('code', 1));
  });

  test('reinstall that only uninstalls emits no installed key', () async {
    final o = await run(
      'loaderReinstall',
      {'method': 'ml'},
      after: LoaderKind.none,
      slice: false,
    );
    final keys = [for (final m in o) m['key']];
    expect(keys, contains('installing'));
    expect(keys, isNot(contains('installed')));
    expect(keys, isNot(contains('installFailed')));
    expect(env.calls, hasLength(1)); // the uninstall only
    expect(o.last, containsPair('code', 0));
  });

  test(
    'install over an existing MelonLoader re-applies launch options',
    () async {
      final o = await run('loaderInstall', {
        'method': 'ml',
      }, loader: LoaderKind.melonLoader);
      final keys = [for (final m in o) m['key']];
      expect(keys, contains('skipMelon'));
      // No Steam config in the sandbox, so it falls back to the manual lines.
      expect(keys, contains('launchOptionsManual'));
      expect(o.any((m) => '${m['text']}'.contains('setup_helper.sh')), isTrue);
      expect(
        o.any((m) => '${m['text']}'.contains('Loader:')),
        isTrue,
        reason: 'the status lines still show',
      );
      expect(env.calls, isEmpty);
    },
  );

  test('install over an existing UMM does not touch launch options', () async {
    final o = await run('loaderInstall', {'method': 'umm'});
    final keys = [for (final m in o) m['key']];
    expect(keys, contains('skipUmm'));
    expect(keys, isNot(contains('launchOptionsManual')));
  });

  test('moveMods false leaves UMM mods in UMMMods/', () async {
    File('$game/UMMMods/A/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'DisplayName': 'A'}));
    final o = await run('loaderReinstall', {'method': 'native', 'moveMods': false});
    expect(o.last, containsPair('code', 0));
    expect(Directory('$game/UMMMods/A').existsSync(), isTrue);
    expect(Directory('$game/Mods/A').existsSync(), isFalse);
  });

  test('doctorFix repairs the one finding it names', () async {
    for (final d in ['UMMMods/A', 'MelonLoader/B']) {
      File('$game/$d/Info.json').createSync(recursive: true);
    }
    final o = await run('doctorFix', {
      'key': 'docStranded',
    }, loader: LoaderKind.celestine);
    expect(o.last, containsPair('code', 0));
    expect(File('$game/Mods/A/Info.json').existsSync(), isTrue);
    expect(Directory('$game/MelonLoader').existsSync(), isTrue);
  });

  test('installing MelonLoader moves UMM mods without asking, and keeps MelonLoader ones', () async {
    File('$game/Mods/A/Info.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'DisplayName': 'A'}));
    File('$game/Mods/M.dll').createSync();
    await run('loaderReinstall', {'method': 'ml'});
    expect(Directory('$game/UMMMods/A').existsSync(), isTrue);
    expect(Directory('$game/Mods/A').existsSync(), isFalse);
    expect(File('$game/Mods/M.dll').existsSync(), isTrue);
  });

  test('a missing or mistyped argument logs an error and is not 0', () async {
    for (final (op, args) in <(String, Map<String, Object?>)>[
      ('modInstall', {}),
      ('modInstall', {'slug': 5}),
      ('modUpgrade', {'slugs': 'x'}),
      ('modOff', {}),
      ('modOn', {}),
      ('modDelete', {}),
      ('loaderInstall', {'method': 'nope'}),
      ('loaderInstall', {'method': 'ml', 'moveMods': 'yes'}),
    ]) {
      final o = await run(op, args);
      expect(
        o.where((m) => m['event'] == 'log' && m['level'] == 'error'),
        isNotEmpty,
        reason: '$op $args',
      );
      expect(o.last['code'], isNot(0), reason: '$op $args');
    }
  });

  test(
    'installed gives each unrecorded mod a ref Turn off and Remove take',
    () async {
      // A MelonLoader DLL, and UMM folders named neither for their display
      // name nor (with a dot in it) for anything an extension cut would keep.
      File('$game/Mods/KeyViewer.dll').createSync(recursive: true);
      for (final (dir, id, name) in [
        ('KeyCounter', 'KeyCounter', 'Key Counter Pro'),
        ('Tweaks.v2', 'Tweaks2', 'Tweaks'),
      ]) {
        File('$game/UMMMods/$dir/Info.json')
          ..createSync(recursive: true)
          ..writeAsStringSync(jsonEncode({'Id': id, 'DisplayName': name}));
      }
      Future<List<String>> refs() async => [
        for (final m in (await run('installed', {}))[1]['data']['on'] as List)
          m['ref'] as String,
      ];
      final on = await refs();
      expect(on, hasLength(3));
      for (final ref in on) {
        expect(
          (await run('modOff', {'name': ref})).last['code'],
          0,
          reason: ref,
        );
      }
      expect(await refs(), isEmpty);
      expect(ModStore.scanArchived(), hasLength(3));
      for (final a in ModStore.scanArchived()) {
        expect((await run('modOn', {'key': a.key})).last['code'], 0);
      }
      for (final ref in await refs()) {
        expect((await run('modRemove', {'name': ref})).last['code'], 0);
      }
      expect(await refs(), isEmpty);
      expect(ModStore.scanArchived(), isEmpty);
    },
  );

  group('Celestine off list', () {
    late File list;
    setUp(() {
      File('$game/Mods/Course/Info.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'Id': 'CourseMod'}));
      File('$game/Mods/Eer.dll').createSync();
      // Celestine knows a loose DLL by its MelonInfo name, from its report.
      // No version: one would send Installed off for the compat scans.
      File('$game/celestine/load-report.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'mods': [
            {'id': 'EnhancedEffectRemover', 'path': '$game/Mods/Eer.dll'},
          ],
        }));
      list = File('$game/celestine/mods-off.json')
        ..writeAsStringSync(jsonEncode(['coursemod', 'EnhancedEffectRemover', 'KeyLimiter']));
    });
    Future<Map<String, Object?>> installed() async => {
      for (final m in (await run('installed', {}, catalog: Catalog([]), loader: LoaderKind.celestine))[1]['data']['on'] as List)
        m['ref'] as String: m['offInGame'],
    };

    test('installed shows mods turned off in game, and Turn on clears them', () async {
      expect(await installed(), {'Mods/Course': true, 'Mods/Eer.dll': true});
      expect((await run('modOn', {'name': 'Mods/Eer.dll'}, loader: LoaderKind.celestine)).last['code'], 0);
      expect(jsonDecode(list.readAsStringSync()), ['coursemod', 'KeyLimiter']);
      expect(await installed(), {'Mods/Course': true, 'Mods/Eer.dll': null});
      expect((await run('installed', {}, catalog: Catalog([])))[1]['data']['on'].map((m) => m['offInGame']), everyElement(isNull),
          reason: 'another loader ignores the list');
    });

    test('while the game runs Turn on is queued', () async {
      GameProcess.overrideRunning(true);
      addTearDown(() => GameProcess.overrideRunning(false));
      expect((await run('modOn', {'name': 'Mods/Course'}, loader: LoaderKind.celestine)).last['code'], 0);
      expect(PendingQueue.load(game).single.args, ['Mods/Course']);
      expect(jsonDecode(list.readAsStringSync()), hasLength(3));
    });

    group('while the game runs', () {
      setUp(() {
        GameProcess.overrideRunning(true);
        liveSwitchWait = Duration.zero;
        // As Celestine says once CourseMod is back on.
        File('$game/celestine/switches.json').writeAsStringSync(jsonEncode({
          'mods': [
            {'id': 'CourseMod', 'on': true, 'live': true},
            {'id': 'EnhancedEffectRemover', 'on': false, 'live': false},
          ],
        }));
      });
      tearDown(() {
        GameProcess.overrideRunning(false);
        liveSwitchWait = const Duration(seconds: 5);
      });

      test('a mod Celestine switches live is switched through its list, not queued', () async {
        final on = await run('modOn', {'name': 'Mods/Course'}, loader: LoaderKind.celestine);
        expect(on.last['code'], 0);
        expect(on.map((e) => e['text']), contains('Mods/Course: switched on in game'));
        expect(jsonDecode(list.readAsStringSync()), ['EnhancedEffectRemover', 'KeyLimiter']);
        expect((await run('modOff', {'name': 'Mods/Course'}, loader: LoaderKind.celestine)).last['code'], 0);
        expect(jsonDecode(list.readAsStringSync()), ['EnhancedEffectRemover', 'KeyLimiter', 'CourseMod']);
        expect(ModStore.scanArchived(), isEmpty, reason: 'still in Mods/');
        expect(PendingQueue.load(game), isEmpty);
      });

      test('installed says which switches flip live; the others queue as before', () async {
        final rows = (await run('installed', {}, catalog: Catalog([]), loader: LoaderKind.celestine))[1]['data']['on'] as List;
        expect({for (final m in rows) m['ref']: m['live']}, {'Mods/Course': true, 'Mods/Eer.dll': null});
        expect((await run('modOn', {'name': 'Mods/Eer.dll'}, loader: LoaderKind.celestine)).last['code'], 0);
        expect(PendingQueue.load(game).single.args, ['Mods/Eer.dll']);
        expect(jsonDecode(list.readAsStringSync()), hasLength(3));
      });
    });

    test('a mod turned back on from the archive is on in game too', () async {
      expect((await run('modOff', {'name': 'Mods/Course'}, loader: LoaderKind.celestine)).last['code'], 0);
      final key = ModStore.scanArchived().single.key;
      expect((await run('modOn', {'key': key}, loader: LoaderKind.celestine)).last['code'], 0);
      expect(jsonDecode(list.readAsStringSync()), ['EnhancedEffectRemover', 'KeyLimiter']);
    });
  });

  group('Unity Mod Manager link', () {
    late File list;
    setUp(() {
      File('$game/Mods/Course/Info.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'Id': 'CourseMod'}));
      UmmLink.ensure(game, LoaderKind.umm);
      list = File('${UmmLink.dir(game)}/mods-off.json');
    });

    test('helper upgrade preserves switches and replaces the old entry point', () {
      final old = File('${UmmLink.dir(game)}/CelestineClientLink.dll')..writeAsStringSync('old');
      final info = File('${UmmLink.dir(game)}/Info.json')..writeAsStringSync('{}');
      list.writeAsStringSync('["CourseMod"]');
      UmmLink.ensure(game, LoaderKind.umm);
      expect(old.existsSync(), isFalse);
      expect(jsonDecode(info.readAsStringSync())['Id'], 'CelestineHelper');
      expect(list.readAsStringSync(), '["CourseMod"]');
    });

    test('the link is there under UMM only; Installed never lists it', () async {
      expect(File('${UmmLink.dir(game)}/CelestineHelper.dll').readAsBytesSync().take(2), 'MZ'.codeUnits, reason: 'a .NET DLL');
      expect(jsonDecode(File('${UmmLink.dir(game)}/Info.json').readAsStringSync())['EntryMethod'], 'CelestineHelper.Main.Load');
      final rows = (await run('installed', {}, catalog: Catalog([])))[1]['data']['on'] as List;
      expect(rows.map((m) => m['ref']), ['Mods/Course']);
      UmmLink.ensure(game, LoaderKind.celestine);
      expect(Directory(UmmLink.dir(game)).existsSync(), isFalse);
    });

    test('a mod off in UMM shows off; Turn on with the game closed clears it for the next launch', () async {
      list.writeAsStringSync(jsonEncode(['CourseMod']));
      final rows = (await run('installed', {}, catalog: Catalog([])))[1]['data']['on'] as List;
      expect(rows.single['offInGame'], true);
      expect((await run('modOn', {'name': 'Mods/Course'})).last['code'], 0);
      expect(jsonDecode(list.readAsStringSync()), isEmpty);
    });

    test('while the game runs a mod UMM switches live is switched through the link', () async {
      GameProcess.overrideRunning(true);
      liveSwitchWait = Duration.zero;
      addTearDown(() {
        GameProcess.overrideRunning(false);
        liveSwitchWait = const Duration(seconds: 5);
      });
      File('${UmmLink.dir(game)}/switches.json').writeAsStringSync(jsonEncode({
        'mods': [
          {'id': 'CourseMod', 'on': false, 'live': true},
        ],
      }));
      final off = await run('modOff', {'name': 'Mods/Course'});
      expect(off.last['code'], 0);
      expect(off.map((e) => e['text']), contains('Mods/Course: switched off in game'));
      expect(jsonDecode(list.readAsStringSync()), ['CourseMod']);
      expect(ModStore.scanArchived(), isEmpty, reason: 'still in Mods/');
      expect(PendingQueue.load(game), isEmpty);
    });
  });

  group('on and off', () {
    setUp(() {
      File('$game/Mods/Foo/Foo.dll')
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      (AmmRecord()
            ..mods['foo'] = const RecordEntry(
              source: 'mods.json',
              paths: ['Mods/Foo'],
            ))
          .save(game);
    });

    test('modOff archives, modOn restores', () async {
      expect((await run('modOff', {'slug': 'foo'})).last['code'], 0);
      expect(Directory('$game/Mods/Foo').existsSync(), isFalse);
      final key = ModStore.scanArchived().single.key;
      expect((await run('modOn', {'key': key})).last['code'], 0);
      expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isTrue);
      expect(Journal.list(game).map((t) => t.description), [
        'Turn on foo',
        'Turn off foo',
      ]);
    });

    test('modOff while the game runs queues mr --keep', () async {
      GameProcess.overrideRunning(true);
      expect((await run('modOff', {'name': 'foo'})).last['code'], 0);
      expect(Directory('$game/Mods/Foo').existsSync(), isTrue);
      final op = PendingQueue.load(game).single;
      expect(op.command, 'mr');
      expect(op.args, ['foo', '--keep']);
    });

    test('modOn while the game runs queues restore', () async {
      await run('modOff', {'slug': 'foo'});
      final key = ModStore.scanArchived().single.key;
      GameProcess.overrideRunning(true);
      expect((await run('modOn', {'key': key})).last['code'], 0);
      final op = PendingQueue.load(game).single;
      expect(op.command, 'restore');
      expect(op.args, [key]);
    });

    test('pendingApply replays a queued mr --keep', () async {
      GameProcess.overrideRunning(true);
      await run('modOff', {'slug': 'foo'});
      GameProcess.overrideRunning(false);
      expect((await run('pendingApply', {'restart': false})).last['code'], 0);
      expect(Directory('$game/Mods/Foo').existsSync(), isFalse);
      expect(ModStore.scanArchived(), hasLength(1));
    });

    test('pendingCancel drops one queued change by number, or all', () async {
      GameProcess.overrideRunning(true);
      await run('modOff', {'slug': 'foo'});
      await run('modRemove', {'slug': 'foo'});
      expect(PendingQueue.load(game), hasLength(2));
      expect((await run('pendingCancel', {'n': 3})).last['code'], 1);
      expect((await run('pendingCancel', {'n': 1})).last['code'], 0);
      expect(PendingQueue.load(game).single.command, 'remove');
      expect((await run('pendingCancel', {})).last['code'], 0);
      expect(PendingQueue.load(game), isEmpty);
    });

    test('quitGame quits, and forces only when asked to', () async {
      GameProcess.overrideRunning(true);
      expect((await run('quitGame', {})).last['code'], 0);
      expect(GameProcess.isRunning(), isFalse);

      GameProcess.overrideRunning(true, refuses: true);
      expect((await run('quitGame', {'force': 'yes'})).last['code'], 2);
      expect(GameProcess.isRunning(), isTrue);
      expect((await run('quitGame', {'force': true})).last['code'], 0);
      expect(GameProcess.isRunning(), isFalse);
    });

    group('play', () {
      test('starts the game', () async {
        expect((await run('play', {})).last['code'], 0);
        expect(GameProcess.isRunning(), isTrue);
      });

      test('makes the queued changes before the game starts', () async {
        GameProcess.overrideRunning(true);
        await run('modOff', {'slug': 'foo'});
        GameProcess.overrideRunning(false);
        expect((await run('play', {})).last['code'], 0);
        expect(Directory('$game/Mods/Foo').existsSync(), isFalse);
        expect(PendingQueue.load(game), isEmpty);
        expect(GameProcess.isRunning(), isTrue);
      });

      test("doesn't start the game when a queued change fails", () async {
        // A change already made is no failure; a mod nobody has is.
        PendingQueue.add(game, const PendingOp('install', ['nope']));
        expect((await run('play', {}, catalog: Catalog([]))).last['code'], 1);
        expect(GameProcess.isRunning(), isFalse);
      });

      test('starts the game without Steam, queued changes first', () async {
        // No game to open itself, though Steam would have started it.
        final gone = await run('play', {'steam': false});
        expect(gone.last['code'], 1);
        expect(gone.toString(), contains('launchDirectFailed'));
        expect(GameProcess.isRunning(), isFalse);

        fakeGame(env);
        PendingQueue.add(game, const PendingOp('mr', ['foo', '--keep']));
        expect((await run('play', {'steam': false})).last['code'], 0);
        expect(PendingQueue.load(game), isEmpty);
        expect(GameProcess.isRunning(), isTrue);
        expect(SteamConfig.isSteamRunning(), isFalse);
      });

      test('leaves a running game and its queue alone', () async {
        GameProcess.overrideRunning(true);
        await run('modOff', {'slug': 'foo'});
        expect((await run('play', {})).last['code'], 0);
        expect(PendingQueue.load(game), hasLength(1));
      });
    });

    test('revert undoes a modOff', () async {
      await run('modOff', {'slug': 'foo'});
      expect((await run('revert', {'id': '1'})).last['code'], 0);
      expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isTrue);
    });

    test(
      'modDelete deletes an archived entry for good, never queued',
      () async {
        await run('modOff', {'slug': 'foo'});
        final key = ModStore.scanArchived().single.key;
        // It never touches Mods/, so a running game doesn't hold it back.
        GameProcess.overrideRunning(true);
        expect((await run('modDelete', {'key': key})).last['code'], 0);
        expect(ModStore.scanArchived(), isEmpty);
        expect(PendingQueue.load(game), isEmpty);
      },
    );

    test('modDelete of an unknown key logs an error and is not 0', () async {
      final o = await run('modDelete', {'key': 'nope'});
      expect(
        o.where((m) => m['event'] == 'log' && m['level'] == 'error'),
        isNotEmpty,
      );
      expect(
        o.last,
        allOf(containsPair('event', 'done'), isNot(containsPair('code', 0))),
      );
    });

    test('modRemove deletes for good', () async {
      expect((await run('modRemove', {'slug': 'foo'})).last['code'], 0);
      expect(Directory('$game/Mods/Foo').existsSync(), isFalse);
      expect(ModStore.scanArchived(), isEmpty);
    });
  });
}
