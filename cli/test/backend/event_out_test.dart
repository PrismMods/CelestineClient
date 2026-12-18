import 'package:cmm/src/backend/event_out.dart';
import 'package:cmm/src/backend/protocol.dart';
import 'package:cmm/src/msg.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:test/test.dart';

void main() {
  final events = <Map<String, Object?>>[];
  late EventOut out;
  setUp(() {
    events.clear();
    out = EventOut(events.add, job: 7);
  });

  test('signals a maintenance restart to the desktop shell', () {
    out.steamRestart();
    expect(events.single, {'v': 1, 'event': 'steamRestart', 'job': 7});
  });

  test('log emits level and text', () {
    out.log(LogLevel.ok, 'hi');
    expect(events.single, {
      'v': 1,
      'event': 'log',
      'job': 7,
      'level': 'ok',
      'text': 'hi',
    });
  });

  test('say emits key and args', () {
    out.say(LogLevel.ok, Msg.installed, {'name': 'MelonLoader'});
    expect(events.single, containsPair('key', 'installed'));
    expect(events.single, containsPair('args', {'name': 'MelonLoader'}));
    expect(events.single['text'], 'MelonLoader installed.');
  });

  test('progress emits fraction', () {
    out.progress('quartz', 0.42);
    out.progress('quartz', null);
    expect(events.first, {
      'v': 1,
      'event': 'progress',
      'job': 7,
      'label': 'quartz',
      'fraction': 0.42,
    });
    expect(events.last['fraction'], isNull);
  });

  test('subtitle emits text', () {
    out.subtitle('Step');
    expect(events.single, containsPair('event', 'subtitle'));
    expect(events.single, containsPair('text', 'Step'));
  });

  test('line becomes an info log', () {
    out.line('plain');
    expect(events.single, containsPair('level', 'info'));
    expect(events.single, containsPair('text', 'plain'));
    expect(events.single.containsKey('key'), isFalse);
  });

  test('confirm answers yes without output', () {
    expect(out.confirm('ok?', yes: false), isTrue);
    out.clearProgress();
    expect(events, isEmpty);
  });

  test('protocol helpers', () {
    expect(event('done', {'job': 7, 'code': 0}), {
      'v': 1,
      'event': 'done',
      'job': 7,
      'code': 0,
    });
    expect(reply(1, data: 5), {'v': 1, 'id': 1, 'ok': true, 'data': 5});
    expect(reply(2, error: 'x'), {'v': 1, 'id': 2, 'ok': false, 'error': 'x'});
    expect(hello(), {
      'v': 1,
      'event': 'hello',
      'version': appVersion,
      'protocol': 1,
    });
  });
}
