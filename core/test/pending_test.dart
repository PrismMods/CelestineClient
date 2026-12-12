import 'dart:io';

import 'package:amm_core/amm_core.dart';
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
    expect(GameProcess.isGameProcess(''), isFalse);
  });
}
