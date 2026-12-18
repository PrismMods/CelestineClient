import 'package:cmm_core/cmm_core.dart';

import '../msg.dart';
import '../out.dart';
import 'protocol.dart';

/// An [Out] that turns every call into a JSON event for job [job]. Stdout is
/// the protocol channel, so nothing here may reach it.
class EventOut extends Out {
  final void Function(Map<String, Object?>) _emit;
  final int job;

  // The throwaway sink keeps the base class away from stdout.
  EventOut(this._emit, {required this.job}) : super(sink: StringBuffer());

  void _log(
    LogLevel level,
    String text, [
    Map<String, Object?> extra = const {},
  ]) => _emit(
    event('log', {'job': job, 'level': level.name, 'text': text, ...extra}),
  );

  @override
  void log(LogLevel level, String msg) => _log(level, msg);

  @override
  void say(LogLevel level, Msg msg, [Map<String, String> args = const {}]) =>
      _log(level, msg.text(args), {'key': msg.name, 'args': args});

  @override
  void progress(String label, double? fraction) => _emit(
    event('progress', {'job': job, 'label': label, 'fraction': fraction}),
  );

  @override
  void clearProgress() {}

  @override
  void steamRestart() => _emit(event('steamRestart', {'job': job}));

  @override
  void subtitle(String s) => _emit(event('subtitle', {'job': job, 'text': s}));

  @override
  void line(String s) => _log(LogLevel.info, s);

  @override
  bool confirm(String question, {required bool yes}) => true;
}
