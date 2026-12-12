import 'dart:async';
import 'dart:convert';

import '../context.dart';
import '../out.dart';
import 'event_out.dart';
import 'protocol.dart';
import 'queries.dart';

/// A mutating operation. It runs one at a time and reports through events.
typedef Job = Future<int> Function(Ctx c, Map<String, Object?> args);

/// Reads one JSON request per line from [input] and writes one JSON line per
/// reply or event to [output]. Returns 0 at EOF, once any running job is done.
Future<int> serve(
  Stream<String> input,
  void Function(String line) output, {
  required Ctx Function(Out out) makeCtx,
  Map<String, Job> jobs = const {},
  void Function()? onHello,
  Future<void> Function()? exit,
}) async {
  void write(Map<String, Object?> m) => output(jsonEncode(m));
  inputEnded = Completer();
  write(hello());
  onHello?.call();
  Future<void>? running;

  void startJob(int id, Job job, Map<String, Object?> args) {
    // Only the job that sets it ends the backend.
    quitAfterJob = false;
    write(reply(id, data: {'job': id}));
    running = () async {
      var code = 1;
      try {
        code = await job(makeCtx(EventOut(write, job: id)), args);
      } catch (e) {
        write(event('log', {'job': id, 'level': 'error', 'text': '$e'}));
      }
      write(event('done', {'job': id, 'code': code}));
      running = null;
      if (quitAfterJob) await exit?.call();
    }();
  }

  Future<void> handle(String line) async {
    if (line.trim().isEmpty) return;
    var id = 0;
    try {
      final req = jsonDecode(line);
      if (req is! Map || req['id'] is! int) {
        return write(reply(0, error: 'bad request'));
      }
      id = req['id'] as int;
      if (req['v'] != protocolVersion) {
        return write(reply(id, error: 'protocol'));
      }
      final op = req['op'];
      final args = {...?(req['args'] as Map?)?.cast<String, Object?>()};
      if (jobs[op] case final job?) {
        if (running != null) return write(reply(id, error: 'busy'));
        return startJob(id, job, args);
      }
      final query = queries[op];
      if (query == null) return write(reply(id, error: 'unknown op: $op'));
      final data = await query(makeCtx(EventOut(write, job: 0)), args);
      write(reply(id, data: data));
    } catch (e) {
      write(reply(id, error: e.toString()));
    }
  }

  // Queries run concurrently so a slow one never delays the next request;
  // replies carry ids, so completion order is fine. The job start and the
  // busy check run synchronously inside handle.
  final inflight = <Future<void>>[];
  await for (final line in input) {
    inflight.add(handle(line));
  }
  inputEnded.complete();
  await Future.wait(inflight);
  await running;
  return 0;
}
