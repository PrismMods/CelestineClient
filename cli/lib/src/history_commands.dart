import 'package:amm_core/amm_core.dart';

import 'context.dart';
import 'loader_commands.dart' show gameFound;

String _when(DateTime t) {
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// `final history`: the undoable changes, newest first, numbered for `revert`.
Future<int> history(Ctx c) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  final all = Journal.list(f.gamePath);
  if (all.isEmpty) {
    c.out.line('No changes recorded yet.');
    return 0;
  }
  for (final (i, t) in all.indexed) {
    final state = switch (t.status) {
      TxStatus.committed => '',
      TxStatus.reverted => '  (undone)',
      TxStatus.open => '  (incomplete: revert it to clean up)',
    };
    c.out.line(
      '${'${i + 1}'.padLeft(3)}  ${_when(t.created)}  ${t.description}$state',
    );
  }
  c.out.line(
    'Undo with `final revert <number>`; later changes are undone with it.',
  );
  return 0;
}

/// `final revert <number|id>`: undoes that change and every later one.
Future<int> revert(Ctx c, String which) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  if (GameProcess.isRunning()) {
    c.out.log(LogLevel.error, 'Close ADOFAI first, then undo.');
    return 1;
  }
  final all = Journal.list(f.gamePath);
  final n = which.length < 6 ? int.tryParse(which) : null;
  final target = n != null
      ? (n >= 1 && n <= all.length ? all[n - 1] : null)
      : all.where((t) => t.id == which).firstOrNull;
  if (target == null) {
    c.out.log(LogLevel.error, 'No change "$which". See `final history`.');
    return 1;
  }
  final todo = [
    for (final t in all)
      if (t.id.compareTo(target.id) >= 0 && t.status != TxStatus.reverted) t,
  ];
  if (todo.isEmpty) {
    c.out.line('"${target.description}" is already undone.');
    return 0;
  }
  c.out.line('This undoes:');
  for (final t in todo) {
    c.out.log(LogLevel.detail, '${_when(t.created)}  ${t.description}');
  }
  if (!c.out.confirm('Undo ${todo.length} change(s)?', yes: c.yes)) return 1;
  try {
    for (final t in Journal.revert(f.gamePath, target.id)) {
      c.out.log(LogLevel.ok, 'Undid: ${t.description}');
    }
  } on JournalException catch (e) {
    c.out.log(LogLevel.error, e.message);
    return 1;
  }
  return 0;
}
