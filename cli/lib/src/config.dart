import 'dart:convert';
import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:path/path.dart' as p;

/// User settings in `$XDG_CONFIG_HOME/amm/config.json` (else
/// `~/.config/amm/config.json`).
class Config {
  Method get defaultMethod => _chosen ?? Method.celestine;
  set defaultMethod(Method m) => _chosen = m;
  Method? _chosen;

  /// Whether amm updates itself and the GUI before a command, once a day.
  bool autoUpdate = true;

  /// When amm last looked for a release on its own.
  DateTime? lastUpdateCheck;

  /// The game folder the player chose, searched before Steam's libraries.
  String? gamePath;

  /// Where [load] read from, so [save] writes back to the same place.
  Map<String, String>? _env;

  static String path({Map<String, String>? env}) {
    env ??= Platform.environment;
    final xdg = env['XDG_CONFIG_HOME'];
    final base = xdg != null && xdg.isNotEmpty
        ? xdg
        : p.join(env['HOME'] ?? '', '.config');
    return p.join(base, 'amm', 'config.json');
  }

  /// A missing or corrupt file gives the defaults.
  static Config load({Map<String, String>? env}) {
    final c = Config().._env = env;
    try {
      final j =
          jsonDecode(File(path(env: env)).readAsStringSync())
              as Map<String, dynamic>;
      // Older versions wrote "default": "ml" whether or not it was chosen.
      final old = j['default'] as String? ?? '';
      c._chosen = Method.parse(
        j['loader'] as String? ?? (old == 'ml' ? '' : old),
      );
      c.autoUpdate = j['autoUpdate'] as bool? ?? true;
      c.lastUpdateCheck = DateTime.tryParse(
        j['lastUpdateCheck'] as String? ?? '',
      );
      c.gamePath = j['gamePath'] as String?;
    } catch (_) {}
    return c;
  }

  void save({Map<String, String>? env}) {
    final f = File(path(env: env ?? _env));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(
      jsonEncode({
        'loader': ?_chosen?.name,
        'autoUpdate': autoUpdate,
        if (lastUpdateCheck != null)
          'lastUpdateCheck': lastUpdateCheck!.toUtc().toIso8601String(),
        'gamePath': ?gamePath,
      }),
    );
  }
}
