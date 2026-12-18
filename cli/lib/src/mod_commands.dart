import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;

import 'context.dart';
import 'loader_commands.dart' show foldDlls, gameFound;
import 'pending_commands.dart';

/// `cmm default [ml|native|rosetta|celestine|neoumm]`.
Future<int> setDefault(Ctx c, String? value) async {
  if (value != null) {
    final m = Method.parse(value);
    if (m == null) {
      c.out.line('Unknown method "$value". Use ml, native, rosetta, umm, celestine or neoumm.');
      return 2;
    }
    if ((await c.facts()).os == 'linux' && m == Method.native) {
      c.out.log(LogLevel.error, 'On Linux use ml (MelonLoader), umm (UMM), celestine or neoumm.');
      return 1;
    }
    c.config.defaultMethod = m;
    c.config.save();
  }
  c.out.line('default: ${c.config.defaultMethod.name}');
  return 0;
}

/// `cmm list`: installed mods; reads the disk only.
Future<int> list(Ctx c) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  final record = AmmRecord.load(f.gamePath);
  final rows = <List<String>>[];
  for (final m in ModStore.scanInstalled()) {
    final rel = p
        .relative(m.path, from: f.gamePath)
        .replaceAll(p.separator, '/');
    final owner = record.ownerOf(rel);
    final version =
        owner?.version ??
        (m.isDirectory ? ModStore.infoField(m.path, 'Version') : null) ??
        '-';
    rows.add([
      m.name,
      owner?.branch == null ? version : '$version (${owner!.branch})',
      p.basename(p.dirname(m.path)),
      owner?.source ?? '-',
    ]);
  }
  if (rows.isEmpty) c.out.line('No mods installed.');
  for (final line in _table(rows)) {
    c.out.line(line);
  }
  final archived = ModStore.scanArchived().length;
  if (archived > 0) {
    c.out.line('$archived archived (restore with `cmm restore <name>`)');
  }
  return 0;
}

/// Columns joined by two spaces, padded to the widest value, last unpadded.
List<String> _table(List<List<String>> rows) {
  if (rows.isEmpty) return [];
  final cols = rows.first.length;
  final w = [
    for (var i = 0; i < cols - 1; i++)
      rows.map((r) => r[i].length).reduce((a, b) => a > b ? a : b),
  ];
  return [
    for (final r in rows)
      [for (var i = 0; i < cols; i++) i < cols - 1 ? r[i].padRight(w[i]) : r[i]]
          .join('  '),
  ];
}

/// `cmm search [<query>]`: the one command here that uses the network. An
/// empty query lists every mod.
Future<int> search(Ctx c, String query) async {
  final cat = await c.catalog();
  for (final w in cat.warnings) {
    c.out.line(w);
  }
  final f = await c.facts();
  final hits = [
    for (final e in cat.search(query))
      if (e.visibleOn(f.found ? f.major : null)) e,
  ];
  if (hits.isEmpty) {
    c.out.line('No mods match "$query".');
    return 0;
  }
  for (final line in catalogTable(hits)) {
    c.out.line(line);
  }
  return 0;
}

/// [entries] as aligned lines under a header line, as `cmm search` prints them.
List<String> catalogTable(List<CatalogEntry> entries) => _table([
  ['SLUG', 'VERSION', 'GAME', 'LOADERS', 'SOURCE', 'NAME'],
  for (final e in entries) _searchRow(e),
]);

List<String> _searchRow(CatalogEntry e) {
  final l = e.theirs?.loaders ?? const <String>{};
  final loaders = l.isEmpty
      ? 'any'
      : [
          if (l.contains('melonloader')) 'ml',
          if (l.contains('umm')) 'umm',
        ].join(',');
  final games = e.gameVersions;
  return [
    e.slug,
    e.version ?? '-',
    games.isEmpty ? '-' : games.join(', '),
    loaders,
    e.source.label,
    describe(e),
  ];
}

/// The mod's name and summary, flagged when it needs a particular loader or
/// can't be installed by cmm.
String describe(CatalogEntry e) =>
    '${e.name}${e.summary.isEmpty ? '' : ' — ${e.summary}'}'
    '${e.jalib ? '  [JALib: MelonLoader on macOS only]' : ''}'
    '${e.tufOnly?.installable == false ? '  [no direct download]' : ''}';

