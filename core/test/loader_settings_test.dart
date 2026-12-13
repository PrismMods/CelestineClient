import 'dart:convert';
import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory game;
  File file() => File('${game.path}/celestine/Settings/client.json');
  setUp(() => game = Directory.systemTemp.createTempSync('loader_settings_'));
  tearDown(() => game.deleteSync(recursive: true));

  test('gives the defaults without a file, or with an unreadable one', () {
    expect(LoaderSettings.read(game.path), LoaderSettings.defaults);
    file()
      ..createSync(recursive: true)
      ..writeAsStringSync('{"animationMs":');
    expect(LoaderSettings.read(game.path), LoaderSettings.defaults);
  });

  test('saves one setting and keeps the others, unknown ones too', () {
    file()
      ..createSync(recursive: true)
      ..writeAsStringSync('{"openOnStart":false,"later":1}');
    LoaderSettings.set(game.path, 'animationMs', 75);
    expect(jsonDecode(file().readAsStringSync()), {
      'openOnStart': false,
      'later': 1,
      'animationMs': 75,
    });
    expect(LoaderSettings.read(game.path), {
      'animationMs': 75,
      'loadingScreen': true,
      'detailedLoading': false,
      'openOnStart': false,
    });
    expect(file().parent.listSync(), hasLength(1), reason: 'no .tmp left');
  });

  test('refuses an unknown setting and a value of the wrong kind', () {
    for (final (k, v) in [
      ('nope', true),
      ('animationMs', -1),
      ('animationMs', 401),
      ('animationMs', true),
      ('openOnStart', 1),
    ]) {
      expect(() => LoaderSettings.set(game.path, k, v), throwsArgumentError);
    }
    expect(file().existsSync(), false);
  });
}
