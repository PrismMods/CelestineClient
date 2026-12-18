import 'dart:convert';
import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  // Tests build the macOS layout unless they say otherwise, on a Linux runner too.
  GamePaths.linuxBuild = false;
  // The real index: what players get.
  final c = ModCompat.parse(File('../compat/mod-compat.json').readAsStringSync());
  Build byId(String id) => c.builds.firstWhere((b) => b.id == id);
  List<String> labels(List<Build> bs) => bs.map(gameLabel).toList();

  group('switchable', () {
    test('public releases of every major version, newest build of each, newest first, not the current one', () {
      const public = InstalledBuild(buildId: '26397875', branch: 'public');
      final choices = switchable(c, public);
      final names = labels(choices);
      expect(names, containsAllInOrder(['3.3.1 r148', '3.3.0 r147', '3.2.0 r145', '3.1.2 r143',
        '3.1.1 r142', '3.1.0 r141', '2.9.8 r136', '2.0.0 r89', '1.5.1.1 r43', '1.2 r29', '1.0']));
      expect(names.toSet(), hasLength(names.length));
      expect(names, isNot(contains('3.4.0 r150')));
      expect(choices.firstWhere((b) => gameLabel(b) == '3.3.0 r147').id, '24345264');
      expect(switchable(c, public).every((b) => b.branch == 'public'), isTrue);
    });

    test('release picker groups both 1.11.0 builds above 1.10.x without reordering the index', () {
      const public = InstalledBuild(buildId: '26397875', branch: 'public');
      final original = c.builds.toList();
      expect(labels(releaseChoices(c, public)), containsAllInOrder([
        '1.11.1 r68', '1.11.0 r67', '1.11.0 r61', '1.10.4 r64', '1.10.3 r63',
        '1.10.2 r62', '1.10.0 r60', '1.9.4 r58', '1.8.0.1 r52', '1.8.0 r51',
      ]));
      expect(c.builds, original);
    });

    test('a private branch game gets the same public list', () {
      const awc = InstalledBuild(buildId: '27252795', branch: 'awc2027');
      expect(labels(switchable(c, awc)), labels(switchable(c, const InstalledBuild(buildId: '26397875', branch: 'public'))));
      expect(switchable(c, awc).map((b) => b.id), isNot(contains('27252795')));
    });

    test('a game of a build not in the index gets the whole list', () {
      final all = labels(c.builds.where((b) => b.branch == 'public' && b.manifest != null).toList()).toSet()
        ..remove(gameLabel(byId(c.branches['public']!)));
      expect(labels(switchable(c, const InstalledBuild(buildId: '1', branch: 'public'))), unorderedEquals(all));
      expect(labels(switchable(c, null)), contains('2.9.8 r136'));
    });

    test('the installed release is left out', () {
      const older = InstalledBuild(buildId: '24345264', branch: 'public');
      expect(labels(switchable(c, older)), isNot(contains('3.3.0 r147')));
    });
  });

  group('branchBuilds', () {
    test("each public branch's current build once, public first, never Steam's own build", () {
      const awc = InstalledBuild(buildId: '27252795', branch: 'awc2027');
      final bs = branchBuilds(c, awc);
      // beta shares public's build: one instance, named after public.
      expect(bs.map((b) => b.id), ['26397875', '24397494', '23805287']);
      expect(bs.map((b) => b.branch), ['public', 'older', 'older-2.9.8']);
      expect(labels(bs), ['3.4.0 r150', '3.3.1 r148', '2.9.8 r136']);
      expect(bs.every((b) => b.manifest != null), isTrue);
    });

    test("Steam on the public branch: its build is Steam's own instance, so beta goes too", () {
      const public = InstalledBuild(buildId: '26397875', branch: 'public');
      expect(branchBuilds(c, public).map((b) => b.branch), ['older', 'older-2.9.8']);
    });

    test('a branch whose build has no manifest is left out', () {
      final noManifest = ModCompat([...c.builds.where((b) => b.id != '24397494'), const Build('24397494', '3.3.1', 148, 'public')],
          c.branches, const {});
      expect(branchBuilds(noManifest, null).map((b) => b.branch), ['public', 'older-2.9.8']);
    });
  });

  test('olderFit: newest public build the release fits, never a private one', () {
    const now = InstalledBuild(buildId: '26397875', branch: 'public');
    final r147 = c.builds.indexOf(byId('24345264')), r145 = c.builds.indexOf(byId('23935606'));
    expect(olderFit(c, CompatResult([(r145, r147)], '24345264', 10, 0), now)?.id, '24345264');
    expect(olderFit(c, CompatResult([(r145, r145)], '23935606', 10, 0), now)?.id, '23935606');
    final awc = c.builds.indexOf(byId('27252795'));
    expect(olderFit(c, CompatResult([(awc, awc)], '27252795', 10, 0), now), isNull);
    final v2 = c.builds.indexOf(byId('21638462'));
    expect(olderFit(c, CompatResult([(v2, v2)], '21638462', 10, 0), now), isNull, reason: '2.x takes another mod loader');
  });

  group('VersionSwap', () {
    late Directory tmp;
    late String game, from;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('versionswap');
      game = p.join(tmp.path, 'steamapps', 'common', 'A Dance of Fire and Ice');
      from = p.join(tmp.path, 'Steam', 'steamapps', 'content', 'app_977950', 'depot_977952');
      File(p.join(tmp.path, 'steamapps', 'appmanifest_977950.acf'))
        ..createSync(recursive: true)
        ..writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"26397875"\n}\n');
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    void write(String root, String path, String text) => File(p.join(root, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    String? read(String path) {
      final f = File(p.join(game, path));
      return f.existsSync() ? f.readAsStringSync() : null;
    }

    void current() {
      write(game, 'ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce', 'r150');
      write(game, 'ADanceOfFireAndIce.app/Contents/Resources/Data/Managed/Assembly-CSharp.dll', 'r150');
      write(game, 'ADanceOfFireAndIce.app/Contents/new-in-r150', 'x');
      write(game, 'Bundles/monoscripts.bundle', 'r150');
      write(game, 'Bundles/neocosmos_scenes_all.bundle', 'dlc');
      write(game, 'User/data.sav', 'save');
      write(game, 'Mods/A/A.dll', 'mod');
      write(game, 'run.sh', 'loader');
    }

    void older() {
      write(from, 'ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce', 'r147');
      write(from, 'ADanceOfFireAndIce.app/Contents/Resources/Data/Managed/Assembly-CSharp.dll', 'r147');
      write(from, 'Bundles/monoscripts.bundle', 'r147');
      write(from, 'only-in-r147.txt', 'x');
      write(from, '.DS_Store', 'finder');
    }

    test('in: the older build replaces only its own files; back: all as it was', () async {
      current();
      older();
      VersionSwap.swapIn(game, from, byId('24345264'), '26397875');
      expect(read('ADanceOfFireAndIce.app/Contents/Resources/Data/Managed/Assembly-CSharp.dll'), 'r147');
      expect(read('ADanceOfFireAndIce.app/Contents/new-in-r150'), isNull, reason: 'the .app is swapped whole');
      expect(read('Bundles/monoscripts.bundle'), 'r147');
      expect(read('only-in-r147.txt'), 'x');
      for (final (f, text) in [('Bundles/neocosmos_scenes_all.bundle', 'dlc'), ('User/data.sav', 'save'), ('Mods/A/A.dll', 'mod'), ('run.sh', 'loader')]) {
        expect(read(f), text, reason: '$f is not the build\'s');
      }
      expect(read('.DS_Store'), isNull, reason: "Finder's, not the build's");
      final saves = Directory(VersionSwap.saveBackups(game)).listSync().single;
      expect(p.basename(saves.path), endsWith(' before 3.3.0 r147'));
      expect(File(p.join(saves.path, 'data.sav')).readAsStringSync(), 'save');
      expect(Directory(from).existsSync(), isFalse, reason: "Steam's copy is used up");
      expect(VersionSwap.read(game)!.label, '3.3.0 r147');
      expect((await AppManifest.read(game))!.buildId, '24345264', reason: 'the game folder has r147 now');
      expect((await AppManifest.readSteam(game))!.buildId, '26397875');

      VersionSwap.back(game);
      expect(read('ADanceOfFireAndIce.app/Contents/Resources/Data/Managed/Assembly-CSharp.dll'), 'r150');
      expect(read('ADanceOfFireAndIce.app/Contents/new-in-r150'), 'x');
      expect(read('Bundles/monoscripts.bundle'), 'r150');
      expect(read('only-in-r147.txt'), isNull);
      expect(read('User/data.sav'), 'save');
      expect(Directory(VersionSwap.dir(game)).existsSync(), isFalse);
      expect((await AppManifest.read(game))!.buildId, '26397875');
      VersionSwap.back(game); // twice is harmless
      expect(read('Bundles/monoscripts.bundle'), 'r150');
    });

    test('back after a swap cut short puts back what had moved', () {
      current();
      older();
      VersionSwap.swapIn(game, from, byId('24345264'), '26397875');
      // As if it had stopped after moving the .app aside, before the older one came in.
      final app = p.join(game, 'ADanceOfFireAndIce.app');
      Directory(app).deleteSync(recursive: true);
      VersionSwap.back(game);
      expect(read('ADanceOfFireAndIce.app/Contents/Resources/Data/Managed/Assembly-CSharp.dll'), 'r150');
    });

    group('per-device input offsets', () {
      const mac = '{"outputType":"Speaker","deviceName":"MacBook Pro Speakers","inputOffset":82}';
      const phones = '{"outputType":"Speaker","deviceName":"External Headphones","inputOffset":54}';
      // The game's own layout: a BOM, one key per line.
      String save(String presets, {int version = 150}) =>
          '\uFEFF{\n"version":$version,\n"calibrationPresets":$presets,\n"useAsynchronousInput":true\n}';
      Map saved() => jsonDecode(read('User/data.sav')!) as Map;
      List<int> offsets() => [for (final m in saved()['calibrationPresets'] as List) (m as Map)['inputOffset'] as int];

      test('an older build that empties them gets them put back on the way back', () {
        current();
        write(game, 'User/data.sav', save('[$mac,$phones]'));
        older();
        VersionSwap.swapIn(game, from, byId('24345264'), '26397875');
        expect(offsets(), [82, 54], reason: 'nothing lost yet');
        write(game, 'User/data.sav', save('[]', version: 51)); // what 1.8.0 r51 writes
        VersionSwap.back(game);
        expect(offsets(), [82, 54]);
        expect(saved()['version'], 51, reason: 'only the offsets change');
        expect(saved()['useAsynchronousInput'], isTrue);
        expect(File(p.join(game, 'User', 'data.sav')).readAsBytesSync().take(3), [0xef, 0xbb, 0xbf]);
        expect(read('User/data.sav')!.split('\n').length, 5, reason: "the game's line layout stays");
      });

      test("the save's offset wins for a device it has; the rest come from the newest backup", () {
        write(game, 'User/data.sav', save('[${mac.replaceFirst('82', '90')}]'));
        write(game, 'Save backups/old/data.sav', save('[{"outputType":"Speaker","deviceName":"External Headphones","inputOffset":10}]'));
        write(game, 'Save backups/new/data.sav', save('[$mac,$phones]'));
        File(p.join(game, 'Save backups/old/data.sav')).setLastModifiedSync(DateTime(2026));
        File(p.join(game, 'Save backups/new/data.sav')).setLastModifiedSync(DateTime(2026, 2));
        VersionSwap.keepCalibration(game);
        expect(offsets(), [90, 54]);
        expect(VersionSwap.calibration(game).existsSync(), isTrue);
        // Once remembered, the backups are not read again.
        Directory(VersionSwap.saveBackups(game)).deleteSync(recursive: true);
        write(game, 'User/data.sav', save('[]'));
        VersionSwap.keepCalibration(game);
        expect(offsets(), [90, 54]);
      });

      test('a save it cannot read is left alone', () {
        write(game, 'User/data.sav', 'save');
        VersionSwap.keepCalibration(game);
        expect(read('User/data.sav'), 'save');
      });
    });

    test('Steam replacing the build ends the swap', () async {
      current();
      older();
      VersionSwap.swapIn(game, from, byId('24345264'), '26300000');
      expect((await AppManifest.read(game))!.buildId, '26397875', reason: 'Steam has another build than at the swap');
    });

    test('an instance remembers the branch it reports and the branch it follows', () {
      current();
      older();
      VersionSwap.swapIn(game, from, const Build('24345264', '3.3.0', 147, 'public', 'g'), '26397875', follows: 'older');
      expect(VersionSwap.read(game)!.branch, 'public');
      expect(VersionSwap.followed(game), {'24345264': 'older'});
      expect(VersionSwap.instances(game).single.branch, 'public');
    });

    test('a release follows nothing; state from before branches reads public', () {
      current();
      older();
      VersionSwap.swapIn(game, from, byId('24345264'), '26397875');
      expect(VersionSwap.followed(game), isEmpty);
      final state = File(p.join(VersionSwap.dir(game), 'state.json'));
      state.writeAsStringSync(state.readAsStringSync().replaceFirst(RegExp(r',"branch":"[^"]*"'), ''));
      expect(VersionSwap.read(game)!.branch, 'public');
    });

    test("keepSteam keeps Steam's own build, with its branch, as an instance; the live game is untouched", () {
      current();
      write(game, 'steam_appid.txt', '977950');
      VersionSwap.keepSteam(game, const Build('27252795', '3.4.0', 150, 'awc2027'));
      final kept = VersionSwap.instances(game).single;
      expect((kept.id, gameLabel(kept), kept.branch), ('27252795', '3.4.0 r150', 'awc2027'));
      expect(VersionSwap.followed(game), isEmpty, reason: 'a private build cannot be downloaded again');
      final files = p.join(game, '.celestine-instances', '27252795', 'files');
      for (final f in ['ADanceOfFireAndIce.app/Contents/new-in-r150', 'Bundles/monoscripts.bundle', 'Bundles/neocosmos_scenes_all.bundle', 'steam_appid.txt']) {
        expect(File(p.join(files, f)).existsSync(), isTrue, reason: f);
      }
      for (final f in ['User', 'Mods', 'run.sh']) {
        expect(FileSystemEntity.typeSync(p.join(files, f)), FileSystemEntityType.notFound, reason: '$f is not the build\'s');
      }
      expect(read('ADanceOfFireAndIce.app/Contents/new-in-r150'), 'x');
      expect(VersionSwap.read(game), isNull, reason: 'nothing was swapped');
    });

    test("profiles carry to a newer build only when it has none of its own", () {
      current();
      for (final id in ['5', '6']) {
        Directory(p.join(game, '.celestine-profiles', id)).createSync(recursive: true);
      }
      expect(InstanceProfiles.rename(game, '5', '6'), isFalse);
      expect(Directory(p.join(game, '.celestine-profiles', '5')).existsSync(), isTrue);
      expect(InstanceProfiles.rename(game, '5', '7'), isTrue);
      expect(InstanceProfiles.rename(game, '8', '9'), isFalse);
    });

    test('a kept private build swapped back in reports its branch', () async {
      current();
      VersionSwap.keepSteam(game, const Build('27252795', '3.4.0', 150, 'awc2027'));
      final kept = VersionSwap.instances(game).single;
      VersionSwap.swapIn(game, VersionSwap.stage(game, kept), kept, '26397875');
      expect(VersionSwap.read(game)!.branch, 'awc2027');
      final live = (await AppManifest.read(game))!;
      expect((live.buildId, live.branch, live.older), ('27252795', 'awc2027', true));
    });

    test('a download with no game in it is refused before anything moves', () {
      current();
      write(from, 'Bundles/monoscripts.bundle', 'r147');
      expect(() => VersionSwap.swapIn(game, from, byId('24345264'), '26397875'), throwsA(isA<FileSystemException>()));
      expect(read('Bundles/monoscripts.bundle'), 'r150');
      // Steam's "complete" for a folder it never refilled: the app's folders, no files.
      Directory(p.join(from, 'ADanceOfFireAndIce.app', 'Contents', 'Resources')).createSync(recursive: true);
      expect(() => VersionSwap.swapIn(game, from, byId('24345264'), '26397875'), throwsA(isA<FileSystemException>()));
      expect(read('ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce'), 'r150');
    });
  });

  group('Linux', () {
    late Directory tmp;
    late String game, from;
    setUp(() {
      GamePaths.linuxBuild = true;
      tmp = Directory.systemTemp.createTempSync('versionswap-linux');
      game = p.join(tmp.path, 'steamapps', 'common', 'A Dance of Fire and Ice');
      from = p.join(tmp.path, 'Steam', 'steamrt64', 'steamapps', 'content', 'app_977950', 'depot_977954');
      File(p.join(tmp.path, 'steamapps', 'appmanifest_977950.acf'))
        ..createSync(recursive: true)
        ..writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"26397875"\n}\n');
    });
    tearDown(() {
      GamePaths.linuxBuild = false;
      tmp.deleteSync(recursive: true);
    });

    void write(String root, String path, String text) => File(p.join(root, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    String? read(String path) {
      final f = File(p.join(game, path));
      return f.existsSync() ? f.readAsStringSync() : null;
    }

    void current() {
      for (final f in ['ADanceOfFireAndIce', 'ADanceOfFireAndIce_Data/Managed/Assembly-CSharp.dll', 'UnityPlayer.so',
          'Bundles/monoscripts.bundle', 'ADanceOfFireAndIce_Data/new-in-r150']) {
        write(game, f, 'r150');
      }
      for (final f in ['libdoorstop.so', 'MelonLoader.Bootstrap.so', 'Mods/A/A.dll', 'User/data.sav', 'changelog.txt']) {
        write(game, f, 'mine');
      }
    }

    void older() {
      for (final f in ['ADanceOfFireAndIce', 'ADanceOfFireAndIce_Data/Managed/Assembly-CSharp.dll', 'UnityPlayer.so',
          'Bundles/monoscripts.bundle', 'ffmpeg/libavcodec.so', 'steam_appid.txt']) {
        write(from, f, 'r148');
      }
    }

    test("the Linux depot's manifests, so only the releases Linux has them for", () {
      final linux = ModCompat.parse(File('../compat/mod-compat.json').readAsStringSync());
      const public = InstalledBuild(buildId: '26397875', branch: 'public');
      expect(SteamDepot.depot, '977954');
      expect(labels(switchable(linux, public)),
          ['3.3.1 r148', '3.3.0 r147', '3.2.0 r145', '3.1.2 r143', '3.1.1 r142', '3.1.0 r141', '2.9.8 r136']);
      expect(linux.builds.firstWhere((b) => b.id == '24397494').manifest, '5224208323207550260');
    });

    test('a swap moves the _Data folder whole and the player files beside it; loaders, mods and saves stay', () {
      current();
      older();
      VersionSwap.swapIn(game, from, byId('24397494'), '26397875');
      expect(read('ADanceOfFireAndIce'), 'r148');
      expect(read('ADanceOfFireAndIce_Data/Managed/Assembly-CSharp.dll'), 'r148');
      expect(read('ADanceOfFireAndIce_Data/new-in-r150'), isNull, reason: '_Data is swapped whole');
      expect(read('ffmpeg/libavcodec.so'), 'r148');
      for (final f in ['libdoorstop.so', 'MelonLoader.Bootstrap.so', 'Mods/A/A.dll', 'User/data.sav', 'changelog.txt']) {
        expect(read(f), 'mine', reason: f);
      }
      expect(VersionSwap.read(game)!.files, contains('ADanceOfFireAndIce_Data'));
      expect(VersionSwap.instances(game).single.id, '24397494');
      expect(VersionSwap.read(game)!.matchesSavedFiles(game), isTrue);

      VersionSwap.back(game);
      expect(read('ADanceOfFireAndIce'), 'r150');
      expect(read('ADanceOfFireAndIce_Data/new-in-r150'), 'r150');
      expect(Directory(p.join(game, 'ffmpeg')).existsSync(), isFalse, reason: 'only the older build had it');
      expect(read('libdoorstop.so'), 'mine');
    });

    test("keepSteam takes the Unity player's files, never a loader's", () {
      current();
      VersionSwap.keepSteam(game, const Build('27252795', '3.4.0', 150, 'awc2027'));
      final files = p.join(game, '.celestine-instances', '27252795', 'files');
      for (final f in ['ADanceOfFireAndIce', 'ADanceOfFireAndIce_Data/new-in-r150', 'UnityPlayer.so', 'Bundles/monoscripts.bundle']) {
        expect(File(p.join(files, f)).existsSync(), isTrue, reason: f);
      }
      for (final f in ['libdoorstop.so', 'MelonLoader.Bootstrap.so', 'Mods', 'User', 'changelog.txt']) {
        expect(FileSystemEntity.typeSync(p.join(files, f)), FileSystemEntityType.notFound, reason: f);
      }
      expect(VersionSwap.instances(game).single.id, '27252795');
    });

    test('profiles keep Managed, not the whole _Data folder', () {
      expect(InstanceProfiles.app, 'ADanceOfFireAndIce_Data/Managed');
      expect(InstanceProfiles.paths, containsAll(['libdoorstop.so', 'MelonLoader.Bootstrap.so']));
    });
  });

  group('SteamDepot', () {
    late Directory tmp;
    late File log;
    final r147 = byId('24345264');
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('steamdepot');
      SteamDepot.steam = tmp.path;
      SteamDepot.poll = const Duration(milliseconds: 5);
      // An earlier download: not this one.
      log = File(p.join(tmp.path, 'logs', 'console_log.txt'))
        ..createSync(recursive: true)
        ..writeAsStringSync('[2026-12-14 20:00:00] Depot download complete : "/old" (manifest 1088374790351956526)\n' * 3);
    });
    tearDown(() {
      tmp.deleteSync(recursive: true);
      SteamDepot.startWithin = const Duration(minutes: 3);
    });
    void says(List<String> lines, {bool anew = false}) => log.writeAsStringSync(
        lines.map((l) => '[2026-12-15 00:15:07] $l\n').join(),
        mode: anew ? FileMode.write : FileMode.append);
    // As Steam 2026-12 on macOS wrote it.
    const done = r'Depot download complete : "/S/Steam.AppBundle/Steam/Contents/MacOS\steamapps\content\app_977950\depot_977952" (manifest 1088374790351956526) ';
    const folder = '/S/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_977950/depot_977952';

    test("asks Steam for the build's manifest; progress by the files' size; the folder Steam names", () async {
      List<String>? asked;
      final files = '${tmp.path}/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_977950/depot_977952';
      SteamDepot.run = (args) async {
        asked = args;
        File('${tmp.path}/logs/content_log.txt').writeAsStringSync('[2026-12-15 00:15:07] AppID 977950 update started : '
            'download 0/651420608, store 0/0, reuse 0/0, delta 0/0, stage 0/400 \n');
        says(["ExecCommandLine: \"'steam_osx' '+download_depot'\"", 'Downloading depot 977952 (393 files, 621 MB) ... ']);
        File('$files/ADanceOfFireAndIce.app/a')
          ..createSync(recursive: true)
          ..writeAsBytesSync(List.filled(100, 0));
        Future.delayed(const Duration(milliseconds: 30), () {
          File('$files/Bundles/b')
            ..createSync(recursive: true)
            ..writeAsBytesSync(List.filled(300, 0));
          Future.delayed(const Duration(milliseconds: 30), () => says([done]));
        });
      };
      final lines = <String>[], progress = <double>[];
      expect(await SteamDepot.download(r147, onLine: lines.add, onProgress: progress.add), folder);
      expect(asked, ['+download_depot', '977950', '977952', '1088374790351956526']);
      expect(lines, ['Downloading depot 977952 (393 files, 621 MB) ...']);
      expect(progress.first, 0.25);
      expect(progress.last, 1.0);
    });

    test('a log Steam started anew is read from its start', () async {
      SteamDepot.run = (args) async => says(['Downloading depot 977952 (393 files, 621 MB) ...', done], anew: true);
      expect(await SteamDepot.download(r147), folder);
    });

    test("Steam's failure", () async {
      SteamDepot.run = (args) async => says(['Downloading depot 977952 (393 files, 621 MB) ...',
          'Depot download failed : Failed downloading 1 manifests (No connection)']);
      await expectLater(SteamDepot.download(r147),
          throwsA(isA<SteamDepotException>().having((e) => e.started, 'started', isTrue)));
    });

    test('a Steam that never starts (closed, signed out, offline)', () async {
      SteamDepot.startWithin = const Duration(milliseconds: 30);
      SteamDepot.run = (args) async {};
      await expectLater(SteamDepot.download(r147),
          throwsA(isA<SteamDepotException>().having((e) => e.started, 'started', isFalse)));
    });

    test('stop ends the wait', () async {
      SteamDepot.run = (args) async {};
      expect(SteamDepot.stop(), isFalse, reason: 'nothing waits yet');
      final got = SteamDepot.download(r147);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(SteamDepot.stop(), isTrue);
      expect(await got, isNull);
    });
  });
}
