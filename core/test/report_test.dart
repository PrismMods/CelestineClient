import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:amm_core/amm_core.dart';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('amm_report');
    GamePaths.overrideGamePath('${tmp.path}/game');
    SteamConfig.overrideRoots(['${tmp.path}/steam']);
    LoadReport.pathsOverride = [];
  });
  tearDown(() {
    GamePaths.overrideGamePath(null);
    SteamConfig.overrideRoots(null);
    LoadReport.pathsOverride = null;
    tmp.deleteSync(recursive: true);
  });

  test('redact replaces a Korean home and username', () {
    expect(
      Report.redact('/Users/홍길동/x 홍길동', home: '/Users/홍길동', user: '홍길동'),
      '~/x <user>',
    );
    // A longer name that merely contains the user is left alone.
    expect(
      Report.redact('ann annabel ann.txt /ann', home: '/h/ann', user: 'ann'),
      '<user> annabel <user>.txt /<user>',
    );
  });

  test('redact hides steam ids', () {
    expect(
      Report.redact('/s/userdata/12345/config', home: '/h/x', user: 'x'),
      '/s/userdata/<steamid>/config',
    );
  });

  test('collect keeps the last 2000 Player.log lines, redacted', () async {
    final home = '${tmp.path}/home';
    final log = File(
      '$home/Library/Logs/7th Beat Games/A Dance of Fire and Ice/Player.log',
    )..createSync(recursive: true);
    log.writeAsStringSync(
      [for (var i = 0; i < 2500; i++) 'line $i $home'].join('\n'),
    );
    final r = await Report.collect(
      facts: const GameFacts(
        os: 'macos',
        found: false,
        gamePath: '',
        version: null,
        major: null,
        appleSilicon: false,
        hasArm64Slice: false,
        loader: LoaderKind.none,
      ),
      note: 'hi $home',
      env: {'HOME': home, 'USER': 'tester'},
    );
    final lines = r.logs['Player.log']!.split('\n');
    expect(lines.length, 2000);
    expect(lines.first, 'line 500 ~');
    expect(r.meta['note'], 'hi ~');
    expect(r.meta['final'], appVersion);
    expect(jsonEncode(r.meta), isNot(contains(home)));
  });

  test('collect lists mods on and off and the loader log', () async {
    final game = '${tmp.path}/game';
    File('$game/Mods/Foo/Foo.dll')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    (AmmRecord()
          ..mods['foo'] = const RecordEntry(
            source: 'mods.json',
            version: '1.2',
            paths: ['Mods/Foo'],
            sha256: 'abc',
          ))
        .save(game);
    File('$game/MelonLoader/Latest.log')
      ..createSync(recursive: true)
      ..writeAsStringSync('loader says hi');
    LoadReport.pathsOverride = ['$game/MelonLoader/Latest.log'];
    final r = await Report.collect(
      facts: GameFacts(
        os: 'macos',
        found: true,
        gamePath: game,
        version: '3.4.0',
        major: 3,
        appleSilicon: true,
        hasArm64Slice: true,
        loader: LoaderKind.melonLoader,
      ),
      env: {'HOME': '${tmp.path}/home', 'USER': 'tester'},
    );
    final mods = r.meta['mods'] as List;
    expect(mods, hasLength(1));
    expect((mods.single as Map)['version'], '1.2');
    expect((mods.single as Map)['enabled'], true);
    expect(r.logs['loader.log'], 'loader says hi');
  });

  test('pack refuses over 5MB', () {
    final rnd = Random(1);
    final big = base64.encode(
      List.generate(7 * 1024 * 1024, (_) => rnd.nextInt(256)),
    );
    expect(
      () => Report({}, {'x': big}).pack(),
      throwsA(
        isA<ReportException>().having(
          (e) => e.failure,
          'failure',
          ReportFailure.tooLarge,
        ),
      ),
    );
  });

  test('pack round-trips', () {
    final bytes = Report({'a': 1}, {'l': 'x'}).pack();
    final j = jsonDecode(utf8.decode(GZipDecoder().decodeBytes(bytes)));
    expect(j, {
      'meta': {'a': 1},
      'logs': {'l': 'x'},
    });
  });

  Future<ReportFailure> failure(http.Client c) async {
    try {
      await Report.send(Report({}, {}), client: c, endpoint: 'https://x.test/');
    } on ReportException catch (e) {
      return e.failure;
    }
    throw StateError('did not fail');
  }

  test('send maps 429 to rateLimited and SocketException to offline', () async {
    expect(
      await failure(MockClient((_) async => http.Response('', 429))),
      ReportFailure.rateLimited,
    );
    expect(
      await failure(MockClient((_) async => throw const SocketException('x'))),
      ReportFailure.offline,
    );
    expect(
      await failure(MockClient((_) async => http.Response('', 500))),
      ReportFailure.server,
    );
  });

  test('send returns the id and posts gzip', () async {
    late http.Request got;
    final id = await Report.send(
      Report({}, {}),
      endpoint: 'https://x.test/',
      client: MockClient((req) async {
        got = req;
        return http.Response('{"id":"AB12"}', 200);
      }),
    );
    expect(id, 'AB12');
    expect(got.headers['content-type'], 'application/gzip');
    expect(got.bodyBytes.take(2), [0x1f, 0x8b]);
  });

  test('empty endpoint is notSetUp', () async {
    expect(reportEndpoint, '');
    try {
      await Report.send(Report({}, {}));
      fail('should throw');
    } on ReportException catch (e) {
      expect(e.failure, ReportFailure.notSetUp);
    }
  });
}
