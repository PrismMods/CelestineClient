import 'dart:async';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'awc.dart';
import 'catalog.dart';
import 'install/mod_downloader.dart';
import 'journal.dart';
import 'mod_registry.dart';
import 'mod_store.dart';
import 'models.dart';
import 'modlist.dart';
import 'net.dart';
import 'record.dart';
import 'release.dart';
import 'tuf.dart';

/// Where and for which game build a mod is installed.
class ModTarget {
  final String gameRoot;
  final bool isV2;
  final String? gameVersion;
  final bool melon;

  /// Runs Celestine, which loads every kind of mod, all from `Mods/`.
  final bool celestine;

  /// Runs NeoUMM, which loads UMM and MelonLoader mods, each from its own
  /// folder in `Mods/`.
  final bool neoumm;

  /// `'macos'` or `'linux'`.
  final String platform;

  const ModTarget({
    required this.gameRoot,
    required this.isV2,
    this.gameVersion,
    required this.melon,
    this.celestine = false,
    this.neoumm = false,
    required this.platform,
  });

  /// The game's major version: [isV2] for 2.x, [gameVersion] (when known) for 1.x.
  int get major => isV2 ? 2 : int.tryParse((gameVersion ?? '').split('.').first) == 1 ? 1 : 3;
}

class ModOpsException implements Exception {
  final String message;
  ModOpsException(this.message);
  @override
  String toString() => message;
}

/// [ModOps.remove] found nothing by that name.
class NotInstalledException extends ModOpsException {
  NotInstalledException(String slug) : super('No installed mod matches "$slug".');
}

/// Slugs to install in order (dependencies first) and slugs nobody knows.
class InstallPlan {
  final List<CatalogEntry> order;
  final List<String> missing;
  const InstallPlan(this.order, this.missing);
}

/// One available upgrade. [from] is null when the installed version is unknown.
class Upgrade {
  final CatalogEntry entry;
  final String? from;
  final String to;

  /// Relative to the game root; replaced once the new download succeeds.
  final List<String> oldPaths;

  /// The modlist.org branch the installed mod follows; null for the default.
  final ModlistBranch? branch;

  /// The release picked in place of the newest, which may be older than [from].
  final ModVersion? version;

  const Upgrade(
      {required this.entry,
      this.from,
      required this.to,
      required this.oldPaths,
      this.branch,
      this.version});
}

/// A release of a mod's GitHub repo that [ModOps.install] can take.
class ModVersion {
  final String tag;
  final String version;
  final String url;
  final bool beta;

  /// Its release notes, Markdown; '' when it has none.
  final String notes;

  const ModVersion(this.tag, this.version, this.url, {this.beta = false, this.notes = ''});
}

class UpgradeScan {
  final List<Upgrade> upgrades;

  /// On-disk mods with no catalog match.
  final List<String> unknown;

  /// Slugs recorded or matched on disk, whether or not they need upgrading.
  final Set<String> installed;
  const UpgradeScan(this.upgrades, this.unknown, this.installed);
}

/// One card on the GUI's Installed tab.
class InstalledItem {
  final String name;

  /// Record key or catalog match; null for a file nothing knows.
  final String? slug;
  final String? version;
  final CatalogEntry? entry;

  /// Set when no record entry owns it: remove by this path, not by slug.
  final InstalledMod? file;

  const InstalledItem(
      {required this.name, this.slug, this.version, this.entry, this.file});

  static const _prismMods = {'quartz', 'topaz', 'sapphire', 'amethyst', 'camdisplay', 'facet'};

  /// Which of PrismMods' mods this is, lower-cased; null for anyone else's.
  /// Known by name, so a copy installed by hand or offline counts, else by a
  /// repo of theirs: their authors aren't all "PrismMods". PrismLib is a
  /// library, not a mod.
  String? get prism {
    final f = file;
    final names = [
      slug,
      if (f != null && f.isDirectory) ModStore.infoField(f.path, 'Id'),
      if (f != null) p.basenameWithoutExtension(f.path),
    ].nonNulls.map((n) => n.toLowerCase());
    final known = names.where(_prismMods.contains).firstOrNull;
    if (known != null) return known;
    final theirs = [
      'https://github.com/${entry?.ours?.repo}',
      entry?.project,
    ].nonNulls.any((u) => u.toLowerCase().startsWith('https://github.com/prismmods/'));
    return theirs && slug != 'prismlib' ? slug : null;
  }
}

