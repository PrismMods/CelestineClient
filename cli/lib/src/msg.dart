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
  cleanedUp('Cleaned up after {names}.'),
  cleanUpFailed("Couldn't clean up after {names}."),
  closeGame('Close ADOFAI first.'),
  gameStillOpen(
    'ADOFAI is still open. It may be asking to save a level: check the game.',
  ),
  docSteamStuck(
    "Steam got stuck while closing, so the game can't start until Steam is "
    'restarted',
  ),
  docFiles('{loader} is missing files: {files}'),
  docScript("{file} isn't allowed to run, so the game won't open"),
  docArm64(
    "{loader} can't run: the game lost its Apple Silicon part. Verify the "
    'game files in Steam.',
  ),
  docLaunch("Steam doesn't start {loader}, so mods won't load"),
  docLaunchGone(
    "Steam is set to start {loader}, which isn't installed. The game may not "
    'open.',
  ),
  docUmm('Unity Mod Manager is still patched into the game beside {loader}'),
  docStranded("Mods in {from}/ won't load with {loader}: {names}"),
  docOther("{loader} can't load these mods: {names}"),
  docDuplicate(
    '{names} is installed more than once, and every copy loads. Remove the extra one in Installed.',
  ),
  docOpen('This change stopped halfway: {name}'),
  docDuplicateOff(
    '{names} has a turned-off copy beside the one in use. It does no harm.',
  ),
  docLeftovers('{names} left files in the game folder. They do no harm.'),
  launchFailed("Couldn't open Steam. Start the game from Steam."),
  launchDirectFailed("Couldn't start ADOFAI without Steam. Open Steam, then try again."),
  modsCanCrash(
    'Mods and mod loaders can crash the game or make it unstable. After the '
    'game updates, uninstall the loader, then install it again once your mods '
    'support the new version.',
  );

  const Msg(this.template);
  final String template;

  String text(Map<String, String> args) => args.entries.fold(
    template,
    (s, e) => s.replaceAll('{${e.key}}', e.value),
  );
}
