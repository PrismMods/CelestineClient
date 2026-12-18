import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:test/test.dart';

GameFacts facts({
  String os = 'macos',
  bool found = true,
  int? major = 3,
  bool appleSilicon = true,
  bool hasArm64Slice = true,
  LoaderKind loader = LoaderKind.none,
  String gamePath = '/game',
}) => GameFacts(
  os: os,
  found: found,
  gamePath: gamePath,
  version: major == null ? null : '$major.0.0',
  major: major,
  appleSilicon: appleSilicon,
  hasArm64Slice: hasArm64Slice,
  loader: loader,
);

void main() {
  test('macOS 2.9.8 allows an explicit Celestine trial and keeps UMM by default', () {
    const f = GameFacts(os: 'macos', found: true, gamePath: '/game', version: '2.9.8',
        major: 2, appleSilicon: true, hasArm64Slice: true, loader: LoaderKind.none);
    expect((resolveInstall(f, requested: Method.celestine, fallback: Method.ml) as Proceed).method, Method.celestine);
    expect((resolveInstall(f, fallback: Method.celestine) as Proceed).method, Method.rosetta);
    expect(resolveInstall(facts(major: 1), requested: Method.celestine, fallback: Method.ml), isA<Refuse>());
  });

  test('only explicit Celestine installs can use the macOS 1.8.0 and 1.16.0 trials', () {
    // 1.8.0 is x86_64 only.
    for (final (version, arm64) in [('1.8.0', false), ('1.16.0', true)]) {
      final f = GameFacts(os: 'macos', found: true, gamePath: '/game', version: version,
          major: 1, appleSilicon: true, hasArm64Slice: arm64, loader: LoaderKind.none);
      expect(resolveInstall(f, requested: Method.celestine, fallback: Method.ml), isA<Proceed>(), reason: version);
      expect(resolveInstall(f, fallback: Method.celestine), isA<Refuse>(), reason: version);
    }
    const other = GameFacts(os: 'macos', found: true, gamePath: '/game', version: '1.12.0',
        major: 1, appleSilicon: true, hasArm64Slice: false, loader: LoaderKind.none);
    expect(resolveInstall(other, requested: Method.celestine, fallback: Method.ml), isA<Refuse>());
  });

  test('linux refuses native', () {
    final d = resolveInstall(
      facts(os: 'linux'),
      requested: Method.native,
      fallback: Method.ml,
    );
    expect(d, isA<Refuse>());
    expect((d as Refuse).message, allOf(contains('--ml'), contains('--umm')));
  });

  test('linux offers UMM by the classic patch, asking first', () {
    final d = resolveInstall(facts(os: 'linux'),
        requested: Method.rosetta, fallback: Method.ml) as Proceed;
    expect(d.method, Method.rosetta);
    expect(d.confirm, allOf(contains('mono'), isNot(contains('Rosetta'))));
  });

  test('linux uses ml', () {
    final d = resolveInstall(facts(os: 'linux'), fallback: Method.ml);
    expect((d as Proceed).method, Method.ml);
  });

  test('other os refuses', () {
    final d = resolveInstall(facts(os: 'windows'), fallback: Method.ml);
    expect((d as Refuse).message, 'final supports macOS and Linux only.');
  });

  test('v2 forces rosetta over default', () {
    final d = resolveInstall(facts(major: 2), fallback: Method.ml) as Proceed;
    expect(d.method, Method.rosetta);
    expect(d.confirm, isNull);
  });

  test('v2 refuses explicit ml', () {
    final d = resolveInstall(
      facts(major: 2),
      requested: Method.ml,
      fallback: Method.ml,
    );
    expect((d as Refuse).message, contains('untested on game v2'));
  });

  test('intel refuses native on v3', () {
    final d = resolveInstall(
      facts(appleSilicon: false),
      requested: Method.native,
      fallback: Method.ml,
    );
    expect((d as Refuse).message, contains('Apple Silicon'));
  });

  test('stripped slice refuses ml', () {
    final d = resolveInstall(facts(hasArm64Slice: false), fallback: Method.ml);
    expect((d as Refuse).message, contains('steam://validate/977950'));
  });

  test('rosetta on v3 asks to confirm', () {
    final d =
        resolveInstall(facts(), requested: Method.rosetta, fallback: Method.ml)
            as Proceed;
    expect(d.method, Method.rosetta);
    expect(d.confirm, contains('untested on game v3'));
  });

  test('rosetta on an Intel Mac is the plain patch, not Rosetta', () {
    final d = resolveInstall(facts(appleSilicon: false),
        requested: Method.rosetta, fallback: Method.ml) as Proceed;
    expect(d.method, Method.rosetta);
    expect(d.confirm, isNot(contains('Rosetta')));
  });

  test('resolveInstall treats unknown version as v3', () {
    final d = resolveInstall(facts(major: null), fallback: Method.ml);
    expect((d as Proceed).method, Method.ml);
    expect(d.confirm, isNull);
  });

  test('inferMethod', () {
    Method m(LoaderKind l, bool v2, bool as, bool slice) => inferMethod(
      loader: l,
      isV2: v2,
      appleSilicon: as,
      hasArm64Slice: slice,
    );
    expect(m(LoaderKind.umm, true, true, true), Method.rosetta);
    expect(m(LoaderKind.umm, false, true, true), Method.native);
    expect(m(LoaderKind.umm, false, true, false), Method.rosetta);
    expect(m(LoaderKind.umm, false, false, true), Method.rosetta);
    expect(m(LoaderKind.melonLoader, false, true, true), Method.ml);
  });

  group('pickLoader', () {
    LoaderKind pick({bool c = false, bool m = false, bool u = false, LoaderKind? launch}) =>
        pickLoader(celestine: c, melon: m, umm: u, launch: launch);
    test('the launch option decides between Celestine and MelonLoader', () {
      expect(pick(c: true, m: true, launch: LoaderKind.celestine), LoaderKind.celestine);
      expect(pick(c: true, m: true, launch: LoaderKind.melonLoader), LoaderKind.melonLoader);
    });
    test('Celestine left beside another loader is not the one that runs', () {
      expect(pick(c: true, m: true), LoaderKind.melonLoader);
      expect(pick(c: true, u: true), LoaderKind.umm);
    });
    test('its files alone are enough, a launch option alone is not', () {
      expect(pick(c: true), LoaderKind.celestine);
      expect(pick(launch: LoaderKind.celestine), LoaderKind.none);
    });
  });

  test('Celestine runs on macOS and Linux, not on game v2', () {
    Decision d({String os = 'macos', int major = 3, bool slice = true}) => resolveInstall(
        facts(os: os, major: major, hasArm64Slice: slice),
        requested: Method.celestine, fallback: Method.ml);
    expect((d() as Proceed).method, Method.celestine);
    expect((d(os: 'linux') as Proceed).method, Method.celestine);
    expect(d(major: 2), isA<Refuse>());
    expect((d(slice: false) as Refuse).message, contains('arm64'));
  });

  test('missingLoaderFiles lists what Celestine cannot start without', () {
    final dir = Directory.systemTemp.createTempSync('amm_game_state');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/celestine/Celestine.Core.dll').createSync(recursive: true);
    expect(missingLoaderFiles(facts(loader: LoaderKind.celestine, gamePath: dir.path)),
        ['celestine/0Harmony.dll', 'run.sh', 'libdoorstop.dylib']);
  });

  Method installed(Method? recorded, LoaderKind loader, {bool v2 = false}) =>
      installedMethod(
        recorded: recorded,
        loader: loader,
        isV2: v2,
        appleSilicon: true,
        hasArm64Slice: true,
      );

  test('installedMethod: record says native but MelonLoader is there', () {
    expect(installed(Method.native, LoaderKind.melonLoader), Method.ml);
  });

  test('installedMethod: record says ml but UMM is there', () {
    expect(installed(Method.ml, LoaderKind.umm), Method.native);
    expect(installed(Method.ml, LoaderKind.umm, v2: true), Method.rosetta);
  });

  test('installedMethod: a consistent record wins', () {
    expect(installed(Method.rosetta, LoaderKind.umm), Method.rosetta);
    expect(installed(Method.ml, LoaderKind.melonLoader), Method.ml);
    expect(installed(null, LoaderKind.umm), Method.native);
    expect(installed(null, LoaderKind.celestine), Method.celestine);
    expect(installed(Method.ml, LoaderKind.celestine), Method.celestine);
    expect(installed(Method.celestine, LoaderKind.umm), Method.native);
  });

  test('missingLoaderFiles lists absent ml files', () {
    final dir = Directory.systemTemp.createTempSync('amm_game_state');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory('${dir.path}/MelonLoader').createSync();
    final missing = missingLoaderFiles(
      facts(loader: LoaderKind.melonLoader, gamePath: dir.path),
    );
    expect(missing, contains('setup_helper.sh'));
    expect(missing, isNot(contains('MelonLoader')));
    expect(missingLoaderFiles(facts(gamePath: dir.path)), isEmpty);
  });
}
