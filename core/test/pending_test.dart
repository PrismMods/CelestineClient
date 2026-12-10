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
    final ops = PendingQueue.load(game.path);
    expect(ops.map((o) => o.toString()),
        ['install a (beta)', 'remove b c (keep)']);
    PendingQueue.save(game.path, []);
    expect(File(p.join(game.path, '.amm', 'pending.json')).existsSync(), isFalse);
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