/// Where [f]'s game takes mods.
ModTarget targetFor(GameFacts f) => ModTarget(
  gameRoot: f.gamePath,
  isV2: f.isV2,
  gameVersion: f.version,
  melon: f.loader == LoaderKind.melonLoader,
  celestine: f.loader == LoaderKind.celestine,
  neoumm: f.loader == LoaderKind.neoumm,
  platform: f.os,
);

/// The game's facts when it is there and has a loader, else null after
/// printing why.
Future<GameFacts?> _readyGame(Ctx c) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return null;
  if (f.loader == LoaderKind.none) {
    c.out.log(
      LogLevel.error,
      'No mod loader installed. Run `cmm install` first.',
    );
    return null;
  }
  return f;
}

/// Runs [job] with a progress line, then prints `✓`/`✗` for [slug]; true on
/// success. Core's two expected failures are reported, anything else rethrown.
Future<bool> _step(
  Ctx c,
  String slug,
  Future<RecordEntry> Function(void Function(double)) job,
  void Function(RecordEntry) onDone,
) async {
  try {
    c.out.progress(slug, null);
    final e = await job((x) => c.out.progress(slug, x));
    c.out.clearProgress();
    onDone(e);
    c.out.log(LogLevel.ok, '$slug ${e.version ?? ''}'.trimRight());
    return true;
  } on ModOpsException catch (e) {
    c.out.clearProgress();
    c.out.log(LogLevel.error, '$slug: ${e.message}');
  } on ModDownloadException catch (e) {
    c.out.clearProgress();
    c.out.log(LogLevel.error, '$slug: ${e.message}');
  }
  return false;
}

/// The modlist.org branch of [slug] that [want] names (null: the beta one).
/// Null after printing why when there is none or it can't be fetched.
Future<ModlistBranch?> _branch(Ctx c, String slug, String? want) async {
  final List<ModlistBranch> all;
  try {
    all = await ModlistClient.branches(slug);
  } on Exception catch (e) {
    c.out.log(LogLevel.error, "$slug: couldn't fetch its branches: $e");
    return null;
  }
  final b = ModlistBranch.pick(all, want);
  if (b == null) {
    c.out.log(
      LogLevel.error,
      '$slug has no ${want == null ? 'beta' : '"$want"'} branch '
      '(branches: ${all.map((b) => b.name).join(', ')}).',
    );
  }
  return b;
}

/// The release of [e] tagged [tag]. Null after printing why when there is
/// none or the releases can't be fetched.
Future<ModVersion?> _version(
  Ctx c,
  CatalogEntry e,
  ModTarget t,
  String tag,
) async {
  final List<ModVersion> all;
  try {
    all = await ModOps.versions(e, t);
  } on Exception catch (x) {
    c.out.log(LogLevel.error, "${e.slug}: couldn't fetch its releases: $x");
    return null;
  }
  final v = all.where((v) => v.tag == tag).firstOrNull;
  if (v == null) c.out.log(LogLevel.error, '${e.slug} has no release $tag.');
  return v;
}