/// Install, remove and upgrade mods; the logic behind `amm install --mod`,
/// `amm mr` and `amm upgrade`. Callers save the [AmmRecord].
class ModOps {
  static InstallPlan plan(Catalog c, List<String> slugs, AmmRecord r) {
    final order = <CatalogEntry>[];
    final missing = <String>[];
    final seen = <String>{};
    final asked = {for (final s in slugs) s.toLowerCase()};

    void visit(String slug, {required bool requested}) {
      final s = slug.toLowerCase();
      if (!seen.add(s)) return;
      if (!requested && !asked.contains(s) && r.mods.containsKey(s)) return;
      final e = c.find(s);
      if (e == null) {
        missing.add(slug);
        return;
      }
      for (final d in e.dependencies) {
        visit(d, requested: false);
      }
      order.add(e);
    }

    for (final s in slugs) {
      visit(s, requested: true);
    }
    return InstallPlan(order, missing);
  }

  /// The loader [e] needs that [t] doesn't run (`melonloader`), or null when
  /// [install] takes it as is. Mirrors the loader refusals in [_fetch] and
  /// [_source] (without a branch).
  static String? neededLoader(CatalogEntry e, ModTarget t) {
    if (t.celestine) return null;
    if (e.jalib && t.neoumm) return null;
    if (e.jalib) return t.melon && t.platform == 'macos' ? null : 'melonloader';
    final l = e.ours == null ? e.theirs?.loaders : null;
    if (l == null || t.melon || t.neoumm || l.isEmpty || l.contains('umm')) return null;
    return 'melonloader';
  }

  /// Downloads, then places [e] in one undoable transaction. [branch] picks
  /// a modlist.org branch other than the default (see [ModlistClient.branches]).
  /// [version] is one of [versions], in place of the newest.
  static Future<RecordEntry> install(CatalogEntry e, ModTarget t,
      {void Function(double)? onProgress, ModlistBranch? branch, ModVersion? version}) async {
    final bytes = await _fetch(e, t, onProgress, branch, version);
    final awc = await Awc.active(t.gameRoot);
    return _journaled(
        t.gameRoot,
        'Install ${e.slug} ${_source(e, t, branch, version).version ?? ''}'.trim(),
        (tx) => _place(e, t, bytes, tx, awc, branch, version));
  }

  /// The releases of [e]'s GitHub repo with a file for [t], newest first;
  /// none when mods.json names no repo for it. A tag that names no version
  /// (Quartz's `latest-stable`) is left out. Throws on a network failure.
  static Future<List<ModVersion>> versions(CatalogEntry e, ModTarget t) async {
    final s = e.ours?.releaseSource(isGameV2: t.isV2, isMelonLoader: _melonBuild(e.ours!, t));
    if (s == null) return const [];
    return [
      for (final r in await GithubRelease.all(s.repo))
        if (r.tag.contains(RegExp(r'\d')))
          if (r.assets.entries
                  .where((a) => s.asset.hasMatch(a.key) && _onGithub(a.value))
                  .firstOrNull
              case final a?)
            ModVersion(r.tag, r.tag.replaceFirst(RegExp('^[vV]'), ''), a.value,
                beta: r.prerelease, notes: r.notes),
    ];
  }

  // GitHub serves release files from github.com; take nothing else.
  static bool _onGithub(String url) {
    final u = Uri.tryParse(url);
    return u != null && u.scheme == 'https' && u.host == 'github.com';
  }

  /// Runs [job] in a transaction: committed when it returns, rolled back
  /// (and rethrown) when it throws.
  static T _journaled<T>(String gameRoot, String what, T Function(Tx) job) {
    final tx = Journal.begin(gameRoot, what);
    try {
      final r = job(tx);
      tx.commit();
      return r;
    } catch (_) {
      tx.rollback();
      rethrow;
    }
  }

