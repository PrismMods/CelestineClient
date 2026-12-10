import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late Directory root;
  late String game;
  late http.Client saved;

  setUp(() {
    saved = httpClient;
    root = Directory.systemTemp.createTempSync('journal_test');
    game = p.join(root.path, 'game');
    Directory(game).createSync();
    GamePaths.overrideGamePath(game);
  });
  tearDown(() {
    httpClient = saved;
    GamePaths.overrideGamePath(null);
    root.deleteSync(recursive: true);
  });

  File file(String rel, [String? content]) {
    final f = File(p.join(game, rel));
    if (content != null) {
      f
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
    }
    return f;
  }

  String staged(String name, String content) {
    final f = File(p.join(root.path, 'staging', name))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    return f.path;
  }

  test('revert undoes put, remove and move, newest first', () {
    file('Mods/A/a.dll', 'old a');
    file('Mods/B/b.dll', 'b');
    file('UMMMods/C/c.dll', 'c');
    file('.amm/installed.json', '{"mods":{}}');
    final tx = Journal.begin(game, 'mixed');
    tx.put(staged('a.dll', 'new a'), p.join(game, 'Mods/A/a.dll'));
    tx.remove(p.join(game, 'Mods/B'));
    tx.move(p.join(game, 'UMMMods/C'), p.join(game, 'Mods/C'));
    file('.amm/installed.json', '{"mods":{"a":1}}');
    tx.commit();

    expect(file('Mods/A/a.dll').readAsStringSync(), 'new a');
    expect(Directory(p.join(game, 'Mods/B')).existsSync(), isFalse);
    expect(file('Mods/C/c.dll').existsSync(), isTrue);

    final undone = Journal.revert(game, tx.id);
    expect(undone.map((t) => t.id), [tx.id]);
    expect(file('Mods/A/a.dll').readAsStringSync(), 'old a');
    expect(file('Mods/B/b.dll').readAsStringSync(), 'b');
    expect(file('UMMMods/C/c.dll').readAsStringSync(), 'c');
    expect(file('Mods/C/c.dll').existsSync(), isFalse);
    expect(file('.amm/installed.json').readAsStringSync(), '{"mods":{}}');
    expect(Journal.list(game).single.status, TxStatus.reverted);
  });

  test('reverting an older change also undoes the later ones', () {
    final first = Journal.begin(game, 'one')
      ..put(staged('x', '1'), p.join(game, 'Mods/x'))
      ..commit();
    final second = Journal.begin(game, 'two')
      ..put(staged('x', '2'), p.join(game, 'Mods/x'))
      ..commit();
    final undone = Journal.revert(game, first.id);
    expect(undone.map((t) => t.id), [second.id, first.id]);
    expect(file('Mods/x').existsSync(), isFalse);
    expect(() => Journal.revert(game, first.id), throwsA(isA<JournalException>()));
  });

  test('undo never deletes: what it takes away goes to undone/', () {
    final tx = Journal.begin(game, 'add')
      ..put(staged('x', 'mine'), p.join(game, 'Mods/x'))
      ..commit();
    Journal.revert(game, tx.id);
    final undone = Directory(p.join(Journal.dir(game), tx.id, 'undone'));
    expect(undone.listSync().map((e) => File(e.path).readAsStringSync()), ['mine']);
  });

  test('a record that did not exist is removed again', () {
    final tx = Journal.begin(game, 'first install');
    file('.amm/installed.json', '{}');
    tx.commit();
    Journal.revert(game, tx.id);
    expect(file('.amm/installed.json').existsSync(), isFalse);
  });

  test('an open (crashed) transaction can still be reverted', () {
    final tx = Journal.begin(game, 'crash')
      ..put(staged('x', '1'), p.join(game, 'Mods/x'));
    expect(Journal.list(game).single.status, TxStatus.open);
    Journal.revert(game, tx.id);
    expect(file('Mods/x').existsSync(), isFalse);
  });

  test('refuses paths outside the game', () {
    final tx = Journal.begin(game, 'bad');
    expect(() => tx.remove(p.join(root.path, 'elsewhere')),
        throwsA(isA<JournalException>()));
  });

  test('keeps only the newest ${Journal.keep}', () {
    for (var i = 0; i < Journal.keep + 3; i++) {
      Journal.begin(game, 'n$i').commit();
    }
    final all = Journal.list(game);
    expect(all, hasLength(Journal.keep));
    expect(all.first.description, 'n${Journal.keep + 2}');
  });

  group('ModOps', () {
    ModTarget target() => ModTarget(
        gameRoot: game, isV2: false, gameVersion: '3.4.0', melon: false, platform: 'macos');
    final cat = Catalog.merge(
        [const Mod(id: 'Folder', slug: 'folder', url: 'https://x/f.zip', version: '1')], []);

    test('install then revert leaves the game as it was', () async {
      httpClient = MockClient((_) async => http.Response.bytes(
          zip({'Folder/Info.json': '{"Id":"Folder"}', 'Folder/M.dll': 'new'}), 200));
      file('Mods/Folder/M.dll', 'old');
      final r = AmmRecord.load(game);
      r.mods['folder'] = await ModOps.install(cat.find('folder')!, target());
      r.save(game);
      expect(file('Mods/Folder/M.dll').readAsStringSync(), 'new');

      final tx = Journal.list(game).single;
      expect(tx.description, 'Install folder 1');
      Journal.revert(game, tx.id);
      expect(file('Mods/Folder/M.dll').readAsStringSync(), 'old');
      expect(file('Mods/Folder/Info.json').existsSync(), isFalse);
      expect(AmmRecord.load(game).mods, isEmpty);
    });

    test('remove keeps the files in the history and revert restores them', () {
      file('Mods/Folder/M.dll', 'x');
      final r = AmmRecord()
        ..mods['folder'] = const RecordEntry(source: 'mods.json', paths: ['Mods/Folder']);
      r.save(game);
      ModOps.remove('folder', r, game);
      r.save(game);
      expect(file('Mods/Folder/M.dll').existsSync(), isFalse);

      Journal.revert(game, Journal.list(game).single.id);
      expect(file('Mods/Folder/M.dll').readAsStringSync(), 'x');
      expect(AmmRecord.load(game).mods.keys, ['folder']);
    });
  });
}
