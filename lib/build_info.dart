/// Build info stamped by tool/stamp_build.ps1 right before flutter build.
///
/// Why a generated file: the About page used to read the exe mtime, but the
/// exe is not relinked when only Dart code changes (code lives in data/app.so),
/// so the shown build time was older than the code actually running.
library;

const String kBuildVersion = '0.5.60';

/// Local build timestamp, empty when the source tree was never stamped.
const String kBuildTime = '2026-12-30 07:58';

const String kBuildNumber = '127';