  /// Throws if [e] can't go on [t]; otherwise downloads it.
  static Future<List<int>> _fetch(CatalogEntry e, ModTarget t,
      void Function(double)? onProgress, [ModlistBranch? branch, ModVersion? version]) async {
    // JALib's patcher needs the fork UMMBridge's detour redirect, which the
    // installer ships (and was tested) on macOS only; Celestine and NeoUMM
    // run it anywhere.
    if (e.jalib && !t.celestine && !t.neoumm && !(t.melon && t.platform == 'macos')) {
      throw ModOpsException('${e.slug} depends on JALib, which works under Celestine or NeoUMM'
          '${t.platform == 'macos' ? ', or MelonLoader on macOS' : ''}. '
          'Switch with `cmm reinstall --celestine`.');
    }
    if (!e.visibleOn(t.major)) {
      throw ModOpsException("${e.slug} isn't available for game v${t.major}.");
    }
    final source = _source(e, t, branch, version);
    if (await Awc.active(t.gameRoot) && (!Awc.entry(e,source.version) || t.celestine || t.neoumm || t.melon)) {
      throw ModOpsException('AWC requires native UMM and a listed mod at its minimum version or newer.');
    }
    final url = source.url;
    return ModDownloader.download(
        e.tufOnly == null ? url : await _tufFile(e.tufOnly!, t),
        onProgress: onProgress);
  }

  /// The file to fetch for TUF mod [m]: its latest release's link for
  /// [t]'s platform when it has one, else the listed link, with a GitHub
  /// release page swapped for its .zip.
  static Future<String> _tufFile(TufMod m, ModTarget t) async {
    var url = m.downloadUrl!;
    try {
      final mine = await TufClient.platformUrl(m.slug, t.platform);
      if (TufMod.fetchable(mine)) url = mine!;
    } on Exception {
      // The listed link still works.
    }
    final page = TufMod.releasePage(url);
    if (page == null) return url;
    final GithubRelease r;
    try {
      r = await GithubRelease.tagged(page.owner, page.repo, page.tag);
    } on Exception catch (x) {
      throw ModOpsException(switch (x) {
        // GithubRelease's own message for these statuses.
        HttpException(message: 'HTTP 403' || 'HTTP 429') =>
          'GitHub is rate-limiting downloads; try again in a few minutes.',
        TimeoutException() => "GitHub didn't answer in time.",
        FormatException() => "Couldn't read ${m.name}'s GitHub release.",
        HttpException(:final message) =>
          "Couldn't read ${m.name}'s GitHub release: $message.",
        _ => "Couldn't read ${m.name}'s GitHub release: $x.",
      });
    }
    final zip = TufClient.pickZip(r.assets.keys, t.platform, isV2: t.isV2);
    if (zip == null) throw ModOpsException("No .zip in ${m.name}'s GitHub release");
    // GitHub serves release files from github.com; take nothing else.
    final file = Uri.tryParse(r.assets[zip]!);
    if (file == null || file.scheme != 'https' || file.host != 'github.com') {
      throw ModOpsException("${m.name}'s GitHub release links its .zip outside github.com.");
    }
    return file.toString();
  }

  /// Whether [t] gets [m]'s MelonLoader build. Celestine runs both kinds, so
  /// it gets the newer one.
  static bool _melonBuild(Mod m, ModTarget t) =>
      t.melon ||
      t.celestine &&
          m.version != null &&
          m.versionMelon != null &&
          isNewerVersion(m.versionMelon!, m.version!);

  /// The version [install] would put on [t], which may not be the one
  /// modlist.org shows; null when it isn't known, or [t] can't take [e].
  static String? versionFor(CatalogEntry e, ModTarget t) {
    try {
      return _source(e, t).version;
    } on ModOpsException {
      return null;
    }
  }

