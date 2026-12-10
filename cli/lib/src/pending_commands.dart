import 'dart:io';

import 'package:amm_core/amm_core.dart';

import 'context.dart';
import 'loader_commands.dart' show gameFound;
import 'mod_commands.dart';


/// When the game is running, queues [op] instead and says so; true when it
/// did. Changing mods under a running game can be undone by the game saving
/// over them as it quits.
bool queueIfRunning(Ctx c, String gameRoot, PendingOp op) {
  if (!GameProcess.isRunning()) return false;
  PendingQueue.add(gameRoot, op);
  c.out.line(
    'ADOFAI is running, so this waits: `$op` is queued. Run '
    '`amm pending apply` after closing the game (or `--wait` now).',
  );
  return true;
}

/// `amm pending [apply [--wait] | clear]`.
Future<int> pending(Ctx c, String? sub, {bool wait = false}) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  final ops = PendingQueue.load(f.gamePath);
  switch (sub) {
    case null:
      if (ops.isEmpty) c.out.line('Nothing queued.');
      for (final (i, o) in ops.indexed) {
        c.out.line('${i + 1}. $o');
      }
      return 0;
    case 'clear':
      PendingQueue.save(f.gamePath, []);
      c.out.line('Cleared ${ops.length} queued change(s).');
      return 0;
    case 'apply':
      if (ops.isEmpty) {
        c.out.line('Nothing queued.');
        return 0;
      }
      if (GameProcess.isRunning()) {
        if (!wait) {
          c.out.log(
            LogLevel.error,
            'ADOFAI is still running. Close it, or add --wait.',
          );
          return 1;
        }
        c.out.line('Waiting for ADOFAI to close…');
        while (GameProcess.isRunning()) {
          sleep(const Duration(seconds: 2));
        }
      }
      // They were confirmed when queued.
      final yes = Ctx(
        out: c.out,
        config: c.config,
        facts: c.facts,
        runScript: c.runScript,
        catalog: c.catalog,
        yes: true,
      );
      var failed = false;
      for (final o in ops) {
        c.out.subtitle(o.toString());
        final code = await switch (o.command) {
          'install' => modinstall(yes, o.args, beta: o.beta, branch: o.branch),
          'remove' => remove(yes, o.args, keep: o.keep),
          'upgrade' => upgrade(yes, o.args),
          _ => Future.value(1),
        };
        failed |= code != 0;
        // Done or failed, it leaves the queue; a failure is reported above.
        PendingQueue.save(
          f.gamePath,
          PendingQueue.load(f.gamePath)..removeAt(0),
        );
      }
      return failed ? 1 : 0;
    default:
      c.out.line('Unknown pending command "$sub". Use apply or clear.');
      return 2;
  }
}
