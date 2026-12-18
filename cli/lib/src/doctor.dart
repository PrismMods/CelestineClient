import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;

import 'context.dart';
import 'loader_commands.dart';
import 'msg.dart';

/// Something wrong with the installation.
class Finding {
  final Msg msg;
  final Map<String, String> args;

  /// False when nothing breaks and it is only worth tidying up.
  final bool problem;

  /// Puts it right; null when only the user can.
  final Future<int> Function(Ctx c)? fix;

  const Finding(this.msg, this.args, {this.problem = true, this.fix});
}

/// A change this old that is still open was cut off, not under way.
const _stuckAfter = Duration(minutes: 10);

/// Checks Steam, the loader, how Steam starts it and where the mods are.
/// Changes nothing; worst first.
List<Finding> examine(GameFacts f) {
  if (!f.found) return const [];
  final m = currentMethod(f);
  final name = MigrationPlan.loaderName(m);
  final any = f.loader != LoaderKind.none;
  // The loaders Steam has to start.
  final script = any ? MigrationPlan.installedScript(f.gamePath, m) : null;
  final launched = SteamConfig.launchLoader();
  final missing = missingLoaderFiles(f);
  final mods = any ? ModMove.forLoader(f.gamePath, m) : null;
  final other = [...?mods?.melonDlls, ...?mods?.celestineMods];
  final live = Journal.list(
    f.gamePath,
  ).where((t) => t.status != TxStatus.reverted).toList();
  final (twice, offToo) = _duplicates(f);
  return [
    // No fix here, so `--fix` never kills Steam: see [restartSteam].
    if (SteamConfig.exiting() == SteamExit.stuck)
      const Finding(Msg.docSteamStuck, {}),
    if (CamDisplay.signatureBroken)
      Finding(
        Msg.docSignature,
        const {},
        // Without a backup, only Steam has the original file.
        fix: CamDisplay.hasBackup ? repairSignature : null,
      ),
    if (missing.isNotEmpty)
      Finding(Msg.docFiles, {
        'loader': name,
        'files': missing.join(', '),
      }, fix: reinstall),
    if (script != null && f.appleSilicon && f.major != 1 && !f.isV2 && !f.hasArm64Slice)
      Finding(VersionSwap.hasState(f.gamePath) ? Msg.docLocalArm64 : Msg.docArm64, {'loader': name}),
    // 0x40: the owner may run it.
    if (script != null &&
        File(script).existsSync() &&
        File(script).statSync().mode & 0x40 == 0)
      Finding(
        Msg.docScript,
        {'file': p.basename(script)},
        fix: (_) async => (await Process.run('chmod', ['755', script])).exitCode,
      ),
    if (launched != null && launched != f.loader)
      Finding(
        Msg.docLaunchGone,
        {'loader': Leftovers.names[launched]!},
        fix: (c) async {
          await (script == null
              ? clearLaunchOptions(c)
              : applyLaunchOptions(c, f, m));
          return 0;
        },
      )
    else if (script != null && SteamConfig.launchOptionsSet(f.loader) == false)
      Finding(
        Msg.docLaunch,
        {'loader': name},
        fix: (c) async {
          await applyLaunchOptions(c, f, m);
          return 0;
        },
      ),
    // After [Msg.docSignature]: the mod's script wants a sound game.
    if (any && !CamDisplay.signatureBroken && CamDisplay.needsCamera)
      Finding(
        Msg.docCamera,
        const {},
        fix: (c) async {
          if (_enableCamera(c) case final code when code != 0) return code;
          await applyLaunchOptions(c, f, m);
          return 0;
        },
      ),
    if (!CamDisplay.installed &&
        SteamConfig.launchesWith(CamDisplay.launcher) == true &&
        !File(CamDisplay.launcherPath).existsSync())
      Finding(
        Msg.docCameraGone,
        const {},
        fix: (c) async {
          await (script == null
              ? clearLaunchOptions(c)
              : applyLaunchOptions(c, f, m));
          return 0;
        },
      ),
    if (any && ummBeside(f, m))
      Finding(Msg.docUmm, {'loader': name}, fix: (c) => removeUmm(c, f)),
    if (mods != null && mods.names.isNotEmpty)
      Finding(
        Msg.docStranded,
        {'from': mods.from, 'loader': name, 'names': mods.names.join(', ')},
        fix: (c) async {
          offerMove(c, f, m);
          return 0;
        },
      ),
    if (other.isNotEmpty)
      Finding(
        Msg.docOther,
        {'loader': name, 'names': other.join(', ')},
        // Only a folder is missing; Celestine's own mods stay.
        fix: f.loader == LoaderKind.neoumm && mods!.melonDlls.isNotEmpty
            ? (c) async => foldDlls(c, f) ? 0 : 1
            : null,
      ),
    // Which copy to keep is the user's call: Remove in Installed.
    if (twice.isNotEmpty) Finding(Msg.docDuplicate, {'names': twice.join(', ')}),
    for (final (i, t) in live.indexed)
      if (t.status == TxStatus.open &&
          DateTime.now().difference(t.created) > _stuckAfter)
        Finding(
          Msg.docOpen,
          {'name': t.description},
          // Undoing it would undo later changes too.
          fix: i > 0
              ? null
              : (_) async {
                  Journal.revert(f.gamePath, t.id);
                  return 0;
                },
        ),
    if (Leftovers.of(f.gamePath, f.loader) case final left
        when left.isNotEmpty)
      Finding(
        Msg.docLeftovers,
        {'names': left.keys.map((k) => Leftovers.names[k]).join(', ')},
        problem: false,
        fix: (c) async => cleanUp(c, f, f.loader) ? 0 : 1,
      ),
    if (offToo.isNotEmpty)
      Finding(
        Msg.docDuplicateOff,
        {'names': offToo.join(', ')},
        problem: false,
      ),
  ];
}

