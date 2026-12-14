import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'game_state.dart';
import 'install/celestine_loader.dart';
import 'install/install_scripts.dart';
import 'install/mod_downloader.dart';
import 'install/neoumm_loader.dart';
import 'models.dart';
import 'net.dart';
import 'platform/game_paths.dart';
import 'release.dart';

/// Whose build of a loader it is: the project's own, kkorenn's modified copy
/// (github.com/kkorenn), NeoUMM, or PrismMods' Celestine.
enum LoaderCopy { official, kkorenn, neoumm, prism }

/// The copy the install scripts put in for [m] on macOS and Linux.
LoaderCopy offeredCopy(Method m) => switch (m) {
  // Official MelonLoader has no Apple Silicon build.
  Method.ml => LoaderCopy.kkorenn,
  Method.native || Method.rosetta => LoaderCopy.official,
  Method.celestine => LoaderCopy.prism,
  Method.neoumm => LoaderCopy.neoumm,
};

/// The installed loader's version and copy, read from its own files; null
/// where they don't say.
({String? version, LoaderCopy? copy}) loaderInfo(GameFacts f) {
  if (!f.found) return (version: null, copy: null);
  String at(String rel) => p.join(f.gamePath, rel);
  switch (f.loader) {
    case LoaderKind.celestine:
      return (
        version: dllVersion(at('celestine/Celestine.Core.dll'), whole: true),
        copy: LoaderCopy.prism,
      );
    case LoaderKind.melonLoader:
      final version =
          dllVersion(at('MelonLoader/net35/MelonLoader.dll')) ??
          dllVersion(at('MelonLoader/net6/MelonLoader.dll'));
      // Only the install scripts write this file; another copy put over
      // theirs no longer matches it.
      final ours = _text(at('MelonLoader/MelonLoader.version'))?.trim();
      return (
        version: version,
        copy: version != null && ours == version ? LoaderCopy.kkorenn : null,
      );
    case LoaderKind.none:
      return (version: null, copy: null);
    case LoaderKind.neoumm:
      return (
        version: dllVersion(at('UnityModManager/UnityModManager.dll')),
        copy: LoaderCopy.neoumm,
      );
    case LoaderKind.umm:
      final dir = p.join(GamePaths.dataDir, 'Managed', 'UnityModManager');
      final version = dllVersion(p.join(dir, 'UnityModManager.dll'));
      // NeoUMM brings its own BepInEx; UMM has none.
      if (File(p.join(dir, 'BepInEx.dll')).existsSync()) {
        return (version: version, copy: LoaderCopy.neoumm);
      }
      // Official UMM starts ADOFAI's mods from the game's own code; kkorenn's
      // installer, which native UMM used to come from, writes the Unity entry
      // point there instead.
      final start = RegExp(
        r'<StartingPoint>\s*\[([^\]]+)\]',
      ).firstMatch(_text(p.join(dir, 'Config.xml')) ?? '')?[1];
      return (
        version: version,
        copy: switch (start) {
          'Assembly-CSharp.dll' => LoaderCopy.official,
          'UnityEngine.CoreModule.dll' => LoaderCopy.kkorenn,
          _ => null,
        },
      );
  }
}

/// The newer version that installing [f]'s loader again would bring, read from
/// where the install gets it; null when there is none. Throws when that can't
/// be reached.
// ponytail: UMM and Celestine are downloaded (3 MB) to read their version;
// neither source states it otherwise.
Future<String?> loaderUpdate(GameFacts f) async {
  final now = loaderInfo(f).version;
  final m = switch (f.loader) {
    LoaderKind.none => null,
    LoaderKind.umm => Method.rosetta, // either UMM method: same source
    LoaderKind.melonLoader => Method.ml,
    LoaderKind.celestine => Method.celestine,
    LoaderKind.neoumm => Method.neoumm,
  };
  if (now == null || m == null) return null;
  final newest = await newestLoader(m, f);
  return newest != null && isNewerVersion(newest, now) ? newest : null;
}

/// The version installing [m] would put on [f]'s game.
Future<String?> newestLoader(Method m, GameFacts f) async => switch (m) {
  Method.neoumm => await NeoUmmLoader.latest(),
  Method.celestine => _versionInZip(await CelestineLoader.download(f.os) ?? const [], 'Celestine.Core.dll', whole: true),
  // Both UMM scripts fetch adof.ai/umm.
  Method.native || Method.rosetta => _versionInZip(await ModDownloader.download('https://adof.ai/umm'), 'UnityModManager.dll'),
  Method.ml => await _scriptedMelon(f),
};

/// The MelonLoader version the install script names.
Future<String?> _scriptedMelon(GameFacts f) async {
  final script = InstallScripts.install(Method.ml, os: f.os, gamePath: f.gamePath);
  if (script == null) return null;
  final r = await httpClient.get(Uri.parse(script.url)).timeout(const Duration(seconds: 8));
  return RegExp(
    r'''^\$?Melon_?Version *= *["']([0-9.]+)["']''',
    caseSensitive: false,
    multiLine: true,
  ).firstMatch(r.body)?[1];
}

String? _versionInZip(List<int> zip, String dll, {bool whole = false}) {
  for (final f in zip.isEmpty ? const <ArchiveFile>[] : ZipDecoder().decodeBytes(zip)) {
    if (f.isFile && p.posix.basename(f.name.replaceAll(r'\', '/')) == dll) {
      return _versionIn(f.content as List<int>, whole: whole);
    }
  }
  return null;
}

String? _text(String path) {
  try {
    return File(path).readAsStringSync();
  } on FileSystemException {
    return null;
  }
}

// "FileVersion" in a DLL's version resource (UTF-16), and the number after it.
final _fileVersion = RegExp(
  '${'FileVersion'.split('').map((c) => '$c\x00').join()}(?:\x00\x00)+((?:[0-9.]\x00)+)',
);

/// The file version of the DLL at [path], without a fourth number that is 0
/// unless [whole] (Celestine numbers in four parts); null when it is missing
/// or has none.
String? dllVersion(String path, {bool whole = false}) {
  try {
    return _versionIn(File(path).readAsBytesSync(), whole: whole);
  } on FileSystemException {
    return null;
  }
}

String? _versionIn(List<int> dll, {bool whole = false}) {
  final v = _fileVersion.firstMatch(latin1.decode(dll))?[1]!.replaceAll('\x00', '');
  return whole ? v : v?.replaceFirstMapped(RegExp(r'^(\d+\.\d+\.\d+)\.0$'), (m) => m[1]!);
}
