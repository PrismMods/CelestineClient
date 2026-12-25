import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;

import 'game_versions.dart';
import 'platform/steam_config.dart';

typedef Played = ({int seconds, DateTime? last});

/// How long each instance has been played. Steam keeps one number for all of them, and none for a game started
/// without it.
///
/// Every session is a file in [dir], named `<instance>.<steam|direct>.<start>.<pid>`, that a small shell loop beside the
/// game adds one byte to every [tick] seconds. Its size is the time played: a computer that sleeps with the game open
/// adds nothing, and a crash loses nothing. The instance is [steamKey] or a downloaded build's id.
class Playtime {
  static const steamKey = 'steam';

  /// Seconds each byte of a session stands for. Tests shorten it.
  static num tick = 5;

  static String dir(String game) => p.join(game, '.celestine-playtime');

  /// The line of shell that records process [pid] as a session of [key]; both may be shell variables. It writes nothing
  /// before the first [tick] is over, and nobody waits for it: it holds on to none of the script's own streams and is
  /// not its child, or on Linux Steam's `reaper`, which the script becomes, would never end.
  static String watcher(String game, {required String key, required String how, required String pid}) {
    final d = "'${dir(game).replaceAll("'", r"'\''")}'";
    return '( { f=$d/$key.$how.\$(/bin/date +%s).$pid; while /bin/sleep $tick && kill -0 $pid; do '
        '[ -d $d ] || /bin/mkdir $d; printf . >>"\$f"; done; } </dev/null >/dev/null 2>&1 & )';
  }

  /// Records the running game [pid], started without Steam and so without the launch script.
  static Future<void> record(String game, int pid) async {
    try {
      final key = VersionSwap.read(game)?.build ?? steamKey;
      await Process.start('/bin/sh', ['-c', watcher(game, key: key, how: 'direct', pid: '$pid')],
          mode: ProcessStartMode.detached);
    } catch (_) {
      // The game runs either way.
    }
  }

  /// Instance -> its time and when it was last played.
  final Map<String, Played> instances;

  /// Seconds played without Steam, and Steam's own number (null without one).
  final int direct;
  final int? steam;
  const Playtime._(this.instances, this.direct, this.steam);

  int get _recorded => instances.values.fold(0, (sum, i) => sum + i.seconds);

  /// Seconds played in all: Steam's number and what it missed.
  int get overall => max((steam ?? 0) + direct, _recorded);

  /// The part of [overall] no instance has: from before this was recorded, or on another computer.
  int get untracked => overall - _recorded;

  Map<String, Object?> toJson() => {
        'overall': overall,
        'untracked': untracked,
        'instances': {
          for (final MapEntry(:key, :value) in instances.entries)
            key: {'seconds': value.seconds, 'last': value.last?.toUtc().toIso8601String()},
        },
      };

  static final _session = RegExp(r'^(steam|\d+)\.(steam|direct)\.\d+\.(\d+)$');
  static File _totals(String game) => File(p.join(dir(game), 'totals.json'));

  /// What [game]'s instances have been played. Sessions that are over go into one file, so [dir] stays small. [alive]
  /// tells whether a process runs; tests replace it.
  static Playtime read(String game, {bool Function(int pid)? alive}) {
    final steam = SteamConfig.playtime();
    if (!Directory(dir(game)).existsSync()) return Playtime._(const {}, 0, steam);
    final sessions = {
      for (final f in Directory(dir(game)).listSync(followLinks: false).whereType<File>())
        f: ?_session.firstMatch(p.basename(f.path)),
    };
    final total = _Total.load(_totals(game));
    if (sessions.isEmpty) return Playtime._(total.instances, total.direct, steam);
    final pids = alive == null ? _pids() : null;
    bool isOver(File f, int pid) {
      if (alive != null) return !alive(pid);
      // No answer: take them all for running, so none is folded while it still grows.
      if (pids!.isEmpty || pids.contains(pid)) return false;
      // Steam from Flatpak numbers its processes on its own, so a running one may not be among them.
      return DateTime.now().difference(f.statSync().modified) > Duration(seconds: (tick * 3).ceil());
    }

    final over = [for (final MapEntry(key: f, value: m) in sessions.entries) if (isOver(f, int.tryParse(m[3]!) ?? -1)) f];
    void count(File f) {
      final m = sessions[f]!, stat = f.statSync();
      total.add(m[1]!, (seconds: (stat.size * tick).round(), last: stat.modified), direct: m[2] == 'direct');
    }

    // One that is still there though the total has it: the last fold was cut short before it was deleted.
    over.where((f) => !total.folded.contains(p.basename(f.path))).forEach(count);
    if (over.isNotEmpty) {
      total.folded = {for (final f in over) p.basename(f.path)};
      try {
        total.save(_totals(game));
        for (final f in over) {
          f.deleteSync();
        }
      } on FileSystemException {
        // The next look tries again.
      }
    }
    sessions.keys.where((f) => !over.contains(f)).forEach(count);
    return Playtime._(total.instances, total.direct, steam);
  }

  /// Gives build [from]'s time to build [to], an update of the same instance. Only while the game is closed.
  static void rename(String game, String from, String to) {
    try {
      read(game, alive: (_) => false);
      final total = _Total.load(_totals(game));
      if (total.instances.remove(from) case final time?) {
        total.add(to, time);
        total.save(_totals(game));
      }
    } catch (_) {
      // The update matters more; the time stays under the old build.
    }
  }

  static Set<int> _pids() {
    try {
      final r = Process.runSync('ps', ['-A', '-o', 'pid=']);
      return {for (final l in const LineSplitter().convert('${r.stdout}')) ?int.tryParse(l.trim())};
    } on ProcessException {
      return const {};
    }
  }
}

/// The sessions that are over, added up.
class _Total {
  final Map<String, Played> instances = {};
  int direct = 0;

  /// The sessions of the last fold, whose files may still be there.
  Set<String> folded = {};

  _Total();

  factory _Total.load(File file) {
    if (!file.existsSync()) return _Total();
    try {
      final json = jsonDecode(utf8.decode(file.readAsBytesSync())) as Map;
      final total = _Total()
        ..direct = json['direct'] as int
        ..folded = (json['folded'] as List).cast<String>().toSet();
      for (final MapEntry(:key, :value) in (json['instances'] as Map).entries) {
        total.instances['$key'] = (seconds: value['seconds'] as int, last: DateTime.tryParse('${value['last']}')?.toLocal());
      }
      return total;
    } on FileSystemException {
      rethrow;
    } catch (_) {
      file.renameSync('${file.path}.bad');
    }
    return _Total();
  }

  void add(String key, Played time, {bool direct = false}) {
    final had = instances[key];
    final last = [?had?.last, ?time.last];
    instances[key] = (
      seconds: (had?.seconds ?? 0) + time.seconds,
      last: last.isEmpty ? null : last.reduce((a, b) => a.isAfter(b) ? a : b),
    );
    if (direct) this.direct += time.seconds;
  }

  void save(File file) {
    File('${file.path}.tmp')
      ..writeAsStringSync(jsonEncode({
        'instances': {
          for (final MapEntry(:key, :value) in instances.entries)
            key: {'seconds': value.seconds, 'last': value.last?.toUtc().toIso8601String()},
        },
        'direct': direct,
        'folded': [...folded],
      }), flush: true)
      ..renameSync(file.path);
  }
}
