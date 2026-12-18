import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  setUp(() {
    root = Directory.systemTemp.createTempSync('leftovers_test');
    GamePaths.overrideGamePath(root.path);
  });
  tearDown(() {
    GamePaths.overrideGamePath(null);
    root.deleteSync(recursive: true);
  });
  bool there(String rel) =>
      FileSystemEntity.typeSync(p.join(root.path, rel)) != FileSystemEntityType.notFound;
  void write(List<String> files) {
    for (final f in files) {
      File(p.join(root.path, f)).createSync(recursive: true);
    }
  }

  const bridge = [
    'Plugins/UMMBridge.dll',
    'Plugins/UMMBridge.LICENSE',
    'UserLibs/UnityModManager.dll',
    'UserLibs/0Harmony.dll',
    'UserLibs/Params.xml',
  ];

  test("what MelonLoader's uninstaller leaves is found and removed, undoably", () {
    write([...bridge, 'UMMMods/.DS_Store', 'UserData/Loader.cfg', 'Mods/A/Info.json']);
    final left = Leftovers.of(root.path, LoaderKind.celestine);
    expect(left.keys, [LoaderKind.melonLoader]);
    expect(
      left[LoaderKind.melonLoader],
      // Plugins/ held nothing else, so the folder goes; the mod states in
      // UserLibs/Params.xml stay.
      ['UMMMods', 'Plugins', 'UserLibs/0Harmony.dll', 'UserLibs/UnityModManager.dll'],
    );
    Leftovers.clean(root.path, left);
    expect([for (final f in ['UMMMods', 'Plugins', 'UserLibs/0Harmony.dll']) there(f)],
        everyElement(isFalse));
    expect([for (final f in ['UserLibs/Params.xml', 'UserData/Loader.cfg', 'Mods/A/Info.json']) there(f)],
        everyElement(isTrue));
    expect(Leftovers.of(root.path, LoaderKind.celestine), isEmpty);
    expect(Journal.list(root.path).single.description, 'Clean up after MelonLoader');
    Journal.revert(root.path, Journal.list(root.path).single.id);
    expect(there('Plugins/UMMBridge.dll'), isTrue);
  });

  test("the user's own plugins, libraries and mods are nobody's leftovers", () {
    write(['Plugins/Mine.dll', 'UserLibs/0Harmony.dll', 'UserLibs/Mine.dll', 'UMMMods/A/Info.json',
      'run.sh', 'libdoorstop.dylib', 'celestine/Settings/A.json', 'celestine/mods-off.json']);
    expect(Leftovers.of(root.path, LoaderKind.umm), isEmpty);
    write(['Plugins/UMMBridge.dll']);
    expect(Leftovers.of(root.path, LoaderKind.umm)[LoaderKind.melonLoader], ['Plugins/UMMBridge.dll']);
  });

  test('a whole loader beside the running one counts; the running one never does', () {
    write(['MelonLoader/net6/MelonLoader.dll', 'setup_helper.sh', 'celestine/Celestine.Core.dll',
      'celestine/Settings/A.json', 'run.sh', ...bridge]);
    expect(Leftovers.of(root.path, LoaderKind.celestine).keys, [LoaderKind.melonLoader]);
    final left = Leftovers.of(root.path, LoaderKind.melonLoader);
    expect(left, {LoaderKind.celestine: ['celestine/Celestine.Core.dll', 'run.sh']});
    expect(Leftovers.of(root.path, LoaderKind.umm).keys,
        [LoaderKind.melonLoader, LoaderKind.celestine]);
  });

  test('the plan says what will be cleaned up', () {
    write(['MelonLoader/x', 'celestine/Celestine.Core.dll']);
    expect(
      MigrationPlan.of(root.path, from: Method.celestine, to: Method.native).steps.last,
      "Clean up what's left of MelonLoader (settings stay, and you can undo it)",
    );
    // A switch away from MelonLoader also cleans what its uninstaller leaves.
    expect(MigrationPlan.of(root.path, from: Method.ml, to: Method.celestine).steps.last,
        contains('MelonLoader'));
    // The same loader again changes nothing else.
    expect(MigrationPlan.of(root.path, from: Method.celestine, to: Method.celestine).steps.join(),
        isNot(contains('Clean up')));
  });
}
