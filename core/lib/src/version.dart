/// The version of amm and the GUI, compared against the latest GitHub release
/// tag by `amm update` and the GUI updater. Bump it for each release; it must
/// match the tag, or the updaters keep offering it.
const appVersion = '3.0.0.0';

/// The GitHub repo, and the branch whose raw files (scripts, mods.json) the
/// app and installed copies read by name.
const repoSlug = 'PrismMods/CelestineClient';
const contentBranch = 'main';

/// Where `cmm report` and the GUI's Report button POST (the Celestine
/// Worker, report-worker/); empty would make sending report `notSetUp`.
const reportEndpoint = 'https://celestine.preluminance.workers.dev/report';

/// The Celestine Worker's GitHub release lists (`<this>/<owner>/<repo>`),
/// asked before GitHub's own API; empty skips it.
const releasesProxy = 'https://celestine.preluminance.workers.dev/releases';
