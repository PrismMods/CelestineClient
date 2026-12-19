import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:test/test.dart';

void main() {
  final calls = <List<String>>[];
  late int exitCode;
  late String stderr;
  setUp(() {
    calls.clear();
    exitCode = 0;
    stderr = '';
    AsyncInput.run = (exe, args) async {
      calls.add([exe, ...args]);
      final out = exe.endsWith('plutil') ? 'com.7thbeat.adofai\n' : '';
      return ProcessResult(0, exe.endsWith('osascript') ? exitCode : 0, out, stderr);
    };
  });

  test("forgetGrant resets the game's own entry as admin, with the prompt given", () async {
    expect(await const AsyncInput('/game').forgetGrant('Reset?'), isNull);
    expect(calls[0].last, '/game/ADanceOfFireAndIce.app/Contents/Info.plist');
    expect(calls[1], ['/usr/bin/tccutil', 'reset', 'ListenEvent', 'com.7thbeat.adofai']);
    expect(calls[2].first, '/usr/bin/osascript');
    expect(calls[2].sublist(calls[2].length - 2), ['com.7thbeat.adofai', 'Reset?'],
        reason: 'passed as arguments, never pasted into the script');
  });

  test('a closed password prompt is cancelled; other failures say why', () async {
    exitCode = 1;
    stderr = 'execution error: User canceled. (-128)';
    expect(await const AsyncInput('/game').forgetGrant('Reset?'), 'cancelled');
    stderr = 'execution error: tccutil failed (1)';
    expect(await const AsyncInput('/game').forgetGrant('Reset?'), 'execution error: tccutil failed (1)');
  });

  test('no game app: nothing is reset', () async {
    AsyncInput.run = (exe, args) async => ProcessResult(0, 1, '', 'Could not open');
    expect(await const AsyncInput('/game').forgetGrant('Reset?'), startsWith('No game app'));
  });
}
