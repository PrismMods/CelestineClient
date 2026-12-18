import 'mod_registry.dart';
import 'modlist.dart';
import 'tuf.dart';

enum Source {
  modsJson('mods.json'),
  modlist('modlist.org'),
  tuf('TUF');

  final String label;
  const Source(this.label);
}

/// One installable mod, from mods.json and/or modlist.org, or else TUF.
class CatalogEntry {
  final String slug;
  final String name;
  final String summary;

  /// Where its data and download come from: the first of [sources].
  final Source source;
  final Mod? ours;
  final ModlistMod? theirs;

  /// TUF's listing of it. Its data is the entry's only when [tufOnly].
  final TufMod? tuf;

  /// Downloads of every release file of its GitHub repo, when it has one; the sites count only their own.
  final int? github;

  CatalogEntry({required this.ours, required this.theirs, this.tuf, this.github})
      : slug = (ours?.slug ?? theirs?.slug ?? tuf!.slug).toLowerCase(),
        name = ours?.id ?? theirs?.name ?? tuf!.name,
        summary = (theirs?.summary ?? '').isNotEmpty
            ? theirs!.summary
            : ours?.summary ??
                (ours == null && theirs == null ? tuf?.summary : null) ??
                '',
        source = ours != null
            ? Source.modsJson
            : theirs != null
                ? Source.modlist
                : Source.tuf;

  /// TUF's listing when neither mods.json nor modlist.org lists the mod.
  TufMod? get tufOnly => ours == null && theirs == null ? tuf : null;

  /// Every catalog that lists it, [source] first.
  List<Source> get sources => [
        if (ours != null) Source.modsJson,
        if (theirs != null) Source.modlist,
        if (tuf != null) Source.tuf,
      ];

  bool get jalib => ours?.jalib ?? false;
  List<String> get dependencies => theirs?.dependencies ?? const [];
  String? get version => theirs?.version ?? ours?.version ?? tufOnly?.version;

  // Card details from modlist.org or TUF, also for a mods.json mod TUF lists.
  String? get author => theirs?.author ?? tuf?.author;
  int? get downloads => github ?? theirs?.downloads ?? tuf?.downloads;

  /// When its latest version came out, ISO 8601; null when no site says.
  String? get updated => theirs?.updated ?? tuf?.updated;

  /// modlist.org's categories, else TUF's tags.
  List<String> get categories => switch (theirs?.categories ?? const []) {
        final c when c.isNotEmpty => c,
        _ => tuf?.categories ?? const [],
      };
  String? get logo => theirs?.logo;

  /// The whole description, modlist.org's else TUF's, as plain text; '' when neither has one.
  String get description => plain(markdown);

  /// The same as its sites write it, Markdown; the page renders it as text nodes, never as HTML.
  String get markdown => [theirs?.description, tuf?.description].nonNulls
      .firstWhere((d) => d.trim().isNotEmpty, orElse: () => '');

  /// [md] without Markdown's marks or HTML tags: links as their text, no pictures (nor the links around badges), its
  /// lines and paragraphs kept. The page shows it as text, never as HTML.
  static String plain(String md) => md
      .replaceAll('\r\n', '\n')
      .replaceAllMapped(RegExp(r'<(https?://[^>\s]+)>'), (m) => m[1]!)
      .replaceAll(RegExp(r'</?[a-zA-Z][^>\n]*>'), '')
      .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'^[ \t]+$', multiLine: true), '')
      .replaceAll(RegExp(r'\*\*|__|~~|`'), '')
      .replaceAll(RegExp(r'^ {0,3}(#{1,6}|-#|>) ?', multiLine: true), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  /// The project's page, from modlist.org or TUF; only an https link.
  String? get project => [theirs?.sourceUrl, tuf?.projectUrl]
      .where((u) => Uri.tryParse(u ?? '')?.scheme == 'https')
      .firstOrNull;

  /// Game versions the mod supports: modlist.org's when it lists some, else
  /// the builds mods.json allows.
  List<String> get gameVersions {
    final t = theirs?.gameVersions ?? const [];
    final o = ours;
    if (t.isNotEmpty || o == null) return t;
    return [if (o.v1Set == true) '1.x', if (o.v2) '2.x', if (o.v3) '3.x'];
  }

  /// Whether the mod works on the game's major version (null = unknown, show it).
  bool visibleOn(int? major) {
    final o = ours;
    if (major == null || o == null) return true;
    return switch (major) { 1 => o.v1, 2 => o.v2, _ => o.v3 };
  }
}

