/// The decisions behind `tool/run_live_tests.dart` (woneprpc47).
///
/// Split from the runner for the reason every `tool/` library here is: the
/// runner needs a credential, a network and minutes; the DECISIONS need none of
/// those. A harness whose parsing can only be exercised by a live run is a
/// harness nobody checks — and this one exists precisely because a live run's
/// output was lost once already.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:tom_test_support/process_tree.dart';

/// The live suites, by convention: `test/**/*live*_test.dart`, the name
/// deciding and not the folder.
///
/// Discovered rather than listed. A hand-written list is a second register of
/// a set the directory already holds, and the eleventh suite would be the one
/// missing from it — which for this tool means silently not being re-run when
/// somebody is hunting an intermittent. The walk is recursive because a
/// package that holds several libraries keeps each one's suites in a folder
/// of its own (`tom_core_agentic`'s `test/agent_sdk/`).
List<String> discoverLiveSuites(Directory testDir) {
  if (!testDir.existsSync()) return const [];
  final found =
      testDir
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.path)
          .where((p) {
            final name = p.split(Platform.pathSeparator).last;
            return name.endsWith('_test.dart') && name.contains('live');
          })
          .toList()
        ..sort();
  return List.unmodifiable(found);
}

/// One package's live suites, and how that package's tests are run.
///
/// The harness used to walk `tom_webwork_core/test` and nothing else, which was
/// right when core held every live suite and silently wrong the moment one
/// landed elsewhere. `tom_webwork_ai`'s Anthropic suite had been outside its
/// reach for months, and `tom_webwork_app`'s composition-root suite joined it —
/// two live suites that no batch run has ever executed, reported by a tally
/// that says "every live suite, once".
///
/// [isFlutter] decides the runner, and it is the whole reason a group exists
/// rather than one flat list: a Flutter package's tests run under
/// `flutter test`, and `dart test` in one of them fails at load.
class LiveSuiteGroup {
  /// Absolute path of the package the suites belong to.
  final String packageDirectory;

  /// Package name, for the tool's own output.
  final String package;

  /// True when the pubspec declares the Flutter SDK.
  final bool isFlutter;

  /// Suite paths, relative to [packageDirectory].
  final List<String> suites;

  const LiveSuiteGroup({
    required this.packageDirectory,
    required this.package,
    required this.isFlutter,
    required this.suites,
  });

  @override
  String toString() =>
      '$package (${isFlutter ? 'flutter' : 'dart'}): ${suites.length} suite(s)';
}

/// Every package holding at least one live suite: those directly under
/// [workspaceRoot], and every package they reach through `path:`
/// dependencies.
///
/// The path closure is what keeps the bar whole when code moves: the shared
/// packages this repository's code moved into took their live suites with
/// them, and a walk of this repository alone dropped those suites with
/// nothing failing.
///
/// Sorted by package name so two runs enumerate in the same order, and a
/// package with no live suite contributes no group at all — an empty group
/// would print as a package that ran nothing, which reads like a skip.
List<LiveSuiteGroup> discoverLiveSuiteGroups(Directory workspaceRoot) {
  if (!workspaceRoot.existsSync()) return const [];
  final pending = [
    for (final dir in workspaceRoot.listSync().whereType<Directory>())
      if (File('${dir.path}/pubspec.yaml').existsSync()) dir.absolute,
  ];
  final packages = <String, Directory>{};
  while (pending.isNotEmpty) {
    final package = pending.removeLast();
    final key = package.resolveSymbolicLinksSync();
    if (packages.containsKey(key)) continue;
    packages[key] = package;
    pending.addAll(pathDependencies(package));
  }
  final groups = <LiveSuiteGroup>[];
  for (final package in packages.values) {
    final suites = discoverLiveSuites(
      Directory('${package.path}/test'),
    )
        // With `/` on every host: the suites are named on the command line and
        // in the output that way, and `--file` matches them so.
        .map(
          (path) => path
              .substring(package.path.length + 1)
              .replaceAll(Platform.pathSeparator, '/'),
        )
        .toList();
    if (suites.isEmpty) continue;
    groups.add(
      LiveSuiteGroup(
        packageDirectory: package.path,
        package: package.absolute.uri.pathSegments.lastWhere(
          (s) => s.isNotEmpty,
        ),
        isFlutter: declaresFlutterSdk(
          File('${package.path}/pubspec.yaml').readAsStringSync(),
        ),
        suites: List.unmodifiable(suites),
      ),
    );
  }
  groups.sort((a, b) => a.package.compareTo(b.package));
  return List.unmodifiable(groups);
}

