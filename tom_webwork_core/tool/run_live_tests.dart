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

  // Every package, not just this one. The harness walked `test/` and nothing
  // else, which was right while core held every live suite and silently wrong
  // the moment one landed elsewhere — `tom_webwork_ai`'s Anthropic suite and
  // `tom_webwork_app`'s composition-root suite were both outside its reach,
  // under a tally that says "every live suite".
  final root = Directory('..').absolute;
  var groups = discoverLiveSuiteGroups(root);
  if (files.isNotEmpty) {
    // `--file` keeps naming a path the way a developer would type it, so it is
    // matched by suffix against what discovery found rather than being resolved
    // against a package the caller has to guess.
    groups = [
      for (final group in groups)
        if (group.suites.any((s) => files.any((f) => _names(f, group, s))))
          LiveSuiteGroup(
            packageDirectory: group.packageDirectory,
            package: group.package,
            isFlutter: group.isFlutter,
            suites: group.suites
                .where((s) => files.any((f) => _names(f, group, s)))
                .toList(),
          ),
    ];
    if (groups.isEmpty) {
      stderr.writeln('run_live_tests: --file matched no live suite. Known '
          'suites:\n${discoverLiveSuiteGroups(root).expand((g) => g.suites.map(
                (s) => '  ${g.package}/$s',
              )).join('\n')}');
      return 1;
    }
  }
  if (groups.isEmpty) {
    // Anti-vacuity, and it matters more here than usual: a discovery that
    // matched nothing would run `dart test` over the WHOLE package, report
    // green, and look exactly like a clean live run to anyone reading the
    // tally — the silent pass this tool exists against.
    stderr.writeln('run_live_tests: found no live suites under ${root.path} — '
        'refusing to run, because an empty set would silently become "every '
        'test in the package" and report green.');
    return 1;
  }
  final flutter = groups.any((g) => g.isFlutter) ? _flutterExecutable() : null;
  if (groups.any((g) => g.isFlutter) && flutter == null) {
    // Named, not skipped. A group quietly dropped for want of a runner is the
    // same silent pass as a group nobody discovered.
    stderr.writeln('run_live_tests: these live suites need `flutter test` and '
        'no flutter executable was found on PATH or beside '
        '${Platform.resolvedExecutable}:\n${groups.where((g) => g.isFlutter).map(
              (g) => '  ${g.package}',
            ).join('\n')}');
    return 1;
  }
  final suiteCount = groups.fold(0, (n, g) => n + g.suites.length);
  if (Platform.environment['GITHUB_TEST_TOKEN']?.isNotEmpty != true) {
    // Said out loud rather than discovered from a wall of skips: the suites
    // themselves report "skipped" per file, which reads as a pass in a tally.
    stderr.writeln('run_live_tests: GITHUB_TEST_TOKEN is not set — every suite '
        'below will SKIP. The tally will say "green" and will mean nothing.');
  }

  final dir = Directory('testlog/live/${liveLogDirName(DateTime.now())}')
    ..createSync(recursive: true);
  stdout.writeln('run_live_tests: $suiteCount suite(s) in '
      '${groups.length} package(s), $repeat run(s)');
  for (final group in groups) {
    stdout.writeln('  - $group');
  }
  stdout.writeln('run_live_tests: logs → ${dir.path}');

  final failedRuns = <int>[];
  final skippedRuns = <int>[];
  final failures = <int, List<LiveTestFailure>>{};
  for (var run = 1; run <= repeat; run++) {
    // One process per package, concatenated into one log. The alternative —
    // a log per package — would make a reader interleave two stories by
    // timestamp, which is the habit this tool exists to remove.
    final buffer = StringBuffer();
    var exitCode = 0;
    for (final group in groups) {
      final result = await Process.run(
        group.isFlutter ? flutter! : Platform.resolvedExecutable,
        [
          'test',
          ...group.suites,
          '--reporter',
          'expanded',
          if (name != null) ...['--name', name],
        ],
        workingDirectory: group.packageDirectory,
        // Merged, and in order: a failure's message and the request that
        // caused it are the same story.
        stdoutEncoding: null,
        stderrEncoding: null,
      );
      buffer.writeln('── ${group.package} ─────────────────────────────');
      buffer.writeln(decodeProcessOutput(
        result.stdout as List<int>,
        result.stderr as List<int>,
      ));
      if (result.exitCode != 0) exitCode = result.exitCode;
    }
    final output = buffer.toString();
    final result = ProcessResult(0, exitCode, '', '');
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

/// Whether [file], as a developer typed it, names [suite] in [group].
bool _names(String file, LiveSuiteGroup group, String suite) {
  final normalized = file.replaceAll('\\', '/');
  return suite == normalized ||
      '${group.package}/$suite' == normalized ||
      suite.endsWith('/${normalized.split('/').last}') &&
          normalized.split('/').last.isNotEmpty;
}

/// The `flutter` command, or null when this machine has none.
///
/// Derived from the Dart executable first: a Dart SDK inside a Flutter
/// checkout sits at `<flutter>/bin/cache/dart-sdk/bin/dart`, so the Flutter
/// that owns *this* Dart is the one whose `flutter test` will agree with the
/// analyzer the rest of the run used. PATH is the fallback, not the first
/// answer, because a machine can easily have two.
String? _flutterExecutable() {
  final dart = Platform.resolvedExecutable.replaceAll('\\', '/');
  const marker = '/bin/cache/dart-sdk/bin/';
  final at = dart.indexOf(marker);
  if (at != -1) {
    final candidate = '${dart.substring(0, at)}/bin/flutter'
        '${Platform.isWindows ? '.bat' : ''}';
    if (File(candidate).existsSync()) return candidate;
  }
  final which = Process.runSync(
    Platform.isWindows ? 'where' : 'which',
    ['flutter'],
  );
  if (which.exitCode != 0) return null;
  final found = (which.stdout as String).trim().split('\n').first.trim();
  return found.isEmpty ? null : found;
}
