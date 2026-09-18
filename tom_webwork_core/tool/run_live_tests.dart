/// Runs the live-GitHub suites with their output RETAINED (woneprpc47).
///
/// WHY THIS EXISTS. During `woneprpb13`, `WONEPRP5-L4` failed once and then
/// passed eleven consecutive full-file runs. The failure's assertion message
/// was lost, because the run's output had been piped through `tail` — what
/// survived was the `Failing tests:` footer, a list of names. The one datum
/// that separates "flake" from "finding" did not survive, and it could not be
/// recovered by re-running, because re-running is what failed to reproduce it.
///
/// The live suites are the one place in wave 1 where a test can fail for
/// reasons outside the repository, which is exactly where losing the message
/// costs most.
///
/// So: every run's full output goes to a file, the files are kept, and the
/// failure BLOCKS are re-printed at the end of this tool's own output — after
/// the tally, so that a reader who pipes *this* through `tail` still gets the
/// assertion rather than the footer.
///
/// ```bash
/// export GITHUB_TEST_TOKEN=github_pat_…
/// dart run tool/run_live_tests.dart                     # every live suite, once
/// dart run tool/run_live_tests.dart --repeat 12 \
///     --file test/woneprp5_github_storage_live_test.dart \
///     --name WONEPRP5-L4                                # hunt one intermittent
/// ```
///
/// Exit code 0 = every run green; 1 = at least one run red, or nothing ran.
library;

import 'dart:io';

import 'live_test_log.dart';

Future<int> main(List<String> args) async {
  var repeat = 1;
  String? name;
  final files = <String>[];
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--repeat':
        repeat = int.parse(args[++i]);
      case '--name':
        name = args[++i];
      case '--file':
        files.add(args[++i]);
      default:
        stderr.writeln('run_live_tests: unknown argument "${args[i]}"');
        return 1;
    }
  }

  final suites =
      files.isNotEmpty ? files : discoverLiveSuites(Directory('test'));
  if (suites.isEmpty) {
    // Anti-vacuity, and it matters more here than usual: a discovery that
    // matched nothing would run `dart test` over the WHOLE package, report
    // green, and look exactly like a clean live run to anyone reading the
    // tally — the silent pass this tool exists against.
    stderr.writeln('run_live_tests: found no live suites under test/ — '
        'refusing to run, because an empty set would silently become "every '
        'test in the package" and report green.');
    return 1;
  }
  if (Platform.environment['GITHUB_TEST_TOKEN']?.isNotEmpty != true) {
    // Said out loud rather than discovered from a wall of skips: the suites
    // themselves report "skipped" per file, which reads as a pass in a tally.
    stderr.writeln('run_live_tests: GITHUB_TEST_TOKEN is not set — every suite '
        'below will SKIP. The tally will say "green" and will mean nothing.');
  }

  final dir = Directory('testlog/live/${liveLogDirName(DateTime.now())}')
    ..createSync(recursive: true);
  stdout.writeln('run_live_tests: ${suites.length} suite(s), $repeat run(s)');
  stdout.writeln('run_live_tests: logs → ${dir.path}');

  final failedRuns = <int>[];
  final skippedRuns = <int>[];
  final failures = <int, List<LiveTestFailure>>{};
  for (var run = 1; run <= repeat; run++) {
    final result = await Process.run(
      Platform.resolvedExecutable,
      [
        'test',
        ...suites,
        '--reporter',
        'expanded',
        if (name != null) ...['--name', name],
      ],
      // Merged, and in order: a failure's message and the request that caused
      // it are the same story, and two files would make the reader interleave
      // them by timestamp.
      stdoutEncoding: null,
      stderrEncoding: null,
    );
    final output = decodeProcessOutput(
      result.stdout as List<int>,
      result.stderr as List<int>,
    );
    final log = File('${dir.path}/run-${run.toString().padLeft(3, '0')}.log');
    log.writeAsStringSync(output);

    final found = extractFailures(output);
    if (result.exitCode != 0 || found.isNotEmpty) {
      failedRuns.add(run);
      failures[run] = found;
      stdout.writeln('  run $run: RED (${found.length} failure(s)) → ${log.path}');
    } else if (runWasEntirelySkipped(output)) {
      skippedRuns.add(run);
      stdout.writeln('  run $run: SKIPPED ENTIRELY → ${log.path}');
    } else {
      stdout.writeln('  run $run: green → ${log.path}');
    }
  }

  final tally = LiveRunTally(
      runs: repeat, failedRuns: failedRuns, skippedRuns: skippedRuns);
  stdout.writeln('\nrun_live_tests: ${tally.summary(name ?? 'the live suites')}');

  // LAST, deliberately. This is the whole point of the tool: the assertion
  // must be the final thing on screen, so that the habit that lost it the
  // first time — piping through `tail` — now preserves it instead.
  for (final entry in failures.entries) {
    for (final failure in entry.value) {
      stdout.writeln('\n── run ${entry.key} ─────────────────────────────');
      stdout.writeln(failure);
    }
  }
  if (failures.values.any((f) => f.isEmpty) && failedRuns.isNotEmpty) {
    stdout.writeln('\nrun_live_tests: a run was red but printed no [E] block — '
        'read the log itself; the process may have died before the reporter '
        'wrote one.');
  }
  return tally.allGreen ? 0 : 1;
}
