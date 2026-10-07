/// The command-line surface, declared on `tom_build_base`.
///
/// Every stage is a `tom_build_base` command that needs no workspace
/// traversal: the stages find their own packages ([WebworkCiWorkspace]),
/// because the set is "the packages of this repository", not a user's
/// `--project` selection. `tom_build_base` supplies the parsing, `--help`,
/// `--version` and prefix resolution (`:te` is `:test`).
library;

import 'dart:io';

import 'package:tom_build_base/tom_build_base.dart';

import 'ci_stages.dart';
import 'ci_workspace.dart';

/// This package's version, as its pubspec declares it (a test holds the two
/// together).
const String webworkCiVersion = '0.1.0';

/// The tool definition: one command per stage, plus `all`.
final ToolDefinition webworkCiTool = ToolDefinition(
  name: 'tom_webwork_build',
  description:
      'Manually driven CI for app_webwork: analyze, test, audit and '
      'build every package, strictly serially, keeping every log. Started by '
      'a person (ci.sh / ci.ps1 / ci.cmd); nothing schedules it.',
  version: webworkCiVersion,
  mode: ToolMode.multiCommand,
  features: NavigationFeatures.minimal,
  commands: [
    for (final stage in [...webworkCiStages, 'all'])
      CommandDefinition(
        name: stage,
        description: webworkCiStageDescriptions[stage]!,
        requiresTraversal: false,
        supportsProjectTraversal: false,
        examples: ['ci.sh :$stage'],
      ),
  ],
  helpFooter:
      'Logs: tom_webwork_build/testlog/<timestamp>/ — one per package '
      'and step, plus summary.txt. The last line of output is the summary.',
);

/// Builds the runner. Every stage command shares one executor: the first one
/// the runner invokes runs **all** stages named on the command line, in the
/// order given, past any red, into one log folder, and prints the one summary
/// line; the rest find the work done. (`tom_build_base` would otherwise run
/// several commands one at a time and stop at the first red, which is the
/// wrong policy for a verification run: every red is worth knowing.)
ToolRunner webworkCiRunner({
  WebworkCiWorkspace? workspace,
  StringSink? console,
}) {
  var done = false;
  Future<ToolResult> runAll(CliArgs args) async {
    if (done) return const ToolResult.success();
    done = true;
    final requested = [
      for (final name in args.commands) webworkCiTool.findCommand(name)!.name,
    ];
    final stages = resolveWebworkCiStages(requested);
    final out = console ?? stdout;
    final run = WebworkCiRun(
      workspace: workspace ?? WebworkCiWorkspace.find(from: _packageDir()),
      console: out,
    );
    final line = await run.run(stages);
    out.writeln(line);
    return line.startsWith('CI GREEN')
        ? const ToolResult.success()
        : ToolResult.failure(line);
  }

  final executor = CallbackExecutor(
    onExecute: (context, args) async => ItemResult.skipped(
      path: context.path,
      name: context.name,
      message: 'stages do not traverse',
    ),
    onExecuteWithoutTraversal: runAll,
  );
  return ToolRunner(
    tool: webworkCiTool,
    executors: {
      for (final stage in [...webworkCiStages, 'all']) stage: executor,
    },
  );
}

/// This package's directory, from the running script (`bin/…dart`), so the
/// tool finds its repository wherever it is started from.
String? _packageDir() {
  final script = Platform.script;
  if (!script.isScheme('file')) return null;
  return File.fromUri(script).parent.parent.path;
}
