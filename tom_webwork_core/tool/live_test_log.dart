/// The decisions behind `tool/run_live_tests.dart` (woneprpc47).
///
/// Split from the runner for the reason every `tool/` library here is: the
/// runner needs a credential, a network and minutes; the DECISIONS need none of
/// those. A harness whose parsing can only be exercised by a live run is a
/// harness nobody checks — and this one exists precisely because a live run's
/// output was lost once already.
library;

import 'dart:convert';
import 'dart:io';

/// The live suites, by convention: `test/*live*_test.dart`.
///
/// Discovered rather than listed. A hand-written list is a second register of
/// a set the directory already holds, and the eleventh suite would be the one
/// missing from it — which for this tool means silently not being re-run when
/// somebody is hunting an intermittent.
List<String> discoverLiveSuites(Directory testDir) {
  if (!testDir.existsSync()) return const [];
  final found = testDir
      .listSync()
      .whereType<File>()
      .map((f) => f.path)
      .where((p) => p.endsWith('_test.dart') && p.contains('live'))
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

/// Every package under [workspaceRoot] holding at least one live suite.
///
/// Sorted by package name so two runs enumerate in the same order, and a
/// package with no live suite contributes no group at all — an empty group
/// would print as a package that ran nothing, which reads like a skip.
List<LiveSuiteGroup> discoverLiveSuiteGroups(Directory workspaceRoot) {
  if (!workspaceRoot.existsSync()) return const [];
  final groups = <LiveSuiteGroup>[];
  final packages = workspaceRoot.listSync().whereType<Directory>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final package in packages) {
    final pubspec = File('${package.path}/pubspec.yaml');
    if (!pubspec.existsSync()) continue;
    final suites = discoverLiveSuites(Directory('${package.path}/test'))
        .map((path) => path.substring(package.path.length + 1))
        .toList();
    if (suites.isEmpty) continue;
    groups.add(LiveSuiteGroup(
      packageDirectory: package.path,
      package: package.path.split(Platform.pathSeparator).last,
      isFlutter: declaresFlutterSdk(pubspec.readAsStringSync()),
      suites: List.unmodifiable(suites),
    ));
  }
  return List.unmodifiable(groups);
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
    failures.add(LiveTestFailure(
      // The timing prefix and the `+n -n:` counter are noise in a report that
      // already says which run this was.
      test: line.replaceFirst(RegExp(r'^\d\d:\d\d \+\d+( ~\d+)?( -\d+)?: '), ''),
      detail: detail.join('\n').trimRight(),
    ));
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

/// Whether a `dart test` run executed nothing — every case skipped.
///
/// A run in which nothing ran is not evidence of anything, and the tally must
/// not let it read as a green. It is the shape an unconfigured live run takes:
/// `GITHUB_TEST_TOKEN` unset, every suite reports its skip, the exit code is 0.
bool runWasEntirelySkipped(String output) =>
    output.contains('All tests skipped.');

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
