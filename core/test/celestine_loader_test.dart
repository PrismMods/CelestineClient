import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

/// The shape of Celestine's own pack.sh zip.
final package = zip({
  'celestine/Celestine.Core.dll': 'new',
  'celestine/Fonts/SUIT-Bold.ttf': 'f',
  'libdoorstop.dylib': 'd',
  'run.sh': '#!/bin/bash',
  'Play without Steam.command': '#!/bin/bash',
});

void main() {
  test('1.16 needs both private runtime libraries', () {
    expect(CelestineLoader.supportsLegacy('/unused', package), isFalse);
    expect(CelestineLoader.supportsLegacy('/unused', zip({
      'celestine/legacy/netstandard.dll': 'facade',
      'celestine/legacy/Newtonsoft.Json.dll': 'json',
    })), isTrue);
  });
  late Directory root;
  late http.Client saved;
  setUp(() {
    saved = httpClient;
    root = Directory.systemTemp.createTempSync('celestine_test');
  });
  tearDown(() {
    httpClient = saved;
    root.deleteSync(recursive: true);
  });
  File file(String rel) => File(p.join(root.path, rel));
  void write(String rel, String text) => file(rel)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  test('install unpacks over an old copy, keeps its settings, makes run.sh run', () {
    write('celestine/Celestine.Core.dll', 'old');
    write('celestine/Settings/A.json', '{}');
    CelestineLoader.install(root.path, package);
    expect(CelestineLoader.present(root.path), isTrue);
    expect(file('celestine/Celestine.Core.dll').readAsStringSync(), 'new');
    expect(file('celestine/Fonts/SUIT-Bold.ttf').existsSync(), isTrue);
    expect(file('celestine/Settings/A.json').existsSync(), isTrue);
    expect([for (final f in ['run.sh', 'Play without Steam.command']) file(f).statSync().modeString()],
        everyElement('rwxr-xr-x'));
  });

  test("install also takes Linux's tarball", () {
    final tar = Archive();
    for (final MapEntry(key: name, value: text) in {
      'celestine/Celestine.Core.dll': 'new',
      'libdoorstop.so': 'd',
      'run.sh': '#!/bin/bash',
      'Play without Steam.sh': '#!/bin/bash',
    }.entries) {
      tar.addFile(ArchiveFile.string(name, text));
    }
    CelestineLoader.install(root.path, GZipEncoder().encodeBytes(TarEncoder().encodeBytes(tar)));
    expect(file('celestine/Celestine.Core.dll').readAsStringSync(), 'new');
    expect(file('Play without Steam.sh').statSync().modeString(), 'rwxr-xr-x');
  });

  test('install takes out the libraries the new version no longer has', () {
    for (final n in ['Old.dll', 'libold.dylib', 'Settings/A.json', 'load-report.json', 'mods-off.json']) {
      write('celestine/$n', 'x');
    }
    CelestineLoader.install(root.path, package);
    expect(Directory(p.join(root.path, 'celestine')).listSync().map((e) => p.basename(e.path)),
        unorderedEquals(['Celestine.Core.dll', 'Fonts', 'Settings', 'load-report.json', 'mods-off.json']));
    Journal.revert(root.path, Journal.list(root.path).first.id);
    expect(file('celestine/Old.dll').existsSync(), isTrue);
  });

  test('install refuses a zip that is not Celestine, or reaches elsewhere', () {
    for (final bad in [
      zip({'Mods/x.dll': 'x'}),
      zip({'celestine/Celestine.Core.dll': 'x', 'run.sh': '', 'Mods/x.dll': 'x'}),
      zip({'celestine/Celestine.Core.dll': 'x', 'run.sh': '', 'celestine/../../x': 'x'}),
      utf8.encode('not a zip'),
    ]) {
      expect(() => CelestineLoader.install(root.path, bad), throwsA(isA<ModDownloadException>()));
    }
    expect(root.listSync(), isEmpty);
  });

  test('uninstall keeps settings and what is switched off, and can be undone', () {
    CelestineLoader.install(root.path, package);
    write('celestine/Settings/A.json', '{}');
    write('celestine/mods-off.json', '[]');
    write('run_dev.sh', '');
    write('Mods/A/Info.json', '{}');
    CelestineLoader.uninstall(root.path);
    expect(CelestineLoader.present(root.path), isFalse);
    expect([for (final f in ['run.sh', 'run_dev.sh', 'libdoorstop.dylib', 'Play without Steam.command']) file(f).existsSync()],
        everyElement(isFalse));
    expect(Directory(p.join(root.path, 'celestine')).listSync().map((e) => p.basename(e.path)),
        unorderedEquals(['Settings', 'mods-off.json']));
    expect(file('Mods/A/Info.json').existsSync(), isTrue);
    Journal.revert(root.path, Journal.list(root.path).first.id);
    expect(CelestineLoader.present(root.path), isTrue);
  });

  group('download', () {
    String release(String asset, {String? digest}) => jsonEncode({
          'tag_name': 'v1',
          'assets': [
            {'name': asset, 'browser_download_url': 'https://github.com/PrismMods/Celestine/z', 'digest': digest}
          ],
        });
    void serve(http.Response api) => httpClient = MockClient((r) async =>
        r.url.host == 'api.github.com' ? api : http.Response.bytes(package, 200));

    test("takes this system's package from the latest release", () async {
      serve(http.Response(release('celestine-linux.tar.gz', digest: 'sha256:${sha256Hex(package)}'), 200));
      expect(await CelestineLoader.download('linux'), package);
      expect(await CelestineLoader.download('macos'), isNull);
    });
    test('is null while there is no public release', () async {
      serve(http.Response('{}', 404));
      expect(await CelestineLoader.download('macos'), isNull);
    });
    test('fails without a network', () async {
      httpClient = MockClient((_) async => throw const SocketException('off'));
      await expectLater(CelestineLoader.available('macos'), throwsA(isA<SocketException>()));
      await expectLater(CelestineLoader.download('macos'), throwsA(isA<SocketException>()));
    });
    test('refuses a file that does not match its checksum', () {
      serve(http.Response(release('celestine-macos.zip', digest: 'sha256:00'), 200));
      expect(CelestineLoader.download('macos'), throwsA(isA<ModDownloadException>()));
    });
  });

  test('a mod Mods/ has as a MelonLoader DLL stays, as Celestine runs neither of two copies', () {
    write('UMMMods/Quartz/Info.json', '{"Id":"Quartz"}');
    write('UMMMods/Topaz/Info.json', '{"Id":"Topaz"}');
    // MelonInfo's name as a compiled attribute holds it: its length, then itself.
    write('Mods/Quartz.Bootstrap.dll', 'MZ..\x06Quartz\x052.1.1..Topaz');
    final m = ModMove.forLoader(root.path, Method.celestine);
    expect((m.names.join(), m.clashes.join()), ('Topaz', 'Quartz'));
    expect(ModMove.forLoader(root.path, Method.native).names, ['Quartz', 'Topaz']);
  });

  test("no warning for the folder that holds a loose DLL's own files", () {
    write('Mods/Topaz.dll', '');
    write('Mods/TopazFiles/PrismLib.UI.dll', '');
    write('Mods/Own.dll', '');
    write('Mods/Own/lib.dll', '');
    write('Mods/Lost/lib.dll', '');
    expect(ModMove.forLoader(root.path, Method.ml).melonDlls, ['Lost']);
  });

  test('moves for Celestine bring UMMMods/ home; its own mods stay behind', () {
    write('UMMMods/A/Info.json', '{}');
    write('Mods/Melon.dll', '');
    write('Mods/Native/mod.json', '{}');
    final to = ModMove.forLoader(root.path, Method.celestine);
    expect((to.from, to.to), ('UMMMods', 'Mods'));
    expect(to.names, ['A']);
    expect([...to.melonDlls, ...to.celestineMods], isEmpty);
    expect(ModMove.forLoader(root.path, Method.ml).celestineMods, ['Native']);
    final plan = MigrationPlan.of(root.path, from: Method.ml, to: Method.celestine);
    expect(plan.steps, [
      'Uninstall MelonLoader (ml)',
      'Install Celestine (celestine)',
      'Set the Steam launch options to "${root.path}/run.sh" %command%',
      'Offer to move 1 mod(s) from UMMMods/ to Mods/: A',
    ]);
    expect(MigrationPlan.of(root.path, from: Method.celestine, to: Method.ml).warnings.join(),
        contains('Native'));
  });
}
