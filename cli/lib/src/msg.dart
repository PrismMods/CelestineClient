/// Lines the GUI shows in Korean. The CLI prints [text] in English; the GUI
/// maps the key to its own translation.
enum Msg {
  installing('Installing {name}…'),
  installed('{name} installed.'),
  installFailed('Could not install {name}.'),
  uninstalling('Uninstalling {name}…'),
  uninstalled('{name} uninstalled.'),
  uninstallFailed('Could not uninstall {name}.'),
  unsupported('{name} is not yet supported on this platform.'),
  skipMelon('MelonLoader is already installed. The loader installation was skipped.'),
  skipUmm('Unity Mod Manager is already installed. The installation was skipped.'),
  skipCelestine('Celestine is already installed. The installation was skipped.'),
  skipNeoUmm('NeoUMM is already installed. The installation was skipped.'),
  movedMods('Moved {n} mod(s).'),
  moveFailed('Could not move {name}.'),
  launchOptionsSet('The Steam launch options were set.'),
  launchOptionsCleared('The Steam launch options were cleared.'),
  launchOptionsManual('The Steam launch options could not be set automatically. Set them manually:'),
  launchOptionsFailed('Could not set the Steam launch options.'),
  quitSteam('Steam did not close.'),
  cleanedUp('Removed the remaining files of {names}.'),
  cleanUpFailed('Could not remove the remaining files of {names}.'),
  closeGame('Close ADOFAI before continuing.'),
  gameStillOpen('ADOFAI is still open. It may be waiting for a level to be saved; check the game window.'),
  docSteamStuck('Steam did not close properly. The game cannot start until Steam is restarted'),
  docSignature('macOS blocks the game because its signature is damaged, so it closes right after starting'),
  signatureFixed('The game\'s signature was repaired.'),
  signatureFailed('The game\'s signature could not be repaired. Verify the game files in Steam.'),
  docCamera('CamDisplay does not have access to the camera yet'),
  docCameraGone('Steam is set to start CamDisplay\'s launcher, which is missing. The game cannot start.'),
  cameraSet('The game is set up for CamDisplay. Allow the camera when macOS asks.'),
  cameraFailed('Could not set up the camera for CamDisplay.'),
  docFiles('{loader} is missing files: {files}'),
  docScript('{file} is not allowed to run, so the game cannot start'),
  docArm64('{loader} cannot run because the game is missing its Apple Silicon component. Verify the game files in Steam.'),
  docLaunch('Steam does not start {loader}, so mods will not load'),
  docLaunchGone('Steam is set to start {loader}, which is not installed. The game may not start.'),
  docUmm('Unity Mod Manager is still patched into the game alongside {loader}'),
  docStranded('Mods in {from}/ will not load with {loader}: {names}'),
  docOther('{loader} cannot load these mods: {names}'),
  docDuplicate('{names} is installed more than once, and every copy is loaded. Remove the extra copy in Installed.'),
  docOpen('This change was interrupted: {name}'),
  docDuplicateOff('{names} has a disabled copy alongside the active one. It is harmless.'),
  docLeftovers('{names} left files in the game folder. They are harmless.'),
  launchFailed('Could not open Steam. Start the game from Steam.'),
  launchDirectFailed('Could not start ADOFAI without Steam. Open Steam, then try again.'),
  modsCanCrash('Mods and mod loaders may cause the game to crash or become unstable. After a game update, uninstall the mod loader and reinstall it once your mods support the new version. If you run into problems, try playing without mods, reinstall the mod loader, or contact the mod\'s developers.');

  const Msg(this.template);
  final String template;

  String text(Map<String, String> args) => args.entries.fold(
    template,
    (s, e) => s.replaceAll('{${e.key}}', e.value),
  );
}