/// The packages [package]'s pubspec names by `path:`, those that exist.
///
/// A text match for the same reason as [declaresFlutterSdk]. A `path:` value
/// that is a version constraint (the `path` package itself) names no
/// directory and falls out with the existence check.
List<Directory> pathDependencies(Directory package) {
  final pubspec = File('${package.path}/pubspec.yaml');
  if (!pubspec.existsSync()) return const [];
  final base = package.absolute.uri;
  final found = <Directory>[];
  for (final match in RegExp(
    r"""^\s+path:\s*['"]?([^'"\s#]+)""",
    multiLine: true,
  ).allMatches(pubspec.readAsStringSync())) {
    final target = base.resolve('${match.group(1)}/');
    if (File.fromUri(target.resolve('pubspec.yaml')).existsSync()) {
      // Without the trailing separator, so suite paths are cut off cleanly.
      final path = target.toFilePath();
      found.add(Directory(path.substring(0, path.length - 1)));
    }
  }
  return found;
}

/// Whether [pubspec] depends on the Flutter SDK.
///
/// A text match rather than a YAML parse, because the tool has no YAML
/// dependency and the question is narrow: `sdk: flutter` appears in a pubspec
/// for exactly one reason. Matched on the *dependency* form and not on the
/// `flutter:` section header, which every package with assets carries.
bool declaresFlutterSdk(String pubspec) =>
    RegExp(r'^\s*sdk:\s*flutter\s*$', multiLine: true).hasMatch(pubspec);

/// One failure, as `--reporter expanded` rendered it.
class LiveTestFailure {
  /// The reporter line that opened the block, minus its timing prefix.
  final String test;

  /// Everything the reporter printed under it — the expectation, the actual,
  /// the `reason:` and the stack.
  final String detail;

  const LiveTestFailure({required this.test, required this.detail});

  @override
  String toString() => '$test\n$detail';
}

final _reporterLine = RegExp(r'^\d\d:\d\d ');

/// Pulls the failure blocks out of `dart test --reporter expanded` output.
///
/// THE WHOLE POINT OF THIS FUNCTION is the failure `woneprpc47` was filed
/// about: a live run's output was piped through `tail`, so what survived was
/// the `Failing tests:` footer — a list of NAMES — and not the assertion. The
/// one datum that separates "flake" from "finding" was the one cut off, and it
/// could not be recovered by re-running, because re-running is what failed to
/// reproduce it.
///
/// So the blocks are extracted and re-printed at the END of the runner's own
/// output, after the tally. A reader who pipes THAT through `tail` still gets
/// the assertion.
///
/// The framing rule: a block opens on a reporter line ending in `[E]` and runs
/// until the next reporter line — one that begins `MM:SS `. Matching the
/// opening marker alone would swallow the rest of the run; matching a blank
/// line would truncate the block, since an expanded failure contains several.
List<LiveTestFailure> extractFailures(String output) {
  final lines = output.split('\n');
  final failures = <LiveTestFailure>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (!line.trimRight().endsWith('[E]')) continue;
    if (!_reporterLine.hasMatch(line)) continue;
    final detail = <String>[];
    for (var j = i + 1; j < lines.length; j++) {
      if (_reporterLine.hasMatch(lines[j])) break;
      detail.add(lines[j]);
    }
    failures.add(
      LiveTestFailure(
        // The timing prefix and the `+n -n:` counter are noise in a report that
        // already says which run this was.
        test: line.replaceFirst(
          RegExp(r'^\d\d:\d\d \+\d+( ~\d+)?( -\d+)?: '),
          '',
        ),
        detail: detail.join('\n').trimRight(),
      ),
    );
  }
  return List.unmodifiable(failures);
}

