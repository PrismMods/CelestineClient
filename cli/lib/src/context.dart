import 'package:cmm_core/cmm_core.dart';

import 'config.dart';
import 'out.dart';

typedef RunScript =
    Future<int> Function({
      required ScriptCall call,
      required void Function(LogLevel, String) onLog,
      required void Function(String) onSubtitle,
    });

/// What every command needs; tests replace the pieces.
class Ctx {
  final Out out;
  final Config config;
  final Future<GameFacts> Function() facts;
  final RunScript runScript;
  final Future<Catalog> Function() catalog;
  final bool yes;

  /// The GUI's answer to "move mods from UMMMods/ back to Mods/?"; null asks.
  final bool? moveMods;

  Ctx({
    Out? out,
    Config? config,
    Future<GameFacts> Function()? facts,
    RunScript? runScript,
    Future<Catalog> Function()? catalog,
    this.yes = false,
    this.moveMods,
  }) : out = out ?? Out.std(),
       config = config ??= Config.load(),
       facts = facts ?? (() => GameFacts.detect(custom: config!.gamePath)),
       runScript = runScript ?? ScriptRunner.run,
       catalog = catalog ?? Catalog.load;

  Ctx copyWith({
    Out? out,
    bool? yes,
    bool? moveMods,
    Future<GameFacts> Function()? facts,
  }) => Ctx(
    out: out ?? this.out,
    config: config,
    facts: facts ?? this.facts,
    runScript: runScript,
    catalog: catalog,
    yes: yes ?? this.yes,
    moveMods: moveMods ?? this.moveMods,
  );
}
