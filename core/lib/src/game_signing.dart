import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'cam_display.dart';

/// macOS keeps the game's Input Monitoring grant (async input) against the app's designated requirement, and the
/// builds that go into the game folder are signed every which way: 7th Beat's Developer ID (2.9.8, 3.x), ad hoc
/// (1.16.0), not at all (1.8.0), CamDisplay's local certificate. After a switch the grant still shows as on, but the
/// game gets `SkyHookException: NOT_PERMITTED`. Signed here with one certificate made once per machine, every build
/// has the same requirement (`certificate leaf = H"…"`), so one grant holds across them.
///
/// The certificate is CamDisplay's: its camera patch signs the game too, and the two must never disagree. Same
/// keychain and files, whichever makes it first. It lives in a keychain of its own with a stored password, so nothing
/// prompts and the login keychain is left alone; codesign only finds an identity in a keychain on the user's search
/// list, so that keychain joins the list for the one call and the list goes back as it was.
class GameSigning {
  /// For tests: where the keychain is, and what runs a program.
  static String? dirOverride;
  static ProcessResult Function(String exe, List<String> args)? runOverride;

  static const _security = '/usr/bin/security', _codesign = '/usr/bin/codesign', _openssl = '/usr/bin/openssl';
  static const name = 'CamDisplay Local Signing';

  static String get _dir =>
      dirOverride ?? p.join(Platform.environment['HOME'] ?? '', 'Library/Application Support/CamDisplay/signing');
  static String get _keychain => p.join(_dir, 'CamDisplay.keychain-db');
  static File get _password => File(p.join(_dir, 'password'));

  /// Whether this machine has the certificate yet.
  static bool get hasIdentity =>
      File(_keychain).existsSync() && _password.existsSync() && _password.lengthSync() > 0;

  /// Signs the game [app] with this machine's certificate unless it already is. With [create] false, only once the
  /// certificate exists: a game nothing was switched in for keeps the grant it has. The game must not be running.
  /// Null when done or nothing to do, else what went wrong.
  static String? ensure(String app, {bool create = true}) {
    if (!Platform.isMacOS || !_machO(app) || (!create && !hasIdentity)) return null;
    // CamDisplay's mod patches only a game it takes for 7th Beat's, so a game signed here gets the camera from its
    // script now (same certificate). A build the script refuses (ad hoc, unsigned) is signed below without it.
    if (CamDisplay.installed) CamDisplay.patch(app);
    if (_ours(app)) return null;
    final saved = _searchList();
    if (saved.isEmpty) return 'Could not read the keychain search list.';
    try {
      _identity();
      _ok(_security, ['unlock-keychain', '-p', _password.readAsStringSync(), _keychain]);
      _ok(_security, ['list-keychains', '-d', 'user', '-s', ...saved, _keychain]);
      // An unsigned build's libraries are unsigned too, and codesign signs no app around unsigned code.
      final unsigned = '${_run(_codesign, ['-d', app]).stderr}'.contains('not signed at all');
      _ok(_codesign, [
        '--force', '--sign', _hash()!, if (unsigned) '--deep',
        // Hardened runtime and entitlements as the build had them: 3.x needs disable-library-validation for loaders,
        // CamDisplay's patch the camera.
        '--preserve-metadata=entitlements,flags', app,
      ]);
      return null;
    } catch (e) {
      return e is _Failed ? e.message : '$e';
    } finally {
      _run(_security, ['list-keychains', '-d', 'user', '-s', ...saved]);
      if (File(_keychain).existsSync()) _run(_security, ['lock-keychain', _keychain]);
    }
  }

  /// For a game macOS blocks: signs [app], and says whether that was all it needed. With the certificate made before, a
  /// Steam update or verify only replaced the signature the grant is for, so the grant holds again. False when the
  /// grant itself has to be reset: the signature was already right, or there was no certificate until now.
  static bool restore(String app) {
    if (!hasIdentity) {
      ensure(app); // the next grant is then for a signature that stays
      return false;
    }
    return !_ours(app) && ensure(app) == null && _ours(app);
  }