/// mods.json merged with modlist.org; mods.json wins on a slug collision.
class Catalog {
  final List<CatalogEntry> entries;
  final List<String> warnings;

  Catalog(this.entries, [this.warnings = const []]);

  /// The MelonLoader plugins that load UMM mods (UMMBridge keeps the old
  /// `ummcompat` slug). The loader install sets one up; as a mod it would land
  /// in UMMMods/, and a second one starts UMM twice and crashes the game.
  static const compatPlugins = {'ummcompat', 'ummcompatrevival'};

  /// A [tuf] mod the other two list, matched by slug or name, is recorded on
  /// their entry; one they don't becomes its own. TUF's deprecated mods are
  /// dropped. [github] is GitHub's download count by slug.
  static Catalog merge(List<Mod> ours, List<ModlistMod> theirs,
      [List<String> warnings = const [], List<TufMod> tuf = const [], Map<String, int> github = const {}]) {
    final bySlug = {
      for (final t in theirs)
        if (!compatPlugins.contains(t.slug.toLowerCase())) t.slug.toLowerCase(): t
    };
    final entries = [
      for (final o in ours)
        CatalogEntry(ours: o, theirs: bySlug.remove(o.slug.toLowerCase())),
      for (final t in bySlug.values) CatalogEntry(ours: null, theirs: t),
    ];
    // Slug or lower-case name -> index in entries.
    final at = {
      for (final (i, e) in entries.indexed) ...{e.slug: i, e.name.toLowerCase(): i}
    };
    for (final t in tuf) {
      if (t.deprecated || compatPlugins.contains(t.slug.toLowerCase())) continue;
      final (s, n) = (t.slug.toLowerCase(), t.name.toLowerCase());
      final i = at[s] ?? at[n];
      if (i == null) {
        at[s] = at[n] = entries.length;
        entries.add(CatalogEntry(ours: null, theirs: null, tuf: t));
      } else if (entries[i].tuf == null) {
        final e = entries[i];
        entries[i] = CatalogEntry(ours: e.ours, theirs: e.theirs, tuf: t);
      }
    }
    entries.sort((a, b) => a.slug.compareTo(b.slug));
    return Catalog([
      for (final e in entries)
        if (github[e.slug] case final n?) CatalogEntry(ours: e.ours, theirs: e.theirs, tuf: e.tuf, github: n) else e
    ], warnings);
  }

  /// Fetches all three sources at once; one failing becomes a warning.
  static Future<Catalog> load() async {
    Future<(T?, String?)> attempt<T>(Future<T> f, String name) async {
      try {
        return (await f, null);
      } catch (e) {
        return (null, '$name unreachable: $e');
      }
    }

    final results = await Future.wait([
      attempt(ModRegistry.fetch(), 'mods.json'),
      attempt(ModlistClient.fetchAll(), 'modlist.org'),
      attempt(TufClient.fetchAll(), 'tuforums.com'),
    ]);
    final (mine, mineErr) = results[0] as (({List<Mod> mods, Map<String, int> downloads})?, String?);
    final (their, theirErr) = results[1] as (List<ModlistMod>?, String?);
    final (tuf, tufErr) = results[2] as (List<TufMod>?, String?);
    if (mine == null && their == null && tuf == null) {
      throw ModRegistryException('$mineErr\n$theirErr\n$tufErr');
    }
    return merge(mine?.mods ?? const [], their ?? const [],
        [?theirErr, ?mineErr, ?tufErr], tuf ?? const [], mine?.downloads ?? const {});
  }

  CatalogEntry? find(String slug) {
    final s = slug.toLowerCase();
    for (final e in entries) {
      if (e.slug == s) return e;
    }
    return null;
  }

  List<CatalogEntry> search(String query) {
    final q = query.toLowerCase();
    return [
      for (final e in entries)
        if (e.slug.contains(q) ||
            e.name.toLowerCase().contains(q) ||
            e.summary.toLowerCase().contains(q))
          e
    ];
  }
}
