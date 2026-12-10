import 'dart:io';

import 'package:amm/src/gui_launch.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  test('moveFromAmm renames amm to final and links finaltui and finalgui', () {
    final dir = testEnv().tmp;
    File('${dir.path}/amm').writeAsStringSync('bin');
    Link('${dir.path}/ammtui').createSync('amm');
    final r = moveFromAmm('${dir.path}/amm');
    expect(r?.exe, '${dir.path}/final');
    expect(File('${dir.path}/final').readAsStringSync(), 'bin');
    expect(File('${dir.path}/amm').existsSync(), isFalse);
    expect(Link('${dir.path}/ammtui').existsSync(), isFalse);
    expect(Link('${dir.path}/finaltui').targetSync(), 'final');
    expect(Link('${dir.path}/finalgui').targetSync(), 'final');
  });

  test('moveFromAmm does nothing for a file named final', () {
    final dir = testEnv().tmp;
    File('${dir.path}/final').writeAsStringSync('bin');
    expect(moveFromAmm('${dir.path}/final'), isNull);
    expect(File('${dir.path}/final').existsSync(), isTrue);
    expect(Link('${dir.path}/finalgui').existsSync(), isFalse);
  });
}
