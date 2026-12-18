import 'dart:io';

import 'game_versions.dart';
import 'install/celestine_loader.dart';
import 'install/neoumm_loader.dart';
import 'mod_store.dart';
import 'models.dart';
import 'record.dart';
import 'platform/game_paths.dart';
import 'platform/steam_config.dart';
import 'package:path/path.dart' as p;

enum LoaderKind { none, melonLoader, umm, celestine, neoumm }

/// The loader [m] installs.
LoaderKind loaderOf(Method m) => switch (m) {
  Method.ml => LoaderKind.melonLoader,
  Method.native || Method.rosetta => LoaderKind.umm,
  Method.celestine => LoaderKind.celestine,
  Method.neoumm => LoaderKind.neoumm,
};

/// Which loader the game starts with, from the files present and the one
/// Steam's launch options name ([launch]). Celestine or NeoUMM can sit beside
/// MelonLoader; the launch options pick which one runs. Those two share a
/// start script, so only one of them is ever there.
LoaderKind pickLoader({
  required bool celestine,
  required bool melon,
  required bool umm,
  bool neoumm = false,
  LoaderKind? launch,
}) {
  final own = neoumm
      ? LoaderKind.neoumm
      : celestine
      ? LoaderKind.celestine
      : null;
  if (own != null && (launch == own || !melon && !umm)) return own;
  return melon
      ? LoaderKind.melonLoader
      : umm
      ? LoaderKind.umm
      : LoaderKind.none;
}

/// A snapshot of the machine and game, the input to the method rules.
class GameFacts {
  final String os;
  final bool found;
  final String gamePath;
  final String? version;
  final int? major;
  final bool appleSilicon;
  final bool hasArm64Slice;
  final LoaderKind loader;

  const GameFacts({
    required this.os,
    required this.found,
    required this.gamePath,
    required this.version,
    required this.major,
    required this.appleSilicon,
    required this.hasArm64Slice,
    required this.loader,
  });

  bool get isV2 => major == 2;
  bool get canTestCelestine => os == 'macos' &&
      ((major == 1 && (version == '1.8.0' || version == '1.16.0')) || (isV2 && version == '2.9.8'));

  /// Runs game discovery ([custom] first, see [GamePaths.detect]), then reads the current state from [GamePaths].
  static Future<GameFacts> detect({String? custom}) async {
    await GamePaths.detect(custom: custom);
    final version = await GamePaths.detectGameVersion();
    final saved = GamePaths.editor == null ? null : AmmRecord.load(GamePaths.gamePath, readOnly: true).method;
    return GameFacts(
      os: Platform.operatingSystem,
      found: GamePaths.gameExists(),
      gamePath: GamePaths.gamePath,
      version: version,
      major: Platform.isMacOS ? int.tryParse(RegExp(r'^\d+').stringMatch(version ?? '') ?? '') : await GamePaths.detectGameMajor(),
      appleSilicon: GamePaths.isAppleSilicon(),
      hasArm64Slice: GamePaths.hasArm64Slice(),
      loader: pickLoader(
        celestine: CelestineLoader.present(GamePaths.gamePath),
        melon: GamePaths.hasMelonLoader(),
        umm: GamePaths.isUMMInstalled(),
        neoumm: NeoUmmLoader.present(GamePaths.gamePath),
        launch: GamePaths.editor == null ? SteamConfig.launchLoader() : saved == null ? null : loaderOf(saved),
      ),
    );
  }
}

sealed class Decision {
  const Decision();
}

/// Install with [method]; if [confirm] is set, ask the user first.
class Proceed extends Decision {
  final Method method;
  final String? confirm;
  const Proceed(this.method, {this.confirm});
}

class Refuse extends Decision {
  final String message;
  const Refuse(this.message);
}

