@TestOn('!windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

/// Stands in for NeoUMM's program: prints a plan, or puts its files in.
const program = r'''#!/bin/sh
echo "$@" >> "$NEOUMM_INSTALLER_HOME.log"
g=$2
case "$*" in
  *--json*) if [ -e "$g/blocked" ]; then echo '{"steps":[],"blocked":"Close the game"}'; else
    echo '{"steps":[{"op":"remove","path":"MelonLoader","why":"gone"},{"op":"move","from":"Mods/A.dll","to":"Mods/A/A.dll","why":"folder"}],"blocked":null}'; fi ;;
  *) [ -e "$g/fails" ] && { echo "no space left" >&2; exit 3; }
    mkdir -p "$g/UnityModManager" "$g/NeoUMM" && echo x > "$g/UnityModManager/BepInEx.dll"
    echo 'target_assembly="UnityModManager/UnityModManager.dll"' > "$g/run.sh"; echo done ;;
esac
''';

void main() {
  late Directory tmp;
  late String root;
  late http.Client saved;
  final cache = NeoUmmLoader.cacheDir;
  setUp(() {
    saved = httpClient;
    tmp = Directory.systemTemp.createTempSync('neoumm_test');
    root = p.join(tmp.path, 'game');
    Directory(root).createSync();
    NeoUmmLoader.cacheDir = p.join(tmp.path, 'cache');
  });
  // Releases straight from GitHub's API: the mock below serves every other host as the download.
  setUp(() => GithubRelease.proxy = '');
  tearDown(() {
    httpClient = saved;
    GithubRelease.proxy = releasesProxy;
    NeoUmmLoader.cacheDir = cache;
    tmp.deleteSync(recursive: true);
  });
  File file(String rel) => File(p.join(root, rel));
  void write(String rel, [String text = 'x']) => file(rel)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  var downloads = 0;
  void release({String? digest, String body = program, bool withDigest = true}) {
    downloads = 0;
    httpClient = MockClient((r) async {
      if (r.url.host != 'api.github.com') {
        downloads++;
        return http.Response.bytes(utf8.encode(body), 200);
      }
      return http.Response(
        jsonEncode({
          'tag_name': 'v26.1.5',
          'assets': [
            {
              'name': NeoUmmLoader.asset,
              'browser_download_url': 'https://github.com/neoumm',
              if (withDigest) 'digest': 'sha256:${digest ?? sha256Hex(utf8.encode(body))}',
            },
          ],
        }),
        200,
      );
    });
  }

  const script = 'target_assembly="UnityModManager/UnityModManager.dll"';

  test('is told from Celestine by the start script they both name run.sh', () {
    write('UnityModManager/BepInEx.dll');
    expect(NeoUmmLoader.present(root), isFalse); // left over, nothing starts it
    expect(NeoUmmLoader.files(root), ['UnityModManager']);
    write('run.sh', script);
    write('libdoorstop.dylib');
    write('celestine/Celestine.Core.dll');
    expect(NeoUmmLoader.present(root), isTrue);
    expect(NeoUmmLoader.files(root), ['UnityModManager', 'run.sh', 'libdoorstop.dylib']);
    expect(CelestineLoader.files(root), ['celestine/Celestine.Core.dll']);
    write('run.sh', 'target_assembly="celestine/Celestine.Core.dll"');
    expect(NeoUmmLoader.present(root), isFalse);
    expect(NeoUmmLoader.files(root), ['UnityModManager']);
    expect(CelestineLoader.files(root), contains('run.sh'));
    expect(Leftovers.of(root, LoaderKind.celestine), {LoaderKind.neoumm: ['UnityModManager']});
  });

  test('downloads its program once, and runs none without a matching checksum', () async {
    release(digest: '0' * 64);
    await expectLater(NeoUmmLoader.program(), throwsA(isA<ModDownloadException>()));
    release(withDigest: false);
    await expectLater(NeoUmmLoader.program(), throwsA(isA<ModDownloadException>()));
    expect(downloads, 0);
    release();
    final path = await NeoUmmLoader.program();
    expect(File(path).statSync().modeString(), 'rwxr-xr-x');
    expect(await NeoUmmLoader.program(), path);
    expect(downloads, 1);
    // A changed copy is fetched again; offline, the last one does.
    File(path).writeAsStringSync('changed');
    expect(await NeoUmmLoader.program(), path);
    expect(downloads, 2);
    httpClient = MockClient((_) async => throw const SocketException('off'));
    expect(await NeoUmmLoader.program(), path);
  });

  test('plans, installs, and is removed as one undoable change', () async {
    release();
    final program = await NeoUmmLoader.program();
    final steps = await NeoUmmLoader.plan(program, root);
    expect([for (final s in steps) (s.from, s.to)],
        [('MelonLoader', null), ('Mods/A.dll', 'Mods/A/A.dll')]);
    expect(Directory(root).listSync(), isEmpty);

    write('Mods/A/A.dll');
    await NeoUmmLoader.install(program, root);
    expect(NeoUmmLoader.present(root), isTrue);
    await NeoUmmLoader.install(program, root); // again: only its own files
    expect(File(p.join(NeoUmmLoader.cacheDir, 'home.log')).readAsLinesSync(), [
      '--game $root --json migrate',
      '--game $root migrate --yes',
      '--game $root runtime',
    ]);

    NeoUmmLoader.uninstall(root);
    expect(NeoUmmLoader.files(root), isEmpty);
    expect(file('run.sh').existsSync(), isFalse);
    expect(file('Mods/A/A.dll').existsSync(), isTrue);
    Journal.revert(root, Journal.list(root).first.id);
    expect(NeoUmmLoader.present(root), isTrue);
  });

  test('a plan that is blocked and an install that fails say why', () async {
    release();
    final program = await NeoUmmLoader.program();
    write('blocked');
    await expectLater(NeoUmmLoader.plan(program, root),
        throwsA(predicate((e) => '$e'.contains('Close the game'))));
    write('fails');
    await expectLater(NeoUmmLoader.install(program, root),
        throwsA(predicate((e) => '$e'.contains('no space left'))));
  });

  test('loose DLLs get a folder, and the record follows', () {
    write('Mods/A.dll');
    write('Mods/B/Info.json');
    write('.amm/installed.json', jsonEncode({
      'mods': {
        'a': {'source': 'modlist.org', 'paths': ['Mods/A.dll', 'UserData/A.cfg']},
        'c': {'source': 'mods.json', 'paths': ['UMMMods/C']},
      },
    }));
    write('UserData/A.cfg');
    write('UMMMods/C/Info.json');
    final record = AmmRecord.load(root);
    record.follow([
      ...NeoUmmLoader.foldDlls(root),
      const NeoStep('UMMMods/C', 'Mods/C', ''),
      const NeoStep('UserLibs', null, ''),
    ]);
    expect(file('Mods/A/A.dll').existsSync(), isTrue);
    expect(record.mods['a']!.paths, ['Mods/A', 'UserData/A.cfg']);
    expect(record.mods['c']!.paths, ['Mods/C']);
    expect(NeoUmmLoader.foldDlls(root), isEmpty);
  });

  test('a MelonLoader zip goes into one folder with its libraries', () {
    List<String> place(Map<String, String> files) => [
      for (final f in ModDownloader.installBytes(zip(files),
          modId: 'mod', gameRoot: root, modsDir: p.join(root, 'Mods'), melonNative: true, ownFolder: true))
        p.relative(f, from: root),
    ];
    expect(
      place({'Mods/M.dll': 'x', 'UserLibs/L.dll': 'x', 'UserData/M.cfg': 'x'}),
      ['Mods/mod', 'UserData/M.cfg'],
    );
    expect(file('Mods/mod/M.dll').existsSync(), isTrue);
    expect(file('Mods/mod/L.dll').existsSync(), isTrue);
    expect(place({'Mods/Own/Info.json': '{}', 'UserLibs/L.dll': 'x'}), ['Mods/Own']);
    expect(file('Mods/Own/L.dll').existsSync(), isTrue);
    expect(place({'M.dll': 'x', 'readme.txt': 'x'}), ['Mods/mod']);
    expect(file('UserLibs').existsSync(), isFalse);
  });
}
