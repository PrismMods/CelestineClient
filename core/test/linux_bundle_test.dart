import 'dart:io';

import 'package:amm_core/amm_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('amm_bundle'));
  tearDown(() => tmp.deleteSync(recursive: true));

  File f(String rel) => File('${tmp.path}/$rel')..createSync(recursive: true);

  Map<String, String> env() => {'XDG_DATA_HOME': '${tmp.path}/share'};

  String entry() => File(
    '${tmp.path}/share/applications/'
    'com.sbrothers.adofai_mod_installer.desktop',
  ).readAsStringSync();

  test('desktop entry has Name=Celestine Client and the launcher Exec', () {
    LinuxBundle.writeDesktopEntry('/opt/final app', env: env());
    final e = entry();
    expect(e, contains('Name=Celestine Client\n'));
    expect(e, contains('Comment=ADOFAI mod manager\n'));
    expect(e, contains('Exec="/opt/final app/adofai_mod_installer"\n'));
    expect(e, contains('Path=/opt/final app\n'));
    expect(e, contains('Icon=/opt/final app/icon.png\n'));
    expect(e, contains('StartupWMClass=com.sbrothers.adofai_mod_installer\n'));
    expect(e, contains('Categories=Game;Utility;\n'));
  });

  void flutterApp({bool window = true}) {
    f('lib/libapp.so');
    f('data/icudtl.dat');
    f('data/flutter_assets/AssetManifest.bin');
    f('data/flutter_assets/version.json').writeAsStringSync('{}');
    if (window) f('final-window');
  }

  test('cleanFlutterLeftovers keeps version.json and removes lib', () {
    flutterApp();
    LinuxBundle.cleanFlutterLeftovers(tmp.path);
    expect(Directory('${tmp.path}/lib').existsSync(), isFalse);
    expect(File('${tmp.path}/data/icudtl.dat').existsSync(), isFalse);
    expect(
      File('${tmp.path}/data/flutter_assets/AssetManifest.bin').existsSync(),
      isFalse,
    );
    expect(
      File('${tmp.path}/data/flutter_assets/version.json').existsSync(),
      isTrue,
    );
    expect(File('${tmp.path}/final-window').existsSync(), isTrue);
  });

  test('cleanFlutterLeftovers does nothing without final-window', () {
    flutterApp(window: false);
    LinuxBundle.cleanFlutterLeftovers(tmp.path);
    expect(File('${tmp.path}/lib/libapp.so').existsSync(), isTrue);
    expect(File('${tmp.path}/data/icudtl.dat').existsSync(), isTrue);
  });

  test('cleanFlutterLeftovers does nothing without flutter_assets', () {
    f('final-window');
    f('lib/keep.so');
    LinuxBundle.cleanFlutterLeftovers(tmp.path);
    expect(File('${tmp.path}/lib/keep.so').existsSync(), isTrue);
  });

  test('cleanFlutterLeftovers leaves a Celestine Client folder alone', () {
    // Every release tarball ships the version.json stub, but no libapp.so.
    f('final-window');
    f('data/flutter_assets/version.json').writeAsStringSync('{}');
    f('lib/keep.so');
    f('data/keep.dat');
    LinuxBundle.cleanFlutterLeftovers(tmp.path);
    expect(File('${tmp.path}/lib/keep.so').existsSync(), isTrue);
    expect(File('${tmp.path}/data/keep.dat').existsSync(), isTrue);
  });

  test('maintain only acts on an app bundle and never throws', () {
    f('final');
    LinuxBundle.maintain(tmp.path, env: env());
    expect(Directory('${tmp.path}/share').existsSync(), isFalse);
    f('adofai_mod_installer');
    f('final-window');
    LinuxBundle.maintain(tmp.path, env: env());
    expect(entry(), contains('Path=${tmp.path}\n'));
    // An unwritable data home is swallowed.
    f('blocker');
    LinuxBundle.maintain(
      tmp.path,
      env: {'XDG_DATA_HOME': '${tmp.path}/blocker'},
    );
  });

  test('hasWebKit looks in the given lib dirs', () {
    expect(LinuxBundle.hasWebKit(libDirs: ['${tmp.path}/lib']), isFalse);
    f('lib/libwebkit2gtk-4.1.so.0');
    expect(LinuxBundle.hasWebKit(libDirs: ['${tmp.path}/lib']), isTrue);
  });
}
