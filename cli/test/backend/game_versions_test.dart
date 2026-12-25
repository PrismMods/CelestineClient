import 'dart:convert';
import 'dart:io';

import 'package:cmm/src/backend/jobs.dart';
import 'package:cmm/src/backend/server.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../helpers.dart';

/// Two older public builds, the current public one, and a private branch's.
final _compat = jsonEncode({
  'builds': [
    {'id': '1', 'version': '3.1.0', 'release': 141, 'branch': 'public', 'manifest': 'm1'},
    {'id': '2', 'version': '3.3.0', 'release': 147, 'branch': 'public', 'manifest': 'm2'},
    {'id': '3', 'version': '3.4.0', 'release': 150, 'branch': 'public', 'manifest': 'm3'},
    {'id': '4', 'version': '3.4.0', 'release': 150, 'branch': 'awc2027', 'manifest': 'm4'},
  ],
  'branches': {'public': '3'},
  'mods': {
    'foo': {
      'default': {
        '1.0': {'fits': [[1, 1]], 'recommended': '2', 'checked': 4, 'unchecked': 0, 'missing': []},
      },
    },
  },
});

const _content = 'Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_977950/depot_977952';

/// The files a game needs to be one ([VersionSwap] refuses a folder without them), and its build in Contents/build.
void _app(String dir, String build) {
  for (final f in ['MacOS/ADanceOfFireAndIce', 'Resources/Data/Managed/Assembly-CSharp.dll', 'build']) {
    File('$dir/ADanceOfFireAndIce.app/Contents/$f')
      ..createSync(recursive: true)
      ..writeAsStringSync('$build\n');
  }
}

/// Stands in for Steam: download_depot writes a small game to Steam's content folder, then says so in
/// console_log.txt, with the backslashes Steam writes on a Mac too.
Future<void> _steam(List<String> args) async {
  final manifest = args.last, dir = '${SteamDepot.steam}/$_content';
  _app(dir, manifest);
  File('${SteamDepot.steam}/logs/console_log.txt')
    ..createSync(recursive: true)
    ..writeAsStringSync(
        '[2026-12-15 00:15:07] Downloading depot 977952 (1 files, 1 MB) ...\n'
        '[2026-12-15 00:15:08] Depot download complete : "${dir.replaceAll('/', r'\')}" (manifest $manifest) \n',
        mode: FileMode.append);
}

