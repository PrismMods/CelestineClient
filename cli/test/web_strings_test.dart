import 'dart:io';

import 'package:amm/src/msg.dart';
import 'package:amm_core/amm_core.dart';
import 'package:test/test.dart';

/// strings.js is `const STRINGS = { en: {…}, ko: {…} }`, en first.
Map<String, String> blocks() {
  final src = File('../app/web/strings.js').readAsStringSync();
  final ko = src.indexOf(RegExp(r'^\s*ko: \{', multiLine: true));
  expect(ko, greaterThan(0), reason: 'no ko block');
  return {'en': src.substring(0, ko), 'ko': src.substring(ko)};
}

Set<String> keys(String block) => {
  for (final m in RegExp(r'^\s*(\w+):', multiLine: true).allMatches(block))
    m[1]!,
}..removeAll(['en', 'ko']);

void main() {
  test('every Msg has en and ko strings', () {
    for (final m in Msg.values) {
      for (final MapEntry(key: lang, value: block) in blocks().entries) {
        expect(
          block,
          matches(RegExp('^\\s*${m.name}:', multiLine: true)),
          reason: '${m.name} missing in $lang',
        );
      }
    }
  });

  test('the game-build advice strings exist in en and ko', () {
    for (final MapEntry(key: lang, value: block) in blocks().entries) {
      for (final k in ['compatRecommended', 'compatSwitch', 'compatWait', 'compatChecked']) {
        expect(keys(block), contains(k), reason: '$k missing in $lang');
      }
    }
  });

  test('every loader copy has en and ko strings', () {
    for (final MapEntry(key: lang, value: block) in blocks().entries) {
      for (final c in LoaderCopy.values) {
        expect(keys(block), contains('copy_${c.name}'), reason: '${c.name} missing in $lang');
      }
    }
  });

  test('en and ko have the same keys', () {
    final b = blocks();
    expect(keys(b['ko']!), keys(b['en']!));
  });

  group('plain English lines have a translation', () {
    // As plain() in app.js reads them.
    Map<String, String> logs(String block) => {
      for (final m in RegExp(
        r"""^\s*(log_\w+): (['"])(.*)\2,$""",
        multiLine: true,
      ).allMatches(block))
        m[1]!: m[3]!.replaceAll(r"\'", "'"),
    };
    final hole = RegExp(r'\{\w+\}');
    late final en = logs(blocks()['en']!);
    late final patterns = [
      for (final s in en.values)
        RegExp('^${s.split(hole).map(RegExp.escape).join('(.+)')}\$'),
    ];
    void known(String line) => expect(
      patterns.any((p) => p.hasMatch(line)),
      isTrue,
      reason: 'add a log_ string to app/web/strings.js for: $line',
    );

    test('with the same placeholders in both languages', () {
      final ko = logs(blocks()['ko']!);
      expect(ko.keys, en.keys);
      Set<String> holes(String s) => {for (final m in hole.allMatches(s)) m[0]!};
      for (final k in en.keys) {
        // The Korean may leave one out, never name one that isn't there.
        expect(holes(en[k]!), containsAll(holes(ko[k]!)), reason: k);
      }
    });

    test('the steps of a loader change', () {
      final game = Directory.systemTemp.createTempSync('amm_plan');
      addTearDown(() => game.deleteSync(recursive: true));
      void write(String path, [String text = 'x']) =>
          File('${game.path}/$path')
            ..createSync(recursive: true)
            ..writeAsStringSync(text);
      for (final (dir, id) in [
        ('Mods', 'A'),
        ('UMMMods', 'B'),
        ('Mods', 'C'),
        ('UMMMods', 'C'),
      ]) {
        write('$dir/$id/Info.json', '{"Id": "$id"}');
        write('$dir/$id/$id.dll');
      }
      write('Mods/Melon.dll');
      write('Mods/Own/mod.json', '{}');
      write('Mods/Folder/Folder.dll');
      write('MelonLoader/x');
      write('celestine/Celestine.Core.dll');
      final lines = {
        for (final from in [null, ...Method.values])
          for (final to in Method.values)
            ...[
              MigrationPlan.of(game.path, from: from, to: to),
              if (to == Method.neoumm)
                MigrationPlan.of(game.path, from: from, to: to, neo: const [
                  NeoStep('MelonLoader', null, 'MelonLoader; not needed'),
                  NeoStep('UMMMods/B', 'Mods/B', 'UMM mods live in Mods/'),
                ]),
            ].expand((p) => [...p.steps, ...p.warnings]),
      };
      for (final start in ['Uninstall', 'Clear', 'Set', 'Offer', 'Clean', 'Left', 'Melon', 'Celestine mods', 'Remove', 'Move UMMMods']) {
        expect(lines.any((l) => l.startsWith(start)), isTrue, reason: start);
      }
      lines.forEach(known);
    });

    test('what the install scripts print', () {
      var n = 0;
      for (final os in ['macos', 'linux']) {
        for (final f in Directory('../$os').listSync().whereType<File>()) {
          if (!f.path.endsWith('.sh')) continue;
          // Only 2.x apps run these.
          if (os == 'macos' && f.path.contains('adofai-umm')) continue;
          for (final l in f.readAsLinesSync()) {
            final m = RegExp(r'^\s*echo "([^"]*)"( >&2)?$').firstMatch(l);
            if (m == null) continue;
            final line = m[1]!
                .replaceFirst(RegExp('^(error|ok|info|detail|subtitle):'), '')
                .replaceAll(RegExp(r'\$\([^)]*\)|\$\{[^}]*\}|\$\w+'), 'x')
                .trim();
            if (line.isEmpty || line.startsWith('rm ')) continue;
            known(line);
            n++;
          }
        }
      }
      expect(n, greaterThan(50));
    });
  });
}
