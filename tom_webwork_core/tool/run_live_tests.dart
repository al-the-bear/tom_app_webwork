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
/// export GITHUB_TEST_TOKEN=…   # see tom_webwork_testkit/lib/github_live_config.dart
/// dart run tool/run_live_tests.dart                     # every live suite, once
/// dart run tool/run_live_tests.dart --repeat 12 \
///     --file test/woneprp5_github_storage_live_test.dart \
///     --name WONEPRP5-L4                                # hunt one intermittent
/// dart run tool/run_live_tests.dart --scale             # the scale check, whole
/// dart run tool/run_live_tests.dart --history           # what earlier runs found
/// dart run tool/run_live_tests.dart --history --since 2026-09-25
/// ```
///
/// `--history` runs nothing: it reads the logs earlier invocations left in
/// `testlog/live/` (or `--logs <dir>`) and prints, per invocation, which tests
/// failed in which run and every `live settle:` line; then, across all of
/// them, every test that has failed — how many of the runs it ran in, and
/// whether that is every run or some — so an intermittent stands out from a
/// steady failure. Watching a flake over time is otherwise a scheduled job,
/// and there is none by decision.
///
/// **This runner is the only thing that switches the live suites on.** Every
/// live suite gates on `WEBWORK_LIVE` beside the credential (woneprpd97), and
/// the runner sets it for its child, so a plain `dart test` over a package —
/// `testkit :test` on a credentialed machine — skips every live suite at once
/// and says why, instead of starting them together and losing the last one
/// to a `setUpAll` timeout twelve minutes later. To run one suite directly,
/// set it by hand: `WEBWORK_LIVE=1 dart test test/<suite>.dart`.
///
/// `--ledger` records the run toward the **standing live-verification bar**
/// (woneprpd100): ten green full runs, each at least twenty hours after the
/// last one counted, with no red run in between. It is a scheduled job's flag
/// — `sysadm/mac_setup_scripts/webwork-live-check.sh`, daily — because running
/// the full set ten times back to back trips GitHub's secondary rate limit
/// before it finishes; see `liveBarGap` for the arithmetic.
///
/// `--scale` is the standing-check command (woneprpc73). The scale suites are
/// gated on a second environment variable beyond the credential, because they
/// permanently seed hundreds of issues and spend most of an hour's core quota —
/// so a plain run above finds them, runs them, and gets their own skip reason
/// instead of the bill. `--scale` sets that gate for the child process and
/// selects the scale suites alone.
///
/// It is a flag on this runner rather than a second script because everything
/// the scale check needs, this runner already does: retain the full output,
/// re-print the failing assertion LAST, and tally. A margin failure in the
/// scale suite is a request for a spec amendment written into that assertion —
/// losing it to a `tail` is exactly the failure this tool exists against.
///
/// Exit code 0 = every run green; non-zero = a refusal, at least one run red,
/// or nothing ran — set on the process, since the VM ignores what `main`
/// returns (D100-06).
library;

import 'dart:io';

import 'package:tom_webwork_testkit/github_live_config.dart';

import 'live_test_log.dart';
import 'scale_check.dart';

/// The exit code is SET, not returned: the VM ignores a value `main` returns,
/// so `Future<int> main` exited 0 on every refusal and every red run — which
/// made the scheduled scale check's failure path unreachable (woneprpd100,
/// measured: a `main` returning 7 exits 0). D100-06 holds it.
Future<void> main(List<String> args) async {
  exitCode = await _run(args);
}

