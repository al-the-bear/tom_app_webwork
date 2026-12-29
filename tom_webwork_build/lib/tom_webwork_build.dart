/// Manually driven CI for app_webwork.
///
/// The stages ([webworkCiStages]) and what each does ([WebworkCiStages]),
/// the package discovery ([WebworkCiWorkspace]) and the command line
/// ([webworkCiRunner]). The run itself — the flutter lock, the streamed,
/// kept-in-full child logs and the one summary line — is
/// `package:tom_build_base/ci.dart`'s. buildkit starts
/// `bin/tom_webwork_build.dart` compiled, as the `ci` program of
/// buildkit.yaml (`buildkit -p WWBUILD :tool ci -- :all`).
library;

export 'src/ci_stages.dart';
export 'src/ci_tool.dart';
export 'src/ci_workspace.dart';
