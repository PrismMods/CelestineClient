/// The version of amm and the GUI, compared against the latest GitHub release
/// tag by `amm update` and the GUI updater. Bump it for each release; it must
/// match the tag (and gui/pubspec.yaml), or the updaters keep offering it.
const appVersion = '2.1.2';

/// The GitHub repo, and the branch whose raw files (scripts, mods.json) the
/// app and installed copies read by name.
const repoSlug = 'sbrothers7/FINAL';
const contentBranch = 'v3';

/// Where `final report` and the GUI's Report button POST. Empty until the
/// report Worker is deployed; sending then reports `notSetUp`.
const reportEndpoint = '';