/// `cmm install --mod <slug>... [--beta|--branch <name>]` (`cmm mi`). The
/// branch, or the GUI's release [version] (a tag), applies to the mods asked
/// for, not to their dependencies.
Future<int> modinstall(
  Ctx c,
  List<String> slugs, {
  bool beta = false,
  String? branch,
  String? version,
}) async {
  final f = await _readyGame(c);
  if (f == null) return 1;
  final op = PendingOp(
    'install',
    slugs,
    beta: beta,
    branch: branch,
    version: version,
  );
  if (queueIfRunning(c, f.gamePath, op)) return 0;
  final cat = await c.catalog();
  for (final w in cat.warnings) {
    c.out.line(w);
  }
  final record = AmmRecord.load(f.gamePath);
  final plan = ModOps.plan(cat, slugs, record);
  if (plan.missing.isNotEmpty) {
    c.out.line(
      'Unknown mod(s): ${plan.missing.join(', ')}. Try `cmm search`.',
    );
    return 1;
  }
  final asked = {for (final s in slugs) s.toLowerCase()};
  final branches = <String, ModlistBranch>{};
  if (beta || branch != null) {
    for (final e in plan.order) {
      if (!asked.contains(e.slug)) continue;
      final b = await _branch(c, e.slug, branch);
      if (b == null) return 1;
      branches[e.slug] = b;
    }
  }
  final target = targetFor(f);
  final versions = <String, ModVersion>{};
  if (version != null) {
    for (final e in plan.order) {
      if (!asked.contains(e.slug)) continue;
      final v = await _version(c, e, target, version);
      if (v == null) return 1;
      versions[e.slug] = v;
    }
  }
  if (await Awc.active(f.gamePath)) {
    for (final e in plan.order) {
      final v = versions[e.slug]?.version ?? branches[e.slug]?.version ?? ModOps.versionFor(e, target);
      if (!Awc.entry(e, v)) {
        c.out.log(LogLevel.error, 'AWC does not list ${e.name} ${v ?? "unknown"} as supported.');
        return 1;
      }
    }
  }
  String label(CatalogEntry e) => !asked.contains(e.slug)
      ? '${e.slug} (dependency)'
      : branches[e.slug] != null
      ? '${e.slug} (${branches[e.slug]!.name})'
      : versions[e.slug] != null
      ? '${e.slug} ${versions[e.slug]!.version}'
      : e.slug;
  c.out.line('Installing: ${plan.order.map(label).join(', ')}');
  // The copy of an asked mod that is there: swapped, so its settings stay and
  // no second copy does.
  final there = _there(cat, record, f.gamePath);
  var failed = false;
  for (final e in plan.order) {
    final branch = branches[e.slug], version = versions[e.slug];
    final old = asked.contains(e.slug) ? there(e) : null;
    final ok = await _step(
      c,
      e.slug,
      (p) => old == null
          ? ModOps.install(
              e,
              target,
              onProgress: p,
              branch: branch,
              version: version,
            )
          : ModOps.upgrade(
              Upgrade(
                entry: e,
                from: old.version,
                to: version?.version ?? branch?.version ?? e.version ?? '?',
                oldPaths: old.paths,
                branch: branch,
                version: version,
              ),
              target,
              onProgress: p,
            ),
      (r) {
        // Another version changes nothing about where its updates come from.
        record.mods[e.slug] = version == null ? r : r.withBranch(old?.branch);
        record.save(f.gamePath);
      },
    );
    failed |= !ok;
  }
  return failed ? 1 : 0;
}

/// What is installed of a catalog entry: its record, or one made for the copies
/// put in by hand; null when there is none.
RecordEntry? Function(CatalogEntry) _there(
  Catalog cat,
  AmmRecord record,
  String gamePath,
) {
  final items = ModOps.installedItems(
    cat,
    record,
    ModStore.scanInstalled(),
    gamePath,
  );
  return (e) {
    if (record.mods[e.slug] case final r?) return r;
    final copies = [
      for (final i in items)
        if (i.slug == e.slug && i.file != null) i,
    ];
    if (copies.isEmpty) return null;
    return RecordEntry(
      source: e.source.label,
      version: copies.first.version,
      paths: [
        for (final i in copies)
          p.relative(i.file!.path, from: gamePath).replaceAll(r'\', '/'),
      ],
    );
  };
}

/// The GUI's "Updates from": [slug] gets its updates from modlist.org's
/// [branch] from now on (null: the catalog's version). Installs nothing.
Future<int> follow(Ctx c, String slug, String? branch) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  final cat = await c.catalog();
  final record = AmmRecord.load(f.gamePath);
  final e = cat.find(slug);
  final have = e == null ? null : _there(cat, record, f.gamePath)(e);
  if (have == null) {
    c.out.log(LogLevel.error, '$slug is not installed.');
    return 1;
  }
  final pick = branch == null ? null : await _branch(c, e!.slug, branch);
  if (branch != null && pick == null) return 1;
  if (await Awc.active(f.gamePath) && !Awc.entry(e!, pick?.version ?? ModOps.versionFor(e, targetFor(f)))) {
    c.out.log(LogLevel.error, 'This release is not listed for AWC.');
    return 1;
  }
  record.mods[e!.slug] = have.withBranch(branch);
  record.save(f.gamePath);
  return 0;
}

