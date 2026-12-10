import 'dart:io';

import 'package:path/path.dart' as p;

import 'context.dart';
import 'update_command.dart';

/// Starts [exe]; [detached] means leave it running after we exit. Tests
/// replace it.
typedef ProcessRunner =
    Future<int> Function(String exe, List<String> args, {bool detached});

Future<int> _run(String exe, List<String> args, {bool detached = false}) async {
  if (detached) {
    await Process.start(exe, args, mode: ProcessStartMode.detached);
    return 0;
  }
  return (await Process.run(exe, args)).exitCode;
}

/// `finalgui`: opens the FINAL app. macOS asks Launch Services for the bundle
/// id; Linux runs the launcher the menu entry's `Path=` points at.
Future<int> launchGui(Ctx c, {ProcessRunner? run}) async {
  run ??= _run;
  var ok = false;
  if (Platform.isMacOS) {
    ok = await run('open', ['-b', guiBundleId]) == 0;
  } else if (guiApps().firstOrNull case final dir?) {
    ok = await run(p.join(dir, guiLinuxExe), [], detached: true) == 0;
  }
  if (!ok) {
    c.out.line(
      'The FINAL app is not installed. '
      'Download it from https://github.com/sbrothers7/FINAL/releases/latest',
    );
    return 1;
  }
  return 0;
}

/// What [moveFromAmm] did.
class MoveResult {
  final String exe;
  const MoveResult(this.exe);
}

/// One-time move of an old install: a binary named `amm` becomes `final`, with
/// `finaltui` and `finalgui` links beside it and the old `ammtui` link gone.
/// Null when [exePath] isn't named `amm`.
MoveResult? moveFromAmm(String exePath) {
  if (p.basename(exePath) != 'amm') return null;
  final dir = p.dirname(exePath), to = p.join(dir, 'final');
  File(exePath).renameSync(to);
  final old = Link(p.join(dir, 'ammtui'));
  if (old.existsSync()) old.deleteSync();
  for (final n in ['finaltui', 'finalgui']) {
    final l = Link(p.join(dir, n));
    if (l.existsSync()) l.deleteSync();
    l.createSync('final');
  }
  return MoveResult(to);
}
