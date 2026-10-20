/// What a launch hands the desktop root besides its settings (woneqrb8): the
/// documents named on the command line, and the session credentials in the
/// environment.
///
/// Both are read in `main` and passed to the root as plain values, so the
/// root can be booted with either in a widget test without a process to
/// launch. The parsing is here, pure, for the same reason.
library;

import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The option that names a document to open once the start has restored
/// the remembered workspace: `--open <locator>`, or `--open=<locator>`.
const webworkOpenOption = '--open';

/// The locators named by `--open` in [arguments], in order and once each.
///
/// Anything else is left alone: the platform adds arguments of its own to a
/// launched app (`-psn_…` on older macOS, `--enable-dart-profiling` under
/// `flutter run`), and an option this root does not know is not a reason to
/// refuse a launch. A trailing `--open` with nothing after it names nothing.
///
/// A locator is taken as given — a filesystem path or a `github:` address —
/// and resolved by the lifecycle exactly as a picked one is; a wrong one is
/// reported when the open fails, naming it.
List<String> webworkLaunchLocators(List<String> arguments) {
  final locators = <String>{};
  for (var i = 0; i < arguments.length; i++) {
    final argument = arguments[i];
    final String? locator;
    if (argument == webworkOpenOption) {
      locator = i + 1 < arguments.length ? arguments[++i] : null;
    } else if (argument.startsWith('$webworkOpenOption=')) {
      locator = argument.substring(webworkOpenOption.length + 1);
    } else {
      continue;
    }
    if (locator != null && locator.isNotEmpty) locators.add(locator);
  }
  return locators.toList();
}

/// The option that names the D13 §12.6 trail directory: `--trail-dir <path>`
/// or `--trail-dir=<path>`.
const webworkTrailDirOption = '--trail-dir';

/// The trail directory `--trail-dir` names in [arguments], or null. The last
/// one given wins, as a later option overrides an earlier one on any command
/// line.
String? webworkLaunchTrailDirectory(List<String> arguments) {
  String? directory;
  for (var i = 0; i < arguments.length; i++) {
    final argument = arguments[i];
    if (argument == webworkTrailDirOption) {
      if (i + 1 < arguments.length) directory = arguments[++i];
    } else if (argument.startsWith('$webworkTrailDirOption=')) {
      directory = argument.substring(webworkTrailDirOption.length + 1);
    }
  }
  return directory == null || directory.isEmpty ? null : directory;
}

/// The credentials [environment] carries for this session: a GitHub token
/// under [webworkGitHubSessionTokenEnvVar], when set and non-empty.
///
/// Held by the root for the session and never written to the settings
/// container (`WebworkAppTokenSource.holdForSession`): the environment is the
/// user's to manage, and a token that arrived through it is not one the user
/// asked to have remembered. Launching with it is how a GitHub document is
/// opened without the token prompt — `open the.app --env
/// WEBWORK_GITHUB_TOKEN=… --args --open github:…` — on the same terms as the
/// `ANTHROPIC_API_KEY` the standalone AI transport inherits.
List<TomToken> webworkSessionTokens(Map<String, String> environment) {
  final github = environment[webworkGitHubSessionTokenEnvVar];
  return [
    if (github != null && github.isNotEmpty)
      TomToken(host: webworkGitHubHost, secret: github),
  ];
}

/// The host a GitHub token is held under — `WebworkGitHubStorage.host`,
/// spelled here because the storage tier sits behind an entry point this
/// file has no reason to name for one string.
const webworkGitHubHost = 'github.com';
