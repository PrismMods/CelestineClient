import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  late http.Client saved;
  setUp(() => saved = httpClient);
  tearDown(() => httpClient = saved);

  test('isNewerVersion compares numerically and ignores v and suffixes', () {
    expect(isNewerVersion('v2.0.2', '2.0.1'), isTrue);
    expect(isNewerVersion('2.0.10', '2.0.9'), isTrue);
    expect(isNewerVersion('v2.1', '2.0.9'), isTrue);
    expect(isNewerVersion('v2.0.1', '2.0.1'), isFalse);
    expect(isNewerVersion('2.0.0', '2.0.1'), isFalse);
    expect(isNewerVersion('v2.0.1-beta', '2.0.1'), isFalse);
  });

  group('GithubRelease.latest', () {
    tearDown(() => GithubRelease.proxy = releasesProxy);

    test("is the proxy's newest release that is no prerelease", () async {
      final asked = <String>[];
      GithubRelease.proxy = 'https://w.test/releases';
      httpClient = MockClient((req) async {
        asked.add(req.url.toString());
        return http.Response('[{"tag_name":"v3","prerelease":true},{"tag_name":"v2"},{"tag_name":"v1"}]', 200);
      });
      expect((await GithubRelease.latest('o/r')).tag, 'v2');
      expect(asked, ['https://w.test/releases/o/r']);
    });

    test("asks GitHub's API when the proxy fails or lists only prereleases", () async {
      for (final proxied in [http.Response('', 502), http.Response('[{"tag_name":"v3","prerelease":true}]', 200)]) {
        final asked = <String>[];
        GithubRelease.proxy = 'https://w.test/releases';
        httpClient = MockClient((req) async {
          asked.add(req.url.host);
          return req.url.host == 'w.test' ? proxied : http.Response('{"tag_name":"v2","assets":[]}', 200);
        });
        expect((await GithubRelease.latest('o/r')).tag, 'v2');
        expect(asked, ['w.test', 'api.github.com']);
      }
    });
  });

  group('GithubRelease.all', () {
    const list = '[{"tag_name":"v1","assets":[]},{"tag_name":"v0","draft":true}]';
    tearDown(() => GithubRelease.proxy = releasesProxy);

    test('asks the Celestine proxy first', () async {
      final asked = <Uri>[];
      GithubRelease.proxy = 'https://w.test/releases';
      httpClient = MockClient((req) async {
        asked.add(req.url);
        return http.Response(list, 200);
      });
      expect((await GithubRelease.all('o/r')).map((r) => r.tag), ['v1']);
      expect(asked.single.toString(), 'https://w.test/releases/o/r');
    });

    test("falls back to GitHub's API when the proxy fails", () async {
      final asked = <String>[];
      GithubRelease.proxy = 'https://w.test/releases';
      httpClient = MockClient((req) async {
        asked.add(req.url.host);
        return req.url.host == 'w.test' ? http.Response('', 502) : http.Response(list, 200);
      });
      expect((await GithubRelease.all('o/r')).map((r) => r.tag), ['v1']);
      expect(asked, ['w.test', 'api.github.com']);
    });

    test('goes straight to GitHub without a proxy', () async {
      final asked = <String>[];
      GithubRelease.proxy = '';
      httpClient = MockClient((req) async {
        asked.add(req.url.host);
        return http.Response(list, 200);
      });
      await GithubRelease.all('o/r');
      expect(asked, ['api.github.com']);
    });
  });

  test('appVersion is a plain major.minor.patch.small', () {
    expect(appVersion, matches(RegExp(r'^\d+\.\d+\.\d+\.\d+$')));
    // Four parts against three: a release after 3.0.0 still reads as newer, and 3.0.0.0 is no update to 3.0.0.
    expect(isNewerVersion('v3.0.0.1', '3.0.0'), isTrue);
    expect(isNewerVersion('v3.0.0.0', '3.0.0'), isFalse);
  });

  test('GithubRelease.latest reads the tag and assets', () async {
    httpClient = MockClient((req) async {
      expect(
        req.url.toString(),
        'https://api.github.com/repos/PrismMods/CelestineClient/releases/latest',
      );
      return http.Response(
        jsonEncode({
          'tag_name': 'v9.9.9',
          'assets': [
            {
              'name': 'amm-linux-x64',
              'browser_download_url': 'https://d/a',
              'digest': 'sha256:ABC123',
            },
            {'name': 'Gui-macos.zip', 'browser_download_url': 'https://d/g'},
          ],
        }),
        200,
      );
    });
    final r = await GithubRelease.latest();
    expect(r.tag, 'v9.9.9');
    expect(r.assets, {'amm-linux-x64': 'https://d/a', 'Gui-macos.zip': 'https://d/g'});
    expect(r.digests, {'https://d/a': 'abc123'});
  });

  test('GithubRelease.tagged asks for the release with that tag', () async {
    httpClient = MockClient((req) async {
      expect(req.url.toString(),
          'https://api.github.com/repos/o/r/releases/tags/v1.1.1%3E');
      expect(req.headers['Accept'], 'application/vnd.github+json');
      return http.Response(
        jsonEncode({
          'tag_name': 'v1.1.1>',
          'assets': [
            {'name': 'A.zip', 'browser_download_url': 'https://d/a.zip'},
          ],
        }),
        200,
      );
    });
    final r = await GithubRelease.tagged('o', 'r', 'v1.1.1>');
    expect(r.assets, {'A.zip': 'https://d/a.zip'});
  });

  // This Mac's own download: the other kind of Mac's never.
  final mac = GamePaths.isAppleSilicon() ? 'arm' : 'intel';

  test('guiAsset picks this platform\'s GUI download', () {
    const r = GithubRelease('v1', {
      'amm-linux-x64': 'cli',
      'Gui-macos-apple-silicon.zip': 'arm',
      'Gui-macos-intel.zip': 'intel',
      'Gui-linux.tar.gz': 'linux',
    });
    expect(
      r.guiAsset,
      Platform.isMacOS ? mac : (Abi.current() == Abi.linuxX64 ? 'linux' : null),
    );
    // A release from before the split has one app for both: never handed to a Mac that may not run it.
    expect(const GithubRelease('v1', {'Gui-macos.zip': 'both', 'Gui-linux.tar.gz': 'linux'}).guiAsset,
        Platform.isMacOS ? isNull : (Abi.current() == Abi.linuxX64 ? 'linux' : null));
    expect(const GithubRelease('v1', {'amm-linux-x64': 'cli'}).guiAsset, isNull);
  }, testOn: 'mac-os || linux');

  test('guiAsset ignores case in the file name', () {
    const r = GithubRelease('v1', {
      'Installer-macOS-Apple-Silicon.zip': 'arm',
      'Installer-macOS-Intel.zip': 'intel',
      'Installer-Linux.tar.gz': 'linux',
    });
    expect(
      r.guiAsset,
      Platform.isMacOS ? mac : (Abi.current() == Abi.linuxX64 ? 'linux' : null),
    );
  }, testOn: 'mac-os || linux');

  test('GithubRelease.latest throws on an HTTP error', () async {
    httpClient = MockClient((_) async => http.Response('nope', 403));
    expect(GithubRelease.latest(), throwsA(anything));
  });
}
