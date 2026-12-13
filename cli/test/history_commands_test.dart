import 'dart:io';

import 'package:amm/src/history_commands.dart';
import 'package:amm/src/mod_commands.dart';
import 'package:amm_core/amm_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late TestEnv env;
  setUp(() => env = testEnv());

  test('history is empty at first', () async {
    expect(await history(env.ctx()), 0);
    expect(env.sink.toString(), contains('No changes recorded yet.'));
  });

  test('mr shows in history and revert 1 brings the mod back', () async {
    final game = env.game.path;
    File('$game/Mods/Foo/Foo.dll')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    (AmmRecord()
          ..mods['foo'] = const RecordEntry(
            source: 'mods.json',
            paths: ['Mods/Foo'],
          ))
        .save(game);

    expect(await remove(env.ctx(), ['foo']), 0);
    expect(File('$game/Mods/Foo/Foo.dll').existsSync(), isFalse);

    expect(await history(env.ctx()), 0);
    expect(env.sink.toString(), contains('1  '));
    expect(env.sink.toString(), contains('Remove foo'));

    expect(await revert(env.ctx(), '1'), 0);
    expect(File('$game/Mods/Foo/Foo.dll').readAsStringSync(), 'x');
    expect(AmmRecord.load(game).mods.keys, ['foo']);
    expect(env.sink.toString(), contains('Undid: Remove foo'));

    env.sink.clear();
    await history(env.ctx());
    expect(env.sink.toString(), contains('(undone)'));
  });

  test('mr of two mods reverts one at a time with the right record', () async {
    final game = env.game.path;
    final r = AmmRecord();
    for (final n in ['A', 'B']) {
      File('$game/Mods/$n/$n.dll').createSync(recursive: true);
      r.mods[n.toLowerCase()] = RecordEntry(
        source: 'mods.json',
        paths: ['Mods/$n'],
      );
    }
    r.save(game);
    expect(await remove(env.ctx(), ['a', 'b']), 0);
    expect(await revert(env.ctx(), '1'), 0);
    expect(AmmRecord.load(game).mods.keys, ['b']);
    expect(File('$game/Mods/B/B.dll').existsSync(), isTrue);
    expect(File('$game/Mods/A/A.dll').existsSync(), isFalse);
  });

  test('revert with an unknown number exits 1', () async {
    expect(await revert(env.ctx(), '3'), 1);
    expect(env.sink.toString(), contains('No change "3"'));
  });
}