/// Decodes a child process's captured bytes as UTF-8.
///
/// Explicit, and not `stdoutEncoding: systemEncoding` on the `Process.run`,
/// for the reason `woneprpc39` made a seam of one layer down: a decode that
/// follows the host's locale makes the same bytes read differently on the four
/// fleet machines, and this project's own assertion messages are full of
/// em-dashes and arrows. The first version of this tool used
/// `String.fromCharCodes`, which treats bytes as code units — and the retained
/// log came back with `skipped â set` where the reporter had written an
/// em-dash. A harness that corrupts the message it exists to preserve is worse
/// than no harness, because the corruption looks like the program's own output.
///
/// `allowMalformed` because a log is evidence: bytes that are not UTF-8 must
/// arrive as replacement characters rather than take the whole run down with a
/// decode error, which would lose everything that came before them.
String decodeProcessOutput(List<int> stdout, List<int> stderr) =>
    const Utf8Decoder(allowMalformed: true).convert([...stdout, ...stderr]);

/// The line that opens one package's part of a run log.
const livePackageHeaderPrefix = '── ';

/// Whether a run executed nothing — every case of every package skipped.
///
/// A run in which nothing ran is not evidence of anything, and the tally must
/// not let it read as a green. It is the shape an unconfigured live run takes:
/// `GITHUB_TEST_TOKEN` unset, every suite reports its skip, the exit code is 0.
///
/// A run spans several packages, each opened by a [livePackageHeaderPrefix]
/// line, and is judged per package: one package whose suites are all gated on
/// something else does not make the others' passing cases worthless. Output
/// with no header is one package.
bool runWasEntirelySkipped(String output) {
  // Without a header the whole output is one package; with headers, the text
  // before the first one belongs to no package.
  final packages = <StringBuffer>[StringBuffer()];
  var sawHeader = false;
  for (final line in const LineSplitter().convert(output)) {
    if (line.startsWith(livePackageHeaderPrefix)) {
      if (sawHeader) packages.add(StringBuffer());
      sawHeader = true;
      packages.last.clear();
    }
    packages.last.writeln(line);
  }
  return packages.every(
    (text) => text.toString().contains('All tests skipped.'),
  );
}

/// What N runs of the live suites established.
class LiveRunTally {
  final int runs;
  final List<int> failedRuns;

  /// Runs in which every case skipped — an unconfigured machine.
  final List<int> skippedRuns;

  const LiveRunTally({
    required this.runs,
    required this.failedRuns,
    this.skippedRuns = const [],
  });

  bool get allGreen => failedRuns.isEmpty;

  /// The sentence the todo's DONE WHEN asks for: an intermittent is either
  /// reproduced or bounded, and a bound is meaningless without the count
  /// behind it.
  ///
  /// "0 of 12" is deliberately not phrased as "passed": a run that did not
  /// reproduce a known intermittent has established a frequency bound, not an
  /// absence, and saying so is the difference between evidence and a shrug.
  String summary(String subject) {
    if (runs == 0) return 'no runs — nothing was established about $subject';
    // Before the bound, because a bound derived from runs that executed
    // nothing is a FALSE bound — and a false bound is worse than none, since
    // it is the number somebody quotes later.
    if (skippedRuns.length == runs) {
      return 'every one of the $runs run${runs == 1 ? '' : 's'} skipped '
          'entirely — nothing was established about $subject '
          '(is GITHUB_TEST_TOKEN set?)';
    }
    if (allGreen) {
      return '$subject did not reproduce in $runs run${runs == 1 ? '' : 's'} — '
          'that is a bound of under 1 in $runs, not an absence';
    }
    return '$subject reproduced in ${failedRuns.length} of $runs run'
        '${runs == 1 ? '' : 's'} (run${failedRuns.length == 1 ? '' : 's'} '
        '${failedRuns.join(', ')})';
  }
}

