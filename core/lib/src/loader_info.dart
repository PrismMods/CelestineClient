import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'game_state.dart';
import 'models.dart';
import 'platform/game_paths.dart';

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
        version: dllVersion(at('celestine/Celestine.Core.dll')),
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

/// The file version of the DLL at [path], without a fourth number that is 0;
/// null when it is missing or has none.
String? dllVersion(String path) {
  try {
    return _fileVersion
        .firstMatch(latin1.decode(File(path).readAsBytesSync()))?[1]!
        .replaceAll('\x00', '')
        .replaceFirstMapped(RegExp(r'^(\d+\.\d+\.\d+)\.0$'), (m) => m[1]!);
  } on FileSystemException {
    return null;
  }
}
