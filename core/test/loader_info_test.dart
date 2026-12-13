import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// As a compiler stores it in a DLL's version resource.
List<int> dll(String version) => [
  for (final c in 'MZ FileDescription\x00x\x00FileVersion\x00\x00$version\x00ProductVersion\x00\x00$version+abc\x00'.codeUnits)
    ...[c, 0],
];

void main() {
  late Directory game;
  setUp(() {
    game = Directory.systemTemp.createTempSync('loader_info_');
    GamePaths.overrideGamePath(game.path);
  });
  tearDown(() {
    GamePaths.overrideGamePath(null);
    game.deleteSync(recursive: true);
  });

  void put(String path, Object content) {
    final f = File(p.join(game.path, path))..createSync(recursive: true);
    content is String ? f.writeAsStringSync(content) : f.writeAsBytesSync(content as List<int>);
  }

  ({String? version, LoaderCopy? copy}) info(LoaderKind loader) => loaderInfo(GameFacts(
    os: 'macos',
    found: true,
    gamePath: game.path,
    version: '3.4.0',
    major: 3,
    appleSilicon: true,
    hasArm64Slice: true,
    loader: loader,
  ));

  test('Celestine: the version of its DLL', () {
    put('celestine/Celestine.Core.dll', dll('0.1.0.0'));
    expect(info(LoaderKind.celestine), (version: '0.1.0', copy: LoaderCopy.prism));
  });

  test('MelonLoader: ours only while the DLL matches what the script noted', () {
    put('MelonLoader/net35/MelonLoader.dll', dll('0.7.3.0'));
    expect(info(LoaderKind.melonLoader), (version: '0.7.3', copy: null));
    put('MelonLoader/MelonLoader.version', '0.7.3\n');
    expect(info(LoaderKind.melonLoader), (version: '0.7.3', copy: LoaderCopy.kkorenn));
    put('MelonLoader/net35/MelonLoader.dll', dll('0.7.4.0'));
    expect(info(LoaderKind.melonLoader), (version: '0.7.4', copy: null));
  });

  test("UMM: official, kkorenn's and NeoUMM are told apart", () {
    final dir = p.relative(p.join(GamePaths.dataDir, 'Managed', 'UnityModManager'), from: game.path);
    String config(String start) =>
        '<Config><EntryPoint>[UnityEngine.CoreModule.dll]UnityEngine.MonoBehaviour.cctor:Before</EntryPoint>\r\n'
        '<StartingPoint>[$start]X.Y:Before</StartingPoint></Config>';
    put('$dir/UnityModManager.dll', dll('0.34.1'));
    expect(info(LoaderKind.umm), (version: '0.34.1', copy: null));
    put('$dir/Config.xml', config('Assembly-CSharp.dll'));
    expect(info(LoaderKind.umm).copy, LoaderCopy.official);
    put('$dir/Config.xml', config('UnityEngine.CoreModule.dll'));
    expect(info(LoaderKind.umm).copy, LoaderCopy.kkorenn);
    put('$dir/BepInEx.dll', 'x');
    expect(info(LoaderKind.umm).copy, LoaderCopy.neoumm);
  });

  test('NeoUMM beside the game is named though no loader is patched in', () {
    expect(info(LoaderKind.none), (version: null, copy: null));
    put('UnityModManager/UnityModManager.dll', dll('26.1.2'));
    expect(info(LoaderKind.none), (version: null, copy: null)); // what UMMBridge leaves
    put('UnityModManager/BepInEx.dll', 'x');
    expect(info(LoaderKind.none), (version: '26.1.2', copy: LoaderCopy.neoumm));
  });

  test('a missing or unreadable DLL gives no version', () {
    expect(dllVersion(p.join(game.path, 'none.dll')), null);
    put('bad.dll', 'FileVersion 1.2.3');
    expect(dllVersion(p.join(game.path, 'bad.dll')), null);
  });
}
