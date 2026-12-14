import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:path/path.dart' as p;

import '../context.dart';
import '../doctor.dart';
import '../loader_commands.dart';
import '../mod_commands.dart' show targetFor;
import '../report_command.dart';
import '../tui.dart';
import '../update_command.dart';
import 'protocol.dart';

typedef Query = Future<Object?> Function(Ctx c, Map<String, Object?> args);

/// Starts the OS's opener on a path; tests swap it.
Future<void> Function(List<String> cmd) openWith = (cmd) =>
    Process.start(cmd.first, cmd.sublist(1), mode: ProcessStartMode.detached);

/// Only a log or a plain folder: never something the opener would run (an .app is a folder too).
bool canOpen(String path) {
  if (!p.isAbsolute(path)) return false;
  final ext = p.extension(p.normalize(path)).toLowerCase();
  if (File(path).existsSync()) return ext == '.log' || ext == '.txt';
  return Directory(path).existsSync() && ext.isEmpty;
}

Future<GameFacts> _game(Ctx c) async {
  final f = await c.facts();
  if (!f.found) throw 'Game not found';
  return f;
}

/// What the first scanned of [ids] at exactly [version] means for the installed game build, or `unchecked` when
/// nobody scanned that release. Null without a Steam appmanifest or mod-compat.json: nothing to say either way.
Map<String, Object?>? _advice(
  ModCompat? c,
  InstalledBuild? build,
  Iterable<String?> ids,
  String? version, {
  required bool melon,
}) {
  if (build == null || c == null) return null;
  String? label(String? id) => c.builds.where((b) => b.id == id).map(buildLabel).firstOrNull;
  // Celestine loads both kinds, and a mod may only have one: the loader's own first, then the other.
  final variants = melon ? const ['melon', 'default'] : const ['default', 'melon'];
  final r = version == null
      ? null
      : [
          for (final v in variants)
            for (final id in ids.nonNulls) c.result(id, v, version),
        ].nonNulls.firstOrNull;
  // Nothing found to check, or a game newer than the last scan: no better than not scanned.
  if (r == null || r.checked == 0 || !c.builds.any((b) => b.id == build.buildId)) return const {'kind': 'unchecked'};
  return {
    ...switch (adviceFor(c, r, build)) {
      Fits() => {'kind': 'fits', 'build': label(r.recommended)},
      SwitchBranch(:final branch, build: final b) => {
          'kind': 'switch',
          'branch': branch,
          'build': buildLabel(b),
          'installed': label(build.buildId),
        },
      UpdateGame(build: final b) => {'kind': 'update', 'build': buildLabel(b), 'installed': label(build.buildId)},
      // Builds are oldest first; a mod for a newer game won't come back to this one.
      WaitForUpdate(build: final b) => {
          'kind': 'wait',
          'build': buildLabel(b),
          if (c.builds.indexOf(b) > c.builds.indexWhere((x) => x.id == build.buildId)) 'newer': true,
        },
      // It uses game code that none of the scanned builds has, so nothing to switch to either.
      NoAdvice() => {'kind': 'misfit'},
    },
    'checked': r.checked,
    'unchecked': r.unchecked,
  };
}

/// [_advice] for a catalog entry's [version], under the ids it was scanned as.
Map<String, Object?>? _entryAdvice(ModCompat? c, InstalledBuild? build, CatalogEntry e, String? version, {required bool melon}) =>
    _advice(c, build, [e.ours?.id, e.slug], version, melon: melon);

/// Whether [advice] says nothing against installing that release: it fits, or nobody knows.
bool _mayFit(Map<String, Object?>? advice) => const [null, 'fits', 'unchecked'].contains(advice?['kind']);

/// Tells Celestine's menu about newer releases and game builds; never fails the query.
Future<void> _writeUpdates(String gamePath, List<Upgrade> ups) async {
  try {
    final report = UpdatesFile.reportMods(gamePath);
    if (report.isEmpty) return; // no Celestine here, or it hasn't run yet
    await UpdatesFile.write(
      gamePath,
      UpdatesFile.entries(
        report: report,
        latest: UpdatesFile.latestById(gamePath, ups),
        compat: await ModCompat.load(),
        build: await AppManifest.read(gamePath),
      ),
    );
  } catch (_) {}
}

