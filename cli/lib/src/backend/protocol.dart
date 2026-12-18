import 'dart:async';

import 'package:cmm_core/cmm_core.dart';

const protocolVersion = 1;

Map<String, Object?> event(String type, Map<String, Object?> fields) => {
  'v': protocolVersion,
  'event': type,
  ...fields,
};

Map<String, Object?> reply(int id, {Object? data, String? error}) => {
  'v': protocolVersion,
  'id': id,
  'ok': error == null,
  if (error != null) 'error': error else 'data': data,
};

/// The first event the backend sends.
Map<String, Object?> hello() =>
    event('hello', {'version': appVersion, 'protocol': protocolVersion});

/// A job sets this to end the backend once `serve` has sent its `done`.
bool quitAfterJob = false;

/// Completes when the page is gone, so a query that waits can end.
Completer<void> inputEnded = Completer();
