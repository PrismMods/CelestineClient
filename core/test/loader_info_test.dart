import 'dart:convert';
import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
    put('celestine/Celestine.Core.dll', dll('1.0.0.0'));
    expect(info(LoaderKind.celestine), (version: '1.0.0.0', copy: LoaderCopy.prism));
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

  test('NeoUMM gives its version; files it left without a start script do not', () {
    put('UnityModManager/UnityModManager.dll', dll('26.1.2'));
    put('UnityModManager/BepInEx.dll', 'x');
    expect(info(LoaderKind.neoumm), (version: '26.1.2', copy: LoaderCopy.neoumm));
    expect(info(LoaderKind.none), (version: null, copy: null));
  });

  test('a missing or unreadable DLL gives no version', () {
    expect(dllVersion(p.join(game.path, 'none.dll')), null);
    put('bad.dll', 'FileVersion 1.2.3');
    expect(dllVersion(p.join(game.path, 'bad.dll')), null);
  });

  group('loaderUpdate', () {
    final real = httpClient;
    tearDown(() => httpClient = real);

    Future<String?> update(LoaderKind loader) => loaderUpdate(GameFacts(
      os: 'macos',
      found: true,
      gamePath: game.path,
      version: '3.4.0',
      major: 3,
      appleSilicon: true,
      hasArm64Slice: true,
      loader: loader,
    ));
    // A zip with [name] of [version] in it.
    http.Response zip(String name, String version) => http.Response.bytes(
      ZipEncoder().encodeBytes(Archive()..addFile(ArchiveFile.bytes(name, dll(version)))), 200);

    test('MelonLoader: the version its install script puts in', () async {
      put('MelonLoader/net35/MelonLoader.dll', dll('0.7.3.0'));
      var script = 'MELON_VERSION="0.7.4"';
      httpClient = MockClient((r) async {
        expect(r.url.path, endsWith('/macos/adofai-melonloader.sh'));
        return http.Response(script, 200);
      });
      expect(await update(LoaderKind.melonLoader), '0.7.4');
      script = r"$MelonVersion = '0.7.5'";
      expect(await update(LoaderKind.melonLoader), '0.7.5');
      script = 'MELON_VERSION="0.7.3"';
      expect(await update(LoaderKind.melonLoader), null);
    });

    test('UMM: the version adof.ai/umm serves, which is what gets installed', () async {
      GamePaths.overrideGamePath(game.path);
      File(p.join(GamePaths.dataDir, 'Managed', 'UnityModManager', 'UnityModManager.dll'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(dll('0.34.0.0'));
      var served = '0.34.2.0';
      httpClient = MockClient((r) async {
        expect('${r.url}', 'https://adof.ai/umm');
        return zip('UnityModManagerInstaller/UnityModManager.dll', served);
      });
      expect(await update(LoaderKind.umm), '0.34.2');
      served = '0.34.0.0';
      expect(await update(LoaderKind.umm), null);
    });

    test('Celestine: the version in its newest release', () async {
      put('celestine/Celestine.Core.dll', dll('0.1.0.0'));
      var there = true;
      httpClient = MockClient((r) async => r.url.host != 'api.github.com'
          ? zip('celestine/Celestine.Core.dll', '0.2.0.0')
          : there
          ? http.Response(jsonEncode({
              'tag_name': 'v0.2.0',
              'assets': [{'name': 'celestine-macos.zip', 'browser_download_url': 'https://github.com/c.zip'}],
            }), 200)
          : http.Response('{}', 404));
      expect(await update(LoaderKind.celestine), '0.2.0.0');
      put('celestine/Celestine.Core.dll', dll('0.3.0.0'));
      expect(await update(LoaderKind.celestine), null);
      put('celestine/Celestine.Core.dll', dll('0.1.0.0'));
      there = false;
      expect(await update(LoaderKind.celestine), null);
    });

    test('NeoUMM: its newest release', () async {
      put('UnityModManager/UnityModManager.dll', dll('26.1.2.0'));
      httpClient = MockClient((_) async => http.Response(jsonEncode({'tag_name': 'v26.1.5', 'assets': []}), 200));
      expect(await update(LoaderKind.neoumm), '26.1.5');
    });

    test('newestLoader: what each method would install, with no loader there', () async {
      httpClient = MockClient((r) async => switch (r.url.host) {
            'adof.ai' => zip('UnityModManager.dll', '0.34.2.0'),
            'api.github.com' when r.url.path.contains('NeoUMM') =>
              http.Response(jsonEncode({'tag_name': 'v26.1.5', 'assets': []}), 200),
            'api.github.com' => http.Response(jsonEncode({
                'tag_name': 'v1.0.0',
                'assets': [{'name': 'celestine-macos.zip', 'browser_download_url': 'https://github.com/c.zip'}],
              }), 200),
            'github.com' => zip('celestine/Celestine.Core.dll', '1.0.0.0'),
            _ => http.Response('MELON_VERSION="0.7.3"', 200),
          });
      final f = GameFacts(os: 'macos', found: true, gamePath: game.path, version: '3.4.0', major: 3,
          appleSilicon: true, hasArm64Slice: true, loader: LoaderKind.none);
      expect({for (final m in Method.values) m: await newestLoader(m, f)}, {
        Method.ml: '0.7.3',
        Method.native: '0.34.2',
        Method.rosetta: '0.34.2',
        Method.celestine: '1.0.0.0',
        Method.neoumm: '26.1.5',
      });
    });

    test('nothing without a loader, or when its version is unknown', () async {
      httpClient = MockClient((r) async => throw TestFailure('${r.url}'));
      expect(await update(LoaderKind.none), null);
      expect(await update(LoaderKind.celestine), null);
    });
  });
}
