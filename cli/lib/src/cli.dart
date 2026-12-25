import 'dart:convert';
import 'dart:io';

import 'package:cmm_core/cmm_core.dart';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'backend/jobs.dart';
import 'backend/server.dart';
import 'context.dart';
import 'doctor.dart';
import 'history_commands.dart';
import 'loader_commands.dart';
import 'mod_commands.dart';
import 'pending_commands.dart';
import 'report_command.dart';
import 'tui.dart';
import 'update_command.dart';

const _usage = '''
Usage: cmm <command> [options]

Commands:
  install [--<loader>]                        Install a mod loader
  reinstall [--<loader>]                      Reinstall the loader
      [--dry-run]                             ...only show what it would do
  uninstall                                   Remove the loader
  default [<loader>]                          Show or set the default method
  status                                      Show the game, loader and mods
  list (-l)                                   List installed mods
  search (-s) [<query>]                       Search the mod catalog (all if no query)
  install --mod <slug>... (mi)                Install mods
      [--beta | --branch <name>]              ...from a modlist.org branch
  mr <name>... [--keep]                       Remove mods
  restore <name>                              Turn an archived mod back on
  upgrade [<name>...]                         Upgrade mods
  history                                     List undoable mod changes
  revert <number>                             Undo a change (and later ones)
  pending [apply [--wait|--restart] | clear | cancel <n>]  Changes queued while the game ran
  quit                                        Quit the game
  doctor [--fix]                              Check the installation; --fix repairs it
  failed                                      Mods that failed in the last launch
  report [--note <text>] [--discord <name>]   Send your logs to the developer
  update                                      Update the CLI, TUI and GUI app
  auto-update [on|off]                        Show or set automatic updates
  tui                                         Interactive mode
  help                                        Show this help

<loader> is celestine, ml (MelonLoader), neoumm (NeoUMM), native (native UMM)
or umm. --umm is the classic UMM patch, another name for --rosetta. Only an Apple
Silicon Mac runs it under Rosetta.

cmm updates itself and the GUI once a day before a command; turn that off
with `cmm auto-update off` or CMM_NO_AUTO_UPDATE=1.

Global flags: -y/--yes (skip confirmations), -h/--help''';

/// The help text, for tests.
String get usageText => _usage;

const _methodFlags = ['ml', 'native', 'rosetta', 'umm', 'celestine', 'neoumm'];

/// Rewrites the short aliases in the first position.
List<String> normalize(List<String> argv) {
  if (argv.isEmpty) return argv;
  final first = switch (argv.first) {
    '-l' => ['list'],
    '-s' => ['search'],
    'mi' || 'modinstall' => ['install', '--mod'],
    final other => [other],
  };
  return [...first, ...argv.skip(1)];
}

ArgParser _parser() {
  ArgParser cmd([List<String> flags = const []]) {
    final a = ArgParser()
      ..addFlag('yes', abbr: 'y', negatable: false)
      ..addFlag('help', abbr: 'h', negatable: false);
    for (final f in flags) {
      a.addFlag(f, negatable: false);
    }
    return a;
  }

  return ArgParser()
    ..addFlag('yes', abbr: 'y', negatable: false)
    ..addFlag('help', abbr: 'h', negatable: false)
    ..addCommand(
      'install',
      cmd([..._methodFlags, 'mod', 'beta', 'dry-run'])..addOption('branch'),
    )
    ..addCommand('reinstall', cmd([..._methodFlags, 'dry-run']))
    ..addCommand('uninstall', cmd())
    ..addCommand('default', cmd())
    ..addCommand('status', cmd())
    ..addCommand('list', cmd())
    ..addCommand('search', cmd())
    ..addCommand('mr', cmd(['keep']))
    ..addCommand('restore', cmd())
    ..addCommand('upgrade', cmd())
    ..addCommand('history', cmd())
    ..addCommand('revert', cmd())
    ..addCommand('pending', cmd(['wait', 'restart']))
    ..addCommand('quit', cmd())
    ..addCommand('failed', cmd())
    ..addCommand('doctor', cmd(['fix']))
    ..addCommand(
      'report',
      cmd()
        ..addOption('note')
        ..addOption('discord'),
    )
    ..addCommand(
      'update',
      cmd(['gui-only', 'relaunch'])
        ..addOption('wait-pid')
        ..addOption('app'),
    )
    ..addCommand('auto-update', cmd())
    ..addCommand('tui', cmd())
    ..addCommand('backend', cmd())
    ..addCommand('help', cmd());
}

