/// Lines the GUI shows in Korean. The CLI prints [text] in English; the GUI
/// maps the key to its own translation.
enum Msg {
  installing('Installing {name}…'),
  installed('{name} installed.'),
  installFailed('{name} installation failed.'),
  uninstalling('Uninstalling {name}…'),
  uninstalled('{name} uninstalled.'),
  uninstallFailed('{name} uninstall failed.'),
  unsupported("{name} isn't supported on this platform yet."),
  skipMelon('MelonLoader detected — skipping loader install.'),
  skipUmm('Unity Mod Manager already installed — skipping.'),
  skipCelestine('Celestine already installed — skipping.'),
  movedMods('Moved {n} mod(s).'),
  moveFailed("Couldn't move {name}."),
  launchOptionsSet('Steam launch options set.'),
  launchOptionsCleared('Cleared Steam launch options.'),
  launchOptionsManual(
    "Couldn't set Steam launch options automatically — set them manually:",
  ),
  launchOptionsFailed('Failed to set Steam launch options.'),
  quitSteam("Steam didn't close."),
  launchFailed("Couldn't open Steam. Start the game from Steam.");

  const Msg(this.template);
  final String template;

  String text(Map<String, String> args) => args.entries.fold(
    template,
    (s, e) => s.replaceAll('{${e.key}}', e.value),
  );
}
