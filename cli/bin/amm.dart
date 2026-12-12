import 'dart:io';

import 'package:amm/src/cli.dart';
import 'package:amm/src/context.dart';
import 'package:amm/src/gui_launch.dart';
import 'package:amm/src/tui.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  // `backend` speaks JSON on stdout; the move must not print there.
  if (args.firstOrNull != 'backend') moveToCmm(stderr.writeln);
  switch (p.basenameWithoutExtension(Platform.executable)) {
    case 'cmmtui' || 'finaltui' || 'ammtui':
      exit(await runTui(Ctx()));
    case 'cmmgui' || 'finalgui':
      exit(await launchGui(Ctx()));
  }
  exit(await runCli(args));
}
