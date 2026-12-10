import 'dart:convert';
import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:path/path.dart' as p;

import 'context.dart';

/// Where reports go and which environment they read; tests replace both.
String reportUrl = reportEndpoint;
Map<String, String>? reportEnv;

const _collectFailed = 'Could not collect the report.';

/// The failure marker a job logs: the UI matches `failure:<name>` and shows
/// its own translated text.
String failureMarker(ReportFailure f) => 'failure:${f.name}';

String failureText(ReportFailure f) => switch (f) {
  ReportFailure.notSetUp => 'Reporting is not set up in this build yet.',
  ReportFailure.offline =>
    'Could not reach the report server. Check your connection.',
  ReportFailure.tooLarge => 'The report is too large to send (5MB cap).',
  ReportFailure.rateLimited => 'Too many reports. Wait a minute and try again.',
  ReportFailure.server => 'The report server did not accept the report.',
};

Future<Report> collectReport(
  Ctx c, {
  String note = '',
  String discord = '',
}) async => Report.collect(
  facts: await c.facts(),
  note: note,
  discord: discord,
  env: reportEnv,
);

/// What the CLI shows before asking: the metadata and the size of each log.
String previewText(Report r) =>
    '${const JsonEncoder.withIndent('  ').convert(r.meta)}\n'
    '${[for (final e in r.logs.entries) '${e.key}: ${e.value.isEmpty ? 0 : e.value.split('\n').length} lines'].join('\n')}';

/// `final report`: shows what would be sent, asks, sends, prints the ID.
Future<int> report(Ctx c, {String note = '', String discord = ''}) async {
  if (reportUrl.isEmpty) {
    c.out.log(LogLevel.error, failureText(ReportFailure.notSetUp));
    return 1;
  }
  final Report r;
  try {
    r = await collectReport(c, note: note, discord: discord);
  } catch (_) {
    c.out.log(LogLevel.error, _collectFailed);
    return 1;
  }
  c.out.line(previewText(r));
  if (!c.out.confirm('Send this report to the developer?', yes: c.yes)) {
    c.out.line('Not sent.');
    return 1;
  }
  try {
    final id = await Report.send(r, endpoint: reportUrl);
    c.out.log(LogLevel.ok, 'Report sent. Your report ID is $id.');
    return 0;
  } on ReportException catch (e) {
    c.out.log(LogLevel.error, failureText(e.failure));
    return 1;
  } catch (_) {
    c.out.log(LogLevel.error, failureText(ReportFailure.server));
    return 1;
  }
}

/// The GUI's Send button: no prompt, the user's click is the consent.
Future<int> reportSend(Ctx c, {String note = '', String discord = ''}) async {
  final Report r;
  try {
    r = await collectReport(c, note: note, discord: discord);
  } catch (_) {
    c.out.log(LogLevel.error, _collectFailed);
    return 1;
  }
  try {
    final id = await Report.send(r, endpoint: reportUrl);
    c.out.log(LogLevel.ok, 'Report sent. Your report ID is $id.');
    return 0;
  } on ReportException catch (e) {
    c.out.log(LogLevel.error, failureMarker(e.failure));
    return 1;
  } catch (_) {
    // Error text can name the host; log only the marker.
    c.out.log(LogLevel.error, failureMarker(ReportFailure.server));
    return 1;
  }
}

String _stamp(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}${two(t.month)}${two(t.day)}-'
      '${two(t.hour)}${two(t.minute)}${two(t.second)}';
}

/// The GUI's Save button (the web view has no save dialog): writes the same
/// bytes that would be sent, to [path] or `~/Downloads` (else `~`).
Future<int> reportSave(
  Ctx c, {
  String? path,
  String note = '',
  String discord = '',
}) async {
  try {
    final r = await collectReport(c, note: note, discord: discord);
    // The 5MB cap is the server's; a file can be shared another way.
    final bytes = r.pack(capped: false);
    final env = reportEnv ?? Platform.environment;
    final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
    final downloads = p.join(home, 'Downloads');
    final dir = Directory(downloads).existsSync() ? downloads : home;
    final out = p.absolute(
      path ?? p.join(dir, 'final-report-${_stamp(DateTime.now())}.json.gz'),
    );
    File(out).writeAsBytesSync(bytes);
    c.out.log(LogLevel.ok, 'Report saved to $out');
    return 0;
  } on ReportException catch (e) {
    c.out.log(LogLevel.error, failureMarker(e.failure));
    return 1;
  } on FileSystemException catch (e) {
    c.out.log(LogLevel.error, 'Could not save the report: ${e.message}');
    return 1;
  } catch (_) {
    c.out.log(LogLevel.error, _collectFailed);
    return 1;
  }
}
