import 'dart:io';

import 'package:cmm/src/gui_launch.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  moveTests();
  for (final old in ['amm', 'final']) {
    test('moveToCmmName renames $old to cmm and links cmmtui and cmmgui', () {
      final dir = testEnv().tmp;
      File('${dir.path}/$old').writeAsStringSync('bin');
      for (final l in ['ammtui', 'finaltui', 'finalgui']) {
        Link('${dir.path}/$l').createSync(old);
      }
      final r = moveToCmmName('${dir.path}/$old');
      expect(r?.exe, '${dir.path}/cmm');
      expect(File('${dir.path}/cmm').readAsStringSync(), 'bin');
      expect(File('${dir.path}/$old').existsSync(), isFalse);
      for (final l in ['ammtui', 'finaltui', 'finalgui']) {
        expect(Link('${dir.path}/$l').existsSync(), isFalse, reason: l);
      }
      expect(Link('${dir.path}/cmmtui').targetSync(), 'cmm');
      expect(Link('${dir.path}/cmmgui').targetSync(), 'cmm');
    });
  }

  test('moveToCmmName leaves the Linux app backend named final', () {
    final dir = testEnv().tmp;
    File('${dir.path}/final').writeAsStringSync('bin');
    File('${dir.path}/final-window').writeAsStringSync('window');
    expect(moveToCmmName('${dir.path}/final'), isNull);
    expect(File('${dir.path}/final').existsSync(), isTrue);
    expect(File('${dir.path}/cmm').existsSync(), isFalse);
    expect(Link('${dir.path}/cmmgui').existsSync(), isFalse);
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
  test('a failed move leaves final working and prints why', () {
    final dir = testEnv().tmp;
    File('${dir.path}/final').writeAsStringSync('bin');
    Directory('${dir.path}/cmmgui').createSync(); // blocks the link
    final said = <String>[];
    expect(moveToCmmName('${dir.path}/final', onError: said.add), isNull);
    expect(File('${dir.path}/final').existsSync(), isTrue);
    expect(File('${dir.path}/cmm').existsSync(), isFalse);
    expect(Link('${dir.path}/cmmtui').existsSync(), isFalse);
    expect(said.single, contains('still running as final'));
  });

  test('a read-only folder leaves final working', () {
    final dir = testEnv().tmp;
    File('${dir.path}/final').writeAsStringSync('bin');
    Process.runSync('chmod', ['555', dir.path]);
    addTearDown(() => Process.runSync('chmod', ['755', dir.path]));
    if (Process.runSync('id', ['-u']).stdout.toString().trim() == '0') return;
    final said = <String>[];
    expect(moveToCmmName('${dir.path}/final', onError: said.add), isNull);
    expect(File('${dir.path}/final').existsSync(), isTrue);
    expect(said, hasLength(1));
  });

  test('cmm as a directory or a file skips the move', () {
    for (final make in [
      (String p) => Directory(p).createSync(),
      (String p) => File(p).writeAsStringSync('x'),
    ]) {
      final dir = testEnv().tmp;
      File('${dir.path}/final').writeAsStringSync('bin');
      make('${dir.path}/cmm');
      expect(moveToCmmName('${dir.path}/final'), isNull);
      expect(File('${dir.path}/final').existsSync(), isTrue);
      expect(Link('${dir.path}/cmmgui').existsSync(), isFalse);
    }
  });
}