/// `testlog/live/<utc-timestamp>` — one directory per invocation.
///
/// `testlog/` because that is this workspace's documented home for test
/// artifacts and is fully gitignored; a log that could be committed is a log
/// somebody eventually commits. One directory per INVOCATION rather than per
/// run, so a `--repeat 12` hunt leaves its twelve logs together and the passing
/// runs are there to compare the failing one against.
String liveLogDirName(DateTime at) {
  final u = at.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${u.year}${two(u.month)}${two(u.day)}T'
      '${two(u.hour)}${two(u.minute)}${two(u.second)}';
}

/// The names of the POSIX signals a test child is plausibly ended by.
const _signalNames = {
  1: 'SIGHUP',
  2: 'SIGINT',
  6: 'SIGABRT',
  9: 'SIGKILL',
  11: 'SIGSEGV',
  15: 'SIGTERM',
};

/// Attributes a test process that was ended by a signal, or null when it was
/// not (woneprpd99).
///
/// THE FAILURE THIS NAMES. Twice in twelve live runs the `tom_webwork_app`
/// section stopped mid-test with no `[E]`, no assertion and nothing on stderr,
/// and the runner could say only "the process may have died". Reproduced
/// deliberately under this runner's exact capture, the signature belongs to one
/// cause and not to the suites: **SIGKILL to the `flutter test` tool** stops
/// stdout mid-test, writes nothing to stderr, and leaves the `flutter_tester`
/// host running — which is what the reaper then found (`reaped 1`). Every
/// in-suite candidate was tried and each fails legibly instead: an error in the
/// root zone, a late unawaited error, a `runAsync` body still in flight, even
/// the tester calling `exit` — all print an `[E]` or a stderr block, and none
/// leaks a tester. SIGTERM prints a failure too. So a suite cannot turn this
/// into a message, because SIGKILL is not catchable and it is not the suite's
/// process that receives it; what CAN be done is to stop calling it "may have
/// died" when `Process.run` has the exit code in hand.
///
/// [exitCode] is the child's, negative for a signal on POSIX. [output] is what
/// it printed, for the last test that started. [leakedTesters] is how many
/// test hosts outlived it — the corroboration that the TOOL was killed and not
/// the host.
LiveTestFailure? describeProcessDeath({
  required String package,
  required int exitCode,
  required String output,
  int leakedTesters = 0,
}) {
  if (exitCode >= 0) return null;
  final signal = -exitCode;
  final name = _signalNames[signal] ?? 'signal $signal';
  final started = output
      .split('\n')
      .where(_reporterLine.hasMatch)
      .map(
        (l) =>
            l.replaceFirst(RegExp(r'^\d\d:\d\d \+\d+( ~\d+)?( -\d+)?: '), ''),
      )
      .where((l) => !l.startsWith('loading ') && !l.contains('tests passed'))
      .toList();
  final running = started.isEmpty ? '(no test had started)' : started.last;
  return LiveTestFailure(
    test:
        '$package: the test process was ended by $name (exit code $exitCode) '
        '[process death]',
    detail: [
      '  The reporter wrote nothing after this, because it was not given the '
          'chance to.',
      '  Running when it ended: $running',
      if (leakedTesters > 0)
        '  $leakedTesters test host(s) outlived it, so the TOOL was ended and '
            'the host was not — the suite under test did not crash.'
      else
        '  No test host outlived it.',
      if (signal == 9)
        '  SIGKILL cannot be caught and did not come from the suite: it is sent '
            'from outside the test tree — another process, or the OS. Nothing in '
            'the suites can turn it into an assertion (woneprpd99).',
    ].join('\n'),
  );
}

