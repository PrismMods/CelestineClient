import 'dart:io';

import 'package:amm/src/gui_launch.dart';
import 'package:amm/src/update_command.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late TestEnv env;
  setUp(() {
    env = testEnv();
    final apps = appFolders;
    appFolders = () => ['${env.tmp.path}/none'];
    addTearDown(() => appFolders = apps);
  });

  test('launchGui reports where to download when the app is missing', () async {
    final code = await launchGui(
      env.ctx(),
      run: (exe, args, {detached = false}) async => 1,
    );
    expect(code, 1);
    expect(
      env.sink.toString(),
      contains('https://github.com/sbrothers7/CelestineClient/releases/latest'),
    );
  }, skip: Platform.isMacOS ? false : 'macOS: open fails when not installed');

  test('launchGui opens the bundle id on macOS', () async {
    final calls = <List<String>>[];
    final code = await launchGui(
      env.ctx(),
      run: (exe, args, {detached = false}) async {
        calls.add([exe, ...args]);
        return 0;
      },
    );
    expect(code, 0);
    expect(calls.single, ['open', '-b', 'com.sbrothers.adofaiModInstaller']);
  }, skip: Platform.isMacOS ? false : 'macOS only');

  test('launchGui on Linux says so when no menu entry exists', () async {
    final code = await launchGui(
      env.ctx(),
      run: (exe, args, {detached = false}) async => 0,
    );
    expect(code, 1);
    expect(env.sink.toString(), contains('releases/latest'));
  }, skip: Platform.isLinux ? false : 'Linux only');
}