/// `cmm mr <name>... [--keep]`. A [queued] one may have been done by hand
/// since, so a mod that is gone is no error.
Future<int> remove(
  Ctx c,
  List<String> slugs, {
  bool keep = false,
  bool queued = false,
}) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  final list = slugs.join(', ');
  final question = keep
      ? 'Archive ${slugs.length} mod(s): $list? `cmm restore <name>` brings one back.'
      : 'Delete ${slugs.length} mod(s): $list?';
  if (!c.out.confirm(question, yes: c.yes)) return 1;
  final op = PendingOp('remove', slugs, keep: keep);
  if (queueIfRunning(c, f.gamePath, op)) return 0;
  final record = AmmRecord.load(f.gamePath);
  var failed = false;
  for (final s in slugs) {
    try {
      final paths = keep
          ? ModOps.turnOff(s, record, f.gamePath)
          : ModOps.remove(s, record, f.gamePath);
      // Saved each time: the next removal's undo snapshot reads it.
      record.save(f.gamePath);
      c.out.log(
        LogLevel.ok,
        '$s: ${keep ? 'archived' : 'removed'} ${paths.join(', ')}',
      );
    } on NotInstalledException catch (e) {
      if (queued) {
        c.out.line('$s: already ${keep ? 'off' : 'removed'}');
        continue;
      }
      c.out.log(LogLevel.error, e.message);
      failed = true;
    } on ModOpsException catch (e) {
      c.out.log(LogLevel.error, e.message);
      failed = true;
    }
  }
  record.save(f.gamePath);
  return failed ? 1 : 0;
}

/// How long a switch in the running game waits for Celestine to say it's done.
Duration liveSwitchWait = const Duration(seconds: 5);