// ── The standing live-verification bar (woneprpd100) ─────────────────────────

/// How many green spaced runs the bar asks for.
const liveBarRuns = 10;

/// The least spacing between two runs that both count toward the bar.
///
/// THE ARITHMETIC, measured 2026-09-22, because the bar used to be "ten
/// consecutive full runs" and that is unreachable: one full run creates ~40 MiB
/// of content (`B15L-1`'s ceiling upload) plus the issue churn of the D11
/// suites; twelve back-to-back runs, ~480 MiB in four hours, and the thirteenth
/// was refused on its first run with a secondary-limit 401 while the primary
/// quota read 5000/5000. The measurement consumed the condition it needed. A
/// run once a day is ~40 MiB a day — an order of magnitude under the
/// rate that tripped the limit, whatever GitHub's undisclosed window is. Twenty
/// hours rather than twenty-four so a daily slot that drifts with a late wake
/// still counts; closer runs (a manual one on the same day) neither count nor
/// reset, unless they are red.
const liveBarGap = Duration(hours: 20);

/// One full live run, as the runner appends it to `testlog/live/ledger.tsv`.
class LiveLedgerEntry {
  final DateTime at;

  /// `green`, `red`, or `skipped` (every case skipped — nothing measured).
  final String verdict;
  final int suites;
  final int failures;

  /// The run's log directory, so a red row leads straight to its assertion.
  final String log;

  const LiveLedgerEntry({
    required this.at,
    required this.verdict,
    required this.suites,
    required this.failures,
    required this.log,
  });

  String toLine() => [
    at.toUtc().toIso8601String(),
    verdict,
    '$suites',
    '$failures',
    log,
  ].join('\t');

  /// Null for a line that is not a ledger row, so a hand-edited or truncated
  /// ledger costs that row and not the whole history.
  static LiveLedgerEntry? fromLine(String line) {
    final f = line.split('\t');
    if (f.length != 5) return null;
    final at = DateTime.tryParse(f[0]);
    final suites = int.tryParse(f[2]);
    final failures = int.tryParse(f[3]);
    if (at == null || suites == null || failures == null) return null;
    if (!const {'green', 'red', 'skipped'}.contains(f[1])) return null;
    return LiveLedgerEntry(
      at: at,
      verdict: f[1],
      suites: suites,
      failures: failures,
      log: f[4],
    );
  }
}

/// Where the bar stands on a ledger.
class LiveBarStatus {
  /// Green runs that count: each at least [liveBarGap] after the next older
  /// counted one, with no red run since the oldest of them.
  final int counted;
  final String sentence;
  const LiveBarStatus(this.counted, this.sentence);
  bool get met => counted >= liveBarRuns;
}

/// Reads the bar off [entries] (any order).
///
/// Newest first: a red run ends the count — it is the evidence the bar exists
/// to catch, and a streak that ran through one is not a streak. A skipped run
/// measured nothing and is passed over. A green run closer than [liveBarGap]
/// to the last counted one is passed over as well, because counting it would
/// let a burst of runs satisfy the bar — the very thing that trips the limit.
LiveBarStatus liveBarStatus(Iterable<LiveLedgerEntry> entries) {
  final newestFirst = entries.toList()..sort((a, b) => b.at.compareTo(a.at));
  var counted = 0;
  DateTime? lastCounted;
  LiveLedgerEntry? red;
  for (final e in newestFirst) {
    if (e.verdict == 'skipped') continue;
    if (e.verdict == 'red') {
      red = e;
      break;
    }
    if (lastCounted == null || lastCounted.difference(e.at) >= liveBarGap) {
      counted++;
      lastCounted = e.at;
    }
    if (counted == liveBarRuns) break;
  }
  final base =
      '$counted of $liveBarRuns spaced green full runs '
      '(≥ ${liveBarGap.inHours} h apart)';
  if (counted >= liveBarRuns) {
    return LiveBarStatus(counted, 'live bar MET: $base');
  }
  return LiveBarStatus(
    counted,
    'live bar not met: $base'
    '${red == null ? '' : ' since the red run at ${red.at.toUtc().toIso8601String()} '
              '(${red.log})'}',
  );
}

