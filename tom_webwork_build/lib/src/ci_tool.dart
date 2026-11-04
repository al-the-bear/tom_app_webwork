/// The command-line surface: one `tom_build_base` command per stage plus
/// `all` (`package:tom_build_base/ci.dart`'s `ciToolDefinition`). Every stage
/// finds its own packages ([WebworkCiWorkspace]), because the set is "the
/// packages of this repository", not a user's `--project` selection.
library;

import 'dart:io';

import 'package:tom_build_base/ci.dart';
import 'package:tom_build_base/tom_build_base.dart';

import 'ci_stages.dart';
import 'ci_workspace.dart';

/// This package's version, as its pubspec declares it (a test holds the two
/// together).
const String webworkCiVersion = '0.4.0';

/// The tool definition: one command per stage, plus `all`.
final ToolDefinition webworkCiTool = ciToolDefinition(
  name: 'tom_webwork_build',
  description:
      'Manually driven CI for app_webwork: analyze, test, audit and '
      'build every package, strictly serially, keeping every log. Started by '
      'a person (ci.sh / ci.ps1 / ci.cmd); nothing schedules it.',
  version: webworkCiVersion,
  stages: webworkCiStages,
  descriptions: webworkCiStageDescriptions,
  helpFooter:
      'Logs: tom_webwork_build/testlog/<timestamp>/ — one per package '
      'and step, plus summary.txt. The last line of output is the summary.',
);

/// Builds the runner: the stages named on the command line run in the order
/// given, past any red, into one log folder, ending with one summary line.
ToolRunner webworkCiRunner({
  WebworkCiWorkspace? workspace,
  StringSink? console,
}) => ciToolRunner(
  tool: webworkCiTool,
  console: console,
  runStages: (requested, out) =>
      webworkCiRun(
        workspace: workspace ?? WebworkCiWorkspace.find(from: _packageDir()),
        console: out,
      ).run(
        resolveCiStages(
          requested,
          stages: webworkCiStages,
          inAll: webworkCiInAll(),
        ),
      ),
);

/// This package's directory, from the running script (`bin/…dart`), so the
/// tool finds its repository wherever it is started from.
String? _packageDir() {
  final script = Platform.script;
  if (!script.isScheme('file')) return null;
  return File.fromUri(script).parent.parent.path;
}
