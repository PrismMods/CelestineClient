import 'dart:io';

import 'package:cmm/src/cli.dart';
import 'package:cmm/src/context.dart';
import 'package:cmm/src/gui_launch.dart';
import 'package:cmm/src/tui.dart';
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
