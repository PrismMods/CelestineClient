@TestOn('mac-os')
library;

import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late String app;
  // Stands in for security and codesign: one search list, apps signed by path.
  final calls = <List<String>>[];
  final signed = <String>{};
  var list = <String>[];
  final hash = 'AB' * 20;

  ProcessResult fake(String exe, List<String> args) {
    calls.add([p.basename(exe), ...args]);
    var out = '', err = '';
    switch ((p.basename(exe), args.first)) {
      case ('security', 'list-keychains') when args.contains('-s'):
        list = args.sublist(args.indexOf('-s') + 1);
      case ('security', 'list-keychains'):
        out = list.map((k) => '    "$k"\n').join();
      case ('security', 'create-keychain'):
        File(args.last).createSync(recursive: true);
      case ('security', 'find-certificate'):
        out = 'SHA-1 hash: $hash\n';
      case ('codesign', '-d') when args.contains('-r-'):
        if (signed.contains(args.last)) out = 'designated => certificate leaf = H"${hash.toLowerCase()}"\n';
      case ('codesign', '-d'):
        if (!signed.contains(args.last)) err = '${args.last}: code object is not signed at all\n';
      case ('codesign', '--force'):
        signed.add(args.last);
    }
    return ProcessResult(0, 0, out, err);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gamesigning');
    app = p.join(tmp.path, 'ADanceOfFireAndIce.app');
    File('/usr/bin/true').copySync((File(p.join(app, 'Contents/MacOS/ADanceOfFireAndIce'))..parent.createSync(recursive: true)).path);
    calls.clear();
    signed.clear();
    list = ['/Users/x/Library/Keychains/login.keychain-db'];
    GameSigning.dirOverride = p.join(tmp.path, 'signing');
    GameSigning.runOverride = fake;
    // No CamDisplay here: never this machine's game folder.
    GamePaths.overrideGamePath(tmp.path);
    addTearDown(() {
      GamePaths.overrideGamePath(null);
      GameSigning.dirOverride = null;
      GameSigning.runOverride = null;
      tmp.deleteSync(recursive: true);
    });
  });

  test('restore: signing is enough only when the certificate was there and the signature was not', () {
    expect(GameSigning.restore(app), isFalse, reason: 'no certificate yet: the old grant is for another signature');
    expect(signed, contains(app), reason: 'the next grant is for one that stays');
    expect(GameSigning.restore(app), isFalse, reason: 'already right, so the grant itself is stale');
    signed.clear(); // a Steam update
    expect(GameSigning.restore(app), isTrue);
    expect(signed, contains(app));
  });

  List<String> named(String tool, String first) =>
      [for (final c in calls) if (c[0] == tool && c[1] == first) c.skip(1).join(' ')];

  test('an unsigned build: the certificate is made once, joins the search list only to sign, then the list is back', () {
    expect(GameSigning.ensure(app), isNull);
    expect(GameSigning.hasIdentity, isTrue);
    expect(named('openssl', 'req'), hasLength(1));
    expect(named('codesign', '--force'), ['--force --sign $hash --deep --preserve-metadata=entitlements,flags $app'],
        reason: "an unsigned build's libraries are unsigned too");
    final keychain = p.join(tmp.path, 'signing', 'CamDisplay.keychain-db');
    final sets = named('security', 'list-keychains').where((c) => c.contains('-s')).toList();
    expect(sets, ['list-keychains -d user -s /Users/x/Library/Keychains/login.keychain-db $keychain',
        'list-keychains -d user -s /Users/x/Library/Keychains/login.keychain-db']);
    expect(calls.indexWhere((c) => c[1] == '--force'), lessThan(calls.lastIndexWhere((c) => c.contains('-s'))));
    expect(named('security', 'lock-keychain'), ['lock-keychain $keychain']);

    calls.clear();
    expect(GameSigning.ensure(app), isNull);
    expect(named('codesign', '--force'), isEmpty, reason: 'already signed with this certificate');
    expect(named('openssl', 'req'), isEmpty);
  });

  test("7th Beat's build: no --deep over its libraries; signed again once Steam puts its signature back", () {
    final base = GameSigning.runOverride!;
    GameSigning.runOverride = (exe, args) => p.basename(exe) == 'codesign' && args.first == '-d' && !args.contains('-r-')
        ? ProcessResult(0, 0, '', 'Authority=Developer ID Application: 7th Beat Games S.A.C. (V44H323E4G)\n')
        : base(exe, args);
    expect(GameSigning.ensure(app), isNull);
    signed.clear(); // a Steam update
    expect(GameSigning.ensure(app, create: false), isNull);
    expect(named('codesign', '--force'), List.filled(2, '--force --sign $hash --preserve-metadata=entitlements,flags $app'));
  });

  test('before Play, nothing is made: a game nothing was switched in for keeps its grant', () {
    expect(GameSigning.ensure(app, create: false), isNull);
    expect(calls, isEmpty);
  });

  test("a test game's text program is never signed", () {
    File(p.join(app, 'Contents/MacOS/ADanceOfFireAndIce')).writeAsStringSync('r150');
    expect(GameSigning.ensure(app), isNull);
    expect(calls, isEmpty);
  });

  test('a failure says what failed and still puts the search list back', () {
    GameSigning.runOverride = (exe, args) =>
        p.basename(exe) == 'codesign' && args.first == '--force' ? ProcessResult(0, 1, '', 'no identity found') : fake(exe, args);
    expect(GameSigning.ensure(app), 'codesign --force: no identity found');
    expect(list, ['/Users/x/Library/Keychains/login.keychain-db']);
  });
}
