import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

/// Whether ADOFAI is running, from the process list.
class GameProcess {
  static bool? _override;

  /// Fixes the answer (for tests); null goes back to asking `ps`.
  static void overrideRunning(bool? running) => _override = running;

  static bool isRunning() {
    if (_override case final o?) return o;
    try {
      final r = Process.runSync('ps', ['-A', '-o', 'comm=']);
      if (r.exitCode != 0) return false;
      return (r.stdout as String).split('\n').any(isGameProcess);
    } catch (_) {
      return false;
    }
  }

  /// [comm] as `ps -o comm=` prints it: the executable's path on macOS, its
  /// name cut to 15 characters on Linux (`ADanceOfFireAnd`), and under Proton
  /// the .exe's name, cut the same way (`A Dance of Fire`).
  static bool isGameProcess(String comm) {
    final b = p.basename(comm.trim());
    return b.startsWith('ADanceOfFireAnd') || b.startsWith('A Dance of Fire');
  }
}

/// A mod change asked for while the game was running, to make once it closes.
class PendingOp {
  /// `install`, `remove` or `upgrade`.
  final String command;
  final List<String> args;
  final bool keep;
  final bool beta;
  final String? branch;

  const PendingOp(this.command, this.args,
      {this.keep = false, this.beta = false, this.branch});

  factory PendingOp.fromJson(Map<String, dynamic> j) => PendingOp(
        j['command'] as String,
        (j['args'] as List).cast<String>(),
        keep: j['keep'] as bool? ?? false,
        beta: j['beta'] as bool? ?? false,
        branch: j['branch'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'command': command,
        'args': args,
        if (keep) 'keep': true,
        if (beta) 'beta': true,
        'branch': ?branch,
      };

  @override
  String toString() => [
        command,
        ...args,
        if (keep) '(keep)',
        if (beta) '(beta)',
        if (branch != null) '(branch $branch)',
      ].join(' ');
}

/// `<game>/.amm/pending.json`: changes waiting for the game to close.
class PendingQueue {
  static File _file(String gameRoot) =>
      File(p.join(gameRoot, '.amm', 'pending.json'));

  /// A missing or unreadable file is an empty queue.
  static List<PendingOp> load(String gameRoot) {
    try {
      return [
        for (final o in jsonDecode(_file(gameRoot).readAsStringSync()) as List)
          PendingOp.fromJson(o as Map<String, dynamic>)
      ];
    } catch (_) {
      return [];
    }
  }

  /// Writes [ops]; an empty queue removes the file.
  static void save(String gameRoot, List<PendingOp> ops) {
    final f = _file(gameRoot);
    if (ops.isEmpty) {
      if (f.existsSync()) f.deleteSync();
      return;
    }
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert([for (final o in ops) o.toJson()]));
  }

  static void add(String gameRoot, PendingOp op) =>
      save(gameRoot, [...load(gameRoot), op]);
}