Future<int> _run(List<String> args) async {
  var repeat = 1;
  var scale = false;
  var ledger = false;
  var history = false;
  DateTime? since;
  var logs = 'testlog/live';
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
      case '--scale':
        scale = true;
      case '--ledger':
        ledger = true;
      case '--history':
        history = true;
      case '--logs':
        logs = args[++i];
      case '--since':
        since = DateTime.tryParse('${args[++i]}T00:00:00Z');
        if (since == null) {
          stderr.writeln('run_live_tests: --since takes a date, YYYY-MM-DD');
          return 1;
        }
      default:
        stderr.writeln('run_live_tests: unknown argument "${args[i]}"');
        return 1;
    }
  }

  // Read-only: what earlier invocations left in `testlog/live/`. Nothing is
  // run, so nothing else may be asked for alongside it.
  if ((since != null || logs != 'testlog/live') && !history) {
    stderr.writeln('run_live_tests: --since and --logs narrow --history');
    return 1;
  }
  if (history) {
    if (ledger || scale || name != null || files.isNotEmpty || repeat != 1) {
      stderr.writeln(
        'run_live_tests: --history reads the logs and runs '
        'nothing — refusing with --ledger, --scale, --name, --file or '
        '--repeat.',
      );
      return 1;
    }
    stdout.write(
      renderLiveHistory(
        readLiveHistory(Directory(logs), since: since),
        since: since,
      ),
    );
    return 0;
  }

  // The bar is about the FULL live set, run once (woneprpd100): a filtered,
  // repeated or scale run recorded into it would let a subset stand in for
  // the whole, or a burst stand in for spacing.
  if (ledger && (scale || name != null || files.isNotEmpty || repeat != 1)) {
    stderr.writeln(
      'run_live_tests: --ledger records the standing bar, which '
      'is one FULL run of every live suite — refusing with --scale, --name, '
      '--file or --repeat.',
    );
    return 1;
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
      stderr.writeln(
        'run_live_tests: --file matched no live suite. Known '
        'suites:\n${discoverLiveSuiteGroups(root).expand((g) => g.suites.map((s) => '  ${g.package}/$s')).join('\n')}',
      );
      return 1;
    }
  }
  if (scale) {
    // A set, selected by the same filename convention discovery uses, so the
    // second scale suite needs no edit here to be included.
    groups = selectScaleSuites(groups);
    if (groups.isEmpty) {
      // Anti-vacuity with teeth: without this, `--scale` on a tree whose scale
      // suite had been renamed would fall through to running EVERY live suite
      // with the opt-in set — the opposite of what was asked, and expensive.
      stderr.writeln(
        'run_live_tests: --scale matched no suite. A scale suite '
        'is a live suite whose file name contains "scale"; refusing to run, '
        'because an empty selection would silently become "every live suite" '
        'with $scaleOptInVar set.',
      );
      return 1;
    }
  }
  if (groups.isEmpty) {
    // Anti-vacuity, and it matters more here than usual: a discovery that
    // matched nothing would run `dart test` over the WHOLE package, report
    // green, and look exactly like a clean live run to anyone reading the
    // tally — the silent pass this tool exists against.
    stderr.writeln(
      'run_live_tests: found no live suites under ${root.path} — '
      'refusing to run, because an empty set would silently become "every '
      'test in the package" and report green.',
    );
    return 1;
  }
  final flutter = groups.any((g) => g.isFlutter) ? _flutterExecutable() : null;
  if (groups.any((g) => g.isFlutter) && flutter == null) {
    // Named, not skipped. A group quietly dropped for want of a runner is the
    // same silent pass as a group nobody discovered.
    stderr.writeln(
      'run_live_tests: these live suites need `flutter test` and '
      'no flutter executable was found on PATH or beside '
      '${Platform.resolvedExecutable}:\n${groups.where((g) => g.isFlutter).map((g) => '  ${g.package}').join('\n')}',
    );
    return 1;
  }
  final suiteCount = groups.fold(0, (n, g) => n + g.suites.length);
  if (Platform.environment['GITHUB_TEST_TOKEN']?.isNotEmpty != true) {
    // Said out loud rather than discovered from a wall of skips: the suites
    // themselves report "skipped" per file, which reads as a pass in a tally.
    stderr.writeln(
      'run_live_tests: GITHUB_TEST_TOKEN is not set — every suite '
      'below will SKIP. The tally will say "green" and will mean nothing.',
    );
  }

  final dir = Directory('testlog/live/${liveLogDirName(DateTime.now())}')
    ..createSync(recursive: true);
  stdout.writeln(
    'run_live_tests: $suiteCount suite(s) in '
    '${groups.length} package(s), $repeat run(s)'
    '${scale ? ' — SCALE: $scaleOptInVar set, corpus grows permanently' : ''}',
  );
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
    var runExit = 0;
    final deaths = <LiveTestFailure>[];
    for (final group in groups) {
      // `flutter test` leaves its `flutter_tester` host alive after it exits.
      // One per invocation is invisible; `--repeat 10` accumulates ten live
      // Flutter engines, and the tenth run of a ten-run job is where the only
      // failure of this tool's verification landed — the test host died with no
      // assertion, no exception and no stderr, which is the shape of a machine
      // running out of something rather than of a test failing.
      //
      // Reaped by difference, never by pattern: only a tester that appeared
      // during *this* invocation and outlived it is killed, so a developer's
      // unrelated `flutter test` in another window is untouched.
      final before = group.isFlutter ? _liveTesterPids() : const <int>{};
      final result = await Process.run(
        group.isFlutter ? flutter! : Platform.resolvedExecutable,
        [
          'test',
          ...group.suites,
          '--reporter',
          'expanded',
          // THE serialisation of the live suites (woneprpc80). They share one
          // repository, one hourly quota and one 30/minute search budget, so
          // they may not run together — and this is the only place that can
          // order them without charging the wait to a test's own budget.
          //
          // The alternative, which was tried and measured, is for each suite to
          // queue on `LiveGitHubLock` inside `setUpAll`. It serialises
          // correctly and it fails anyway: `wonecodeprpb6` asked at 00:09, was
          // still waiting at 11:18 while four siblings acquired and released,
          // and was killed at 12:00. Ordering the queue would not have helped —
          // a seven-deep queue of these suites totals about fifteen minutes, so
          // fair or unfair, somebody waits longer than a `setUpAll` is allowed
          // to take.
          //
          // And the budget it is charged against is not one we set: `setUpAll`
          // is bounded by a fixed twelve minutes — `package:test_api`'s
          // Declarer REPLACES the synthetic test's timeout with
          // `Timeout(Duration(minutes: 12))` (woneprpd98) — so no annotation
          // and no flag but `--ignore-timeouts` reaches it, and the suites
          // cannot buy themselves room to queue in.
          //
          // The lock stays, for every path that is not this one — a plain
          // `dart test` over the package with `WEBWORK_LIVE` set by hand still
          // runs the live suites together, and there the lock is the only
          // thing standing between two suites and one repository. Without
          // that variable the suites skip (woneprpd97), which is what makes
          // a credentialed `testkit :test` cheap and legible.
          '--concurrency',
          '1',
          if (name != null) ...['--name', name],
        ],
        workingDirectory: group.packageDirectory,
        // Merged over the parent environment, so the corpus repository and
        // size stay settable from the shell while the opt-in is the flag's to
        // give. Setting it here rather than asking the caller to export it is
        // what makes `--scale` one command instead of two.
        environment: {
          // The live gate (woneprpd97): the suites run only when this is set
          // beside the credential, and this runner is the sanctioned setter.
          webworkLiveVar: '1',
          if (scale) scaleOptInVar: '1',
        },
        // Merged, and in order: a failure's message and the request that
        // caused it are the same story.
        stdoutEncoding: null,
        stderrEncoding: null,
      );
      var leaked = 0;
      if (group.isFlutter) {
        final reaped = _reapLeakedTesters(before);
        leaked = reaped.length;
        if (reaped.isNotEmpty) {
          buffer.writeln(
            'run_live_tests: reaped ${reaped.length} leaked '
            'flutter_tester process(es) left by `flutter test`: '
            '${reaped.join(', ')}',
          );
        }
      }
      final text = decodeProcessOutput(
        result.stdout as List<int>,
        result.stderr as List<int>,
      );
      buffer.writeln('── ${group.package} ─────────────────────────────');
      // Read back by `--history`: a run of one suite prints its test names
      // with no file, and this line is what lets them be joined to the same
      // tests in a run of several.
      buffer.writeln('$liveSuitesLinePrefix${group.suites.join(' ')}');
      buffer.writeln(text);
      // A child ended by a signal wrote no `[E]`; say what ended it, in the
      // log and in the failures re-printed last (woneprpd99).
      final death = describeProcessDeath(
        package: group.package,
        exitCode: result.exitCode,
        output: text,
        leakedTesters: leaked,
      );
      if (death != null) {
        buffer
          ..writeln('run_live_tests: ${death.test}')
          ..writeln(death.detail);
        deaths.add(death);
      }
      if (result.exitCode != 0) runExit = result.exitCode;
    }
    final output = buffer.toString();
    final result = ProcessResult(0, runExit, '', '');
    final log = File('${dir.path}/run-${run.toString().padLeft(3, '0')}.log');
    log.writeAsStringSync(output);

    final found = [...extractFailures(output), ...deaths];
    if (result.exitCode != 0 || found.isNotEmpty) {
      failedRuns.add(run);
      failures[run] = found;
      stdout.writeln(
        '  run $run: RED (${found.length} failure(s)) → ${log.path}',
      );
    } else if (runWasEntirelySkipped(output)) {
      skippedRuns.add(run);
      stdout.writeln('  run $run: SKIPPED ENTIRELY → ${log.path}');
    } else {
      stdout.writeln('  run $run: green → ${log.path}');
    }
  }

  final tally = LiveRunTally(
    runs: repeat,
    failedRuns: failedRuns,
    skippedRuns: skippedRuns,
  );
  stdout.writeln(
    '\nrun_live_tests: ${tally.summary(name ?? 'the live suites')}',
  );

  if (ledger) {
    // Machine-local and gitignored like every run log: the bar is a statement
    // about what THIS host has measured. The scheduled job mirrors it.
    final file = File('testlog/live/ledger.tsv');
    final entry = LiveLedgerEntry(
      at: DateTime.now().toUtc(),
      verdict: skippedRuns.isNotEmpty
          ? 'skipped'
          : failedRuns.isEmpty
          ? 'green'
          : 'red',
      suites: suiteCount,
      failures: failures.values.fold(0, (n, f) => n + f.length),
      log: dir.path,
    );
    file.writeAsStringSync('${entry.toLine()}\n', mode: FileMode.append);
    final entries = file
        .readAsLinesSync()
        .map(LiveLedgerEntry.fromLine)
        .whereType<LiveLedgerEntry>();
    stdout.writeln('run_live_tests: ${liveBarStatus(entries).sentence}');
  }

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
    // A signal is named above as a process death, so this is only reached by
    // a child that EXITED non-zero on its own and printed no block.
    stdout.writeln(
      '\nrun_live_tests: a run was red but printed no [E] block and '
      'was not ended by a signal — read the log itself.',
    );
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
    final candidate =
        '${dart.substring(0, at)}/bin/flutter'
        '${Platform.isWindows ? '.bat' : ''}';
    if (File(candidate).existsSync()) return candidate;
  }
  final which = Process.runSync(Platform.isWindows ? 'where' : 'which', [
    'flutter',
  ]);
  if (which.exitCode != 0) return null;
  final found = (which.stdout as String).trim().split('\n').first.trim();
  return found.isEmpty ? null : found;
}

/// The `flutter_tester` processes alive right now.
///
/// An empty set is ambiguous — no testers, or no `pgrep` — so the caller only
/// ever uses it as a *baseline* to subtract, which makes both readings safe:
/// with no `pgrep` the difference is empty too and nothing is killed.
Set<int> _liveTesterPids() {
  if (Platform.isWindows) return const {};
  try {
    final result = Process.runSync('pgrep', ['-f', 'flutter_tester']);
    if (result.exitCode != 0) return const {};
    return {
      for (final line in (result.stdout as String).split('\n'))
        if (int.tryParse(line.trim()) != null) int.parse(line.trim()),
    };
  } on ProcessException {
    return const {};
  }
}

/// Kills every `flutter_tester` that appeared since [before] and is still alive.
List<int> _reapLeakedTesters(Set<int> before) {
  final leaked = _liveTesterPids().difference(before);
  final killed = <int>[];
  for (final pid in leaked) {
    if (Process.killPid(pid, ProcessSignal.sigterm)) killed.add(pid);
  }
  return killed;
}