  /// Fake test games have a text file for a program: never sign those, nor touch a keychain for them.
  static bool _machO(String app) {
    final dir = Directory(p.join(app, 'Contents', 'MacOS'));
    if (!dir.existsSync()) return false;
    const magic = {0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe, 0xcafebabe, 0xbebafeca};
    for (final f in dir.listSync().whereType<File>()) {
      final r = f.openSync();
      try {
        final b = r.readSync(4);
        if (b.length == 4 && magic.contains(b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3])) return true;
      } finally {
        r.closeSync();
      }
    }
    return false;
  }

  /// The certificate's SHA-1, as a requirement names it; a locked keychain still shows it.
  static String? _hash() => File(_keychain).existsSync()
      ? (RegExp(r'SHA-1 hash: ([0-9A-F]{40})').firstMatch('${_run(_security, ['find-certificate', '-a', '-Z', _keychain]).stdout}')?[1])
      : null;

  /// Signed with this machine's certificate, and still sound (a loader's patched DLLs are resources: not checked).
  static bool _ours(String app) {
    final hash = _hash();
    if (hash == null) return false;
    final r = _run(_codesign, ['-d', '-r-', app]);
    return '${r.stdout}${r.stderr}'.contains('certificate leaf = H"${hash.toLowerCase()}"') &&
        _run(_codesign, ['--verify', '--ignore-resources', app]).exitCode == 0;
  }

  static List<String> _searchList() => [
        for (final m in RegExp(r'"([^"]+)"').allMatches('${_run(_security, ['list-keychains', '-d', 'user']).stdout}'))
          m[1]!,
      ];

  /// Makes the certificate, as CamDisplay's script does. /usr/bin/openssl (LibreSSL): Homebrew's OpenSSL 3 writes a
  /// PKCS#12 that `security import` cannot read.
  static void _identity() {
    if (hasIdentity) return;
    final dir = Directory(_dir);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    _run('/bin/chmod', ['700', dir.path]);
    final t = Directory.systemTemp.createTempSync('celestine-signing');
    String f(String n) => p.join(t.path, n);
    try {
      final random = Random.secure();
      final pass = [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
      File(f('cert.cnf')).writeAsStringSync('[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n'
          '[dn]\nCN=$name\n[ext]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\n'
          'extendedKeyUsage=critical,codeSigning\n');
      _ok(_openssl, ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '7300',
          '-keyout', f('key.pem'), '-out', f('cert.pem'), '-config', f('cert.cnf')]);
      _ok(_openssl, ['pkcs12', '-export', '-inkey', f('key.pem'), '-in', f('cert.pem'), '-out', f('id.p12'),
          '-passout', 'pass:$pass']);
      _ok(_security, ['create-keychain', '-p', pass, _keychain]);
      _ok(_security, ['unlock-keychain', '-p', pass, _keychain]);
      _ok(_security, ['import', f('id.p12'), '-k', _keychain, '-P', pass, '-T', _codesign]);
      _ok(_security, ['set-key-partition-list', '-S', 'apple-tool:,apple:', '-s', '-k', pass, _keychain]);
      _password.writeAsStringSync(pass);
      _run('/bin/chmod', ['600', _password.path]);
    } catch (_) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      rethrow;
    } finally {
      t.deleteSync(recursive: true);
    }
  }

  static ProcessResult _run(String exe, List<String> args) => (runOverride ?? Process.runSync)(exe, args);

  /// Runs it, or fails with what it said; never with its arguments, which can hold the keychain's password.
  static void _ok(String exe, List<String> args) {
    final r = _run(exe, args);
    if (r.exitCode != 0) throw _Failed('${p.basename(exe)} ${args.first}: ${'${r.stderr}'.trim()}');
  }
}

class _Failed implements Exception {
  final String message;
  const _Failed(this.message);
}
