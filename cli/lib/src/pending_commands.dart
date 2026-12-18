import 'package:cmm_core/cmm_core.dart';

import 'context.dart';
import 'loader_commands.dart' show gameFound;
import 'mod_commands.dart';
import 'msg.dart';

/// When the game is running, queues [op] instead and says so; true when it
/// did. Changing mods under a running game can be undone by the game saving
/// over them as it quits.
bool queueIfRunning(Ctx c, String gameRoot, PendingOp op) {
  if (!GameProcess.isRunning()) return false;
  PendingQueue.add(gameRoot, op);
  c.out.line(
    'ADOFAI is running, so this waits: `$op` is queued. Run '
    '`cmm pending apply` after closing the game, or '
    '`cmm pending apply --restart` to restart it now.',
  );
  return true;
}

/// `cmm pending [apply [--wait | --restart] | clear | cancel <n>]`; [which]
/// is cancel's number, as the list shows it.
Future<int> pending(
  Ctx c,
  String? sub, {
  String? which,
  bool wait = false,
  bool restart = false,
}) async {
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
    case 'cancel':
      final n = int.tryParse(which ?? '');
      if (n == null || n < 1 || n > ops.length) {
        c.out.log(
          LogLevel.error,
          'No queued change number ${which ?? '(none)'}; `cmm pending` lists them.',
        );
        return 1;
      }
      final gone = ops[n - 1];
      PendingQueue.save(f.gamePath, [...ops]..removeAt(n - 1));
      c.out.line('Cancelled `$gone`.');
      return 0;
    case 'apply':
      if (ops.isEmpty) {
        c.out.line('Nothing queued.');
        return 0;
      }
      // They were confirmed when queued.
      final yes = c.copyWith(yes: true);
      Future<bool> run(PendingOp o) async {
        c.out.subtitle(o.toString());
        try {
          final code = await switch (o.command) {
            'install' => modinstall(
              yes,
              o.args,
              beta: o.beta,
              branch: o.branch,
              version: o.version,
            ),
            'remove' => remove(yes, o.args, keep: o.keep, queued: true),
            // `cmm mr <name> --keep` as the GUI's Turn off queues it.
            'mr' => remove(yes, [
              for (final a in o.args)
                if (a != '--keep') a,
            ], keep: o.args.contains('--keep'), queued: true),
            'restore' => restore(yes, o.args.first, queued: true),
            'upgrade' => upgrade(yes, o.args),
            _ => Future.value(1),
          };
          return code == 0;
        } catch (e) {
          // Apply drops it either way; say why it failed.
          c.out.log(LogLevel.error, '$o: $e');
          return false;
        }
      }

      if (GameProcess.isRunning() && restart) {
        if (!c.out.confirm(
          'Quit ADOFAI, apply ${ops.length} queued change(s), then start it '
          'again through Steam?',
          yes: c.yes,
        )) {
          return 1;
        }
        c.out.line('Quitting ADOFAI…');
        final r = await PendingQueue.applyWithRestart(f.gamePath, run);
        if (!r.closed) {
          c.out.log(
            LogLevel.error,
            "ADOFAI didn't quit; it may be asking to save a level. Close it, "
            'then run `cmm pending apply`.',
          );
          return 1;
        }
        if (r.relaunched) {
          c.out.log(LogLevel.ok, 'Starting ADOFAI through Steam.');
        } else {
          c.out.log(LogLevel.info, "Couldn't start ADOFAI; start it in Steam.");
        }
        return r.failed > 0 ? 1 : 0;
      }
      if (GameProcess.isRunning()) {
        if (!wait) {
          c.out.log(
            LogLevel.error,
            'ADOFAI is still running. Close it, or add --wait or --restart.',
          );
          return 1;
        }
        c.out.line('Waiting for ADOFAI to close…');
        while (GameProcess.isRunning()) {
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
      return await PendingQueue.apply(f.gamePath, run) > 0 ? 1 : 0;
    default:
      c.out.line('Unknown pending command "$sub". Use apply or clear.');
      return 2;
  }
}

/// `cmm quit`, and the app's Quit game. [force] is the app's Force quit, after
/// its warning that unsaved work is lost.
Future<int> quitGame(
  Ctx c, {
  bool force = false,
  Duration timeout = const Duration(seconds: 30),
}) async {
  if (!GameProcess.isRunning()) {
    c.out.line("ADOFAI isn't running.");
    return 0;
  }
  c.out.line('Quitting ADOFAI…');
  if (await GameProcess.quit(force: force, timeout: timeout)) {
    c.out.log(LogLevel.ok, 'ADOFAI closed.');
    return 0;
  }
  c.out.say(LogLevel.error, Msg.gameStillOpen);
  return 1;
}