/// While the game runs under Celestine, or Unity Mod Manager with
/// [UmmLink], switches [which] (a record's slug or a path in the game folder)
/// [on] or off in game, when the loader's switches.json says each id the mod
/// goes by switches live: through its off list, which it follows within a
/// second; then waits for it to say so. False, and nothing changed, when it
/// can't: the caller queues the change as before.
Future<bool> switchLive(Ctx c, GameFacts f, String which, {required bool on}) async {
  final dir = CelestineOff.dir(f.gamePath, f.loader);
  if (dir == null || !GameProcess.isRunning()) return false;
  final paths = AmmRecord.load(f.gamePath).mods[which]?.paths ?? [which];
  final ids = CelestineOff.liveIds(
    f.gamePath,
    [for (final x in paths) p.join(f.gamePath, x)],
    CelestineOff.switches(dir),
  );
  if (ids == null) return false;
  if (on) {
    CelestineOff.clear(dir, {for (final id in ids) id.toLowerCase()});
  } else {
    CelestineOff.add(dir, ids);
  }
  final end = DateTime.now().add(liveSwitchWait);
  do {
    final now = CelestineOff.switches(dir);
    if (ids.every((id) => now[id.toLowerCase()]?.on == on)) {
      c.out.log(LogLevel.ok, '$which: switched ${on ? 'on' : 'off'} in game');
      return true;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  } while (DateTime.now().isBefore(end));
  // The list says so already: the loader follows it if the game still runs, else at the next launch.
  c.out.line('$which: switched ${on ? 'on' : 'off'}; the game has not confirmed it yet');
  return true;
}

/// `cmm restore <name>`: turns an archived mod back on. [which] is the
/// archive key, or the mod's name. [queued]: as for [remove].
Future<int> restore(Ctx c, String which, {bool queued = false}) async {
  final f = await c.facts();
  if (!gameFound(c, f)) return 1;
  final w = which.toLowerCase();
  final archived = ModStore.scanArchived();
  final a =
      archived.where((a) => a.key == which).firstOrNull ??
      archived
          .where((a) => a.name.toLowerCase() == w || a.slug?.toLowerCase() == w)
          .firstOrNull;
  final awc = await Awc.active(f.gamePath);
  if (awc && a != null && !Awc.archived(a)) {
    c.out.log(LogLevel.error, 'This archived mod does not meet the AWC requirements.');
    return 1;
  }
  if (a == null) {
    if (CelestineOff.dir(f.gamePath, f.loader) case final dir?) {
      final paths = AmmRecord.load(f.gamePath).mods[which]?.paths ?? [which];
      if (awc && !paths.every((x) => Awc.folder(p.join(f.gamePath, x)))) {
        c.out.log(LogLevel.error, 'This mod does not meet the AWC requirements.');
        return 1;
      }
      final ids = CelestineOff.idsAt(f.gamePath, [for (final x in paths) p.join(f.gamePath, x)])
          .intersection(CelestineOff.read(dir));
      if (ids.isNotEmpty) {
        if (await switchLive(c, f, which, on: true)) return 0;
        // The loader rewrites the list on each switch in the game.
        if (queueIfRunning(c, f.gamePath, PendingOp('restore', [which]))) return 0;
        CelestineOff.clear(dir, ids);
        c.out.log(LogLevel.ok, '$which: turned on in ${f.loader == LoaderKind.celestine ? 'Celestine' : 'Unity Mod Manager'}');
        return 0;
      }
    }
    if (queued) {
      c.out.line('$which: already on');
      return 0;
    }
    c.out.log(LogLevel.error, 'Nothing archived as "$which".');
    return 1;
  }
  if (queueIfRunning(c, f.gamePath, PendingOp('restore', [a.key]))) return 0;
  try {
    ModOps.turnOn(a.key, AmmRecord.load(f.gamePath), f.gamePath);
  } on ModOpsException catch (e) {
    c.out.log(LogLevel.error, e.message);
    return 1;
  } on JournalException catch (e) {
    // Archived before the game folder moved: it points outside it.
    c.out.log(LogLevel.error, "Couldn't turn ${a.name} back on: ${e.message}");
    return 1;
  }
  c.out.log(LogLevel.ok, '${a.name}: restored');
  if (CelestineOff.dir(f.gamePath, f.loader) case final dir?) {
    CelestineOff.clear(dir, CelestineOff.idsAt(f.gamePath, [for (final (to, _) in a.items) to]));
  }
  // Turned off under another loader, it may have come back as a loose DLL.
  if (f.loader == LoaderKind.neoumm) foldDlls(c, f);
  return 0;
}

/// `cmm upgrade [<name>...]`; no names means everything.
Future<int> upgrade(Ctx c, List<String> slugs) async {
  final f = await _readyGame(c);
  if (f == null) return 1;
  if (queueIfRunning(c, f.gamePath, PendingOp('upgrade', slugs))) return 0;
  final cat = await c.catalog();
  for (final w in cat.warnings) {
    c.out.line(w);
  }
  final record = AmmRecord.load(f.gamePath);
  final target = targetFor(f);
  // Mods installed from a branch stay on it.
  final branches = <String, ModlistBranch>{};
  for (final MapEntry(key: slug, value: e) in record.mods.entries) {
    if (e.branch == null) continue;
    if (await _branch(c, slug, e.branch) case final b?) branches[slug] = b;
  }
  final scan = ModOps.upgrades(
    cat,
    record,
    ModStore.scanInstalled(),
    target,
    branches: branches,
  );
  final asked = {for (final s in slugs) s.toLowerCase()};
  final awc = await Awc.active(f.gamePath);
  final todo = [
    for (final u in scan.upgrades)
      if ((!awc || Awc.entry(u.entry, u.to)) && (asked.isEmpty || asked.contains(u.entry.slug))) u,
  ];
  for (final s in asked) {
    if (todo.any((u) => u.entry.slug == s)) continue;
    c.out.line(
      scan.installed.contains(s)
          ? '$s is up to date.'
          : "$s is not installed (or final can't tell where it came from).",
    );
  }
  if (todo.isEmpty && asked.isEmpty) c.out.line('All mods are up to date.');
  if (todo.isNotEmpty) {
    c.out.line(
      'Upgrading: ${[for (final u in todo) '${u.entry.slug} ${u.from ?? '?'} → ${u.to}'].join(', ')}',
    );
  }
  var failed = false;
  for (final u in todo) {
    final ok = await _step(
      c,
      u.entry.slug,
      (p) => ModOps.upgrade(u, target, onProgress: p),
      (r) {
        record.mods[u.entry.slug] = r;
        record.save(f.gamePath);
      },
    );
    failed |= !ok;
  }
  if (scan.unknown.isNotEmpty) {
    c.out.line('Skipped (unknown source): ${scan.unknown.join(', ')}');
  }
  return failed ? 1 : 0;
}
