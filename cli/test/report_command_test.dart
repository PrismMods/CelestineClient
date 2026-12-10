import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:amm/src/backend/jobs.dart';
import 'package:amm/src/backend/queries.dart';
import 'package:amm/src/context.dart';
import 'package:amm/src/out.dart';
import 'package:amm/src/report_command.dart';
import 'package:amm_core/amm_core.dart';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late TestEnv env;
  late String home;
  var posts = 0;
  setUp(() {
    env = testEnv();
    home = '${env.tmp.path}/홍길동';
    Directory('$home/Downloads').createSync(recursive: true);
    reportEnv = {'HOME': home, 'USER': '홍길동'};
    reportUrl = 'https://report.test/x';
    posts = 0;
    httpClient = MockClient((req) async {
      posts++;
      return http.Response('{"id":"R7"}', 200);
    });
    addTearDown(() {
      reportEnv = null;
      reportUrl = reportEndpoint;
    });
  });

  Ctx asking(String answer) => env
      .ctx(yes: false)
      .copyWith(
        out: Out(sink: env.sink, interactive: true, readLine: () => answer),
      );

  test('final report sends after confirmation and prints the ID', () async {
    expect(await report(asking('y'), note: 'it broke'), 0);
    expect(posts, 1);
    final s = env.sink.toString();
    expect(s, contains('it broke'));
    expect(s, contains('R7'));
    expect(s, isNot(contains('report.test')));
  });

  test('final report sends nothing when declined', () async {
    expect(await report(asking('n')), 1);
    expect(posts, 0);
  });

  test('final report -y sends without asking', () async {
    expect(await report(env.ctx(yes: true)), 0);
    expect(posts, 1);
  });

  test('final report says so when not set up', () async {
    reportUrl = '';
    expect(await report(env.ctx(yes: true)), 1);
    expect(posts, 0);
    expect(env.sink.toString(), contains('not set up'));
  });

  test('reportPreview returns redacted meta and logs', () async {
    final data =
        await queries['reportPreview']!(env.ctx(), {'note': 'at $home'}) as Map;
    expect((data['meta'] as Map)['note'], 'at ~');
    expect(jsonEncode(data), isNot(contains('홍길동')));
  });

  test('reportSend logs ok with the id, or a failure marker', () async {
    final events = <String>[];
    final c = env.ctx().copyWith(out: _Rec(events));
    expect(await jobs['reportSend']!(c, {}), 0);
    expect(events.single, contains('R7'));
    events.clear();
    httpClient = MockClient((_) async => http.Response('', 429));
    expect(await jobs['reportSend']!(c, {}), 1);
    expect(events.single, 'failure:rateLimited');
  });

  test('reportSave writes the packed report to Downloads', () async {
    final events = <String>[];
    final c = env.ctx().copyWith(out: _Rec(events));
    expect(await jobs['reportSave']!(c, {}), 0);
    final files = Directory('$home/Downloads').listSync();
    expect(files.single.path, matches(r'final-report-\d{8}-\d{6}\.json\.gz$'));
    expect(events.single, contains(files.single.path));
    final j = jsonDecode(
      utf8.decode(
        GZipDecoder().decodeBytes((files.single as File).readAsBytesSync()),
      ),
    );
    expect((j as Map).keys, containsAll(['meta', 'logs']));
    expect(posts, 0);
  });

  test('reportSave writes a report over the 5MB send cap', () async {
    // Random text barely compresses: about 6MB once gzipped.
    final r = Random(1);
    final note = base64.encode([
      for (var i = 0; i < 6 << 20; i++) r.nextInt(256),
    ]);
    final out = '${env.tmp.path}/big.json.gz';
    final events = <String>[];
    final c = env.ctx().copyWith(out: _Rec(events));
    expect(await jobs['reportSave']!(c, {'path': out, 'note': note}), 0);
    expect(File(out).lengthSync(), greaterThan(Report.maxBytes));
    expect(events.single, contains(out));
  });

  test('reportSave honours an explicit path', () async {
    final out = '${env.tmp.path}/r.json.gz';
    expect(await jobs['reportSave']!(env.ctx(), {'path': out}), 0);
    expect(File(out).existsSync(), isTrue);
  });

  test('reportSend maps TLS and unexpected errors to markers only', () async {
    final events = <String>[];
    final c = env.ctx().copyWith(out: _Rec(events));
    httpClient = MockClient(
      (_) async => throw const HandshakeException('host.test'),
    );
    expect(await jobs['reportSend']!(c, {}), 1);
    httpClient = MockClient((_) async => throw StateError('host.test'));
    expect(await jobs['reportSend']!(c, {}), 1);
    reportUrl = 'http://[';
    expect(await jobs['reportSend']!(c, {}), 1);
    expect(events, ['failure:offline', 'failure:server', 'failure:notSetUp']);
  });

  test('a collect error is a plain error, with no detail', () async {
    final events = <String>[];
    final c = env.ctx().copyWith(
      out: _Rec(events),
      facts: () async => throw StateError('/secret/host.test'),
    );
    expect(await jobs['reportSend']!(c, {}), 1);
    expect(await jobs['reportSave']!(c, {}), 1);
    expect(events.join(), isNot(contains('host.test')));
    expect(events, hasLength(2));
    expect(await report(c.copyWith(yes: true)), 1);
  });

  test('final report survives a TLS error', () async {
    httpClient = MockClient(
      (_) async => throw const HandshakeException('host.test'),
    );
    expect(await report(env.ctx(yes: true)), 1);
    expect(env.sink.toString(), isNot(contains('host.test')));
  });
}

class _Rec extends Out {
  final List<String> events;
  _Rec(this.events) : super(sink: StringBuffer());
  @override
  void log(LogLevel level, String msg) => events.add(msg);
}