void main() {
  // Tests build the macOS layout unless they say otherwise, on a Linux runner too.
  GamePaths.linuxBuild = false;
  late TestEnv env;
  late String game;
  setUp(() {
    env = testEnv();
    game = env.game.path;
    SteamDepot.supported = true;
    final acf = File('${env.tmp.path}/appmanifest_977950.acf')
      ..writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"4"\n\t"MountedConfig"\n\t{\n\t\t"BetaKey"\t\t"awc2027"\n\t}\n}\n');
    AppManifest.overridePath = acf.path;
    httpClient = MockClient((req) async => http.Response(_compat, 200));
    SteamDepot.steam = '${env.tmp.path}/Steam';
    SteamDepot.poll = const Duration(milliseconds: 2);
    SteamDepot.run = _steam;
    _app(game, 'm4');
    File('$game/User/data.sav').createSync(recursive: true);
    addTearDown(() {
      AppManifest.overridePath = null;
      SteamDepot.supported = Platform.isMacOS;
      SteamDepot.startWithin = const Duration(minutes: 3);
    });
  });

  Future<List<Map<String, dynamic>>> serveOne(String op, [Map<String, Object?> args = const {}, Catalog? catalog]) async {
    final out = <Map<String, dynamic>>[];
    await serve(
      Stream.value(jsonEncode({'v': 1, 'id': 1, 'op': op, 'args': args})),
      (l) => out.add(jsonDecode(l) as Map<String, dynamic>),
      makeCtx: (o) => env.ctx(catalog: catalog).copyWith(out: o),
      jobs: jobs,
    );
    return out;
  }

  String build() => File('$game/ADanceOfFireAndIce.app/Contents/build').readAsStringSync().trim();

  test('AWC offers native UMM and listed releases only while the branch is active', () async {
    final cat = Catalog.merge([
      const Mod(id:'RainingKeys',slug:'rainingkeys',version:'0.5.0',url:'u'),
      const Mod(id:'CourseMod',slug:'coursemod',version:'0.3.0-beta.2',url:'u'),
      const Mod(id:'Foo',slug:'foo',version:'1.0',url:'u'),
    ], []);
    final state = (await serveOne('state'))[1]['data'];
    expect(state['awc'],true);
    expect(state['methods'],['native']);
    final entries = (await serveOne('catalog', {}, cat))[1]['data']['entries'] as List;
    expect(entries.map((e) => e['slug']), unorderedEquals(['rainingkeys', 'coursemod']));
    expect((await serveOne('loaderInstall',{'method':'celestine'})).last['code'],1);
    expect(env.calls,isEmpty);
    expect((await serveOne('gameVersion',{'build':'2'})).last['code'],0);
    expect((await serveOne('state'))[1]['data']['awc'],false);
    expect((await serveOne('catalog', {}, cat))[1]['data']['entries'],hasLength(3));
  });

  test('editing a saved build isolates files, profiles and AWC rules until Use', () async {
    Future<void> use(String id) async {
      expect((await serveOne('gameVersion', {'build': id})).last['code'], 0);
    }
    await use('2');
    File('$game/celestine/Celestine.Core.dll').createSync(recursive: true);
    File('$game/Mods/Loose.dll').createSync(recursive: true);
    await use('1');
    final profile = InstanceProfiles(game, '2');
    final saved = profile.activeSnapshot!;
    const target = {'editorBuild': '2'};
    final state = (await serveOne('state', target))[1]['data'];
    expect(state['gamePath'], saved);
    expect(state['loader'], 'celestine');
    expect(state['awc'], false);
    expect((await serveOne('state', {'editorBuild':'4'}))[1]['data']['awc'], true);
    expect((await serveOne('state', {'editorBuild':'1'}))[1]['ok'], false);
    expect((await serveOne('state', {'editorBuild':'999'}))[1]['ok'], false);
    expect((await serveOne('gameVersionBack', target)).last['code'], 1);
    expect((await serveOne('setLoaderSetting', {...target, 'key':'loadingScreen', 'value':false}))[1]['ok'], true);
    expect(LoaderSettings.read(saved)['loadingScreen'], false);
    expect(LoaderSettings.read(game)['loadingScreen'], true);
    final copy = await serveOne('gameVersionProfile', {...target,'build':'2','create':true,'name':'Copy'});
    expect(copy.last['code'], 0, reason: copy.toString());
    expect(profile.activeSnapshot, isNot(saved));
    final archived = await serveOne('modOff', {...target, 'name':'Mods/Loose.dll'});
    expect(archived.last['code'], 0, reason: archived.toString());
    expect(File('$saved/Mods/Loose.dll').existsSync(), true);
    expect(File('${profile.activeSnapshot}/Mods/Loose.dll').existsSync(), false);
    expect(ModStore.scanArchived(gameRoot:profile.activeSnapshot).single.items.single.$1, '$game/Mods/Loose.dll');
    expect(build(), 'm1');
    expect(GamePaths.gamePath, game);
    expect(VersionSwap.read(game)?.build, '1');
    await use('2');
    expect(LoaderSettings.read(game)['loadingScreen'], false);
    expect(ModStore.scanArchived(), hasLength(1));
  });

  test('move from an inactive editor to the live instance without switching', () async {
    await serveOne('gameVersion', {'build':'2'});
    File('$game/Mods/Loose.dll').createSync(recursive: true);
    await serveOne('gameVersion', {'build':'1'});
    final result = await serveOne('modMove', {
      'editorBuild':'2', 'build':'2', 'target':'1', 'profile':'Default',
      'destinationProfile':'Default', 'refs':['Mods/Loose.dll'], 'archives':[],
    });
    expect(result.last['code'], 0, reason: result.toString());
    expect(File('$game/Mods/Loose.dll').existsSync(), true);
    expect(build(), 'm1');
    expect(VersionSwap.read(game)?.build, '1');
  });

  test('changing an inactive version keeps the active build and migrates only the saved profile', () async {
    await serveOne('gameVersion', {'build':'2'});
    File('$game/Mods/Loose.dll').createSync(recursive:true);
    await serveOne('gameVersion', {'build':'1'});
    expect((await serveOne('gameVersion', {'build':'3','replaces':'2'})).last['code'], 0);
    expect(build(), 'm1');
    expect(VersionSwap.read(game)?.build, '1');
    final saved = InstanceProfiles(game, '3').activeSnapshot!;
    expect(File('$saved/Mods/Loose.dll').existsSync(), true);
    expect(File('$saved/ADanceOfFireAndIce.app/Contents/build').readAsStringSync().trim(), 'm3');
    expect(VersionSwap.instances(game).map((b)=>b.id), unorderedEquals(['1','3']));
  });

  test('move selected mods across profiles and retain archived copies and metadata', () async {
    Future<void> use(String id) async {
      expect((await serveOne('gameVersion', {'build': id})).last['code'], 0);
    }
    Future<int> move(String id, List<String> refs, List<String> archives) async =>
        (await serveOne('modMove', {
          'build': '1', 'target': id, 'profile': 'Default', 'destinationProfile': 'Default',
          'refs': refs, 'archives': archives,
        })).last['code'] as int;
    void put(String path, String value) {
      File('$game/$path')..createSync(recursive: true)..writeAsStringSync(value);
    }
    void archive(String value) {
      put('.adofai-archive/Old/_archive.json', jsonEncode({'name':'Old','origin':'$game/Mods/Old.dll','payload':'Old.dll'}));
      put('.adofai-archive/Old/Old.dll', value);
    }

    await use('2');
    put('Mods/Dup.dll', 'keep');
    archive('first');
    await use('1');
    put('Mods/Dup.dll', 'source');
    put('Mods/Loose.dll', 'loose');
    put('Mods/Foo/Info.json', '{}');
    put('UserData/Foo/data', 'settings');
    final rec = AmmRecord.load(game);
    rec.mods['foo'] = const RecordEntry(source: 'mods.json', version: '1.0', paths: ['Mods/Foo','UserData/Foo']);
    rec.save(game);
    archive('second');
    expect(await move('4', ['Mods/Loose.dll'], []), 1);
    expect(await move('2', ['Mods/Loose.dll', 'Mods/Dup.dll'], []), 1);
    expect(File('$game/Mods/Loose.dll').existsSync(), true);
    expect(await move('2', ['Mods/Loose.dll', 'foo'], ['Old']), 0);
    expect(AmmRecord.load(game).mods, isNot(contains('foo')));
    expect(File('$game/Mods/Loose.dll').existsSync(), false);
    expect(ModStore.scanArchived(), isEmpty);
    expect(File('$game/Mods/Dup.dll').readAsStringSync(), 'source');
    await use('2');
    expect(AmmRecord.load(game).mods['foo']?.version, '1.0');
    expect(File('$game/UserData/Foo/data').readAsStringSync(), 'settings');
    expect(File('$game/Mods/Loose.dll').readAsStringSync(), 'loose');
    expect(File('$game/Mods/Dup.dll').readAsStringSync(), 'keep');
    expect(ModStore.scanArchived().map((a) => File(a.items.single.$2).readAsStringSync()), unorderedEquals(['first', 'second']));
  });

  test("Steam's record of its last download and any leftover folder are cleared first", () async {
    final state = File('${SteamDepot.steam}/${p.dirname(_content)}/state_977950_977952.patch')
      ..createSync(recursive: true);
    File('${SteamDepot.steam}/$_content/leftover-from-another-build').createSync(recursive: true);
    expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
    expect(state.existsSync(), isFalse);
    expect(File('$game/leftover-from-another-build').existsSync(), isFalse);
  });

  test('verify and restore only the active local depot, never Steam or mods', () async {
    SteamDepot.run = (args) async {
      await _steam(args);
      final dir = '${SteamDepot.steam}/$_content/ADanceOfFireAndIce.app/Contents';
      for (final part in ['MacOS/ADanceOfFireAndIce', 'Resources/Data/Managed/Assembly-CSharp.dll']) {
        File('$dir/$part')..createSync(recursive: true)..writeAsStringSync('original');
      }
    };
    expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
    final data = (await serveOne('state'))[1]['data'];
    expect(data['localBuild'], '2');
    expect((await serveOne('verifySteam'))[1]['ok'], false);
    final args = {'build': '2', 'profile': 'Default'};
    expect((await serveOne('loaderInstanceFiles', args)).toString(), contains('filesMatch'));
    final exe = File('$game/ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce');
    exe.writeAsStringSync('patched');
    final mod = File('$game/Mods/Mod.dll')..createSync(recursive: true);
    expect((await serveOne('loaderInstanceFiles', args)).toString(), contains('filesDiffer'));
    expect(exe.readAsStringSync(), 'patched');
    final restore = {...args, 'restore': true};
    expect((await serveOne('loaderInstanceFiles', {...restore, 'build': '3'})).last['code'], 1);
    expect(exe.readAsStringSync(), 'patched');
    expect((await serveOne('loaderInstanceFiles', restore)).last['code'], 0);
    expect(exe.readAsStringSync(), 'original');
    expect(mod.existsSync(), true);
    expect(VersionSwap.read(game)?.build, '2');
    expect(File('${VersionSwap.dir(game)}/current/ADanceOfFireAndIce.app/Contents/build').readAsStringSync().trim(), 'm4');
    final backup = Directory(game).listSync().singleWhere((d) => d.path.contains('/.celestine-repair-'));
    expect(File('${backup.path}/ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce').readAsStringSync(), 'patched');
    File('$game/.celestine-instances/2/files/ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce').deleteSync();
    expect((await serveOne('loaderInstanceFiles', restore)).last['code'], 1);
    expect(exe.readAsStringSync(), 'original');
  });

  test('instance previews use the live folder and the saved active profile, including AWC', () async {
    File('$game/Mods/CourseMod/Info.json')..createSync(recursive: true)..writeAsStringSync('{}');
    File('$game/ADanceOfFireAndIce.app/Contents/Resources/Data/Managed/UnityModManager/UnityModManager.dll')
        .createSync(recursive: true);
    expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
    File('$game/Mods/.hidden/helper.dll').createSync(recursive: true);
    File('$game/Mods/New.dll').createSync(recursive: true);
    File('$game/.adofai-archive/old/_archive.json')..createSync(recursive: true)
      ..writeAsStringSync('{"name":"Old","origin":"Mods/Old.dll","payload":"Old.dll"}');
    final v = (await serveOne('gameVersions'))[1]['data'];
    expect(v['profiles'], isNot(contains('4')));
    final awc = v['previews']['4'];
    expect(awc['loader'], 'umm');
    expect(awc['mods'], 1);
    expect(awc['installed']['on'].single['ref'], 'Mods/CourseMod');
    expect(v['previews']['2']['installed']['on'].single['ref'], 'Mods/New.dll');
    expect(v['previews']['2']['installed']['off'].single['key'], 'old');
    expect(v['previews']['2']['mods'], 2);
  });

  test('gameVersions lists the older public builds, newest first, and the branches this account has', () async {
    File(AppManifest.overridePath!).writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"4"\n'
        '\t"MountedConfig"\n\t{\n\t\t"BetaKey"\t\t"awc2027"\n\t}\n'
        '\t"PrivateDepots"\n\t{\n\t\t"branches"\n\t\t{\n'
        '\t\t\t"awc2027"\n\t\t\t{\n\t\t\t\t"buildid"\t\t"4"\n\t\t\t\t"description"\t\t"For AWC 2027 Participants"\n\t\t\t}\n'
        '\t\t}\n\t\t"977951"\n\t\t{\n\t\t\t"manifests"\n\t\t\t{\n\t\t\t}\n\t\t}\n\t}\n}\n');
    final r = (await serveOne('gameVersions'))[1]['data'];
    expect(r['supported'], true);
    expect(r['branch'], 'awc2027');
    expect(r['branches'], [
      {'name': 'public', 'build': '3.4.0 r150'},
      {'name': 'awc2027', 'build': '3.4.0 r150', 'description': 'For AWC 2027 Participants', 'private': true},
    ]);
    expect(r['steam'], '3.4.0 r150');
    expect(r['older'], isNull);
    expect(r['builds'], [
      {'id': '2', 'label': '3.3.0 r147'},
      {'id': '1', 'label': '3.1.0 r141'},
    ]);
  });

  test('on Linux Steam downloads the Linux depot by its own manifest; the player files swap in and back', () async {
    GamePaths.linuxBuild = true;
    addTearDown(() {
      GamePaths.linuxBuild = false;
      ModCompat.cache = null;
    });
    File(AppManifest.overridePath!).writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"26397875"\n}\n');
    ModCompat.cache = ModCompat.parse(jsonEncode({
          'builds': [
            {'id': '24397494', 'version': '3.3.1', 'release': 148, 'branch': 'public', 'manifest': 'mac'},
            {'id': '25000000', 'version': '3.3.2', 'release': 149, 'branch': 'public', 'manifest': 'mac'},
            {'id': '26397875', 'version': '3.4.0', 'release': 150, 'branch': 'public', 'manifest': 'mac'},
          ],
          'branches': {'public': '26397875'},
          'mods': {},
        }));
    for (final f in ['ADanceOfFireAndIce', 'ADanceOfFireAndIce_Data/Managed/Assembly-CSharp.dll']) {
      File('$game/$f')..createSync(recursive: true)..writeAsStringSync('r150');
    }
    File('$game/libdoorstop.so').writeAsStringSync('loader');
    final asked = <List<String>>[];
    SteamDepot.run = (args) async {
      asked.add(args);
      final dir = '${SteamDepot.steam}/steamrt64/steamapps/content/app_977950/depot_977954';
      for (final f in ['ADanceOfFireAndIce', 'ADanceOfFireAndIce_Data/Managed/Assembly-CSharp.dll']) {
        File('$dir/$f')..createSync(recursive: true)..writeAsStringSync('r148');
      }
      File('${SteamDepot.steam}/logs/console_log.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('[2026-12-18 19:31:00] Downloading depot 977954 (2 files, 1 MB) ...\n'
            '[2026-12-18 19:31:09] Depot download complete : "${dir.replaceFirst('/steamapps', r'\steamapps').replaceAll('/content', r'\content')}" '
            '(manifest ${args.last}) \n', mode: FileMode.append);
    };
    final v = (await serveOne('gameVersions'))[1]['data'];
    expect(v['builds'], [{'id': '24397494', 'label': '3.3.1 r148'}], reason: 'Linux has no manifest for 3.3.2');
    expect((await serveOne('gameVersion', {'build': '24397494'})).last, containsPair('code', 0));
    expect(asked.single, ['+download_depot', '977950', '977954', '5224208323207550260']);
    expect(File('$game/ADanceOfFireAndIce').readAsStringSync(), 'r148');
    expect(File('$game/ADanceOfFireAndIce_Data/Managed/Assembly-CSharp.dll').readAsStringSync(), 'r148');
    expect(File('$game/libdoorstop.so').existsSync(), isFalse, reason: "3.4.0's profile has it");
    expect((await serveOne('gameVersionBack')).last, containsPair('code', 0));
    expect(File('$game/ADanceOfFireAndIce').readAsStringSync(), 'r150');
    expect(File('$game/ADanceOfFireAndIce_Data/Managed/Assembly-CSharp.dll').readAsStringSync(), 'r150');
    expect(File('$game/libdoorstop.so').readAsStringSync(), 'loader');
  });

  test('gameVersion has Steam download the build and swaps it in; gameVersionBack puts it back', () async {
    final ev = await serveOne('gameVersion', {'build': '2'});
    expect(ev.last, containsPair('code', 0));
    expect(ev.where((e) => e['event'] == 'log').map((e) => e['key']), containsAllInOrder(['versionDownloading', 'versionIn']));
    expect(build(), 'm2');
    expect(Directory('${SteamDepot.steam}/$_content').existsSync(), isFalse, reason: "Steam's copy is used up");
    expect(File('$game/User/data.sav').existsSync(), isTrue);
    final v = (await serveOne('gameVersions'))[1]['data'];
    expect(v['older'], '3.3.0 r147');
    // From one older release to another: the first goes back once the second is downloaded.
    expect((await serveOne('gameVersion', {'build': '1'})).last, containsPair('code', 0));
    expect(build(), 'm1');
    expect((await serveOne('gameVersions'))[1]['data']['older'], '3.1.0 r141');

    expect((await serveOne('gameVersionBack')).last, containsPair('code', 0));
    expect(build(), 'm4');
    expect(Directory(VersionSwap.dir(game)).existsSync(), isFalse);
  });

  test("gameVersions offers each public branch's build apart from Steam's own", () async {
    final r = (await serveOne('gameVersions'))[1]['data'];
    expect(r['branchBuilds'], [
      {'id': '3', 'label': '3.4.0 r150', 'branch': 'public'},
    ]);
  });

  test('a branch build follows its branch and tells the game public; a release follows nothing', () async {
    expect((await serveOne('gameVersion', {'build': '3'})).last, containsPair('code', 0));
    expect(build(), 'm3');
    expect(VersionSwap.read(game)!.branch, 'public');
    expect((await serveOne('gameVersion', {'build': '2'})).last, containsPair('code', 0));
    expect(VersionSwap.followed(game), {'3': 'public'});
  });

  test('an instance behind its branch offers the update, which keeps its profile and drops the old build', () async {
    expect((await serveOne('gameVersion', {'build': '1'})).last, containsPair('code', 0));
    expect((await serveOne('gameVersion', {'build': '2'})).last, containsPair('code', 0));
    // 2 was downloaded as the latest release back when that was the public branch's build.
    File('$game/.celestine-instances/2/follows').writeAsStringSync('public');
    expect((await serveOne('gameVersionProfile', {'build': '2', 'name': 'Course', 'create': true})).last['code'], 0);
    final v = (await serveOne('gameVersions'))[1]['data'];
    expect({for (final i in v['instances']) i['id']: i['update']}, {'1': null, '2': '3'});

    File('$game/Mods/A/A.dll').createSync(recursive: true);
    expect((await serveOne('gameVersion', {'build': '3', 'replaces': '2'})).last, containsPair('code', 0));
    expect(build(), 'm3');
    expect(File('$game/Mods/A/A.dll').existsSync(), isTrue, reason: "the profile's mods carry over");
    expect(VersionSwap.instances(game).map((b) => b.id), unorderedEquals(['1', '3']));
    expect(VersionSwap.followed(game), {'3': 'public'});
    expect(InstanceProfiles(game, '3').summary['names'], contains('Course'));
    expect(Directory('$game/.celestine-profiles/2').existsSync(), isFalse);
  });

  group('playtime', () {
    void played(String key, int minutes, {String how = 'steam'}) => File('${Playtime.dir(game)}/$key.$how.100.9999999')
      ..createSync(recursive: true)
      ..writeAsStringSync('.' * (minutes * 60 ~/ Playtime.tick))
      ..setLastModifiedSync(DateTime.utc(2026, 12, 20, 18));
    Future<Map> reported() async => (await serveOne('gameVersions'))[1]['data']['playtime'];

    test('gameVersions says how long each instance was played, and in all', () async {
      played('steam', 90);
      played('2', 10, how: 'direct');
      expect(await reported(), {
        'overall': 6000,
        'untracked': 0,
        'instances': {
          'steam': {'seconds': 5400, 'last': '2026-12-20T18:00:00.000Z'},
          '2': {'seconds': 600, 'last': '2026-12-20T18:00:00.000Z'},
        },
      });
    });

    test('an update of the active instance keeps its time', () async {
      expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
      played('2', 10);
      expect((await serveOne('gameVersion', {'build': '3', 'replaces': '2'})).last['code'], 0);
      expect((await reported())['instances'].keys, ['3']);
    });

    test('an update of another instance keeps its time', () async {
      expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
      expect((await serveOne('gameVersion', {'build': '1'})).last['code'], 0);
      played('2', 10);
      expect((await serveOne('gameVersion', {'build': '3', 'replaces': '2'})).last['code'], 0);
      expect((await reported())['instances'].keys, ['3']);
    });

    test('a removed instance leaves its time in the total', () async {
      expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
      expect((await serveOne('gameVersion', {'build': '1'})).last['code'], 0);
      played('2', 10);
      expect((await serveOne('gameVersionRemove', {'build': '2', 'active': false})).last['code'], 0);
      expect((await reported())['overall'], 600);
    });

    test('a folder that cannot be read costs the playtime, not the instances', () async {
      File(Playtime.dir(game)).writeAsStringSync('in the way');
      final v = (await serveOne('gameVersions'))[1]['data'];
      expect(v['steam'], '3.4.0 r150');
    });
  });

  test('an update to a build already here is not offered, and replacing onto its own profiles is refused', () async {
    expect((await serveOne('gameVersion', {'build': '3'})).last, containsPair('code', 0));
    expect((await serveOne('gameVersion', {'build': '2'})).last, containsPair('code', 0));
    File('$game/.celestine-instances/2/follows').writeAsStringSync('public');
    final v = (await serveOne('gameVersions'))[1]['data'];
    expect({for (final i in v['instances']) i['id']: i['update']}, {'3': null, '2': null});
    expect((await serveOne('gameVersion', {'build': '3', 'replaces': '2'})).last, containsPair('code', 1));
    expect(VersionSwap.instances(game).map((b) => b.id), unorderedEquals(['2', '3']));
    expect(build(), 'm2');
  });

  test('Keep with a downloaded build in place says to use the Steam instance first', () async {
    File(AppManifest.overridePath!).writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"4"\n'
        '\t"MountedConfig"\n\t{\n\t\t"BetaKey"\t\t"awc2027"\n\t}\n'
        '\t"PrivateDepots"\n\t{\n\t\t"branches"\n\t\t{\n'
        '\t\t\t"awc2027"\n\t\t\t{\n\t\t\t\t"buildid"\t\t"4"\n\t\t\t}\n\t\t}\n\t}\n}\n');
    expect((await serveOne('gameVersion', {'build': '2'})).last, containsPair('code', 0));
    expect((await serveOne('gameVersions'))[1]['data']['keep'], isTrue, reason: 'the card says how to keep it');
    final ev = await serveOne('gameVersionKeep');
    expect(ev.last, containsPair('code', 1));
    expect(ev.where((e) => e['event'] == 'log').map((e) => e['key']), contains('versionKeepUseFirst'));
    expect(VersionSwap.instances(game).map((b) => b.id), ['2']);
  });

  test("Steam's private build can be kept as an instance; it is listed once Steam is off it", () async {
    File(AppManifest.overridePath!).writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"4"\n'
        '\t"MountedConfig"\n\t{\n\t\t"BetaKey"\t\t"awc2027"\n\t}\n'
        '\t"PrivateDepots"\n\t{\n\t\t"branches"\n\t\t{\n'
        '\t\t\t"awc2027"\n\t\t\t{\n\t\t\t\t"buildid"\t\t"4"\n\t\t\t}\n\t\t}\n\t}\n}\n');
    expect((await serveOne('gameVersions'))[1]['data']['keep'], isTrue);
    expect((await serveOne('gameVersionKeep')).last, containsPair('code', 0));
    var v = (await serveOne('gameVersions'))[1]['data'];
    expect(v['keep'], isFalse);
    expect(v['instances'], isEmpty);
    expect(VersionSwap.instances(game).single.branch, 'awc2027');
    // Steam moves to the public branch: the kept AWC build is an instance like any other.
    File(AppManifest.overridePath!).writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"3"\n}\n');
    v = (await serveOne('gameVersions'))[1]['data'];
    expect(v['instances'], [
      {'id': '4', 'label': '3.4.0 r150', 'branch': 'awc2027'},
    ]);
  });

  test('AWC blocks profile actions without disabling local release profiles', () async {
    for (final create in [true, false]) {
      final r = await serveOne('gameVersionProfile', {'build': '4', 'name': 'Default', 'create': create});
      expect(r.last['code'], 1);
    }
    expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
    final v = (await serveOne('gameVersions'))[1]['data'];
    expect(v['profiles'].containsKey('4'), false);
    expect(v['profiles']['2']['active'], 'Default');
    expect((await serveOne('gameVersionProfile', {'build': '2', 'name': 'Local', 'create': true})).last['code'], 0);
  });

  test('delete removes the active profile, brings back another and leaves no files behind', () async {
    expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
    File('$game/Mods/A/A.dll').createSync(recursive: true);
    expect((await serveOne('gameVersionProfile', {'build': '2', 'name': 'Practice', 'create': true})).last['code'], 0);
    File('$game/Mods/B/B.dll').createSync(recursive: true);
    final profile = InstanceProfiles(game, '2');
    // Only the profile on screen, and never the last one.
    expect((await serveOne('gameVersionProfile', {'build': '2', 'name': 'Default', 'delete': true})).last['code'], 1);
    expect((await serveOne('gameVersionProfile', {'build': '2', 'name': 'Practice', 'delete': true})).last['code'], 0);
    expect(profile.active, 'Default');
    expect(profile.summary['names'], ['Default']);
    expect(File('$game/Mods/A/A.dll').existsSync(), isTrue, reason: "Default's mods are back");
    expect(File('$game/Mods/B/B.dll').existsSync(), isFalse, reason: "Practice's own mods went with it");
    final kept = Directory(profile.root).listSync().map((e) => e.path.split('/').last).where((n) => n.startsWith('copy-'));
    expect(kept, [profile.activeSnapshot!.split('/').last], reason: 'no snapshot is left without a profile');
    expect((await serveOne('gameVersionProfile', {'build': '2', 'name': 'Default', 'delete': true})).last['code'], 1);
    expect(profile.summary['names'], ['Default']);
  });

  test('rename changes only the active profile name and carries it to another release', () async {
    expect((await serveOne('gameVersion', {'build':'2'})).last['code'], 0);
    final file = File('$game/Mods/A/A.dll')..createSync(recursive:true);
    expect((await serveOne('gameVersionProfile', {'build':'2', 'name':'Practice','create':true})).last['code'], 0);
    final profile = InstanceProfiles(game, '2');
    final before = profile.activeSnapshot;
    expect((await serveOne('gameVersionProfile', {'build':'2','renameFrom':'Practice','name':'Solo'})).last['code'], 0);
    expect(profile.active, 'Solo');
    expect(profile.summary['names'], ['Default', 'Solo']);
    expect(profile.activeSnapshot, before);
    expect(() => profile.renameActive('Solo','Default'), throwsArgumentError);
    expect(() => profile.renameActive('Practice','Other'), throwsArgumentError);
    expect(file.existsSync(), isTrue);
    expect((await serveOne('gameVersion', {'build':'1','replaces':'2'})).last['code'], 0);
    expect(build(), 'm1');
    expect(file.existsSync(), isTrue);
    expect(InstanceProfiles(game,'1').active, 'Solo');
    expect(VersionSwap.instances(game).map((b)=>b.id), ['1']);
  });

  test('retained destination profiles prevent changing versions before download', () async {
    expect((await serveOne('gameVersion', {'build':'2'})).last['code'], 0);
    InstanceProfiles(game,'1').save();
    SteamDepot.run = (_) async => fail('no download');
    expect((await serveOne('gameVersion', {'build':'1','replaces':'2'})).last['code'], 1);
    expect(build(), 'm2');
    expect((await serveOne('gameVersions'))[1]['data']['retainedProfiles'], contains('1'));
  });

  test('async input is opt-in, backed up and blocked during play', () async {
    final save = File('$game/User/data.sav');
    const original = '{"score":9007199254740993, "useAsynchronousInput" : false}';
    final bytes = [0xef,0xbb,0xbf,...utf8.encode(original)];
    save.writeAsBytesSync(bytes);
    expect((await serveOne('state'))[1]['data']['asyncInput'], isNull);
    File('$game/ADanceOfFireAndIce.app/Contents/Resources/Data/Managed/SkyHook.Unity.dll').createSync(recursive:true);
    expect((await serveOne('state'))[1]['data']['asyncInput'], 'disabled');
    GameProcess.overrideRunning(true);
    expect((await serveOne('enableAsyncInput')).last['code'], 1);
    expect(save.readAsBytesSync(), bytes);
    GameProcess.overrideRunning(false);
    expect((await serveOne('enableAsyncInput')).last['code'], 0);
    expect(save.readAsBytesSync(), [0xef,0xbb,0xbf,...utf8.encode(original.replaceFirst('false','true'))]);
    final backup = Directory(VersionSwap.saveBackups(game)).listSync(recursive:true).whereType<File>().single;
    expect(backup.readAsBytesSync(), bytes);
    expect((await serveOne('state'))[1]['data']['asyncInput'], 'enabled');
    save.writeAsStringSync('[]');
    expect((await serveOne('state'))[1]['data']['asyncInput'], 'unknown');
    expect((await serveOne('enableAsyncInput')).last['code'], 1);
    expect(save.readAsStringSync(), '[]');
  });

  test('New profile starts clean on the same local build and restores the previous profile', () async {
    const create = {'name': 'Clean', 'create': true, 'blank': true};
    expect((await serveOne('gameVersionProfile', {...create, 'build': '4'})).last['code'], 1);
    expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
    final files = [
      'Mods/Foo/Info.json', 'UMMMods/Bar.dll', '.adofai-archive/Baz/_archive.json',
      'celestine/Settings/config.json', 'celestine/Celestine.Core.dll', 'run.sh',
      'ADanceOfFireAndIce.app/umm-run.sh', 'UserData/Foo.json',
    ];
    for (final path in files) {
      File('$game/$path')..createSync(recursive: true)..writeAsStringSync('original');
    }
    final profiles = InstanceProfiles(game, '2');
    final save = File('$game/User/data.sav')..writeAsStringSync('shared');
    expect((await serveOne('gameVersionProfile', {...create, 'build': '2'})).last['code'], 0);
    expect(profiles.active, 'Clean');
    expect(build(), 'm2');
    expect(save.readAsStringSync(), 'shared');
    for (final path in files) {
      expect(File('$game/$path').existsSync(), false, reason: path);
    }
    expect((await serveOne('gameVersionProfile', {'name':'Default','build':'2'})).last['code'], 0);
    for (final path in files) {
      expect(File('$game/$path').readAsStringSync(), 'original', reason: path);
    }
    expect((await serveOne('gameVersionProfile', {'name':'Clean','build':'2'})).last['code'], 0);
    expect(File('$game/Mods/Foo/Info.json').existsSync(), false);
    expect(build(), 'm2');
  });

  test('new Steam profile removes native UMM only from the new copy', () async {
    File(AppManifest.overridePath!).writeAsStringSync('"buildid" "4"');
    final umm = File('$game/ADanceOfFireAndIce.app/Contents/Resources/Data/Managed/UnityModManager/UnityModManager.dll')
      ..createSync(recursive: true);
    final profiles = InstanceProfiles(game, '4');
    profiles.createEmpty('Vanilla', local: false);
    expect(umm.existsSync(), false);
    expect(build(), 'm4');
    expect(() => profiles.createEmpty('Default', local: false), throwsArgumentError);
    profiles.save();
    profiles.restore(name: 'Default');
    expect(umm.existsSync(), true);
  });

  test('profiles isolate app patches, mods, archives and settings while saves stay shared', () async {
    File(AppManifest.overridePath!).writeAsStringSync('"AppState"\n{\n "buildid" "4"\n}\n');
    final mod=File('$game/Mods/A/settings.json')..createSync(recursive:true)..writeAsStringSync('first');
    final patch=File('$game/ADanceOfFireAndIce.app/run.sh')..writeAsStringSync('native');
    final config=File('$game/celestine/Settings/a')..createSync(recursive:true)..writeAsStringSync('on');
    final archive=File('$game/.adofai-archive/foo/bar')..createSync(recursive:true);
    final save=File('$game/User/data.sav')..writeAsStringSync('play');
    Future<void> profile(String name,{bool create=false}) async {
      expect((await serveOne('gameVersionProfile',{'build':'4','name':name,'create':create})).last['code'],0);
    }
    await profile('Course',create:true);
    final melonScript = File('$game/melonloader-launch.sh')..writeAsStringSync('melon');
    mod.writeAsStringSync('other');
    patch.deleteSync();
    config.writeAsStringSync('off');
    archive.deleteSync();
    await profile('Default');
    expect(mod.readAsStringSync(),'first');
    expect(melonScript.existsSync(), isFalse);
    expect(config.readAsStringSync(),'on');
    expect(patch.existsSync(),isTrue);
    expect(archive.existsSync(),isTrue);
    expect((await serveOne('gameVersion',{'build':'2'})).last['code'],0);
    expect(mod.existsSync(),isFalse);
    expect(config.existsSync(),isFalse);
    expect(patch.existsSync(),isFalse);
    save.writeAsStringSync('next');
    expect((await serveOne('gameVersionBack')).last['code'],0);
    expect(mod.readAsStringSync(),'first');
    await profile('Course');
    expect(melonScript.readAsStringSync(), 'melon');
    expect(config.readAsStringSync(),'off');
    expect(mod.readAsStringSync(),'other');
    expect(patch.existsSync(),isFalse);
    expect(save.readAsStringSync(),'next');
  });

  test('remove preserves profiles and saves, protects Steam and checks the active instance', () async {
    Future<int> remove(String id, bool active) async =>
        (await serveOne('gameVersionRemove', {'build': id, 'active': active})).last['code'] as int;
    for (final id in ['1', '2']) {
      expect((await serveOne('gameVersion', {'build': id})).last['code'], 0);
    }
    final save = File('$game/User/data.sav')..writeAsStringSync('save');
    final mod = File('$game/Mods/Foo/test')..createSync(recursive: true)..writeAsStringSync('mod');
    for (final id in ['4', '../User', '9', '2']) {
      expect(await remove(id, false), 1);
    }
    final removed = await serveOne('gameVersionRemove', {'build': '1', 'active': false});
    expect(removed.last['code'], 0);
    expect(removed.where((e) => e['event'] == 'log').map((e) => e['key']), contains('versionRemoved'));
    expect(build(), 'm2');
    expect(VersionSwap.instances(game).single.id, '2');
    expect(await remove('2', true), 0);
    expect(build(), 'm4');
    expect(VersionSwap.instances(game), isEmpty);
    expect(save.readAsStringSync(), 'save');
    expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
    expect(mod.readAsStringSync(), 'mod');
  });

  test('instances survive switching and activate without a second download', () async {
    for (final id in ['2', '1']) {
      expect((await serveOne('gameVersion', {'build': id})).last['code'], 0);
    }
    final v = (await serveOne('gameVersions'))[1]['data'];
    expect(v['instances'], [
      {'id': '2', 'label': '3.3.0 r147'},
      {'id': '1', 'label': '3.1.0 r141'},
    ]);
    SteamDepot.run = (_) async => fail('already installed');
    expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
    expect(build(), 'm2');
    expect((await serveOne('gameVersionBack')).last['code'], 0);
    expect(build(), 'm4');
    expect((await serveOne('gameVersion', {'build': '1'})).last['code'], 0);
    expect(build(), 'm1');
  });

  test('a Steam that never starts the download changes nothing', () async {
    SteamDepot.startWithin = const Duration(milliseconds: 20);
    SteamDepot.run = (args) async {};
    final ev = await serveOne('gameVersion', {'build': '2'});
    SteamDepot.run = _steam;
    expect(ev.last, containsPair('code', 1));
    expect(ev.where((e) => e['event'] == 'log').map((e) => e['key']), contains('versionNoSteam'));
    expect(build(), 'm4');
  });

  test('a build that is not public is refused', () async {
    for (final id in ['4', '9']) {
      final ev = await serveOne('gameVersion', {'build': id});
      expect(ev.last, containsPair('code', 1), reason: id);
    }
    expect(build(), 'm4');
  });

  test('Steam replacing the older build is reported once, and its kept files dropped', () async {
    await serveOne('gameVersion', {'build': '2'});
    File(AppManifest.overridePath!).writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"5"\n}\n');
    final r = (await serveOne('gameVersions'))[1]['data'];
    expect(r['replaced'], '3.3.0 r147');
    expect(r['older'], isNull);
    expect(Directory(VersionSwap.dir(game)).existsSync(), isFalse);
    expect((await serveOne('gameVersions'))[1]['data']['replaced'], isNull);
  });

  test('a mod made for an older public build is pointed at it', () async {
    File(AppManifest.overridePath!).writeAsStringSync('"AppState"\n{\n\t"buildid"\t\t"3"\n}\n');
    final ev = await serveOne('catalog', const {}, Catalog.merge([const Mod(id: 'Foo', slug: 'foo', url: 'u', version: '1.0')], []));
    final foo = (ev[1]['data']['entries'] as List).firstWhere((e) => e['slug'] == 'foo', orElse: () => null);
    expect(foo, isNotNull);
    expect(foo['advice']['kind'], 'wait');
    expect(foo['advice']['older'], {'id': '2', 'build': '3.3.0 r147'});
  });

  test("a switch signs the build it brings in, and going back signs Steam's, with this machine's certificate", () async {
    final signed = <String>[];
    GameSigning.runOverride = (exe, args) {
      final tool = '${p.basename(exe)} ${args.first}';
      if (tool == 'security create-keychain') File(args.last).createSync(recursive: true);
      if (tool == 'codesign --force') {
        signed.add('${args.last} ${File('${args.last}/Contents/build').readAsStringSync().trim()}');
      }
      return switch (tool) {
        'security find-certificate' => ProcessResult(0, 0, 'SHA-1 hash: ${'AB' * 20}\n', ''),
        'security list-keychains' when !args.contains('-s') => ProcessResult(0, 0, '    "/login.keychain-db"\n', ''),
        _ => ProcessResult(0, 0, '', ''),
      };
    };
    // Real programs, as Steam's builds have: a test game's text one is never signed.
    void machO(String dir) => File('/usr/bin/true').copySync('$dir/ADanceOfFireAndIce.app/Contents/MacOS/ADanceOfFireAndIce');
    machO(game);
    SteamDepot.run = (args) async {
      await _steam(args);
      machO('${SteamDepot.steam}/$_content');
    };
    final app = '$game/ADanceOfFireAndIce.app';
    expect((await serveOne('gameVersion', {'build': '2'})).last['code'], 0);
    expect(signed, ['$app m2']);
    expect((await serveOne('gameVersionBack')).last['code'], 0);
    expect(signed, ['$app m2', '$app m4']);
  }, skip: Platform.isMacOS ? false : 'signing is for macOS');
}
