import 'dart:io';

import 'package:path/path.dart' as p;

/// The Linux app folder's housekeeping: its menu entry and the Flutter
/// leftovers an update from the 2.x GUI leaves behind.
class LinuxBundle {
  static const appId = 'com.sbrothers.adofai_mod_installer';
  static const _libWebKit = 'libwebkit2gtk-4.1.so.0';

  /// Writes the menu entry (`Path=` is how `cmm update` finds the app).
  static void writeDesktopEntry(String appDir, {Map<String, String>? env}) {
    env ??= Platform.environment;
    final data =
        env['XDG_DATA_HOME'] ?? p.join(env['HOME'] ?? '/', '.local', 'share');
    final dir = Directory(p.join(data, 'applications'))
      ..createSync(recursive: true);
    File(p.join(dir.path, '$appId.desktop')).writeAsStringSync(
      '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=Celestine Client\n'
      'Comment=ADOFAI mod manager\n'
      'Exec="${p.join(appDir, 'adofai_mod_installer')}"\n'
      'Path=$appDir\n'
      'Icon=${p.join(appDir, 'icon.png')}\n'
      'StartupWMClass=$appId\n'
      'Categories=Game;Utility;\n',
    );
  }

  /// Removes the old Flutter `lib/` and `data/` (but not the `version.json`
  /// stub old updaters read), only when Flutter's `lib/libapp.so` and
  /// `data/flutter_assets/` are there and the new `final-window` sits beside
  /// them. Every release tarball ships the stub, so it alone proves nothing.
  static void cleanFlutterLeftovers(String appDir) {
    final assets = Directory(p.join(appDir, 'data', 'flutter_assets'));
    if (!File(p.join(appDir, 'lib', 'libapp.so')).existsSync() ||
        !assets.existsSync() ||
        !File(p.join(appDir, 'final-window')).existsSync()) {
      return;
    }
    final lib = Directory(p.join(appDir, 'lib'));
    if (lib.existsSync()) lib.deleteSync(recursive: true);
    for (final e in Directory(p.join(appDir, 'data')).listSync()) {
      if (e.path != assets.path) e.deleteSync(recursive: true);
    }
    for (final e in assets.listSync()) {
      if (p.basename(e.path) != 'version.json') e.deleteSync(recursive: true);
    }
  }

  /// Housekeeping for a running backend: does nothing unless [dir] is an app
  /// bundle (launcher and window both present), and swallows every error.
  static void maintain(String dir, {Map<String, String>? env}) {
    try {
      if (!File(p.join(dir, 'adofai_mod_installer')).existsSync() ||
          !File(p.join(dir, 'final-window')).existsSync()) {
        return;
      }
      writeDesktopEntry(dir, env: env);
      cleanFlutterLeftovers(dir);
    } catch (_) {}
  }

  /// Whether WebKitGTK 4.1 is installed: in [libDirs] when given, else in
  /// the linker cache or the usual library folders.
  static bool hasWebKit({List<String>? libDirs}) {
    if (libDirs == null) {
      try {
        if ((Process.runSync('ldconfig', ['-p']).stdout as String).contains(
          _libWebKit,
        )) {
          return true;
        }
      } catch (_) {}
    }
    return (libDirs ??
            const [
              '/usr/lib',
              '/usr/lib64',
              '/usr/lib/x86_64-linux-gnu',
              '/lib/x86_64-linux-gnu',
            ])
        .any((d) => File(p.join(d, _libWebKit)).existsSync());
  }
}
