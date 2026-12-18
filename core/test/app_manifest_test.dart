import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late String game;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('appmanifest');
    game = p.join(tmp.path, 'steamapps', 'common', 'A Dance of Fire and Ice');
    Directory(game).createSync(recursive: true);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void acf(String body) => File(p.join(tmp.path, 'steamapps', 'appmanifest_977950.acf')).writeAsStringSync(body);

  test('reads buildid and the mounted branch', () async {
    acf('"AppState"\n{\n\t"appid"\t\t"977950"\n\t"buildid"\t\t"26835838"\n\t"InstalledDepots"\n\t{\n'
        '\t\t"977951"\n\t\t{\n\t\t\t"manifest"\t\t"1"\n\t\t}\n\t}\n'
        '\t"UserConfig"\n\t{\n\t\t"BetaKey"\t\t"beta"\n\t}\n'
        '\t"MountedConfig"\n\t{\n\t\t"BetaKey"\t\t"alpha"\n\t}\n}\n');
    final b = await AppManifest.read(game);
    expect(b!.buildId, '26835838');
    expect(b.branch, 'alpha', reason: 'the installed files follow MountedConfig; UserConfig is what was asked for');
  });

  test('no branch config means public', () async {
    acf('"AppState"\n{\n\t"buildid"\t\t"15800211"\n}\n');
    final b = await AppManifest.read(game);
    expect((b!.buildId, b.branch), ('15800211', 'public'));
  });

  test('UserConfig alone names the branch', () async {
    acf('"AppState"\n{\n\t"buildid"\t\t"1"\n\t"UserConfig"\n\t{\n\t\t"BetaKey"\t\t"alpha"\n\t}\n}\n');
    expect((await AppManifest.read(game))!.branch, 'alpha');
  });

  test('missing file gives null', () async {
    expect(await AppManifest.read(game), isNull);
  });
}