Future<int> runCli(List<String> argv, {Ctx Function(bool yes)? makeCtx}) async {
  if (!Platform.isMacOS && !Platform.isLinux) {
    stderr.writeln('cmm supports macOS and Linux only.');
    return 1;
  }
  int usageError(String msg) {
    stderr.writeln('$msg\n\n$_usage');
    return 2;
  }

  final ArgResults top;
  try {
    top = _parser().parse(normalize(argv));
  } on FormatException catch (e) {
    return usageError(e.message);
  }
  final cmd = top.command;
  if (cmd == null || cmd.name == 'help' || top['help'] as bool) {
    if (cmd == null && top.rest.isNotEmpty) {
      return usageError('Unknown command "${top.rest.first}".');
    }
    stdout.writeln(_usage);
    return 0;
  }
  if (cmd['help'] as bool) {
    stdout.writeln(_usage);
    return 0;
  }
  final methods = [
    for (final m in _methodFlags)
      if (cmd.options.contains(m) && cmd[m] as bool) m,
  ];
  if (methods.length > 1) {
    return usageError('Use only one of --ml, --native, --rosetta, --umm, --celestine, --neoumm.');
  }
  final yes = (top['yes'] as bool) || (cmd['yes'] as bool);
  final name = cmd.name!;
  // The TUI's prompts are always asked; -y must not answer them.
  final c = (makeCtx ?? (yes) => Ctx(yes: yes))(yes && name != 'tui');
  final method = methods.isEmpty ? null : Method.parse(methods.first);
  final mod = cmd.options.contains('mod') && cmd['mod'] as bool;
  // The TUI checks on its own, before it takes over the screen.
  if (!const {'update', 'auto-update', 'tui', 'backend'}.contains(name) &&
      await autoUpdate(c)) {
    return relaunch(argv);
  }
  // One catalog fetch per backend session; a failure is not kept.
  Future<Catalog>? loading;
  Future<Catalog> catalog() {
    final f = loading ??= Catalog.load();
    f.then((_) {}, onError: (Object _) => loading = null);
    return f;
  }

  try {
    return await switch (name) {
      'install' when mod && methods.isNotEmpty => Future.value(
        usageError('Use --mod without a loader flag.'),
      ),
      'install' when mod && cmd.rest.isEmpty => Future.value(
        usageError('install --mod needs at least one mod.'),
      ),
      'install' when !mod && (cmd['beta'] as bool || cmd['branch'] != null) =>
        Future.value(usageError('--beta and --branch go with --mod.')),
      'install' when mod && cmd['beta'] as bool && cmd['branch'] != null =>
        Future.value(usageError('Use --beta or --branch, not both.')),
      'install' when mod && cmd['dry-run'] as bool => Future.value(
        usageError('--dry-run goes with loader installs, not --mod.'),
      ),
      'install' when mod => modinstall(
        c,
        cmd.rest,
        beta: cmd['beta'] as bool,
        branch: cmd['branch'] as String?,
      ),
      'install' => install(c, method: method, dryRun: cmd['dry-run'] as bool),
      'reinstall' => reinstall(
        c,
        method: method,
        dryRun: cmd['dry-run'] as bool,
      ),
      'uninstall' => uninstall(c),
      'default' => setDefault(c, cmd.rest.firstOrNull),
      'status' => status(c),
      'list' => list(c),
      'search' => search(c, cmd.rest.join(' ')),
      'mr' when cmd.rest.isEmpty => Future.value(
        usageError('mr needs at least one mod.'),
      ),
      'mr' => remove(c, cmd.rest, keep: cmd['keep'] as bool),
      'restore' when cmd.rest.length != 1 => Future.value(
        usageError('restore needs one archived mod name.'),
      ),
      'restore' => restore(c, cmd.rest.single),
      'upgrade' => upgrade(c, cmd.rest),
      'history' => history(c),
      'revert' when cmd.rest.length != 1 => Future.value(
        usageError('revert needs one change number from `cmm history`.'),
      ),
      'revert' => revert(c, cmd.rest.single),
      'quit' => quitGame(c),
      'failed' => failed(c),
      'doctor' => doctor(c, fix: cmd['fix'] as bool),
      'report' => report(
        c,
        note: cmd['note'] as String? ?? '',
        discord: cmd['discord'] as String? ?? '',
      ),
      'pending' when cmd['wait'] as bool && cmd['restart'] as bool =>
        Future.value(usageError('Use --wait or --restart, not both.')),
      'pending' => pending(
        c,
        cmd.rest.firstOrNull,
        which: cmd.rest.elementAtOrNull(1),
        wait: cmd['wait'] as bool,
        restart: cmd['restart'] as bool,
      ),
      'update' => update(
        c,
        guiOnly: cmd['gui-only'] as bool,
        waitPid: int.tryParse(cmd['wait-pid'] as String? ?? ''),
        relaunch: cmd['relaunch'] as bool,
        app: cmd['app'] as String?,
      ),
      'auto-update' => setAutoUpdate(c, cmd.rest.firstOrNull),
      'tui' => runTui(c),
      'backend' => serve(
        stdin.transform(utf8.decoder).transform(const LineSplitter()),
        stdout.writeln,
        makeCtx: (o) => Ctx(out: o, yes: true, catalog: catalog),
        jobs: jobs,
        onHello: () {
          if (Platform.isLinux) {
            LinuxBundle.maintain(p.dirname(Platform.resolvedExecutable));
          }
          // The link as the loader needs it, whoever changed the loader last.
          c.facts().then((f) async {
            if (f.found && GamePaths.editor == null) SteamConfig.refreshHub();
            if (f.found && !await Awc.active(f.gamePath) && !GameProcess.isRunning()) UmmLink.ensure(f.gamePath, f.loader);
          }, onError: (_) {});
        },
        exit: () async {
          await stdout.flush();
          exit(0);
        },
      ),
      _ => usageError('Unknown command "$name".'),
    };
  } on ModRegistryException catch (e) {
    // Neither catalog source could be reached.
    c.out.log(LogLevel.error, e.message);
    return 1;
  }
}