/// Decides which method may be used, where `requested ?? fallback` is the
/// wanted one.
Decision resolveInstall(
  GameFacts f, {
  Method? requested,
  required Method fallback,
}) {
  final m = requested ?? fallback;
  if (f.os != 'macos' && f.os != 'linux') {
    return const Refuse('final supports macOS and Linux only.');
  }
  if (f.os == 'linux') {
    return switch (m) {
      Method.ml || Method.celestine || Method.neoumm => Proceed(m),
      // UMM's own installer patches the x64 game; it runs under mono.
      Method.rosetta => const Proceed(
        Method.rosetta,
        confirm: 'UMM on Linux patches the game with UMM\'s own installer, '
            'which needs mono and expect. It is untested. Continue?',
      ),
      Method.native =>
        const Refuse('On Linux use --celestine, --ml (MelonLoader), --neoumm or --umm (UMM).'),
    };
  }
  if (f.major == 1 && m == Method.celestine) {
    if (!f.canTestCelestine || requested != Method.celestine) {
      return const Refuse('On ADOFAI 1.x, only 1.8.0 and 1.16.0 have an experimental Celestine option. Select it explicitly.');
    }
  }
  // The 2.9.8 trial is opt-in. Keep the normal architecture checks below.
  if (f.isV2 && !(f.canTestCelestine && requested == Method.celestine)) {
    if (requested != null && requested != Method.rosetta) {
      return const Refuse(
        'MelonLoader, native UMM, Celestine and NeoUMM are untested on game v2. '
        'Use --rosetta.',
      );
    }
    return const Proceed(Method.rosetta);
  }
  if (m == Method.native && !f.appleSilicon) {
    return const Refuse('Native UMM needs an Apple Silicon Mac.');
  }
  // Celestine starts an x64-only 1.x build (1.8.0) under Rosetta by itself.
  if (m != Method.rosetta &&
      !(m == Method.celestine && f.major == 1) &&
      f.appleSilicon &&
      !f.hasArm64Slice) {
    if (f.major == 1 || VersionSwap.hasState(f.gamePath)) {
      return const Refuse('This binary has no arm64 support. Check the saved build in the Loader tab.');
    }
    return const Refuse(
      'The game has lost its arm64 slice. Verify game files in Steam '
      '(steam://validate/977950), then try again.',
    );
  }
  if (m == Method.rosetta) {
    return Proceed(
      Method.rosetta,
      // An Intel Mac runs the x64 game as is: the same patch, no Rosetta.
      confirm: f.major == 1 ? 'Unity Mod Manager is untested on this game version. Continue?'
          : VersionSwap.hasState(f.gamePath) ? 'This may change the game executable. Restore the saved build in the Loader tab to undo the change. Continue?' :
          f.appleSilicon
          ? 'UMM under Rosetta is untested on game v3. It strips the arm64 '
                'slice, so you must verify game files in Steam before --ml or '
                '--native work again. Continue?'
          : 'UMM via the classic patch is untested on game v3. Continue?',
    );
  }
  return Proceed(m);
}

/// Guesses the method of an existing install from the loader found.
Method inferMethod({
  required LoaderKind loader,
  required bool isV2,
  required bool appleSilicon,
  required bool hasArm64Slice,
}) {
  if (loader == LoaderKind.celestine) return Method.celestine;
  if (loader == LoaderKind.neoumm) return Method.neoumm;
  if (loader == LoaderKind.umm) {
    return isV2 || !appleSilicon || !hasArm64Slice
        ? Method.rosetta
        : Method.native;
  }
  return Method.ml;
}

/// The method of an existing install: [recorded] when it agrees with the
/// loader on disk, else [inferMethod]'s guess.
Method installedMethod({
  required Method? recorded,
  required LoaderKind loader,
  required bool isV2,
  required bool appleSilicon,
  required bool hasArm64Slice,
}) {
  if (recorded != null && loaderOf(recorded) == loader) return recorded;
  return inferMethod(
    loader: loader,
    isV2: isV2,
    appleSilicon: appleSilicon,
    hasArm64Slice: hasArm64Slice,
  );
}

const _ummDoorstop = [
  'ADanceOfFireAndIce.app/umm-run.sh',
  'ADanceOfFireAndIce.app/libdoorstop.dylib',
];

/// The installed loader's files that are absent under the game folder.
List<String> missingLoaderFiles(GameFacts f) {
  final lib = f.os == 'macos' ? 'dylib' : 'so';
  return [
    for (final n in switch (f.loader) {
      LoaderKind.melonLoader => [
        'MelonLoader',
        'setup_helper.sh',
        'UMMMods',
        'MelonLoader.Bootstrap.$lib',
        // UMM mods load through it; its installer can fail to download it.
        if (ModStore.findUmmMods(p.join(f.gamePath, 'UMMMods')).isNotEmpty &&
            !File(p.join(f.gamePath, 'Plugins', 'UMMCompat.dll')).existsSync())
          'Plugins/UMMBridge.dll',
      ],
      LoaderKind.celestine => [
        'celestine/Celestine.Core.dll',
        'celestine/0Harmony.dll',
        'run.sh',
        'libdoorstop.$lib',
      ],
      LoaderKind.neoumm => [
        'UnityModManager/UnityModManager.dll',
        'UnityModManager/0Harmony.dll',
        'libdoorstop.$lib',
      ],
      // UMM patched in by an older version of this app has neither.
      LoaderKind.umm when f.os == 'macos' && _ummDoorstop.any((n) => File(p.join(f.gamePath, n)).existsSync()) =>
        _ummDoorstop,
      _ => const <String>[],
    })
      if (FileSystemEntity.typeSync(p.join(f.gamePath, n)) ==
          FileSystemEntityType.notFound)
        n,
  ];
}
