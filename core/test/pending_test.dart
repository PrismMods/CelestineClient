import 'dart:async';
import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory game;
  setUp(() => game = Directory.systemTemp.createTempSync('amm_pending_'));
  tearDown(() => game.deleteSync(recursive: true));

  test('queue round-trips and an empty queue removes the file', () {
    expect(PendingQueue.load(game.path), isEmpty);
    PendingQueue.add(game.path, const PendingOp('install', ['a'], beta: true));
    PendingQueue.add(game.path, const PendingOp('remove', ['b', 'c'], keep: true));
    PendingQueue.add(game.path, const PendingOp('install', ['d'], version: 'v1.0'));
    final ops = PendingQueue.load(game.path);
    expect(ops.map((o) => o.toString()),
        ['install a (beta)', 'remove b c (keep)', 'install d (v1.0)']);
    PendingQueue.save(game.path, []);
    expect(File(p.join(game.path, '.amm', 'pending.json')).existsSync(), isFalse);
  });

  test('apply drops and counts an op that throws, then runs the rest', () async {
    PendingQueue.add(game.path, const PendingOp('remove', ['a']));
    PendingQueue.add(game.path, const PendingOp('install', ['b']));
    final seen = <String>[];
    final failed = await PendingQueue.apply(game.path, (o) async {
      seen.add(o.toString());
      if (o.command == 'remove') throw StateError('boom');
      return true;
    });
    expect(seen, ['remove a', 'install b']);
    expect(failed, 1);
    expect(PendingQueue.load(game.path), isEmpty);
  });

  test('applyWithRestart quits, applies in order, then relaunches', () async {
    addTearDown(() => GameProcess.overrideRunning(null));
    PendingQueue.add(game.path, const PendingOp('remove', ['a']));
    PendingQueue.add(game.path, const PendingOp('install', ['b']));
    GameProcess.overrideRunning(true);
    final seen = <String>[];
    final r = await PendingQueue.applyWithRestart(game.path, (o) async {
      expect(GameProcess.isRunning(), isFalse);
      seen.add(o.toString());
      return o.command == 'remove';
    });
    expect(seen, ['remove a', 'install b']);
    expect(r, (closed: true, failed: 1, relaunched: true));
    expect(GameProcess.isRunning(), isTrue);
    expect(PendingQueue.load(game.path), isEmpty);
  });

  test('applyWithRestart leaves a closed game closed', () async {
    addTearDown(() => GameProcess.overrideRunning(null));
    GameProcess.overrideRunning(false);
    PendingQueue.add(game.path, const PendingOp('upgrade', []));
    final r = await PendingQueue.applyWithRestart(game.path, (_) async => true);
    expect(r, (closed: true, failed: 0, relaunched: false));
    expect(GameProcess.isRunning(), isFalse);
  });

  group('quit', () {
    tearDown(() => GameProcess.overrideRunning(null));
    Future<bool> quit({bool force = false}) => GameProcess.quit(
        force: force, timeout: const Duration(milliseconds: 10));

    test('is done when the game is not running', () async {
      GameProcess.overrideRunning(false, refuses: true);
      expect(await quit(), isTrue);
    });

    test('closes a running game', () async {
      GameProcess.overrideRunning(true);
      expect(await quit(), isTrue);
      expect(GameProcess.isRunning(), isFalse);
    });

    test('leaves a game that refuses open, until forced', () async {
      GameProcess.overrideRunning(true, refuses: true);
      expect(await quit(), isFalse);
      expect(GameProcess.isRunning(), isTrue);
      expect(await quit(force: true), isTrue);
      expect(GameProcess.isRunning(), isFalse);
    });

    test('sees a game that closes while it waits', () async {
      GameProcess.overrideRunning(true, refuses: true);
      Timer(const Duration(milliseconds: 50),
          () => GameProcess.overrideRunning(false));
      expect(await GameProcess.quit(timeout: const Duration(seconds: 5)), isTrue);
    });
  });

  test('applyWithRestart changes nothing when the game refuses to quit', () async {
    addTearDown(() => GameProcess.overrideRunning(null));
    GameProcess.overrideRunning(true, refuses: true);
    PendingQueue.add(game.path, const PendingOp('upgrade', []));
    final r = await PendingQueue.applyWithRestart(
        game.path, (_) async => fail('ran'), timeout: Duration.zero);
    expect(r, (closed: false, failed: 0, relaunched: false));
    expect(PendingQueue.load(game.path), hasLength(1));
  });

  test('a corrupt queue reads as empty', () {
    File(p.join(game.path, '.amm', 'pending.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{nope');
    expect(PendingQueue.load(game.path), isEmpty);
  });

  test('isGameProcess matches macOS, Linux and Proton names', () {
    expect(
        GameProcess.isGameProcess('/Users/x/Library/Application Support/Steam/'
            'steamapps/common/A Dance of Fire and Ice/'
            'ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce'),
        isTrue);
    expect(GameProcess.isGameProcess('ADanceOfFireAnd'), isTrue);
    expect(GameProcess.isGameProcess('A Dance of Fire'), isTrue);
    expect(GameProcess.isGameProcess('/usr/bin/steam'), isFalse);
    expect(
        GameProcess.isGameProcess('/Users/x/Library/Application Support/Steam/'
            'steamapps/common/A Dance of Fire and Ice/setup_helper.sh'),
        isFalse);
    expect(
        GameProcess.isGameProcess(
            '/Applications/Celestine Client.app/Contents/MacOS/CelestineClient'),
        isFalse);
    expect(GameProcess.isGameProcess(''), isFalse);
  });

  group('without Steam', () {
    List<String>? cmd(String os, LoaderKind loader) =>
        GameProcess.direct(game.path, loader, os: os)?.cmd;
    String at(String name) => '${game.path}/$name';

    test('only the older Unity player gets the legacy search path', () {
      final managed = Directory(at('ADanceOfFireAndIce.app/Contents/Resources/Data/Managed'))..createSync(recursive: true);
      File(at('celestine/legacy/netstandard.dll')).createSync(recursive: true);
      final arg = 'DOORSTOP_MONO_DLL_SEARCH_PATH_OVERRIDE=${at('celestine/legacy')}';
      expect(cmd('macos', LoaderKind.celestine), contains(arg));
      File('${managed.path}/netstandard.dll').createSync();
      expect(cmd('macos', LoaderKind.celestine), isNot(contains(arg)));
    });

    test('macOS opens the app with what the loader needs', () {
      expect(cmd('macos', LoaderKind.none), isNull);
      final app = at('ADanceOfFireAndIce.app');
      Directory(app).createSync();
      expect(cmd('macos', LoaderKind.celestine), [
        'open',
        '--env',
        'DOORSTOP_ENABLED=1',
        '--env',
        'DOORSTOP_TARGET_ASSEMBLY=${at('celestine/Celestine.Core.dll')}',
        '--env',
        'DYLD_INSERT_LIBRARIES=${at('libdoorstop.dylib')}',
        app,
      ]);
      expect(cmd('macos', LoaderKind.melonLoader), [
        'open',
        '--env',
        'DYLD_LIBRARY_PATH=${game.path}',
        '--env',
        'DYLD_INSERT_LIBRARIES=${at('MelonLoader.Bootstrap.dylib')}',
        app,
      ]);
      // UMM an older version of this app patched in, then the official one.
      expect(cmd('macos', LoaderKind.umm), ['open', app]);
      File('$app/libdoorstop.dylib').createSync();
      expect(cmd('macos', LoaderKind.umm), [
        'open',
        '--env',
        'DOORSTOP_ENABLED=1',
        '--env',
        'DOORSTOP_TARGET_ASSEMBLY=$app/Contents/Resources/Data/Managed/UnityModManager/UnityModManager.dll',
        '--env',
        'DYLD_INSERT_LIBRARIES=$app/libdoorstop.dylib',
        app,
      ]);
      expect(cmd('macos', LoaderKind.none), ['open', app]);
      expect({
        for (final l in LoaderKind.values)
          if (GameProcess.direct(game.path, l, os: 'macos')?.mods != true) l,
      }, {LoaderKind.umm, LoaderKind.neoumm});
      expect(cmd('macos', LoaderKind.neoumm), isNull); // only through its script
    });

    test("Linux runs the game through the loader's script", () {
      // The Windows build, which only Steam can run.
      File(at('A Dance of Fire and Ice.exe')).createSync();
      expect(cmd('linux', LoaderKind.celestine), isNull);
      final exe = at('ADanceOfFireAndIce');
      File(exe).createSync();
      expect(cmd('linux', LoaderKind.celestine), [at('run.sh'), exe]);
      expect(cmd('linux', LoaderKind.neoumm), [at('run.sh'), exe]);
      expect(cmd('linux', LoaderKind.melonLoader), [at('setup_helper.sh'), exe]);
      expect(cmd('linux', LoaderKind.umm), [exe]);
      expect(cmd('linux', LoaderKind.none), [exe]);
    });

    test('Windows runs the .exe', () {
      expect(cmd('windows', LoaderKind.celestine), isNull);
      final exe = at('A Dance of Fire and Ice.exe');
      File(exe).createSync();
      expect(cmd('windows', LoaderKind.celestine), [exe]);
    }, skip: Platform.isWindows ? 'paths are joined with /' : false);
  });
}
