import 'dart:io';

import 'package:cmm/src/config.dart';
import 'package:cmm/src/context.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late Map<String, String> env;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('amm_cfg');
    env = {'XDG_CONFIG_HOME': tmp.path};
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('default is Celestine until another loader is chosen', () {
    expect(Config.load(env: env).defaultMethod, Method.celestine);
    // Older versions wrote their own default, chosen or not.
    File(Config.path(env: env))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"default":"ml"}');
    expect(Config.load(env: env).defaultMethod, Method.celestine);
    File(Config.path(env: env)).writeAsStringSync('{"default":"native"}');
    expect(Config.load(env: env).defaultMethod, Method.native);
    Config.load(env: env)
      ..defaultMethod = Method.ml
      ..save();
    expect(Config.load(env: env).defaultMethod, Method.ml);
  });

  test('save then load round-trips', () {
    Config.load(env: env)
      ..defaultMethod = Method.rosetta
      ..save(env: env);
    expect(Config.load(env: env).defaultMethod, Method.rosetta);
  });

  test('auto-update settings round-trip and default to on', () {
    expect(Config.load(env: env).autoUpdate, isTrue);
    expect(Config.load(env: env).lastUpdateCheck, isNull);
    final t = DateTime.utc(2026, 11, 4, 12);
    Config.load(env: env)
      ..autoUpdate = false
      ..lastUpdateCheck = t
      ..save(env: env);
    final c = Config.load(env: env);
    expect(c.autoUpdate, isFalse);
    expect(c.lastUpdateCheck, t);
  });

  test('corrupt file means the default', () {
    File(Config.path(env: env))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{nope');
    expect(Config.load(env: env).defaultMethod, Method.celestine);
  });

  test('path uses XDG_CONFIG_HOME', () {
    expect(Config.path(env: env), '${tmp.path}/amm/config.json');
  });

  test('path falls back to ~/.config', () {
    expect(Config.path(env: {'HOME': '/h'}), '/h/.config/amm/config.json');
  });

  test('detection tries the chosen game folder first', () async {
    // A Steam library on another drive: choosing its root finds the game in it.
    final library = '${tmp.path}/Drive/SteamLibrary';
    final game = '$library/steamapps/common/A Dance of Fire and Ice';
    if (Platform.isMacOS) {
      Directory('$game/ADanceOfFireAndIce.app').createSync(recursive: true);
    } else {
      File('$game/ADanceOfFireAndIce_Data/globalgamemanagers').createSync(recursive: true);
    }
    expect(GamePaths.gameFolderIn('${tmp.path}/Drive'), isNull);
    expect(GamePaths.gameFolderIn(game), game);
    Config.load(env: env)
      ..gamePath = GamePaths.gameFolderIn(library)
      ..save();
    addTearDown(() => GamePaths.overrideGamePath(null));
    final f = await Ctx(config: Config.load(env: env)).facts();
    expect(f.gamePath, game);
    expect(f.found, isTrue);
  });
}
