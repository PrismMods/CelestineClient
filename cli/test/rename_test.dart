import 'dart:io';

import 'package:amm/src/gui_launch.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  moveTests();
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

void moveTests() {
  test('a failed move leaves amm working and prints why', () {
    final dir = testEnv().tmp;
    File('${dir.path}/amm').writeAsStringSync('bin');
    Directory('${dir.path}/finalgui').createSync(); // blocks the link
    final said = <String>[];
    expect(moveFromAmm('${dir.path}/amm', onError: said.add), isNull);
    expect(File('${dir.path}/amm').existsSync(), isTrue);
    expect(File('${dir.path}/final').existsSync(), isFalse);
    expect(Link('${dir.path}/finaltui').existsSync(), isFalse);
    expect(said.single, contains('still running as amm'));
  });

  test('a read-only folder leaves amm working', () {
    final dir = testEnv().tmp;
    File('${dir.path}/amm').writeAsStringSync('bin');
    Process.runSync('chmod', ['555', dir.path]);
    addTearDown(() => Process.runSync('chmod', ['755', dir.path]));
    if (Process.runSync('id', ['-u']).stdout.toString().trim() == '0') return;
    final said = <String>[];
    expect(moveFromAmm('${dir.path}/amm', onError: said.add), isNull);
    expect(File('${dir.path}/amm').existsSync(), isTrue);
    expect(said, hasLength(1));
  });

  test('final as a directory or a file skips the move', () {
    for (final make in [
      (String p) => Directory(p).createSync(),
      (String p) => File(p).writeAsStringSync('x'),
    ]) {
      final dir = testEnv().tmp;
      File('${dir.path}/amm').writeAsStringSync('bin');
      make('${dir.path}/final');
      expect(moveFromAmm('${dir.path}/amm'), isNull);
      expect(File('${dir.path}/amm').existsSync(), isTrue);
      expect(Link('${dir.path}/finalgui').existsSync(), isFalse);
    }
  });
}