  static ({String url, String modsDir, bool melonNative, String? version}) _source(
      CatalogEntry e, ModTarget t, [ModlistBranch? branch, ModVersion? version]) {
    final umm = p.join(t.gameRoot, 'Mods');
    final melonDir = p.join(t.gameRoot, 'UMMMods');
    final ours = e.ours;
    // A branch is modlist.org's, so it overrides mods.json.
    if (ours != null && branch == null) {
      final melon = _melonBuild(ours, t);
      return (
        url: version?.url ?? ours.resolvedUrl(isGameV2: t.isV2, isMelonLoader: melon),
        modsDir: t.melon ? melonDir : umm,
        melonNative: false,
        version: version?.version ??
            ours.resolvedVersion(isGameV2: t.isV2, isMelonLoader: melon),
      );
    }
    if (version != null) {
      throw ModOpsException("${e.slug} has no GitHub releases to pick from.");
    }
    final theirs = e.theirs;
    if (theirs == null && branch != null) {
      throw ModOpsException(
          "${e.slug} isn't on modlist.org, so it has no branches to pick from.");
    }
    if (theirs == null) {
      // TUF lists UMM mods with a single download for every loader.
      final tuf = e.tuf!;
      if (!tuf.installable) {
        throw ModOpsException("${e.slug} has no direct download on TUF; get it "
            'from ${tuf.downloadUrl ?? tuf.projectUrl ?? 'tuforums.com'}.');
      }
      return (
        url: tuf.downloadUrl!,
        modsDir: t.melon ? melonDir : umm,
        melonNative: false,
        version: tuf.version,
      );
    }
    final l = theirs.loaders;
    String loader;
    String modsDir;
    var native = false;
    if (t.melon && l.contains('melonloader') ||
        (t.celestine || t.neoumm) && l.isNotEmpty && !l.contains('umm')) {
      loader = 'melonloader';
      modsDir = umm;
      native = true;
    } else if (t.melon && (l.isEmpty || l.contains('umm'))) {
      loader = 'umm';
      modsDir = melonDir;
    } else if (!t.melon && l.isNotEmpty && !l.contains('umm')) {
      throw ModOpsException(
          '${e.slug} needs MelonLoader. Switch with `cmm reinstall --ml`.');
    } else {
      loader = 'umm';
      modsDir = umm;
    }
    return (
      url: ModlistClient.downloadUri(e.slug,
              loader: loader,
              platform: t.platform,
              gameVersion: ModlistFile.labelFor(branch?.files ?? theirs.files,
                      t.gameVersion ?? (t.isV2 ? '2' : '3'),
                      loader: loader, platform: t.platform) ??
                  t.gameVersion,
              branch: branch?.id)
          .toString(),
      modsDir: modsDir,
      melonNative: native,
      version: branch == null ? theirs.version : branch.version,
    );
  }

