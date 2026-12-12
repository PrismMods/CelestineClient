import 'dart:io';

import 'package:amm/src/msg.dart';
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

  test('en and ko have the same keys', () {
    final b = blocks();
    expect(keys(b['ko']!), keys(b['en']!));
  });
}
