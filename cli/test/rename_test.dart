import 'dart:io';

import 'package:cmm/src/gui_launch.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  moveTests();
  test('moveToCmmName renames amm to cmm and links cmmtui and cmmgui', () {
    final dir = testEnv().tmp;
    File('${dir.path}/amm').writeAsStringSync('bin');
    Link('${dir.path}/ammtui').createSync('amm');
    final r = moveToCmmName('${dir.path}/amm');
    expect(r?.exe, '${dir.path}/cmm');
    expect(File('${dir.path}/cmm').readAsStringSync(), 'bin');
    expect(File('${dir.path}/amm').existsSync(), isFalse);
    expect(Link('${dir.path}/ammtui').existsSync(), isFalse);
    expect(Link('${dir.path}/cmmtui').targetSync(), 'cmm');
    expect(Link('${dir.path}/cmmgui').targetSync(), 'cmm');
  });

  test('moveToCmmName does nothing for a file named cmm', () {
    final dir = testEnv().tmp;
    File('${dir.path}/cmm').writeAsStringSync('bin');
    expect(moveToCmmName('${dir.path}/cmm'), isNull);
    expect(File('${dir.path}/cmm').existsSync(), isTrue);
    expect(Link('${dir.path}/cmmgui').existsSync(), isFalse);
  });
}

void moveTests() {
  test('a failed move leaves amm working and prints why', () {
    final dir = testEnv().tmp;
    File('${dir.path}/amm').writeAsStringSync('bin');
    Directory('${dir.path}/cmmgui').createSync(); // blocks the link
    final said = <String>[];
    expect(moveToCmmName('${dir.path}/amm', onError: said.add), isNull);
    expect(File('${dir.path}/amm').existsSync(), isTrue);
    expect(File('${dir.path}/cmm').existsSync(), isFalse);
    expect(Link('${dir.path}/cmmtui').existsSync(), isFalse);
    expect(said.single, contains('still running as amm'));
  });

  test('a read-only folder leaves amm working', () {
    final dir = testEnv().tmp;
    File('${dir.path}/amm').writeAsStringSync('bin');
    Process.runSync('chmod', ['555', dir.path]);
    addTearDown(() => Process.runSync('chmod', ['755', dir.path]));
    if (Process.runSync('id', ['-u']).stdout.toString().trim() == '0') return;
    final said = <String>[];
    expect(moveToCmmName('${dir.path}/amm', onError: said.add), isNull);
    expect(File('${dir.path}/amm').existsSync(), isTrue);
    expect(said, hasLength(1));
  });

  test('cmm as a directory or a file skips the move', () {
    for (final make in [
      (String p) => Directory(p).createSync(),
      (String p) => File(p).writeAsStringSync('x'),
    ]) {
      final dir = testEnv().tmp;
      File('${dir.path}/amm').writeAsStringSync('bin');
      make('${dir.path}/cmm');
      expect(moveToCmmName('${dir.path}/amm'), isNull);
      expect(File('${dir.path}/amm').existsSync(), isTrue);
      expect(Link('${dir.path}/cmmgui').existsSync(), isFalse);
    }
  });
}