// ── Reading the history back (woneprpd162) ────────────────────────────────────
//
// Every invocation leaves its runs in `testlog/live/<utc-timestamp>/`. An
// intermittent failure is a pattern across those — "a varying subset fails" —
// and nothing schedules a run to watch it, by decision: no CI. What developers
// already run is the record, so this reads it. It reads and prints; it never
// runs a test, never touches the network, and writes nothing.

/// What one `run-NNN.log` recorded.
class LiveRunRecord {
  /// The run's number within its invocation (`run-003.log` → 3).
  final int run;

  /// The tests that started, by name — the denominator a failure count needs.
  final Set<String> ran;

  /// The tests that failed, by name, and any process death.
  final Set<String> failed;

  /// Every `live settle:` line, verbatim.
  final List<String> settles;

  /// Whether every case was skipped, so the run measured nothing.
  final bool skipped;

  const LiveRunRecord({
    required this.run,
    required this.ran,
    required this.failed,
    required this.settles,
    required this.skipped,
  });

  bool get red => failed.isNotEmpty;
}

/// One invocation of the runner: one `testlog/live/<timestamp>/` directory.
class LiveInvocation {
  /// The directory's name, which is when the invocation started (UTC).
  final String name;
  final DateTime at;
  final List<LiveRunRecord> runs;

  const LiveInvocation({
    required this.name,
    required this.at,
    required this.runs,
  });
}

final _runLogName = RegExp(r'^run-(\d+)\.log$');
final _invocationName = RegExp(r'^(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)(\d\d)$');
final _reporterPrefix = RegExp(r'^\d\d:\d\d \+\d+( ~\d+)?( -\d+)?: ');
final _reporterSummary = RegExp(
  r'^(All tests (passed|skipped)|Some tests failed)',
);
final _processDeath = RegExp(
  r'^run_live_tests: (.* the test process was ended by \S+)',
);
final _settleCost = RegExp(r'over (\d+(?:\.\d+)?) s');
final _suitePrefix = RegExp(r'^(?:.*/)?([^/]+_test\.dart): ');

/// The line under each package header naming the suites that ran, relative
/// to the package.
const liveSuitesLinePrefix = 'run_live_tests: suites: ';

/// When the runner started the invocation named [name], or null for a
/// directory that is not one (`ledger.tsv` lives beside them).
DateTime? liveInvocationTime(String name) {
  final m = _invocationName.firstMatch(name);
  if (m == null) return null;
  final p = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  return DateTime.utc(p[0], p[1], p[2], p[3], p[4], p[5]);
}