  static RecordEntry _place(CatalogEntry e, ModTarget t, List<int> bytes, Tx tx, bool awc,
      [ModlistBranch? branch, ModVersion? version]) {
    final s = _source(e, t, branch, version);
    final placed = ModDownloader.installBytes(bytes,
        // A modlist.org name is free text; its slug is safe as a folder name.
        modId: e.ours?.id ?? e.slug,
        gameRoot: t.gameRoot,
        modsDir: s.modsDir,
        melonNative: s.melonNative,
        ownFolder: t.neoumm,
        tx: tx);
    // Check what actually arrived before committing the install transaction.
    if (awc && (placed.isEmpty || !placed.every(Awc.folder))) {
      throw ModOpsException('Downloaded mod metadata does not meet the AWC requirements.');
    }
    return RecordEntry(
      source: branch == null ? e.source.label : Source.modlist.label,
      version: s.version,
      paths: [
        for (final path in placed)
          p.relative(path, from: t.gameRoot).replaceAll(r'\', '/'),
      ],
      sha256: sha256Hex(bytes),
      branch: branch?.name,
    );
  }

  /// Removes the mod and drops its record entry; returns the relative paths
  /// removed. [keep] archives instead of deleting: a recorded mod as one
  /// archive entry called [name] (default: the slug), restorable with
  /// [restore].
  static List<String> remove(String slug, AmmRecord r, String gameRoot,
      {bool keep = false, String? name, Tx? tx}) {
    final s = slug.toLowerCase();
    // A path (Mods/X) names one unrecorded copy, so a record entry of the
    // same name is never hit by mistake.
    final byPath = slug.contains('/');
    var key = byPath ? null : r.mods.keys.where((k) => k.toLowerCase() == s).firstOrNull;
    final rel = <String>[];
    if (byPath) {
      final want = p.normalize(slug).replaceAll(r'\', '/');
      for (final m in ModStore.scanInstalled()) {
        final at = p.relative(m.path, from: gameRoot).replaceAll(r'\', '/');
        if (at == want && r.ownerOf(at) == null) rel.add(at);
      }
    } else if (key != null) {
      rel.addAll(r.mods[key]!.paths);
    } else {
      final shown = <String>[];
      for (final m in ModStore.scanInstalled()) {
        final at = p.relative(m.path, from: gameRoot).replaceAll(r'\', '/');
        final base = p.basename(m.path);
        final stem = base.toLowerCase().endsWith('.dll')
            ? base.substring(0, base.length - 4)
            : base;
        String? info(String k) =>
            m.isDirectory ? ModStore.infoField(m.path, k)?.toLowerCase() : null;
        if (stem.toLowerCase() == s || info('Id') == s) {
          rel.add(at);
        } else if (info('DisplayName') == s) {
          shown.add(at);
        }
      }
      // Load reports give a mod's display name, which two mods may share.
      if (rel.isEmpty) rel.addAll(shown);
      // A recorded mod goes as a whole, so turning it on brings its record back.
      key = rel.map(r.ownerSlug).nonNulls.firstOrNull;
      if (key != null) {
        rel
          ..clear()
          ..addAll(r.mods[key]!.paths);
      }
    }
    if (rel.isEmpty) throw NotInstalledException(slug);
    final abss = [for (final path in rel) _inside(gameRoot, path)];
    if (keep && key != null) {
      ModStore.archiveRecorded(name ?? key, key, r.mods[key]!, abss, gameRoot,
          tx: tx);
    } else if (keep) {
      for (final abs in abss) {
        ModStore.archive(InstalledMod(
            name: p.basename(abs),
            path: abs,
            isDirectory: FileSystemEntity.isDirectorySync(abs)),
            tx: tx);
      }
    } else {
      final libs = _orphanLibs(gameRoot, abss, r, key);
      // Deleting moves the files into the undo history instead.
      _journaled(gameRoot, 'Remove ${key ?? slug}',
          (tx) => [...abss, ...libs].forEach(tx.remove));
      // Whatever owned a removed path is stale now, whatever its slug.
      r.mods.removeWhere((_, e) => rel.any(e.owns));
      return [
        ...rel,
        for (final l in libs) p.relative(l, from: gameRoot).replaceAll(r'\', '/')
      ];
    }
    r.mods.removeWhere((_, e) => rel.any(e.owns));
    return rel;
  }

  /// Libraries in `UserLibs/` that only the mod at [abss] uses: its DLLs
  /// name them, and no other DLL in the game folder (mods, plugins, other
  /// libraries, the loader) nor another record entry does.
  // ponytail: finds names as bytes, not by reading .NET metadata. A missed
  // reference in the removed mod keeps the library; anywhere else, any match
  // keeps it. Upgrade to a metadata reader if libraries go missing.
  static List<String> _orphanLibs(
      String gameRoot, List<String> abss, AmmRecord r, String? key) {
    final libDir = Directory(p.join(gameRoot, 'UserLibs'));
    if (!libDir.existsSync()) return [];
    bool removing(String path) =>
        abss.any((a) => a == path || p.isWithin(a, path));
    Iterable<File> dlls(String path) => switch (FileSystemEntity.typeSync(path)) {
          FileSystemEntityType.directory => Directory(path)
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => p.extension(f.path).toLowerCase() == '.dll'),
          FileSystemEntityType.file when path.toLowerCase().endsWith('.dll') => [
              File(path)
            ],
          _ => const [],
        };
    final mine = [for (final a in abss) ...dlls(a).map((f) => f.readAsBytesSync())];
    final owned = {
      for (final e in r.mods.entries)
        if (e.key != key) ...e.value.paths.map((x) => x.toLowerCase())
    };
    // name -> path of each library the removed mod names.
    final wanted = <String, String>{
      for (final lib in dlls(libDir.path))
        if (p.dirname(lib.path) == libDir.path &&
            !_loaderLib(p.basenameWithoutExtension(lib.path)) &&
            !owned.contains('userlibs/${p.basename(lib.path)}'.toLowerCase()) &&
            mine.any((b) => _has(b, '\x00${p.basenameWithoutExtension(lib.path)}\x00')))
          p.basenameWithoutExtension(lib.path): lib.path
    };
    for (final d in const ['Mods', 'UMMMods', 'Plugins', 'UserLibs', 'MelonLoader']) {
      if (wanted.isEmpty) break;
      for (final f in dlls(p.join(gameRoot, d))) {
        if (removing(f.path)) continue;
        final b = f.readAsBytesSync();
        wanted.removeWhere((name, path) => path != f.path && _has(b, name));
      }
    }
    return wanted.values.toList()..sort();
  }

  /// What the loaders put in `UserLibs/`, never a mod's to remove.
  static bool _loaderLib(String name) {
    final n = name.toLowerCase();
    return n == 'unitymodmanager' ||
        n == 'dnlib' ||
        n.startsWith('0harmony') ||
        n.startsWith('melonloader') ||
        n.startsWith('mono.') ||
        n.startsWith('monomod');
  }

  /// Whether [hay] holds the bytes of [needle] (Latin-1).
  static bool _has(List<int> hay, String needle) {
    final n = needle.codeUnits;
    outer:
    for (var i = 0; i + n.length <= hay.length; i++) {
      if (hay[i] != n[0]) continue;
      for (var j = 1; j < n.length; j++) {
        if (hay[i + j] != n[j]) continue outer;
      }
      return true;
    }
    return false;
  }

  /// Puts archived mod [a] back; a recorded mod's entry goes back into [r].
  /// Refuses when a mod recorded in [r] now owns one of its paths, since
  /// restoring would delete that newer install.
  static void restore(ArchivedMod a, AmmRecord r, String gameRoot, {Tx? tx}) {
    for (final (origin, _) in a.items) {
      final owner =
          r.ownerSlug(p.relative(origin, from: gameRoot).replaceAll(r'\', '/'));
      if (owner != null) {
        throw ModOpsException('$owner is installed there now; remove it first.');
      }
    }
    ModStore.restore(a, tx: tx);
    if (a.slug case final s? when a.record != null) r.mods[s] = a.record!;
  }

  /// Turns a mod off: archives it, as one undoable change in the history.
  /// [slugOrName] names a recorded mod or an unrecorded one on disk. Returns
  /// the relative paths archived.
  static List<String> turnOff(String slugOrName, AmmRecord r, String gameRoot) =>
      _journaled(gameRoot, 'Turn off $slugOrName', (tx) {
        final paths = remove(slugOrName, r, gameRoot, keep: true, tx: tx);
        r.save(gameRoot);
        return paths;
      });

  /// Turns the archived mod [archiveKey] back on, as one undoable change.
  static void turnOn(String archiveKey, AmmRecord r, String gameRoot) {
    final a = ModStore.scanArchived().where((a) => a.key == archiveKey).firstOrNull;
    if (a == null) throw ModOpsException('Nothing archived as "$archiveKey".');
    _journaled(gameRoot, 'Turn on ${a.slug ?? a.name}', (tx) {
      restore(a, r, gameRoot, tx: tx);
      r.save(gameRoot);
    });
  }

  /// Absolute form of record path [rel]; refuses anything outside [gameRoot].
  static String _inside(String gameRoot, String rel) {
    final abs = p.normalize(p.join(gameRoot, rel));
    if (!p.isWithin(gameRoot, abs)) {
      throw ModOpsException('Refusing to touch $rel: outside the game folder.');
    }
    return abs;
  }

  static String _bare(String v) =>
      v.startsWith('v') || v.startsWith('V') ? v.substring(1) : v;

  // ponytail: "differs" not "newer"; catalog is the source of truth
  /// Whether [latest] is an update over [have]: a different version that
  /// isn't older (an installed beta past the catalog's release is kept).
  static bool _differs(String latest, String? have) =>
      have == null || (_bare(latest) != _bare(have) && !isNewerVersion(have, latest));

  /// The version [rec]'s own Info.json gives, when it is past the recorded one:
  /// someone copied a newer version over it. Null otherwise.
  // ponytail: compares only the numbers, so beta 1 over alpha 12 goes unseen.
  static String? _copiedOver(RecordEntry rec, String gameRoot) {
    final had = rec.version;
    if (had == null || rec.paths.length != 1) return null;
    final own = ModStore.infoField(p.join(gameRoot, rec.paths.single), 'Version');
    if (own == null) return null;
    String numbers(String v) => RegExp(r'\d+').allMatches(v).map((m) => m[0]).join('.');
    return isNewerVersion(numbers(own), numbers(had)) ? own : null;
  }

  /// The version an upgrade would install; null when [upgrade] would refuse.
  static String? _latest(CatalogEntry e, ModTarget t, [ModlistBranch? branch]) {
    // JALib updates its own mods at runtime, past the catalog's version.
    if (e.jalib || !e.visibleOn(t.major)) return null;
    return branch?.version ?? versionFor(e, t);
  }

  /// [branches] holds, by slug, the branch each recorded mod that follows
  /// one is on now (see [RecordEntry.branch]); a mod whose branch is missing
  /// from it is left alone.
  static UpgradeScan upgrades(
      Catalog c, AmmRecord r, List<InstalledMod> onDisk, ModTarget t,
      {Map<String, ModlistBranch> branches = const {}}) {
    final ups = <Upgrade>[];
    final installed = {for (final k in r.mods.keys) k.toLowerCase()};
    for (final kv in r.mods.entries) {
      final have = kv.value.version;
      final e = c.find(kv.key);
      if (have == null || e == null) continue;
      final b = kv.value.branch == null ? null : branches[kv.key];
      if (kv.value.branch != null && b == null) continue;
      final latest = _latest(e, t, b);
      if (latest != null && _differs(latest, have)) {
        // Equal, not newer: a mod's own number may run ahead of the catalog's.
        final own = _copiedOver(kv.value, t.gameRoot);
        if (own != null && _bare(own) == _bare(latest)) continue;
        ups.add(Upgrade(
            entry: e, from: have, to: latest, oldPaths: kv.value.paths, branch: b));
      }
    }

    final unknown = <String>[];
    for (final m in onDisk) {
      final rel = p.relative(m.path, from: t.gameRoot).replaceAll(r'\', '/');
      if (r.ownerOf(rel) != null) continue;
      final e = _match(c, m);
      if (e == null) {
        unknown.add(p.basename(m.path));
        continue;
      }
      installed.add(e.slug);
      final latest = _latest(e, t);
      final have = ModStore.infoField(m.path, 'Version');
      if (latest != null && _differs(latest, have)) {
        ups.add(Upgrade(entry: e, from: have, to: latest, oldPaths: [rel]));
      }
    }
    return UpgradeScan(ups, unknown, installed);
  }

  /// The catalog entry an unrecorded mod folder names in its Info.json `Id`.
  static CatalogEntry? _match(Catalog c, InstalledMod m) {
    final id = m.isDirectory ? ModStore.infoField(m.path, 'Id')?.toLowerCase() : null;
    if (id == null) return null;
    return c.entries.where((e) =>
        e.slug == id ||
        e.ours?.id.toLowerCase() == id ||
        e.theirs?.name.toLowerCase() == id).firstOrNull;
  }

  /// [onDisk] as Installed-tab items: one per recorded mod (however many
  /// paths it has), plus one per file no record entry owns. Sorted by name.
  static List<InstalledItem> installedItems(
      Catalog c, AmmRecord r, List<InstalledMod> onDisk, String gameRoot) {
    final items = <InstalledItem>[];
    final seen = <String>{};
    for (final m in onDisk) {
      final rel = p.relative(m.path, from: gameRoot).replaceAll(r'\', '/');
      final owner = r.ownerSlug(rel);
      if (owner != null) {
        if (!seen.add(owner)) continue;
        final e = c.find(owner);
        final rec = r.mods[owner]!;
        items.add(InstalledItem(
            name: e?.name ?? owner,
            slug: owner,
            version: _copiedOver(rec, gameRoot) ?? rec.version,
            entry: e));
        continue;
      }
      final e = _match(c, m);
      items.add(InstalledItem(
          name: m.name,
          slug: e?.slug,
          version: m.isDirectory ? ModStore.infoField(m.path, 'Version') : null,
          entry: e,
          file: m));
    }
    // Recorded mods with nothing in the mods folders (plugins, libraries).
    for (final MapEntry(key: slug, value: rec) in r.mods.entries) {
      if (seen.contains(slug)) continue;
      final e = c.find(slug);
      items.add(InstalledItem(name: e?.name ?? slug, slug: slug, version: rec.version, entry: e));
    }
    return items..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Downloads first, then swaps in one undoable transaction: the old paths
  /// move into the undo history, the new version is placed, and the user's
  /// files are copied back (see [_restoreUserFiles] and [_carryToUserData]).
  /// Any failure after the download rolls the transaction back.
  static Future<RecordEntry> upgrade(Upgrade u, ModTarget t,
      {void Function(double)? onProgress}) async {
    final olds = [for (final path in u.oldPaths) _inside(t.gameRoot, path)];
    final bytes = await _fetch(u.entry, t, onProgress, u.branch, u.version);
    final awc = await Awc.active(t.gameRoot);
    // A 200 that isn't a zip must not cost the user the old mod.
    try {
      if (ZipDecoder().decodeBytes(bytes).isEmpty) throw const FormatException();
    } catch (_) {
      throw ModDownloadException('The download was not a valid zip archive.');
    }
    return _journaled(
        t.gameRoot,
        u.version == null || u.from != null && isNewerVersion(u.to, u.from!)
            ? 'Upgrade ${u.entry.slug} ${u.from ?? '?'} → ${u.to}'
            : 'Install ${u.entry.slug} ${u.to}', (tx) {
      final saved = [
        for (final abs in olds)
          if (tx.remove(abs) case final backup?) (abs, backup),
      ];
      final e = _place(u.entry, t, bytes, tx, awc, u.branch, u.version);
      _restoreUserFiles(saved, t.gameRoot);
      _carryToUserData(saved, e.paths, t.gameRoot, tx);
      return e;
    });
  }

  /// Copies back what the user had in the old version: under `UserData/`
  /// every file (user data wins); elsewhere, inside folders the new version
  /// also has, the files it didn't ship, except DLLs (new code wins).
  static void _restoreUserFiles(List<(String, String)> saved, String gameRoot) {
    for (final (abs, dst) in saved) {
      final userData = p.split(p.relative(abs, from: gameRoot)).first == 'UserData';
      final List<(File, String)> files;
      if (FileSystemEntity.isDirectorySync(dst)) {
        if (!userData && !FileSystemEntity.isDirectorySync(abs)) continue;
        files = [
          for (final f in Directory(dst).listSync(recursive: true, followLinks: false))
            if (f is File) (f, p.join(abs, p.relative(f.path, from: dst))),
        ];
      } else {
        files = [if (userData) (File(dst), abs)];
      }
      for (final (f, to) in files) {
        if (!userData &&
            (p.extension(to).toLowerCase() == '.dll' ||
                FileSystemEntity.typeSync(to) != FileSystemEntityType.notFound)) {
          continue;
        }
        Directory(p.dirname(to)).createSync(recursive: true);
        f.copySync(to);
      }
    }
  }

  /// Our MelonLoader builds ship `Mods/<Id>.dll` with `Mods/<Id>Files/` and
  /// keep the user's files in `UserData/<Id>/`. When one replaces that mod's
  /// UMM folder, copies the user's files there: the build can't find them in
  /// the undo history. Does nothing when it already has settings.
  static void _carryToUserData(
      List<(String, String)> saved, List<String> placed, String gameRoot, Tx tx) {
    for (final (_, dst) in saved) {
      final id = ModStore.infoField(dst, 'Id');
      if (id == null || !placed.contains('Mods/${id}Files')) continue;
      final home = p.join(gameRoot, 'UserData', id);
      if (File(p.join(home, 'Settings.xml')).existsSync()) continue;
      final fresh = !Directory(home).existsSync();
      if (fresh) tx.track(home);
      for (final f in Directory(dst).listSync(recursive: true, followLinks: false)) {
        final rel = p.relative(f.path, from: dst);
        final to = p.join(home, rel);
        if (f is! File || !_isUsers(rel, id) || File(to).existsSync()) continue;
        if (!fresh) tx.track(to);
        Directory(p.dirname(to)).createSync(recursive: true);
        f.copySync(to);
      }
    }
  }

  /// Whether [rel], in the UMM folder of our mod [id], is the user's: not
  /// shipped, a log, or left by UMM or an updater. The same rule as
  /// `IsPlayers` in PrismLib's `bootstrap/PrismModHost.cs`.
  static bool _isUsers(String rel, String id) {
    final name = p.basename(rel).toLowerCase();
    return p.split(rel).first.toLowerCase() != 'resources' &&
        !const {'info.json', 'info.json.disabled', 'prismlib.bundle'}.contains(name) &&
        !(name.startsWith('${id.toLowerCase()}log') && name.endsWith('.txt')) &&
        !const ['.dll', '.cache', '.log', '.tmp', '.old', '.new', '.sapnew'].any(name.endsWith);
  }
}
