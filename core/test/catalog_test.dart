import 'dart:convert';

import 'package:cmm_core/cmm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

ModlistMod theirs(String slug, {String summary = '', List<String> deps = const []}) =>
    ModlistMod.fromJson({
      'slug': slug,
      'name': slug,
      'summary': summary,
      'dependencies': deps,
    });

void main() {
  late http.Client saved;
  setUp(() => saved = httpClient);
  tearDown(() => httpClient = saved);

  final ours = [
    const Mod(id: 'Quartz', slug: 'quartz', url: 'u'),
    const Mod(id: 'Old', slug: 'old', url: 'u', v2: false),
  ];

  test('merge leaves out the UMM compatibility plugins', () {
    final c = Catalog.merge([], const [
      ModlistMod(slug: 'ummcompat', name: 'UMMBridge'),
      ModlistMod(slug: 'ummcompatrevival', name: 'UMMCompatRevival'),
      ModlistMod(slug: 'overlayer', name: 'Overlayer'),
    ]);
    expect([for (final e in c.entries) e.slug], ['overlayer']);
  });

  test('ours wins on slug collision', () {
    final c = Catalog.merge(ours, [theirs('quartz', summary: 'S'), theirs('x')]);
    expect(c.entries.map((e) => e.slug), ['old', 'quartz', 'x']);
    final q = c.find('quartz')!;
    expect(q.source, Source.modsJson);
    expect(q.name, 'Quartz');
    expect(q.summary, 'S');
    expect(q.theirs, isNotNull);
    expect(c.find('x')!.source, Source.modlist);
  });

  test('summary prefers modlist.org, else mods.json', () {
    final c = Catalog.merge(
      [
        const Mod(id: 'A', slug: 'a', url: 'u', summary: 'ours'),
        const Mod(id: 'B', slug: 'b', url: 'u', summary: 'ours'),
        const Mod(id: 'C', slug: 'c', url: 'u', summary: 'ours'),
        const Mod(id: 'D', slug: 'd', url: 'u'),
      ],
      [theirs('a', summary: 'theirs'), theirs('b')],
    );
    expect([for (final e in c.entries) e.summary], ['theirs', 'ours', 'ours', '']);
  });

  test('description is modlist.org\'s as plain text, else TUF\'s', () {
    final md = '# Title\r\n\n\n\n**Bold** and `code`, a [link](https://x.y) ![pic](p.png)\n> quoted\n-# small\n- item';
    final e = CatalogEntry(ours: null, theirs: ModlistMod.fromJson({'slug': 'a', 'name': 'a', 'description': md}));
    expect(e.description, 'Title\n\nBold and code, a link \nquoted\nsmall\n- item');
    // HTML tags and the links around badge pictures go too, and so do the lines they leave empty.
    final html = '<div align="center">\n\n# Topaz\n\n  [![v](https://b/v.svg)](https://g/r)\n  [![d](https://b/d.svg)](https://g/d)\n\n</div>\nText';
    expect(CatalogEntry(ours: null, theirs: ModlistMod.fromJson({'slug': 't', 'name': 't', 'description': html})).description,
        'Topaz\n\nText');
    final tuf = TufMod.fromJson({'slug': 'b', 'name': 'b', 'description': 'From TUF'});
    expect(CatalogEntry(ours: null, theirs: theirs('b'), tuf: tuf).description, 'From TUF');
    expect(CatalogEntry(ours: const Mod(id: 'C', slug: 'c', url: 'u'), theirs: null).description, '');
  });

  test('find is case-insensitive', () {
    expect(Catalog.merge(ours, []).find('Quartz')?.slug, 'quartz');
  });

  test('search matches summary', () {
    final c = Catalog.merge(ours, [theirs('x', summary: 'Hello World')]);
    expect(c.search('hello world').map((e) => e.slug), ['x']);
    expect(c.search('').length, 3);
  });

  test('gameVersions prefers modlist.org, else the mods.json builds', () {
    final c = Catalog.merge(
      [
        ...ours,
        const Mod(id: 'Both', slug: 'both', url: 'u'),
        const Mod(id: 'V2', slug: 'v2', url: 'u', v3: false),
      ],
      [
        const ModlistMod(slug: 'quartz', name: 'Quartz', gameVersions: ['3.4.0']),
        const ModlistMod(slug: 'both', name: 'Both'),
        const ModlistMod(slug: 'x', name: 'X'),
      ],
    );
    expect(c.find('quartz')!.gameVersions, ['3.4.0']);
    expect(c.find('both')!.gameVersions, ['2.x', '3.x']);
    expect(c.find('old')!.gameVersions, ['3.x']);
    expect(c.find('v2')!.gameVersions, ['2.x']);
    expect(c.find('x')!.gameVersions, isEmpty);
  });

  test('visibleOn hides v2:false on v2', () {
    final c = Catalog.merge(ours, [theirs('x')]);
    expect(c.find('old')!.visibleOn(2), false);
    expect(c.find('old')!.visibleOn(3), true);
    expect(c.find('old')!.visibleOn(null), true);
    expect(c.find('x')!.visibleOn(2), true);
  });

  test('v1 picks 1.x builds; unset, 1.x follows v3', () {
    final c = Catalog.merge(const [
      Mod(id: 'Legacy', slug: 'legacy', url: 'u', v1Set: true, v2: false, v3: false),
      Mod(id: 'New', slug: 'new', url: 'u'),
      Mod(id: 'Two', slug: 'two', url: 'u', v3: false),
    ], []);
    expect([1, 2, 3].map(c.find('legacy')!.visibleOn), [true, false, false]);
    expect(c.find('legacy')!.gameVersions, ['1.x']);
    expect([1, 2, 3].map(c.find('new')!.visibleOn), [true, true, true]);
    expect(c.find('new')!.gameVersions, ['2.x', '3.x']);
    expect(c.find('two')!.visibleOn(1), false);
    expect(Mod.fromJson({'id': 'L', 'url': 'u', 'v1': true, 'v3': false}).v1, true);
  });

  final modsJson = jsonEncode({
    'mods': [
      {'id': 'Quartz', 'slug': 'quartz', 'url': 'u'}
    ]
  });

  test('Catalog.load keeps working when one source fails', () async {
    httpClient = MockClient((req) async => switch (req.url.host) {
          'modlist.org' => http.Response('x', 500),
          'api.tuforums.com' => http.Response('{"mods":[],"hasMore":false}', 200),
          _ => http.Response(modsJson, 200),
        });
    final c = await Catalog.load();
    expect(c.entries.map((e) => e.slug), ['quartz']);
    expect(c.warnings, hasLength(1));
    expect(c.warnings.single, startsWith('modlist.org unreachable: '));
  });

  Map<String, dynamic> tufJson(String slug, {String? url, String? deprecated}) => {
        'slug': slug,
        'name': slug.toUpperCase(),
        'version': '1.0',
        'description': '**Bold** first line\nmore',
        'downloadUrl': url,
        'creatorUsername': 'me',
        'downloadCount': 7,
        'deprecatedAfter': deprecated,
      };

  test('TUF adds only mods the others lack, by slug or name', () {
    final c = Catalog.merge(ours, [theirs('x')], [], [
      TufMod.fromJson(tufJson('quartz')),
      TufMod.fromJson(tufJson('jrp')..['name'] = 'X'),
      TufMod.fromJson(tufJson('gone', deprecated: '2026-01-01')),
      TufMod.fromJson(tufJson('fresh', url: 'https://g/r/f.zip')),
    ]);
    expect(c.entries.map((e) => e.slug), ['fresh', 'old', 'quartz', 'x']);
    final f = c.find('fresh')!;
    expect(f.source, Source.tuf);
    expect(f.source.label, 'TUF');
    expect(f.summary, 'Bold first line');
    expect(f.author, 'me');
    expect(f.downloads, 7);
  });

  test('TUF entries are installable only from a zip or TUF CDN link', () {
    bool ok(String? u) => TufMod.fromJson(tufJson('a', url: u)).installable;
    expect(ok('https://github.com/o/r/releases/download/v1/A.zip'), isTrue);
    expect(ok('https://api.tuforums.com/cdn/0f3a'), isTrue);
    // A GitHub release page resolves to its .zip at install time.
    expect(ok('https://github.com/o/r/releases/tag/v1'), isTrue);
    expect(ok('https://github.com/o/r/releases'), isFalse);
    expect(ok('http://x/a.zip'), isFalse);
    expect(ok(null), isFalse);
  });

  test('TUF is recorded as another source of mods the others list', () {
    final c = Catalog.merge(ours, [theirs('x', summary: 'S')], [], [
      TufMod.fromJson(tufJson('quartz')),
      TufMod.fromJson(tufJson('jrp')..['name'] = 'X'),
      TufMod.fromJson(tufJson('fresh', url: 'https://g/r/f.zip')),
    ]);
    final q = c.find('quartz')!;
    expect(q.sources, [Source.modsJson, Source.tuf]);
    expect(q.source, Source.modsJson);
    // Its own data stays mods.json's; author and downloads, which mods.json lacks, come from TUF.
    expect([q.name, q.summary, q.author, q.downloads, q.version],
        ['Quartz', '', 'me', 7, null]);
    // TUF names who made a mod as its assignees, and mods.json's GitHub count beats a site's own.
    final made = TufMod.fromJson(tufJson('t')..['assignees'] = [{'name': 'CrackThrough'}, {'name': ' '}]);
    expect(made.author, 'CrackThrough');
    final gh = Catalog.merge([const Mod(id: 'T', slug: 't', url: 'u')], [], [], [made], {'t': 900}).find('t')!;
    expect([gh.author, gh.downloads], ['CrackThrough', 900]);
    expect(q.tuf!.page, 'https://tuforums.com/mods/quartz');
    final x = c.find('x')!;
    expect(x.sources, [Source.modlist, Source.tuf]);
    expect(x.summary, 'S');
    expect(x.tuf!.page, 'https://tuforums.com/mods/jrp');
    expect(c.find('old')!.sources, [Source.modsJson]);
    expect(c.find('old')!.tuf, isNull);
    final f = c.find('fresh')!;
    expect(f.sources, [Source.tuf]);
    expect(f.version, '1.0');
  });

  test('project is the source page modlist.org or TUF gives, https only', () {
    ModlistMod ml(String slug, String? url) =>
        ModlistMod.fromJson({'slug': slug, 'name': slug, 'sourceUrl': url});
    final c = Catalog.merge(ours, [
      ml('a', 'https://github.com/o/a'),
      ml('b', null),
      ml('c', 'javascript:alert(1)'),
    ], [], [
      TufMod.fromJson(tufJson('a')..['projectUrl'] = 'https://tuf/a'),
      TufMod.fromJson(tufJson('b')..['projectUrl'] = 'https://github.com/o/b'),
      TufMod.fromJson(tufJson('d')..['projectUrl'] = 'http://insecure/d'),
    ]);
    expect(c.find('a')!.project, 'https://github.com/o/a');
    expect(c.find('b')!.project, 'https://github.com/o/b');
    expect(c.find('c')!.project, isNull);
    expect(c.find('d')!.project, isNull);
    expect(c.find('quartz')!.project, isNull);
  });

  test('TUF tags become categories when the others give none', () {
    Map<String, dynamic> tagged(String slug) => tufJson(slug)
      ..['tags'] = [
        {'id': 2, 'name': 'Quality Of Life'},
        {'id': 1, 'name': 'Gameplay'},
      ];
    final c = Catalog.merge(ours, [
      const ModlistMod(slug: 'x', name: 'X', categories: ['ui']),
      const ModlistMod(slug: 'y', name: 'Y'),
    ], [], [
      TufMod.fromJson(tagged('x')),
      TufMod.fromJson(tagged('y')),
      TufMod.fromJson(tagged('quartz')),
      TufMod.fromJson(tagged('fresh')),
    ]);
    const tags = ['quality of life', 'gameplay'];
    expect(c.find('x')!.categories, ['ui']);
    expect(c.find('y')!.categories, tags);
    expect(c.find('quartz')!.categories, tags);
    expect(c.find('fresh')!.categories, tags);
    expect(c.find('old')!.categories, isEmpty);
  });

  test('TufClient.pickZip prefers this platform, else the first zip', () {
    const several = ['A-Windows.zip', 'A-macOS.zip', 'A-linux.zip', 'notes.txt'];
    expect(TufClient.pickZip(several, 'macos', isV2: false), 'A-macOS.zip');
    expect(TufClient.pickZip(several, 'linux', isV2: false), 'A-linux.zip');
    expect(TufClient.pickZip(['A-osx.zip', 'A-win.zip'], 'macos', isV2: false), 'A-osx.zip');
    expect(TufClient.pickZip(['A-win.zip', 'A-any.zip'], 'linux', isV2: false), 'A-win.zip');
    expect(TufClient.pickZip(['README.md', 'Only.ZIP'], 'macos', isV2: false), 'Only.ZIP');
    expect(TufClient.pickZip(['A.dll'], 'macos', isV2: false), isNull);
  });

  test("TufClient.pickZip prefers the installed major version, then this platform", () {
    String? pick(List<String> names, {required bool isV2}) =>
        TufClient.pickZip(names, 'macos', isV2: isV2);
    const each = ['A_v2-win.zip', 'A_v2-mac.zip', 'A_V3-win.zip', 'A_V3-mac.zip'];
    expect(pick(each, isV2: true), 'A_v2-mac.zip');
    expect(pick(each, isV2: false), 'A_V3-mac.zip');
    // The mod's own version isn't the game's.
    expect(pick(['A-win.zip', 'A-v3.1.zip', 'A-v30.zip', 'A-mac.zip'], isV2: false), 'A-mac.zip');
  });

  test('TufMod.releasePage reads a GitHub release page link', () {
    expect(TufMod.releasePage('https://github.com/o/r/releases/tag/v1.0'),
        (owner: 'o', repo: 'r', tag: 'v1.0'));
    expect(TufMod.releasePage('https://github.com/o/r/releases/tag/v1.1.1%3E'),
        (owner: 'o', repo: 'r', tag: 'v1.1.1>'));
    expect(TufMod.releasePage('https://github.com/o/r/releases/tag/v1/'),
        (owner: 'o', repo: 'r', tag: 'v1'));
    expect(TufMod.releasePage('https://github.com/o/r/releases/tag/'), isNull);
    expect(TufMod.releasePage('https://github.com/o/r/releases'), isNull);
    expect(TufMod.releasePage('http://github.com/o/r/releases/tag/v1'), isNull);
    expect(TufMod.releasePage('https://example.com/o/r/releases/tag/v1'), isNull);
    expect(TufMod.releasePage(null), isNull);
  });

  test('TufClient.platformUrl reads latestVersion.platformDownloadUrls', () async {
    final details = {
      'both': {
        'platformDownloadUrls': {
          'windows': 'https://cdn/w.zip',
          'macos': ' https://cdn/m.zip ',
        },
      },
      'none': {'platformDownloadUrls': null},
      'blank': {
        'platformDownloadUrls': {'macos': '  '},
      },
    };
    httpClient = MockClient((req) async {
      expect(req.url.host, 'api.tuforums.com');
      final slug = req.url.pathSegments.last;
      return http.Response(
          jsonEncode({
            'mod': {'slug': slug, 'latestVersion': details[slug]},
          }),
          200);
    });
    expect(await TufClient.platformUrl('both', 'macos'), 'https://cdn/m.zip');
    expect(await TufClient.platformUrl('both', 'linux'), isNull);
    expect(await TufClient.platformUrl('none', 'macos'), isNull);
    expect(await TufClient.platformUrl('blank', 'macos'), isNull);
  });

  test('TufClient.fetchAll pages until hasMore is false', () async {
    final offsets = <String>[];
    httpClient = MockClient((req) async {
      final o = req.url.queryParameters['offset']!;
      offsets.add(o);
      return http.Response(
          jsonEncode({
            'mods': [tufJson('m$o'), tufJson('Bad Slug')],
            'hasMore': o == '0',
          }),
          200);
    });
    final mods = await TufClient.fetchAll();
    expect(offsets, ['0', '100']);
    expect(mods.map((m) => m.slug), ['m0', 'm100']);
  });

  test('Catalog.load throws when both fail', () async {
    httpClient = MockClient((req) async => http.Response('x', 500));
    expect(Catalog.load(), throwsA(isA<ModRegistryException>()));
  });

  test('card fields come from modlist.org and are absent for mods.json-only', () {
    final c = Catalog.merge(
      [const Mod(id: 'Ours', slug: 'ours', url: 'u')],
      [const ModlistMod(slug: 'q', name: 'Q', author: 'a', downloads: 5, categories: ['ui'])],
    );
    expect(c.find('q')!.author, 'a');
    expect(c.find('q')!.downloads, 5);
    expect(c.find('q')!.categories, ['ui']);
    expect(c.find('ours')!.author, isNull);
    expect(c.find('ours')!.downloads, isNull);
    expect(c.find('ours')!.categories, isEmpty);
  });
}
