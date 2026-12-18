import 'dart:async';
import 'dart:convert';

import 'package:cmm/src/backend/protocol.dart';
import 'package:cmm/src/backend/server.dart';
import 'package:cmm/src/config.dart';
import 'package:cmm/src/context.dart';
import 'package:cmm/src/out.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

void main() {
  late TestEnv env;
  setUp(() => env = testEnv());

  Future<(int, List<Map<String, dynamic>>)> run(
    List<String> lines, {
    Map<String, Job> jobs = const {},
    Object? catalogError,
  }) async {
    final out = <Map<String, dynamic>>[];
    final code = await serve(
      Stream.fromIterable(lines),
      (l) => out.add(jsonDecode(l) as Map<String, dynamic>),
      makeCtx: (o) => env.ctx(catalogError: catalogError),
      jobs: jobs,
    );
    return (code, out);
  }

  String req(int id, String op, [Map<String, Object?> args = const {}]) =>
      jsonEncode({'v': 1, 'id': id, 'op': op, 'args': args});

  test('onHello runs after hello; exit runs after done', () async {
    final seen = <String>[];
    final out = <String>[];
    final code = await serve(
      Stream.value(jsonEncode({'v': 1, 'id': 1, 'op': 'bye', 'args': {}})),
      (l) {
        out.add(l);
        seen.add(jsonDecode(l)['event'] as String? ?? 'reply');
      },
      makeCtx: (o) => env.ctx(),
      jobs: {
        'bye': (c, a) async {
          quitAfterJob = true;
          return 0;
        },
      },
      onHello: () => seen.add('onHello'),
      exit: () async => seen.add('exit'),
    );
    quitAfterJob = false;
    expect(code, 0);
    expect(seen, ['hello', 'onHello', 'reply', 'done', 'exit']);
  });

  test('exit is not called for an ordinary job', () async {
    var exited = false;
    await serve(
      Stream.value(jsonEncode({'v': 1, 'id': 1, 'op': 'w', 'args': {}})),
      (_) {},
      makeCtx: (o) => env.ctx(),
      jobs: {'w': (c, a) async => 0},
      exit: () async => exited = true,
    );
    expect(exited, isFalse);
  });

  test('a quitAfterJob left over from an earlier job does not exit', () async {
    var exited = false;
    quitAfterJob = true;
    addTearDown(() => quitAfterJob = false);
    await serve(
      Stream.value(jsonEncode({'v': 1, 'id': 1, 'op': 'w', 'args': {}})),
      (_) {},
      makeCtx: (o) => env.ctx(),
      jobs: {'w': (c, a) async => 0},
      exit: () async => exited = true,
    );
    expect(exited, isFalse);
  });

  test('hello comes first, EOF returns 0', () async {
    final (code, out) = await run([]);
    expect(code, 0);
    expect(out.single['event'], 'hello');
  });

  test('unknown op, bad json and wrong version reply errors', () async {
    final (_, out) = await run([
      req(1, 'nope'),
      'not json',
      '{"v":1,"op":"state"}',
      jsonEncode({'v': 2, 'id': 4, 'op': 'state'}),
    ]);
    expect(out[1], containsPair('error', 'unknown op: nope'));
    expect(out[2], allOf(containsPair('id', 0), containsPair('ok', false)));
    expect(out[3], allOf(containsPair('id', 0), containsPair('ok', false)));
    expect(out[4], containsPair('error', 'protocol'));
  });

  test('a second job while one runs is busy; done follows', () async {
    final gate2 = Completer<int>();
    final fut = run(
      [req(1, 'work'), req(2, 'work'), req(3, 'state')],
      jobs: {'work': (c, a) => gate2.future},
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gate2.complete(7);
    final (_, o) = await fut;
    expect(
      o[1],
      allOf(containsPair('id', 1), containsPair('data', {'job': 1})),
    );
    expect(o[2], containsPair('error', 'busy'));
    expect(o[3]['data']['found'], true);
    expect(
      o.last,
      allOf(containsPair('event', 'done'), containsPair('code', 7)),
    );
  });

  test('a throwing job logs and finishes with code 1', () async {
    final (_, out) = await run(
      [req(1, 'boom')],
      jobs: {'boom': (c, a) async => throw 'kaput'},
    );
    expect(
      out[2],
      allOf(containsPair('level', 'error'), containsPair('text', 'kaput')),
    );
    expect(
      out[3],
      allOf(containsPair('event', 'done'), containsPair('code', 1)),
    );
  });

  test('a slow query does not delay later requests', () async {
    final slow = Completer<Catalog>();
    final jobGate = Completer<int>();
    final input = StreamController<String>();
    final out = <Map<String, dynamic>>[];
    final done = serve(
      input.stream,
      (l) => out.add(jsonDecode(l) as Map<String, dynamic>),
      makeCtx: (_) => Ctx(
        out: Out(sink: StringBuffer()),
        config: Config.load(env: env.configEnv),
        facts: () async => env.facts(),
        catalog: () => slow.future,
      ),
      jobs: {'work': (c, a) => jobGate.future},
    );
    input
      ..add(req(1, 'catalog'))
      ..add(req(2, 'state'))
      ..add(req(3, 'work'));
    // state reads files, so a slow runner needs more than a few event-loop turns
    final until = DateTime.now().add(const Duration(seconds: 10));
    while (!out.any((m) => m['id'] == 2) && DateTime.now().isBefore(until)) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    await pumpEventQueue();
    final ids = [for (final m in out) m['id']];
    expect(ids, containsAll([2, 3]));
    expect(ids, isNot(contains(1)));
    slow.complete(Catalog([]));
    jobGate.complete(0);
    await input.close();
    await done;
    expect(out.map((m) => m['id']), contains(1));
  });

  test('waitGame answers once the game opens or closes', () async {
    final input = StreamController<String>();
    final out = <int>[];
    final done = serve(
      input.stream,
      (l) => out.add(jsonDecode(l)['id'] as int? ?? 0),
      makeCtx: (o) => env.ctx(),
    );
    input.add(req(1, 'waitGame', {'open': false})); // it is closed already
    input.add(req(2, 'waitGame', {'open': true}));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(out, [0, 1]);
    GameProcess.overrideRunning(true);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(out, [0, 1, 2]);
    // The page going away ends a wait.
    input.add(req(3, 'waitGame', {'open': false}));
    await input.close();
    expect(await done.timeout(const Duration(milliseconds: 500)), 0);
  });
}
