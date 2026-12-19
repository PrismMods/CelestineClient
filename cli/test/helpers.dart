import 'dart:io';

import 'package:cmm/src/config.dart';
import 'package:cmm/src/context.dart';
import 'package:cmm/src/out.dart';
import 'package:cmm_core/cmm_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// A sandbox every CLI test builds its [Ctx] from. It points the game path
/// and Steam folders at a temp dir, records script calls instead of running
/// them, and fails the test if anything touches the network. Teardown resets
/// the overrides.
class TestEnv {
  final Directory tmp;
  final Directory game;
  final StringBuffer sink = StringBuffer();

  /// Every script a command asked to run, in order.
  final List<ScriptCall> calls = [];

  /// The exit code the fake `runScript` returns.
  int scriptExit = 0;

  /// Called as a script would start.
  void Function()? onScript;

  /// Times the default [httpClient] was used; any is a test failure.
  int httpCalls = 0;

  TestEnv._(this.tmp) : game = Directory('${tmp.path}/game')..createSync();

  Map<String, String> get configEnv => {
    'XDG_CONFIG_HOME': '${tmp.path}/config',
  };

  /// Facts for the temp game: v3 on Apple Silicon with the arm64 slice, no
  /// loader, unless told otherwise.
  GameFacts facts({
    String os = 'macos',
    bool found = true,
    String? gamePath,
    String? version = '3.4.0',
    int? major = 3,
    bool appleSilicon = true,
    bool hasArm64Slice = true,
    LoaderKind loader = LoaderKind.none,
  }) => GameFacts(
    os: os,
    found: found,
    gamePath: gamePath ?? game.path,
    version: version,
    major: major,
    appleSilicon: appleSilicon,
    hasArm64Slice: hasArm64Slice,
    loader: loader,
  );

  /// [catalogError], when set, is what loading the catalog throws.
  Ctx ctx({
    GameFacts? facts,
    bool yes = true,
    Catalog? catalog,
    Object? catalogError,
    Config? config,
  }) => Ctx(
    out: Out(sink: sink),
    config: config ?? Config.load(env: configEnv),
    facts: () async => facts ?? this.facts(),
    runScript: ({required call, required onLog, required onSubtitle}) async {
      calls.add(call);
      onScript?.call();
      return scriptExit;
    },
    catalog: () async =>
        catalogError == null ? catalog ?? Catalog([]) : throw catalogError,
    yes: yes,
  );
}

/// Puts a game in the folder that can be started without Steam here.
void fakeGame(TestEnv env) => Platform.isMacOS
    ? Directory('${env.game.path}/ADanceOfFireAndIce.app').createSync()
    : File('${env.game.path}/ADanceOfFireAndIce').createSync();

/// Makes Steam look hung: told to quit and logged off long ago, yet running.
void hangSteam(TestEnv env) {
  final past = DateTime(2026, 12, 1, 12, 5);
  for (final (name, text) in [
    ('console_log', '[2026-12-01 12:00:00] ExecuteSteamURL: "steam://exit"'),
    ('connection_log', '[2026-12-01 12:00:02] [Logged Off, 0, 0] [U:1:1] x'),
  ]) {
    File('${env.tmp.path}/steam/logs/$name.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('$text\n')
      ..setLastModifiedSync(past);
  }
  SteamConfig.overrideRunning(true, started: DateTime(2026, 12));
}

TestEnv testEnv() {
  final env = TestEnv._(Directory.systemTemp.createTempSync('amm_cli'));
  GamePaths.overrideGamePath(env.game.path);
  SteamConfig.overrideRoots(['${env.tmp.path}/steam']);
  // Never close or start the real Steam client.
  SteamConfig.overrideRunning(false);
  // Nor ask whether the real game is running.
  GameProcess.overrideRunning(false);
  // Nor read this machine's game logs.
  LoadReport.pathsOverride = [];
  // Nor sign a game with this machine's certificate, or touch its keychains.
  GameSigning.dirOverride = '${env.tmp.path}/signing';
  GameSigning.runOverride = (exe, args) => ProcessResult(0, 1, '', 'no signing in tests');
  httpClient = MockClient((req) async {
    env.httpCalls++;
    throw TestFailure('unexpected network call: ${req.url}');
  });
  addTearDown(() {
    GamePaths.overrideGamePath(null);
    SteamConfig.overrideRoots(null);
    SteamConfig.overrideRunning(null);
    GameProcess.overrideRunning(null);
    LoadReport.pathsOverride = null;
    GameSigning.dirOverride = null;
    GameSigning.runOverride = null;
    httpClient = http.Client();
    env.tmp.deleteSync(recursive: true);
    expect(env.httpCalls, 0, reason: 'a test used the network');
  });
  return env;
}
