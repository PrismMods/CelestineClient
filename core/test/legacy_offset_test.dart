import 'dart:convert';
import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  GamePaths.linuxBuild = false;
  late Directory tmp;
  late String game;
  late List<double> prefs;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('legacyoffset');
    game = tmp.path;
    prefs = [];
    LegacyOffset.setPreference = (_, s) => prefs.add(s);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void build(String dll) => File(p.join(GamePaths.managedIn(p.join(game, GamePaths.appUnit)), 'Assembly-CSharp.dll'))
    ..createSync(recursive: true)
    ..writeAsStringSync(dll);
  File save() => File(p.join(game, 'User', 'data.sav'));
  void session(double offset) => save()
    ..createSync(recursive: true)
    ..writeAsStringSync('\uFEFF{\n"version":51,\n"offset":$offset,\n"calibrationPresets":[]\n}');
  num offset() => (jsonDecode(save().readAsStringSync()) as Map)['offset'] as num;

  test('only builds without per-device calibration', () {
    build('...get_calibration_i...');
    expect(LegacyOffset(game).applies, isFalse);
    build('...calibration_i...');
    expect(LegacyOffset(game).applies, isTrue);
  });

  test('each device gets back the offset its last session left', () {
    final o = LegacyOffset(game);
    session(0.1);
    o.beforeLaunch('MacBook Pro Speakers');
    expect(prefs, [0.1], reason: "a new device starts from the save's, which 1.8.0 does not read itself");
    session(0.12); // calibrated on the speakers
    o.beforeLaunch('External Headphones');
    expect(offset(), 0.12, reason: 'nothing known for the headphones yet');
    session(0.05); // calibrated on the headphones
    o.beforeLaunch('MacBook Pro Speakers');
    expect(offset(), 0.12);
    expect(prefs.last, 0.12);
    expect(save().readAsBytesSync().take(3), [0xef, 0xbb, 0xbf]);
    expect(save().readAsStringSync().split('\n').length, 5, reason: 'only the number changes');
    o.beforeLaunch('External Headphones');
    expect(offset(), 0.05);
    o.beforeLaunch(null);
    expect(offset(), 0.05, reason: 'an unknown device changes nothing');
    session(0.3);
    o.beforeLaunch('MacBook Pro Speakers');
    expect(offset(), 0.12, reason: 'a session from an unknown device is filed under none');
  });

  test('a save it cannot read is left alone', () {
    save()
      ..createSync(recursive: true)
      ..writeAsStringSync('save');
    LegacyOffset(game).beforeLaunch('MacBook Pro Speakers');
    expect(save().readAsStringSync(), 'save');
    expect(prefs, isEmpty);
  });
}