/// Reads one run's log.
///
/// A test is named as the reporter named it, minus its timing prefix and the
/// `[E]` marker, so a test that passed in one run and failed in the next is
/// the same name in both — and with its file reduced to the file's name. The
/// reporter writes that file as an absolute path under `flutter test`, a
/// relative one under `dart test`, and not at all when one suite runs alone;
/// for the last, the runner's suites line supplies it, so a hunt over one
/// suite and a full run count the same test as one. (Logs written before the
/// suites line existed keep their bare names.) A process death counts as a
/// failure of the package it ended — the runner logs it in place of the `[E]`
/// it could not write.
LiveRunRecord readLiveRunLog(int run, String text) {
  final ran = <String>{};
  final failed = <String>{};
  final settles = <String>[];
  String? onlySuite;
  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    if (line.startsWith(liveSuitesLinePrefix)) {
      final suites = line
          .substring(liveSuitesLinePrefix.length)
          .split(' ')
          .where((s) => s.isNotEmpty)
          .toList();
      onlySuite = suites.length == 1 ? suites.single.split('/').last : null;
      continue;
    }
    final settle = line.indexOf('live settle: ');
    if (settle >= 0) {
      settles.add(line.substring(settle));
      continue;
    }
    final death = _processDeath.firstMatch(line);
    if (death != null) {
      failed.add(death.group(1)!);
      continue;
    }
    if (!_reporterPrefix.hasMatch(line)) continue;
    var name = line.replaceFirst(_reporterPrefix, '');
    if (name.startsWith('loading ') || _reporterSummary.hasMatch(name)) {
      continue;
    }
    final isFailure = name.endsWith(' [E]');
    if (isFailure) name = name.substring(0, name.length - 4);
    final file = _suitePrefix.firstMatch(name);
    if (file != null) {
      name = '${file.group(1)}: ${name.substring(file.end)}';
    } else if (onlySuite != null) {
      name = '$onlySuite: $name';
    }
    ran.add(name);
    if (isFailure) failed.add(name);
  }
  return LiveRunRecord(
    run: run,
    ran: ran,
    failed: failed,
    settles: settles,
    skipped: runWasEntirelySkipped(text),
  );
}

/// Every invocation under [liveDir], oldest first, from [since] on.
List<LiveInvocation> readLiveHistory(Directory liveDir, {DateTime? since}) {
  if (!liveDir.existsSync()) return const [];
  final invocations = <LiveInvocation>[];
  for (final dir in liveDir.listSync().whereType<Directory>()) {
    final name = dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    final at = liveInvocationTime(name);
    if (at == null || (since != null && at.isBefore(since))) continue;
    final runs = <LiveRunRecord>[];
    for (final file in dir.listSync().whereType<File>()) {
      final m = _runLogName.firstMatch(file.uri.pathSegments.last);
      if (m == null) continue;
      runs.add(
        readLiveRunLog(
          int.parse(m.group(1)!),
          const Utf8Decoder(
            allowMalformed: true,
          ).convert(file.readAsBytesSync()),
        ),
      );
    }
    runs.sort((a, b) => a.run.compareTo(b.run));
    invocations.add(LiveInvocation(name: name, at: at, runs: runs));
  }
  invocations.sort((a, b) => a.at.compareTo(b.at));
  return invocations;
}

/// How often one test failed across the history.
class LiveTestRecord {
  final String test;

  /// Runs it started in.
  final int ran;

  /// Runs it failed in, as `<invocation> run <n>`.
  final List<String> failedIn;

  const LiveTestRecord(this.test, this.ran, this.failedIn);

  int get failed => failedIn.length;

  /// Failed in some of the runs it ran in and passed in others — the
  /// signature of a flake, and the one a fix verified by hand loses track of.
  bool get intermittent => failed > 0 && failed < ran;
}

/// Every test that has ever failed in [history]: intermittent ones first,
/// then the most-failed.
List<LiveTestRecord> liveTestRecords(List<LiveInvocation> history) {
  final ran = <String, int>{};
  final failedIn = <String, List<String>>{};
  for (final invocation in history) {
    for (final run in invocation.runs) {
      for (final test in {...run.ran, ...run.failed}) {
        ran[test] = (ran[test] ?? 0) + 1;
      }
      for (final test in run.failed) {
        failedIn
            .putIfAbsent(test, () => [])
            .add('${invocation.name} run ${run.run}');
      }
    }
  }
  final records = [
    for (final e in failedIn.entries)
      LiveTestRecord(e.key, ran[e.key]!, e.value),
  ];
  records.sort((a, b) {
    if (a.intermittent != b.intermittent) return a.intermittent ? -1 : 1;
    final byCount = b.failed.compareTo(a.failed);
    return byCount != 0 ? byCount : a.test.compareTo(b.test);
  });
  return records;
}

