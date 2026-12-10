import 'dart:io';

import 'package:amm/src/msg.dart';
import 'package:test/test.dart';

void main() {
  test('every Msg has en and ko strings', () {
    final src = File('../app/web/strings.js').readAsStringSync();
    // strings.js is `const STRINGS = { en: {…}, ko: {…} }`, en first.
    final ko = src.indexOf(RegExp(r'^\s*ko: \{', multiLine: true));
    expect(ko, greaterThan(0), reason: 'no ko block');
    final blocks = {'en': src.substring(0, ko), 'ko': src.substring(ko)};
    for (final m in Msg.values) {
      for (final MapEntry(key: lang, value: block) in blocks.entries) {
        expect(
          block,
          matches(RegExp('^\\s*${m.name}:', multiLine: true)),
          reason: '${m.name} missing in $lang',
        );
      }
    }
  });
}
