import 'dart:io';
import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  // Tests build the macOS layout unless they say otherwise, on a Linux runner too.
  GamePaths.linuxBuild = false;
  late Directory game;
  setUp(() {
    game = Directory.systemTemp.createTempSync('amm_store');
    GamePaths.overrideGamePath(game.path);
  });
  tearDown(() {
    GamePaths.overrideGamePath(null);
    game.deleteSync(recursive: true);
  });

  void file(String rel) => File(p.join(game.path, rel))
    ..createSync(recursive: true)
    ..writeAsStringSync('x');

  test('in-game disabled mods arrive archived and restore to the live path', () {
    file('ADanceOfFireAndIce.app/Contents/build');
    final dest = InstanceProfiles(game.path, '2')..save();
    file('Mods/Off/Info.json');
    File('${game.path}/Mods/Off/Info.json').writeAsStringSync('{"Id":"Off"}');
    file('celestine/mods-off.json');
    File('${game.path}/celestine/mods-off.json').writeAsStringSync('["Off"]');
    moveInstanceMods(game.path, dest, LoaderKind.celestine, ['Mods/Off'], []);
    expect(ModStore.scanInstalled(), isEmpty);
    dest.restore();
    expect(ModStore.scanInstalled(), isEmpty);
    final entry = ModStore.scanArchived().single;
    expect(entry.items.single.$1, '${game.path}/Mods/Off');
    ModStore.restore(entry);
    expect(ModStore.scanInstalled().single.name, 'Off');
  }, skip: Platform.isWindows);

  test('findUmmMods finds folders with Info.json only', () {
    file('Mods/A/Info.json');
    file('Mods/B/x.dll');
    file('Mods/c.dll');
    expect(ModStore.findUmmMods(GamePaths.ummModsPath), ['A']);
  });

  test('scanInstalled skips a folder that only holds other folders', () {
    file('UMMMods/temp/Old/Info.json');
    file('UMMMods/A/Info.json');
    file('UMMMods/B/b.dll');
    file('Mods/C/mod.json');
    file('Mods/Empty/readme.txt');
    expect([for (final m in ModStore.scanInstalled()) p.basename(m.path)],
        ['A', 'B', 'C']);
  });

  test("scanInstalled skips a MelonLoader mod's own files folder", () {
    file('Mods/Topaz.dll');
    file('Mods/TopazFiles/PrismLib.UI.dll');
    file('Mods/OtherFiles/x.dll'); // no Other.dll: a mod of its own
    file('UMMMods/ProfileFiles/Info.json');
    file('UMMMods/Profile.dll');
    expect([for (final m in ModStore.scanInstalled()) p.basename(m.path)],
        ['OtherFiles', 'Profile.dll', 'ProfileFiles', 'Topaz.dll']);
  });

  test('moveMods moves and reports', () {
    file('Mods/A/info.json');
    final errs = <String>[];
    final moved = ModStore.moveMods(['A', 'Missing'], GamePaths.ummModsPath,
        GamePaths.melonModsPath, onError: (n, _) => errs.add(n));
    expect(moved, ['A']);
    expect(errs, ['Missing']);
    expect(File(p.join(game.path, 'UMMMods/A/info.json')).existsSync(), isTrue);
    expect(Directory(p.join(game.path, 'Mods/A')).existsSync(), isFalse);
  });

  test('archive then restore puts the mod back', () {
    file('UMMMods/A/Info.json');
    final mod = ModStore.scanInstalled().single;
    ModStore.archive(mod);
    expect(ModStore.scanInstalled(), isEmpty);
    final a = ModStore.scanArchived().single;
    ModStore.restore(a);
    expect(ModStore.scanArchived(), isEmpty);
    expect(File(p.join(game.path, 'UMMMods/A/Info.json')).existsSync(), isTrue);
  });

  test('archive keeps an earlier archive with the same name', () {
    file('UMMMods/A/Info.json');
    ModStore.archive(ModStore.scanInstalled().single);
    file('UMMMods/A/Info.json');
    ModStore.archive(ModStore.scanInstalled().single);
    expect(ModStore.scanArchived(), hasLength(2));
  });
}
