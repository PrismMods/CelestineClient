import 'dart:io';

import 'package:amm/src/cli.dart';
import 'package:amm/src/context.dart';
import 'package:amm/src/gui_launch.dart';
import 'package:amm/src/tui.dart';
import 'package:amm/src/update_command.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  // `backend` speaks JSON on stdout; the move must not print there.
  if (args.firstOrNull != 'backend' && moveFromAmm(ammExecutable()) != null) {
    stderr.writeln('amm is now `final`. Also: `finaltui`, `finalgui`.');
  }
  switch (p.basenameWithoutExtension(Platform.executable)) {
    case 'finaltui' || 'ammtui':
      exit(await runTui(Ctx()));
    case 'finalgui':
      exit(await launchGui(Ctx()));
  }
  exit(await runCli(args));
}
