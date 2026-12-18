import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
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

/// `cmmgui`: opens the Celestine Client app. macOS asks Launch Services for the bundle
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
      'The Celestine Client app is not installed. '
      'Download it from https://github.com/$repoSlug/releases/latest',
    );
    return 1;
  }
  return 0;
}

/// What [moveToCmmName] did.
class MoveResult {
  final String exe;
  const MoveResult(this.exe);
}

/// The command's names before `cmm`, and their links.
const _oldNames = {'amm', 'final'};
const _oldLinks = ['ammtui', 'finaltui', 'finalgui'];

/// One-time move of an old install: a binary named `amm` or `final` becomes
/// `cmm`, with `cmmtui` and `cmmgui` links beside it and the old links gone.
/// Null when [exePath] has no old name, is the Linux app's backend, `cmm` is
/// already there, or something failed ([onError] hears why); then nothing is
/// left half done and the old name keeps working. The rename comes last, so a
/// failure never costs the user their command.
MoveResult? moveToCmmName(String exePath, {void Function(String)? onError}) {
  final old = p.basename(exePath);
  if (!_oldNames.contains(old)) return null;
  final dir = p.dirname(exePath), to = p.join(dir, 'cmm');
  // The Linux app's window starts its backend as `final` (window.c).
  if (File(p.join(dir, 'final-window')).existsSync()) return null;
  if (FileSystemEntity.typeSync(to, followLinks: false) !=
      FileSystemEntityType.notFound) {
    return null;
  }
  final made = <Link>[];
  try {
    for (final n in ['cmmtui', 'cmmgui']) {
      final l = Link(p.join(dir, n));
      if (l.existsSync()) l.deleteSync();
      l.createSync('cmm');
      made.add(l);
    }
    File(exePath).renameSync(to);
  } on FileSystemException catch (e) {
    for (final l in made) {
      try {
        l.deleteSync();
      } on FileSystemException catch (_) {}
    }
    onError?.call(
      "Couldn't rename $old to cmm: ${e.osError?.message ?? e.message}; "
      'still running as $old.',
    );
    return null;
  }
  for (final n in _oldLinks) {
    try {
      final l = Link(p.join(dir, n));
      if (l.existsSync()) l.deleteSync();
    } on FileSystemException catch (_) {}
  }
  return MoveResult(to);
}

/// Runs [moveToCmmName] on this binary and, when it moved, makes the rest of
/// the process (update, relaunch) use the new path. True when it moved.
bool moveToCmm(void Function(String) say) {
  final r = moveToCmmName(ammExecutable(), onError: say);
  if (r == null) return false;
  ammExecutable = () => r.exe;
  say('This command is now `cmm` (Celestine mod manager). Also: `cmmtui`, `cmmgui`.');
  return true;
}
