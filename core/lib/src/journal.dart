import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import 'mod_store.dart';

/// One change in a [Tx], in the order it was made. Paths are relative to the
/// game root, `/`-separated.
///
/// - `add`: [path] was created. Undo moves it aside into the transaction.
/// - `remove`: [path] was moved to [backup] (inside the transaction). Undo
///   moves it back.
/// - `move`: [path] was moved to [to]. Undo moves it back.
class JournalEntry {
  final String op;
  final String path;
  final String? to;
  final String? backup;

  const JournalEntry(this.op, this.path, {this.to, this.backup});

  factory JournalEntry.fromJson(Map<String, dynamic> j) => JournalEntry(
        j['op'] as String,
        j['path'] as String,
        to: j['to'] as String?,
        backup: j['backup'] as String?,
      );

  Map<String, dynamic> toJson() =>
      {'op': op, 'path': path, 'to': ?to, 'backup': ?backup};
}

enum TxStatus { open, committed, reverted }

/// A transaction as `amm history` lists it.
class TxInfo {
  final String id;
  final String description;
  final DateTime created;
  TxStatus status;
  final List<JournalEntry> entries;

  /// installed.json as it was before the transaction; null when there was none.
  final String? record;

  TxInfo(this.id, this.description, this.created, this.status, this.entries,
      this.record);

  factory TxInfo.fromJson(Map<String, dynamic> j) => TxInfo(
        j['id'] as String,
        j['description'] as String,
        DateTime.parse(j['created'] as String),
        TxStatus.values.byName(j['status'] as String),
        [
          for (final e in (j['entries'] as List))
            JournalEntry.fromJson(e as Map<String, dynamic>)
        ],
        j['record'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'description': description,
        'created': created.toUtc().toIso8601String(),
        'status': status.name,
        'entries': [for (final e in entries) e.toJson()],
        'record': record,
      };
}

class JournalException implements Exception {
  final String message;
  JournalException(this.message);
  @override
  String toString() => message;
}

/// The undo history in `<game>/.amm/journal/<id>/`: a `journal.json` and the
/// files a transaction replaced or removed. Nothing is ever deleted by an
/// undo: what it takes away moves into the transaction's `undone/` folder,
/// and old transactions are pruned past [keep].
class Journal {
  static const keep = 50;

  static String dir(String gameRoot) => p.join(gameRoot, '.amm', 'journal');

  static String _recordFile(String gameRoot) =>
      p.join(gameRoot, '.amm', 'installed.json');

  /// Starts a transaction; the caller makes its changes through it, then
  /// [Tx.commit]s it or, on failure, [Tx.rollback]s it.
  static Tx begin(String gameRoot, String description) {
    final root = dir(gameRoot);
    final base = DateTime.now().microsecondsSinceEpoch.toString().padLeft(17, '0');
    var id = base;
    for (var n = 2; Directory(p.join(root, id)).existsSync(); n++) {
      id = '$base-$n';
    }
    final rec = File(_recordFile(gameRoot));
    final info = TxInfo(id, description, DateTime.now(), TxStatus.open, [],
        rec.existsSync() ? rec.readAsStringSync() : null);
    final tx = Tx._(gameRoot, p.join(root, id), info);
    Directory(tx.dir).createSync(recursive: true);
    tx._save();
    return tx;
  }

  /// Every transaction, newest first. Unreadable ones are skipped.
  static List<TxInfo> list(String gameRoot) {
    final root = Directory(dir(gameRoot));
    if (!root.existsSync()) return [];
    final out = <TxInfo>[];
    for (final d in root.listSync()) {
      try {
        out.add(TxInfo.fromJson(jsonDecode(
                File(p.join(d.path, 'journal.json')).readAsStringSync())
            as Map<String, dynamic>));
      } catch (_) {}
    }
    return out..sort((a, b) => b.id.compareTo(a.id));
  }

  /// Undoes transaction [id] and every later one that isn't undone yet,
  /// newest first, so each undo sees the disk as its transaction left it.
  /// Returns the transactions undone.
  static List<TxInfo> revert(String gameRoot, String id) {
    final all = list(gameRoot);
    if (!all.any((t) => t.id == id)) {
      throw JournalException('No change "$id" in the history.');
    }
    final todo = [
      for (final t in all)
        if (t.id.compareTo(id) >= 0 && t.status != TxStatus.reverted) t
    ];
    if (todo.isEmpty) throw JournalException('"$id" is already undone.');
    for (final t in todo) {
      Tx._(gameRoot, p.join(dir(gameRoot), t.id), t)._undo();
    }
    return todo;
  }
}

/// An open transaction: every change goes through it so it can be undone.
/// Each entry is written to disk before its change is made, so a crash
/// leaves an `open` transaction that [Journal.revert] can still undo.
class Tx {
  final String gameRoot;
  final String dir;
  final TxInfo info;

