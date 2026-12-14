import 'dart:convert';
import 'dart:io';

import 'package:amm/src/context.dart';
import 'package:amm/src/history_commands.dart';
import 'package:amm/src/mod_commands.dart';
import 'package:amm/src/pending_commands.dart';
import 'package:amm_core/amm_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late TestEnv env;
  late String game;
  setUp(() {
    env = testEnv();
    game = env.game.path;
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

  Ctx ctx() => env.ctx(facts: env.facts(loader: LoaderKind.umm), yes: true);

  test('mr while the game runs queues; apply runs it once closed', () async {
    GameProcess.overrideRunning(true);
    expect(await remove(ctx(), ['foo']), 0);
    expect(env.sink.toString(), contains('`remove foo` is queued'));
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isTrue);

    env.sink.clear();
    expect(await pending(ctx(), null), 0);
    expect(env.sink.toString(), contains('1. remove foo'));

    expect(await pending(ctx(), 'apply'), 1);
    expect(env.sink.toString(), contains('ADOFAI is still running.'));
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isTrue);

    GameProcess.overrideRunning(false);
    expect(await pending(ctx(), 'apply'), 0);
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isFalse);
    expect(PendingQueue.load(game), isEmpty);
  });

  test('pending apply replays restore', () async {
    expect(await remove(ctx(), ['foo'], keep: true), 0);
    final key = ModStore.scanArchived().single.key;
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isFalse);
    GameProcess.overrideRunning(true);
    expect(await restore(ctx(), 'foo'), 0);
    expect(env.sink.toString(), contains('`restore $key` is queued'));
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isFalse);
    GameProcess.overrideRunning(false);
    expect(await pending(ctx(), 'apply'), 0);
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isTrue);
    expect(PendingQueue.load(game), isEmpty);
  });

  test('apply --restart quits, applies and relaunches the game', () async {
    GameProcess.overrideRunning(true);
    expect(await remove(ctx(), ['foo']), 0);
    env.sink.clear();
    expect(await pending(ctx(), 'apply', restart: true), 0);
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isFalse);
    expect(PendingQueue.load(game), isEmpty);
    expect(GameProcess.isRunning(), isTrue);
    expect(env.sink.toString(), contains('Starting ADOFAI through Steam.'));
  });

  test('apply --restart without confirmation changes nothing', () async {
    GameProcess.overrideRunning(true);
    PendingQueue.add(game, const PendingOp('remove', ['foo']));
    final noYes = env.ctx(facts: env.facts(loader: LoaderKind.umm), yes: false);
    expect(await pending(noYes, 'apply', restart: true), 1);
    expect(GameProcess.isRunning(), isTrue);
    expect(PendingQueue.load(game), hasLength(1));
  });

  // Queued while the game ran, then done by hand once it had closed.
  test('a queued change already made is no failure', () async {
    expect(await remove(ctx(), ['foo'], keep: true), 0);
    final key = ModStore.scanArchived().single.key;
    PendingQueue.add(game, const PendingOp('mr', ['foo', '--keep']));
    PendingQueue.add(game, const PendingOp('remove', ['foo']));
    expect(await pending(ctx(), 'apply'), 0);
    expect(ModStore.scanArchived().single.key, key);

    expect(await restore(ctx(), key), 0);
    PendingQueue.add(game, PendingOp('restore', [key]));
    expect(await pending(ctx(), 'apply'), 0);
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isTrue);
    expect(PendingQueue.load(game), isEmpty);
    expect(env.sink.toString(), isNot(contains('No installed mod matches')));

    // Asked for directly, it is still an error.
    expect(await remove(ctx(), ['nope']), 1);
    expect(await restore(ctx(), 'nope'), 1);
  });

  test('a queued change that fails does not hold up the rest', () async {
    // Archived before the game folder moved: the undo history refuses to
    // restore it outside the game folder.
    final entry = Directory('$game/.adofai-archive/old-1')
      ..createSync(recursive: true);
    Directory('${entry.path}/Old').createSync();
    File('${entry.path}/_archive.json').writeAsStringSync(
      jsonEncode({
        'name': 'Old',
        'origin': '${env.tmp.path}/moved/Mods/Old',
        'payload': 'Old',
      }),
    );
    expect(await restore(ctx(), 'old-1'), 1);
    expect(env.sink.toString(), contains("Couldn't turn Old back on"));

    PendingQueue.add(game, const PendingOp('restore', ['old-1']));
    PendingQueue.add(game, const PendingOp('remove', ['foo']));
    expect(await pending(ctx(), 'apply'), 1);
    expect(PendingQueue.load(game), isEmpty);
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isFalse);
  });

  group('quit', () {
    test('says so when the game is not running', () async {
      expect(await quitGame(ctx()), 0);
      expect(env.sink.toString(), contains("ADOFAI isn't running"));
    });

    test('closes the game and leaves the queue for later', () async {
      GameProcess.overrideRunning(true);
      await remove(ctx(), ['foo']);
      expect(await quitGame(ctx()), 0);
      expect(GameProcess.isRunning(), isFalse);
      expect(PendingQueue.load(game), hasLength(1));
    });

    test('a game that refuses stays open until forced', () async {
      GameProcess.overrideRunning(true, refuses: true);
      expect(await quitGame(ctx(), timeout: Duration.zero), 1);
      expect(env.sink.toString(), contains('ADOFAI is still open'));
      expect(GameProcess.isRunning(), isTrue);
      expect(await quitGame(ctx(), force: true), 0);
      expect(GameProcess.isRunning(), isFalse);
    });
  });

  test('clear empties the queue', () async {
    PendingQueue.add(game, const PendingOp('upgrade', []));
    expect(await pending(ctx(), 'clear'), 0);
    expect(PendingQueue.load(game), isEmpty);
  });

  test('revert refuses while the game runs', () async {
    expect(await remove(ctx(), ['foo']), 0);
    GameProcess.overrideRunning(true);
    expect(await revert(ctx(), '1'), 1);
    expect(env.sink.toString(), contains('Close ADOFAI first'));
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isFalse);
  });
}