/// Lets macOS start the game again; 1 when only Steam can.
Future<int> repairSignature(Ctx c) async {
  if (!CamDisplay.restore()) {
    c.out.say(LogLevel.error, VersionSwap.hasState((await c.facts()).gamePath) ? Msg.localSignatureFailed : Msg.signatureFailed);
    return 1;
  }
  c.out.say(LogLevel.ok, Msg.signatureFixed);
  // The camera was set up before, and the game's own signature lost it.
  if (CamDisplay.needsCamera) _enableCamera(c);
  return 0;
}

int _enableCamera(Ctx c) {
  final error = CamDisplay.enableCamera();
  if (error == null) {
    c.out.say(LogLevel.ok, Msg.cameraSet);
    return 0;
  }
  c.out.say(LogLevel.error, Msg.cameraFailed);
  c.out.log(LogLevel.detail, error);
  return 1;
}

/// By name or slug, as Installed lists them: mods with more than one copy in
/// use, and mods in use that also have a turned-off copy.
(List<String>, List<String>) _duplicates(GameFacts f) {
  final on = ModOps.installedItems(
    Catalog([]),
    AmmRecord.load(f.gamePath),
    ModStore.scanInstalled(),
    f.gamePath,
  );
  Set<String> keys(String name, String? slug) => {
    name.toLowerCase(),
    ?slug?.toLowerCase(),
  };
  final seen = <String>{};
  final twice = <String>{};
  for (final i in on) {
    final k = keys(i.name, i.slug);
    if (k.any(seen.contains)) twice.add(i.name);
    seen.addAll(k);
  }
  final offToo = {
    for (final a in ModStore.scanArchived())
      if (keys(a.name, a.slug).any(seen.contains) && !twice.contains(a.name)) a.name,
  };
  return (twice.toList(), offToo.toList());
}

/// `cmm doctor [--fix]`: 1 while a problem is left.
Future<int> doctor(Ctx c, {bool fix = false}) async {
  var f = await c.facts();
  if (!gameFound(c, f)) return 1;
  var found = examine(f);
  void show() {
    for (final x in found) {
      c.out.say(x.problem ? LogLevel.error : LogLevel.info, x.msg, x.args);
    }
  }

  show();
  if (fix && found.any((x) => x.fix != null)) {
    if (gameRuns(c)) return 1;
    // One may settle another, so each is looked up again before its turn.
    for (final msg in {for (final x in found) if (x.fix != null) x.msg}) {
      final now = examine(await c.facts()).where((x) => x.msg == msg).firstOrNull;
      await now?.fix?.call(c);
    }
    f = await c.facts();
    found = examine(f);
    if (found.isNotEmpty) c.out.line('Still there:');
    show();
  }
  if (found.isEmpty) {
    c.out.log(LogLevel.ok, 'No problems found.');
  } else if (!fix && found.any((x) => x.fix != null)) {
    c.out.line('Run `cmm doctor --fix` to repair.');
  }
  return found.any((x) => x.problem) ? 1 : 0;
}

/// Repairs the finding named [key], as the app's Fix button does.
Future<int> fixOne(Ctx c, String key) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  final fix = examine(f).where((x) => x.msg.name == key).firstOrNull?.fix;
  if (fix == null) return 0; // gone already
  return gameRuns(c) ? 1 : fix(c);
}

/// The app's Restart Steam, after its warning: force-quits a stuck Steam and
/// opens it again. Leaves one that closed or works again alone.
Future<int> restartSteam(Ctx c) async {
  if (gameRuns(c)) return 1;
  if (SteamConfig.exiting() != SteamExit.stuck) return 0;
  if (await SteamConfig.restartStuck()) return 0;
  c.out.say(LogLevel.error, Msg.quitSteam);
  return 1;
}
