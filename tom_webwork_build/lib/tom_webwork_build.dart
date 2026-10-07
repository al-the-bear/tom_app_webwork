/// Manually driven CI for app_webwork.
///
/// The stages ([webworkCiStages]), the package discovery
/// ([WebworkCiWorkspace]), the workspace flutter lock ([WebworkCiLock]), the
/// streamed, kept-in-full child logs ([WebworkCiProcessRunner]) and the one
/// summary line a run ends with ([webworkCiSummaryLine]). The entry scripts
/// `ci.sh`, `ci.ps1` and `ci.cmd` start `bin/tom_webwork_build.dart`.
library;

export 'src/ci_lock.dart';
export 'src/ci_stages.dart';
export 'src/ci_step.dart';
export 'src/ci_tool.dart';
export 'src/ci_workspace.dart';