  Tx._(this.gameRoot, this.dir, this.info);

  String get id => info.id;

  String _rel(String abs) {
    final n = p.normalize(abs);
    if (!p.isWithin(gameRoot, n)) {
      throw JournalException('Refusing to touch $abs: outside the game folder.');
    }
    return p.relative(n, from: gameRoot).replaceAll(r'\', '/');
  }

  String _abs(String rel) => p.join(gameRoot, rel);

  void _save() {
    final f = File(p.join(dir, 'journal.json'));
    final tmp = File('${f.path}.tmp')
      ..writeAsStringSync(const JsonEncoder.withIndent(' ').convert(info.toJson()),
          flush: true);
    tmp.renameSync(f.path);
  }

  void _log(JournalEntry e) {
    info.entries.add(e);
    _save();
  }

  bool _exists(String abs) =>
      FileSystemEntity.typeSync(abs, followLinks: false) !=
      FileSystemEntityType.notFound;

  /// Moves [abs] into the transaction and returns where it went; null when
  /// there was nothing there.
  String? remove(String abs) {
    final rel = _rel(abs);
    if (!_exists(abs)) return null;
    final backup = 'files/${info.entries.length}';
    _log(JournalEntry('remove', rel, backup: backup));
    final to = p.join(dir, backup);
    Directory(p.dirname(to)).createSync(recursive: true);
    ModStore.moveEntity(abs, to);
    return to;
  }

  /// Moves [src] (outside the game, e.g. an unpacked download) to [dst],
  /// first saving whatever [dst] held.
  void put(String src, String dst) {
    remove(dst);
    _log(JournalEntry('add', _rel(dst)));
    Directory(p.dirname(dst)).createSync(recursive: true);
    ModStore.moveEntity(src, dst);
  }

  /// Moves [from] to [to] inside the game, first saving whatever [to] held.
  void move(String from, String to) {
    remove(to);
    _log(JournalEntry('move', _rel(from), to: _rel(to)));
    Directory(p.dirname(to)).createSync(recursive: true);
    ModStore.moveEntity(from, to);
  }

  /// Marks [abs] (about to be created inside the game) as this transaction's:
  /// undo moves it aside.
  void track(String abs) => _log(JournalEntry('add', _rel(abs)));

  /// Cross-instance transfers can roll back during the operation, but the
  /// destination snapshot may no longer exist after switching instances.
  void finishTransfer() {
    File(p.join(dir, 'journal.json')).deleteSync();
    ModStore.delete(dir);
  }

  void commit() {
    info.status = TxStatus.committed;
    _save();
    _prune();
  }

  /// Undoes this transaction's changes after a failure.
  void rollback() => _undo();

  /// Moves whatever sits at [abs] into `undone/` so nothing is lost.
  void _aside(String abs) {
    if (!_exists(abs)) return;
    final undone = Directory(p.join(dir, 'undone'))..createSync(recursive: true);
    ModStore.moveEntity(
        abs, p.join(undone.path, '${undone.listSync().length}-${p.basename(abs)}'));
  }

  void _undo() {
    for (final e in info.entries.reversed) {
      final path = _abs(e.path);
      switch (e.op) {
        case 'add':
          _aside(path);
        case 'remove':
          final backup = p.join(dir, e.backup!);
          if (!_exists(backup)) continue;
          _aside(path);
          Directory(p.dirname(path)).createSync(recursive: true);
          ModStore.moveEntity(backup, path);
        case 'move':
          final to = _abs(e.to!);
          if (!_exists(to)) continue;
          _aside(path);
          Directory(p.dirname(path)).createSync(recursive: true);
          ModStore.moveEntity(to, path);
      }
    }
    final rec = File(Journal._recordFile(gameRoot));
    if (info.record == null) {
      if (rec.existsSync()) rec.deleteSync();
    } else {
      rec
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(info.record!);
    }
    info.status = TxStatus.reverted;
    _save();
  }

  /// Deletes all but the newest [Journal.keep] transactions.
  void _prune() {
    final dirs = Directory(Journal.dir(gameRoot)).listSync().whereType<Directory>().toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    for (final d in dirs.skip(Journal.keep)) {
      try {
        d.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}
