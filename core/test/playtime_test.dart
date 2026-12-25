import 'dart:convert';
import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  GamePaths.linuxBuild = false;
  late Directory tmp;
  late String game;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('cmm_playtime');
    game = '${tmp.path}/A Dance';
    Directory(game).createSync();
    GamePaths.overrideGamePath(game);
    AppManifest.overridePath = (File('${tmp.path}/appmanifest_977950.acf')
          ..writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"2"\n}\n'))
        .path;
    Playtime.tick = 0.3;
  });
  tearDown(() {
    Playtime.tick = 5;
    AppManifest.overridePath = null;
    GamePaths.overrideGamePath(null);
    tmp.deleteSync(recursive: true);
  });

  List<File> sessions() => !Directory(Playtime.dir(game)).existsSync()
      ? []
      : Directory(Playtime.dir(game)).listSync().whereType<File>().toList();

  void swapped() => File('$game/.celestine-version/state.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode({'build': '1', 'label': '3.3.0 r147', 'steamBuild': '2', 'files': [], 'had': [], 'branch': 'public'}));

  group('the launch script', () {
    // A stand-in for the game: it runs for a second.
    ProcessResult play() => Process.runSync(SteamConfig.hubPath, ['/bin/sleep', '1']);

    test("records Steam's own build, and whoever started it isn't kept waiting", () {
      SteamConfig.writeHub(null);
      final before = DateTime.now();
      expect(play().exitCode, 0);
      expect(DateTime.now().difference(before), lessThan(const Duration(milliseconds: 2500)));
      final f = sessions().single;
      expect(p.basename(f.path), matches(r'^steam\.steam\.\d{10}\.\d+$'));
      expect(f.lengthSync(), inInclusiveRange(2, 4));
    });

    test('records a downloaded build under its id, until Steam updates past it', () {
      swapped();
      SteamConfig.writeHub(null);
      play();
      expect(p.basename(sessions().single.path), startsWith('1.steam.'));
      sessions().single.deleteSync();
      final acf = File(AppManifest.overridePath!);
      acf.writeAsStringSync(acf.readAsStringSync().replaceFirst('"2"', '"9"'));
      play();
      expect(p.basename(sessions().single.path), startsWith('steam.steam.'));
    });

    test('a game started without Steam is recorded by its process id', () async {
      swapped();
      final played = await Process.start('/bin/sleep', ['1']);
      await Playtime.record(game, played.pid);
      await played.exitCode;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final f = sessions().single;
      expect(p.basename(f.path), matches('^1\\.direct\\.\\d{10}\\.${played.pid}\$'));
      expect(f.lengthSync(), inInclusiveRange(2, 4));
    });

    test('leaves whatever it becomes nothing to wait for', () {
      // On Linux it becomes Steam's `reaper`, which ends once it has no children left; the game is one of them.
      const reaper = r'$SIG{ALRM} = sub { exit 9 }; alarm 6; fork or exec "/bin/sleep", "1"; 1 while wait > 0';
      SteamConfig.writeHub(null);
      expect(Process.runSync(SteamConfig.hubPath, ['/usr/bin/perl', '-e', reaper]).exitCode, 0);
      expect(sessions().single.lengthSync(), inInclusiveRange(2, 4));
    });

    test('starts the game even when nothing can be recorded', () {
      File(Playtime.dir(game)).writeAsStringSync('in the way');
      SteamConfig.writeHub(null);
      final r = Process.runSync(SteamConfig.hubPath, ['/bin/echo', 'it ran']);
      expect((r.exitCode, '${r.stdout}'.trim(), '${r.stderr}'), (0, 'it ran', ''));
    });
  });

  group('refreshHub', () {
    test('adds the recording to a script an older version wrote, and only that', () {
      final old = '#!/bin/sh\n'
          '# Celestine Client: Steam starts ADOFAI through this file.\n'
          r's=${STEAM_DYLD_INSERT_LIBRARIES:-$DYLD_INSERT_LIBRARIES}' '\n'
          'exec "$game/run.sh" "\$@"\n';
      final hub = File(SteamConfig.hubPath)..writeAsStringSync(old);
      final runs = SteamConfig.resolveHub('"${SteamConfig.hubPath}" %command%');
      SteamConfig.refreshHub();
      final now = hub.readAsStringSync();
      expect(now, contains('.celestine-playtime'));
      expect(now.split('\n'), containsAllInOrder(old.trimRight().split('\n')));
      expect(SteamConfig.resolveHub('"${SteamConfig.hubPath}" %command%'), runs);
      expect(hub.statSync().modeString(), 'rwxr-xr-x');
      SteamConfig.refreshHub();
      expect(hub.readAsStringSync(), now);
    });

    test('makes no script where there was none', () {
      SteamConfig.refreshHub();
      expect(File(SteamConfig.hubPath).existsSync(), isFalse);
    });
  });

  group('reading', () {
    setUp(() {
      Playtime.tick = 5;
      SteamConfig.overrideRoots([tmp.path]);
    });
    tearDown(() => SteamConfig.overrideRoots(null));

    File session(String name, int ticks, [DateTime? last]) => File(p.join(Playtime.dir(game), name))
      ..createSync(recursive: true)
      ..writeAsStringSync('.' * ticks)
      ..setLastModifiedSync(last ?? DateTime(2026, 12, 20, 18));
    File totals() => File(p.join(Playtime.dir(game), 'totals.json'));
    void steam(String account, String fields) => File('${tmp.path}/userdata/$account/config/localconfig.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "977950" { $fields } } } } } }');
    Playtime read({Set<int> alive = const {}}) => Playtime.read(game, alive: alive.contains);
    Map<String, int> seconds(Playtime t) => t.instances.map((k, v) => MapEntry(k, v.seconds));

    test('adds up the sessions of each instance and says when it was last played', () {
      session('steam.steam.100.7', 12, DateTime(2026, 12, 19));
      session('steam.steam.900.9', 2, DateTime(2026, 12, 21));
      session('21638462.direct.200.8', 6);
      final t = read();
      expect(seconds(t), {'steam': 70, '21638462': 30});
      expect(t.direct, 30);
      expect(t.instances['steam']!.last, DateTime(2026, 12, 21));
    });

    test('folds finished sessions away without changing the answer, but not the one being played', () {
      session('steam.steam.100.7', 12, DateTime(2026, 12, 19));
      session('1.direct.200.8', 6);
      final running = session('steam.steam.300.9', 3, DateTime(2026, 12, 22));
      final first = read(alive: {9});
      expect(sessions().map((f) => p.basename(f.path)), unorderedEquals(['totals.json', 'steam.steam.300.9']));
      running.writeAsStringSync('.' * 4);
      final then = read();
      expect(seconds(first), {'steam': 75, '1': 30});
      expect(seconds(then), {'steam': 80, '1': 30});
      expect(then.direct, 30);
      expect(then.instances['1']!.last, DateTime(2026, 12, 20, 18));
      expect(sessions().map((f) => p.basename(f.path)), ['totals.json']);
    });

    test('a fold that was cut short counts nothing twice', () {
      session('steam.steam.100.7', 12);
      read();
      session('steam.steam.100.7', 12); // written down, but not deleted yet
      expect(seconds(read()), {'steam': 60});
      expect(seconds(read()), {'steam': 60});
    });

    test('one that still grows is not over, though its process is not to be seen', () {
      // Steam from Flatpak numbers its processes on its own.
      final running = session('steam.steam.100.9999999', 12, DateTime.now());
      expect(seconds(Playtime.read(game)), {'steam': 60});
      running.writeAsStringSync('.' * 40);
      expect(seconds(Playtime.read(game)), {'steam': 200});
      running.setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 1)));
      expect(seconds(Playtime.read(game)), {'steam': 200});
      expect(running.existsSync(), isFalse);
    });

    test('a process id no computer has is not running', () {
      session('steam.steam.100.99999999999999999999', 12);
      expect(seconds(read()), {'steam': 60});
    });

    for (final (what, bytes) in [
      ('an instance that is a number', utf8.encode('{"instances":{"steam":3},"direct":0,"folded":[]}')),
      ('an instance that is nothing', utf8.encode('{"instances":{"steam":null},"direct":0,"folded":[]}')),
      ('text that is no text', [0x7b, 0xff, 0xfe]),
    ]) {
      test('a total with $what is set aside', () {
        session('steam.steam.100.7', 12);
        totals().writeAsBytesSync(bytes);
        expect(seconds(read()), {'steam': 60});
        expect(File('${totals().path}.bad').readAsBytesSync(), bytes);
      });
    }

    test("an updated instance keeps its predecessor's time", () {
      session('1.steam.100.9999997', 12, DateTime.now()); // only just closed
      session('2.steam.200.9999998', 6, DateTime(2026, 12, 18));
      session('1.steam.300.9999999', 2);
      Playtime.rename(game, '1', '2');
      final t = read();
      expect(seconds(t), {'2': 100});
    });

    test("the total is Steam's own number and what was played without it", () {
      session('steam.steam.100.7', 12);
      session('1.direct.200.8', 6);
      expect((read().overall, read().untracked), (90, 0), reason: 'no Steam account here');
      steam('1', '"LastPlayed" "100" "Playtime" "100"');
      expect((read().overall, read().untracked), (6030, 5940));
    });

    test('of two Steam accounts, the one that played last counts', () {
      steam('1', '"LastPlayed" "500" "Playtime" "100"');
      steam('2', '"LastPlayed" "400" "Playtime" "900"');
      expect(SteamConfig.playtime(), 6000);
      steam('3', '"LaunchOptions" "-x"');
      expect(SteamConfig.playtime(), 6000);
    });

    test('files that are not sessions are left alone, and a broken total is set aside', () {
      session('junk', 9);
      session('a.b.c.d', 9);
      session('steam.steam.100.7', 12);
      totals().writeAsStringSync('{"instances": 3');
      expect(seconds(read()), {'steam': 60});
      expect(File('${totals().path}.bad').readAsStringSync(), '{"instances": 3');
      expect(File(p.join(Playtime.dir(game), 'junk')).existsSync(), isTrue);
    });

    test('with nothing recorded it writes nothing', () {
      expect(read().instances, isEmpty);
      expect(Directory(Playtime.dir(game)).existsSync(), isFalse);
    });
  });
}