/// The report `run_live_tests --history` prints.
String renderLiveHistory(List<LiveInvocation> history, {DateTime? since}) {
  final out = StringBuffer();
  final runCount = history.fold(0, (n, i) => n + i.runs.length);
  String day(DateTime t) => t.toIso8601String().substring(0, 10);
  String minute(DateTime t) =>
      '${day(t)} ${t.toIso8601String().substring(11, 16)} UTC';
  final scope = since == null ? '' : ' since ${day(since)}';
  if (history.isEmpty) {
    out.writeln('live history$scope: no invocations recorded.');
    return out.toString();
  }
  out.writeln(
    'live history$scope: ${history.length} invocation(s), '
    '$runCount run(s), ${day(history.first.at)} → ${day(history.last.at)}',
  );

  final settles = <double>[];
  for (final invocation in history) {
    final red = invocation.runs.where((r) => r.red).length;
    final skipped = invocation.runs.where((r) => !r.red && r.skipped).length;
    final green = invocation.runs.length - red - skipped;
    final verdict = [
      if (red > 0) '$red red',
      if (green > 0) '$green green',
      if (skipped > 0) '$skipped skipped',
    ].join(', ');
    out.writeln(
      '\n${minute(invocation.at)}  ${invocation.name}  '
      '${invocation.runs.length} run(s): $verdict',
    );
    for (final run in invocation.runs) {
      for (final test in run.failed.toList()..sort()) {
        out.writeln('  run ${run.run} failed: $test');
      }
      for (final settle in run.settles) {
        out.writeln('  run ${run.run} $settle');
        final cost = _settleCost.firstMatch(settle);
        if (cost != null) settles.add(double.parse(cost.group(1)!));
      }
    }
  }

  final records = liveTestRecords(history);
  out.writeln('\ntests that have failed$scope:');
  if (records.isEmpty) out.writeln('  none');
  for (final r in records) {
    final label = r.intermittent ? 'INTERMITTENT' : 'EVERY RUN   ';
    out.writeln('  $label failed ${r.failed} of ${r.ran} run(s)  ${r.test}');
    out.writeln('               in ${r.failedIn.join(', ')}');
  }
  if (settles.isNotEmpty) {
    settles.sort();
    out.writeln(
      '\nslow settles: ${settles.length}, slowest '
      '${settles.last.toStringAsFixed(1)} s',
    );
  }
  return out.toString();
}

/// Runs [executable] with [arguments], and kills what of its process tree
/// outlives it.
///
/// The tree is read every two seconds while the child runs, so a host it
/// started is known even when the tool itself is killed and the host is
/// reparented; whatever in the tree is still alive once the child has exited
/// is killed. Nothing outside the tree is touched. POSIX only: on Windows
/// nothing is reaped.
Future<({int exitCode, List<int> stdout, List<int> stderr, List<int> reaped})>
runReapingOwnTree(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required Map<String, String> environment,
}) async {
  final child = await Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    environment: environment,
  );
  final out = <int>[], err = <int>[];
  final outDone = child.stdout.listen(out.addAll).asFuture<void>();
  final errDone = child.stderr.listen(err.addAll).asFuture<void>();
  final tree = <int>{};
  Timer? sampler;
  if (!Platform.isWindows) {
    void sample() {
      try {
        tree.addAll(processTreeOf(child.pid));
      } on ProcessException {
        // The child went between two `pgrep`s; what was read stands.
      }
    }

    sample();
    sampler = Timer.periodic(const Duration(seconds: 2), (_) => sample());
  }
  final code = await child.exitCode;
  sampler?.cancel();
  // Reaped before the output is drained: a process left behind can hold the
  // child's stdout open, and waiting for the pipes first would wait for it to
  // end on its own.
  final reaped = <int>[];
  if (!Platform.isWindows) {
    for (final pid in aliveAmong(tree.difference({child.pid}))) {
      if (Process.killPid(pid, ProcessSignal.sigterm)) reaped.add(pid);
    }
  }
  await Future.wait([outDone, errDone]);
  return (exitCode: code, stdout: out, stderr: err, reaped: reaped);
}