final Map<String, Query> queries = {
  // Exactly what would be sent, already redacted.
  'reportPreview': (c, a) async {
    final Report r;
    try {
      r = await collectReport(
        c,
        note: a['note'] as String? ?? '',
        discord: a['discord'] as String? ?? '',
      );
    } catch (_) {
      throw 'Could not collect the report.';
    }
    return {'meta': r.meta, 'logs': r.logs};
  },
  // GitHub being unreachable is not an error: there is just nothing newer.
  'checkUpdate': (c, _) async {
    try {
      final tag = (await GithubRelease.latest()).tag;
      // Only offer what the update job can apply: the running app, swapped
      // in a folder it can write (not translocated, not read-only), and not
      // a test build from app/macos/dev.sh, which sets FINAL_NO_AUTO_UPDATE.
      bool applies() =>
          !Platform.environment.containsKey('FINAL_NO_AUTO_UPDATE') &&
          switch (runningApp(Platform.environment['FINAL_SHELL_PID'])) {
            final app? => canSwap(app),
            null => false,
          };
      return {
        'current': appVersion,
        'latest': tag.replaceFirst(RegExp('^v'), ''),
        'newer': isNewerVersion(tag, appVersion) && applies(),
      };
    } catch (_) {
      return {'current': appVersion, 'newer': false};
    }
  },
  // The page can't follow file:// links outside its own folder.
  'openPath': (c, a) async {
    final path = a['path'] as String? ?? '';
    if (!canOpen(path)) throw 'Cannot open $path';
    await openWith(
      Platform.isMacOS
          ? ['open', path]
          : Platform.isWindows
          ? ['explorer', path]
          : ['xdg-open', path],
    );
    return null;
  },
  'state': (c, _) async {
    final f = await c.facts();
    final info = loaderInfo(f);
    return {
      'found': f.found,
      'gamePath': f.gamePath,
      'os': f.os,
      'appleSilicon': f.appleSilicon,
      'hasArm64Slice': f.hasArm64Slice,
      'version': f.version,
      'major': f.major,
      'loader': f.loader.name,
      'loaderVersion': info.version,
      'loaderCopy': info.copy?.name,
      // Whose copy each method installs.
      'copies': {for (final m in Method.values) m.name: offeredCopy(m).name},
      'method': c.config.defaultMethod.name,
      'gameRunning': GameProcess.isRunning(),
      // 'closing' or 'stuck' once Steam was told to quit; the doctor says the rest.
      'steam': SteamConfig.exiting()?.name,
      // Set when Steam is closed and the game can start without it, so Play
      // asks which: 'mods', or 'noMods' when they wouldn't load that way.
      'withoutSteam': SteamConfig.isSteamRunning()
          ? null
          : switch (GameProcess.direct(f.gamePath, f.loader)?.mods) {
              true => 'mods',
              false => 'noMods',
              null => null,
            },
      'pendingCount': f.found ? PendingQueue.load(f.gamePath).length : 0,
      // The Loader tab's Reinstall, Switch buttons and health line.
      'current': f.found && f.loader != LoaderKind.none
          ? currentMethod(f).name
          : null,
      'methods': [
        for (final m in methodChoices(f, preselect: Method.ml).methods) m.name,
      ],
      // Its files are in the game folder, whether or not it is what runs.
      'celestine': f.found && CelestineLoader.present(f.gamePath),
      'loaderSettings': f.found && f.loader == LoaderKind.celestine
          ? LoaderSettings.read(f.gamePath)
          : null,
    };
  },
  // Answers once the game is open, or closed when `open` is false. The page's
  // own timers slow down while its window is hidden.
  'waitGame': (c, args) async {
    while (GameProcess.isRunning() != args['open'] && !inputEnded.isCompleted) {
      await Future.any([
        Future<void>.delayed(const Duration(seconds: 1)),
        inputEnded.future,
      ]);
    }
    return null;
  },
  // Also while the game runs: Celestine only reads this file.
  'setLoaderSetting': (c, a) async {
    final f = await c.facts();
    if (!f.found || f.loader != LoaderKind.celestine) {
      throw 'Celestine is not installed.';
    }
    LoaderSettings.set(f.gamePath, '${a['key']}', a['value']);
    return LoaderSettings.read(f.gamePath);
  },
  // What's wrong with the installation; the page has the words for each key.
  'doctor': (c, _) async => [
    for (final x in examine(await c.facts()))
      {
        'key': x.msg.name,
        'args': x.args,
        'problem': x.problem,
        'fix': x.fix != null,
      },
  ],
  // Whether Celestine has a release for this system.
  'celestineRelease': (c, _) async {
    try {
      return await CelestineLoader.available((await c.facts()).os);
    } catch (_) {
      return false;
    }
  },
  // The version the loader can be updated to; null when it is the newest, or
  // that can't be told.
  'newerLoader': (c, _) async {
    try {
      return await loaderUpdate(await c.facts());
    } catch (_) {
      return null;
    }
  },
  // Per method the Loader tab offers, the version it would install; null
  // where that can't be told.
  'loaderVersions': (c, _) async {
    final f = await c.facts();
    final ms = methodChoices(f, preselect: Method.ml).methods;
    Future<String?>? umm; // both UMM methods download the same 3 MB
    final vs = await Future.wait([
      for (final m in ms)
        (m == Method.native || m == Method.rosetta ? umm ??= newestLoader(m, f) : newestLoader(m, f))
            .then<String?>((v) => v, onError: (_) => null),
    ]);
    return {for (final (i, m) in ms.indexed) m.name: vs[i]};
  },
  'catalog': (c, _) async {
    final f = await c.facts();
    final build = f.found ? await AppManifest.read(f.gamePath) : null;
    // Alongside the catalog, so an unreachable GitHub costs one timeout, not two in a row.
    final compat = build == null ? null : ModCompat.load();
    final cat = await c.catalog();
    final v2 = f.found ? f.isV2 : null;
    // A mod the loader can't take is listed with the loader it needs, and
    // whether switching to MelonLoader, where this machine offers it, makes
    // it installable. Without a loader there is nothing to switch from.
    final now = f.found && f.loader != LoaderKind.none ? targetFor(f) : null;
    final ml =
        now != null &&
            methodChoices(f, preselect: Method.ml).methods.contains(Method.ml)
        ? ModTarget(
            gameRoot: f.gamePath,
            isV2: f.isV2,
            gameVersion: f.version,
            melon: true,
            platform: f.os,
          )
        : null;
    String? need(CatalogEntry e, ModTarget? t) =>
        t == null ? null : ModOps.neededLoader(e, t);
    final scans = await compat;
    final melon = f.loader == LoaderKind.melonLoader;
    // What Install would put there, which may not be what modlist.org lists.
    String? version(CatalogEntry e) =>
        (now == null ? null : ModOps.versionFor(e, now)) ?? e.version;
    Map<String, Object?>? advice(CatalogEntry e) =>
        _entryAdvice(scans, build, e, version(e), melon: melon);

    return {
      'entries': [
        for (final e in cat.entries)
          {
            'slug': e.slug,
            'name': e.name,
            'author': e.author,
            'summary': e.summary,
            'description': e.description,
            'version': version(e),
            'source': e.source.label,
            'sources': [for (final s in e.sources) s.label],
            'tufPage': e.tuf?.page,
            'project': e.project,
            'downloads': e.downloads,
            'updated': e.updated,
            'categories': e.categories,
            'needs': e.dependencies,
            // modlist.org lists it, so it may have beta and branch builds.
            'modlist': e.theirs != null,
            // mods.json has its GitHub repo, so its releases can be picked.
            'releases': e.ours?.repo != null || e.ours?.repoMelon != null,
            'visible': e.visibleOn(v2),
            'needsLoader': need(e, now),
            'loaderFixable':
                need(e, now) != null && ml != null && need(e, ml) == null,
            'advice': advice(e),
          },
      ],
      'warnings': cat.warnings,
    };
  },
  'installed': (c, _) async {
    final f = await c.facts();
    if (!f.found) return {'on': [], 'off': []};
    final record = AmmRecord.load(f.gamePath);
    final disk = ModStore.scanInstalled();
    final build = await AppManifest.read(f.gamePath);
    final compat = build == null ? null : ModCompat.load();
    // Installed works offline: without a catalog, no catalog names or latest.
    Catalog? cat;
    try {
      cat = await c.catalog();
    } catch (_) {}
    // What each mod that follows a branch would be updated to; one that can't
    // be asked has no update for now.
    final branches = <String, ModlistBranch>{};
    if (cat != null) {
      await Future.wait([
        for (final MapEntry(key: slug, value: e) in record.mods.entries)
          if (e.branch case final want?)
            ModlistClient.branches(slug).then((all) {
              if (ModlistBranch.pick(all, want) case final b?) branches[slug] = b;
            }, onError: (_) {}),
      ]);
    }
    final items = ModOps.installedItems(
      cat ?? Catalog([]),
      record,
      disk,
      f.gamePath,
    );
    // By the first path each upgrade replaces, so an unrecorded copy and the
    // recorded mod of the same slug each get their own.
    // Offline, don't wait for it.
    final scans = cat == null ? null : await compat;
    final melon = f.loader == LoaderKind.melonLoader;
    // A release known not to fit the game is no update; Browse says why.
    final ups = cat == null
        ? const <Upgrade>[]
        : [
            for (final u in ModOps.upgrades(cat, record, disk, targetFor(f), branches: branches).upgrades)
              if (_mayFit(_entryAdvice(scans, build, u.entry, u.to, melon: melon))) u,
          ];
    final latest = {for (final u in ups) u.oldPaths.first: u.to};
    // Offline there's no catalog: keep Celestine's last updates.json rather than clearing its dots.
    if (cat != null) await _writeUpdates(f.gamePath, ups);
    String rel(String path) =>
        p.relative(path, from: f.gamePath).replaceAll(r'\', '/');
    final offDir = CelestineOff.dir(f.gamePath, f.loader);
    final offInGame = offDir == null ? const <String>{} : CelestineOff.read(offDir);
    // Written by the loader while the game runs.
    final switches = offDir == null
        ? const <String, ({String id, bool on, bool live})>{}
        : CelestineOff.switches(offDir);
    List<String> at(InstalledItem i) => [
      ?i.file?.path,
      for (final x in record.mods[i.slug]?.paths ?? const <String>[]) p.join(f.gamePath, x),
    ];
    return {
      'on': [
        for (final i in items)
          {
            'slug': i.slug,
            'name': i.name,
            // What Turn off and Remove send: the record's slug, else the
            // file's path, which ModOps.remove never matches to a record.
            'ref': switch (i.file) {
              null => i.slug,
              final m => rel(m.path),
            },
            'recorded': i.file == null,
            // Switched off in Celestine's menu: still in Mods/, not loaded.
            if (offInGame.isNotEmpty && CelestineOff.idsAt(f.gamePath, at(i)).any(offInGame.contains))
              'offInGame': true,
            // While the game runs, its switch flips in game at once.
            if (switches.isNotEmpty && CelestineOff.liveIds(f.gamePath, at(i), switches) != null) 'live': true,
            'version': i.version,
            'latest': ?latest[switch (i.file) {
              null => record.mods[i.slug]?.paths.firstOrNull,
              final m => rel(m.path),
            }],
            // The modlist.org branch it follows; absent for the default.
            if (i.file == null) 'branch': ?record.mods[i.slug]?.branch,
            // Its ray on Home.
            'prism': ?i.prism,
            // For the version installed, not the newest one.
            'advice': ?_advice(
              scans,
              build,
              [
                i.entry?.ours?.id,
                i.slug,
                for (final at in [
                  ?i.file?.path,
                  for (final rel in record.mods[i.slug]?.paths ?? const <String>[]) p.join(f.gamePath, rel),
                ])
                  ModStore.infoField(at, 'Id'),
              ],
              i.version,
              melon: melon,
            ),
          },
      ],
      'off': [
        for (final a in ModStore.scanArchived())
          {
            'key': a.key,
            // As for on-mods: the catalog's, else the folder's DisplayName.
            // The archive itself only knows the slug or the folder's name.
            'name':
                (a.slug == null
                    ? ModStore.infoField(a.items.first.$2, 'DisplayName')
                    : cat?.find(a.slug!)?.name) ??
                a.name,
            'slug': a.slug,
            // As for on-mods: the record's, else the folder's Info.json.
            'version':
                a.record?.version ??
                switch (a.items) {
                  [(_, final copy)] => ModStore.infoField(copy, 'Version'),
                  _ => null,
                },
          },
      ],
    };
  },
  'history': (c, _) async {
    final f = await _game(c);
    return [for (final t in Journal.list(f.gamePath)) t.toJson()];
  },
  'failed': (c, _) async {
    final r = loadReport(await _game(c));
    return {
      'problems': [
        for (final x in r.problems) {'mod': x.mod, 'message': x.message},
      ],
      'sources': r.sources,
      'umm': r.umm == null
          ? null
          : {'loaded': r.umm!.loaded, 'total': r.umm!.total},
    };
  },
  'pending': (c, _) async {
    final f = await _game(c);
    return [for (final o in PendingQueue.load(f.gamePath)) o.toJson()];
  },
  'migrationPlan': (c, args) async {
    final f = await _game(c);
    final to = Method.parse('${args['to']}');
    if (to == null) throw 'Unknown method: ${args['to']}';
    // As `state` reports it: native UMM must not read "rosetta".
    final from = f.loader == LoaderKind.none ? null : currentMethod(f);
    final plan = await planFor(f, from, to);
    return {
      'steps': plan.steps,
      'warnings': plan.warnings,
      // NeoUMM moves them itself.
      if (plan.mods.names.isNotEmpty && to != Method.ml && to != Method.neoumm)
        'moveChoice': {
          'from': plan.mods.from,
          'to': plan.mods.to,
          'names': plan.mods.names,
        },
    };
  },
  'versions': (c, args) async {
    final e = (await c.catalog()).find('${args['slug']}');
    if (e == null) return const [];
    return [
      for (final v in await ModOps.versions(e, targetFor(await c.facts())))
        {'tag': v.tag, 'version': v.version, 'beta': v.beta, 'notes': CatalogEntry.plain(v.notes)},
    ];
  },
  'branches': (c, args) async => [
    for (final b in await ModlistClient.branches('${args['slug']}'))
      {'name': b.name, 'beta': b.isBeta, 'version': b.version, 'notes': CatalogEntry.plain(b.changelog)},
  ],
};
