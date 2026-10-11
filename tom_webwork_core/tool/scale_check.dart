/// The decisions behind `test/woneprpb20_github_issue_scale_live_test.dart`
/// (woneprpc73).
///
/// Split from the suite for exactly the reason `live_test_log.dart` is split
/// from its runner: the suite needs a credential, a network, and a repository
/// it permanently grows; the DECISIONS need none of those. Which window a
/// breached margin is asking for, the wording of that ask, and the shape of the
/// ledger a standing check accumulates are all answerable in a millisecond —
/// and a decision that can only be exercised by an hour-long account-gated run
/// is a decision nobody checks.
library;

import 'live_test_log.dart';

/// The scale suites' explicit opt-in, beyond the credential.
///
/// A token alone must not be enough. The suite permanently seeds issues into a
/// repository (GitHub's REST API cannot delete an issue, only close it) and
/// spends most of an hour's core quota, so a credentialed developer running
/// the live suites must not trip over it by accident.
const scaleOptInVar = 'WEBWORK_SCALE_TEST';

/// `owner/repo` of the corpus repository.
const scaleRepoVar = 'WEBWORK_SCALE_REPO';

/// The retirement's own opt-in, beyond [scaleOptInVar].
///
/// A retirement is as irreversible as a create: the surplus issues are closed
/// and stripped of the family label and the body marker, so the walk and the
/// search stop seeing them and only a human can find them again. A second
/// variable, never implied by the first, because the first is already an
/// hour of quota and the second is the only thing that ever *reduces* the
/// corpus (woneprpd91).
const scaleRetireVar = 'WEBWORK_SCALE_RETIRE';

/// Minutes the retirement stage may spend before stopping cleanly, or unset
/// for no bound. A retirement of several hundred issues is longer than one
/// command's patience; the stage is resumable by construction (a retired
/// issue is no longer family-labelled, so the next run does not list it),
/// and stopping on its own releases the live lock rather than leaving it to
/// go stale.
const scaleRetireBudgetVar = 'WEBWORK_SCALE_RETIRE_BUDGET';

/// How many annotated sections the corpus should hold.
const scaleSizeVar = 'WEBWORK_SCALE_SECTIONS';

/// The flush sizes S3 and S4 measure at, comma-separated.
const scaleArmsVar = 'WEBWORK_SCALE_ARMS';

const defaultScaleRepo = 'al-the-bear-automated/tom_webwork_livetest';
const defaultScaleSections = 250;
const defaultScaleArms = [1, 10, 50];

/// The arms [spec] asks for, or [defaultScaleArms] when it asks for nothing.
///
/// Settable because a full run is not always affordable, and the run that
/// proved it went red on GitHub's **content-creation block** — roughly 500
/// creations an hour, which two full runs reach — leaving the stages after the
/// failure unexercised. A stage that can only be run at the size that
/// exhausts the account is a stage nobody can check a change to.
///
/// Refuses rather than repairs. A malformed list is a typo in a command that
/// is about to spend an hour and seed issues nothing can delete, and quietly
/// substituting the default would run the expensive thing the caller did not
/// ask for.
List<int> scaleArms(String? spec) {
  if (spec == null || spec.trim().isEmpty) return defaultScaleArms;
  final arms = <int>[];
  for (final part in spec.split(',')) {
    // `int.tryParse` already tolerates surrounding whitespace, so a list typed
    // into a shell as "1, 10, 50" parses without help; the trim below is for
    // the error message, where an untrimmed token reads as a second defect.
    final n = int.tryParse(part);
    if (n == null || n < 1) {
      throw FormatException(
        '$scaleArmsVar must be a comma-separated list of positive integers '
        '(e.g. "1,10,50"); "${part.trim()}" is not one',
        spec,
      );
    }
    arms.add(n);
  }
  return arms;
}

/// Whether [suite] is a scale suite.
///
/// A filename convention, matching the one `discoverLiveSuites` already uses
/// for live suites, and for the same reason: a hand-written list is a second
/// register of a set the directory already holds, and the second scale suite
/// would be the one missing from it. `--scale` then selects a *set*, so
/// nothing about the runner has to change when one is added.
bool isScaleSuite(String suite) =>
    suite.endsWith('_test.dart') && suite.contains('scale');

/// The scale suites among [groups], as `--scale` selects them.
///
/// Returns an **empty** list when nothing matches, never the input. That is the
/// whole contract: the caller refuses on empty, and a selector that fell back
/// to "everything" on no match would run every live suite with the opt-in set —
/// the opposite of what was asked, and expensive in a way nothing undoes, since
/// GitHub's REST API cannot delete an issue.
List<LiveSuiteGroup> selectScaleSuites(List<LiveSuiteGroup> groups) => [
      for (final group in groups)
        if (group.suites.any(isScaleSuite))
          LiveSuiteGroup(
            packageDirectory: group.packageDirectory,
            package: group.package,
            isFlutter: group.isFlutter,
            suites: group.suites.where(isScaleSuite).toList(),
          ),
    ];

/// Whether the shipped [window] still carries D11 §6.1's 2× margin over a
/// [worst] observed index lag.
///
/// The margin is the property, not the bare comparison. §6.1 sets the window at
/// roughly double the worst measurement precisely because the failure is not
/// symmetric: a window that merely *exceeds* the observed lag is one bad day
/// away from a duplicate issue, which nothing merges and no user sees happen.
bool marginHolds({required Duration worst, required Duration window}) =>
    worst * 2 <= window;

/// How many times [worst] the shipped [window] is, for a report to state.
double marginOf({required Duration worst, required Duration window}) =>
    worst.inMilliseconds == 0
        ? double.infinity
        : window.inMilliseconds / worst.inMilliseconds;

/// The window a [worst] lag is asking for: double it, then round **up** to the
/// next five seconds.
///
/// Rounding up rather than to the nearest is the same asymmetry again — the
/// cost of five seconds too many is five seconds, once per flush that creates
/// anything; the cost of a second too few is a split correspondence. Five is
/// the step because the value is a human-facing default in a spec paragraph,
/// and `13 s` invites the next reader to wonder what is special about 13.
Duration nextConsistencyWindow(Duration worst) {
  final doubled = (worst.inMilliseconds * 2 / 1000).ceil();
  return Duration(seconds: ((doubled + 4) ~/ 5) * 5);
}

/// The amendment a breached margin is asking for, in full, naming the constant,
/// the file, the value and the spec section.
///
/// Written out rather than left to the reader because of what a margin failure
/// IS: not a defect in the code under test, but the standing check noticing
/// that a number in a specification has been outgrown. A failure that says
/// "raise the default" and stops has handed the reader a research task at the
/// exact moment they are least likely to take it.
String amendmentRequest({
  required int corpus,
  required int samples,
  required Duration worst,
  required Duration window,
}) {
  final wanted = nextConsistencyWindow(worst);
  final margin = marginOf(worst: worst, window: window);
  return '''
### AMENDMENT REQUESTED — raise the consistency window

The worst of $samples samples at $corpus annotated sections was ${_s(worst)},
and the shipped default is ${_s(window)} — a margin of ${margin.toStringAsFixed(2)}×
where D11 §6.1 asks for 2×.

1. Raise `WebworkGitHubIssueAnnotationStore.defaultListConsistencyWindow` in
   `tom_webwork_core/lib/src/github/github_issue_store.dart` to
   **${wanted.inSeconds} s**.
2. Record this measurement as an amendment in **D11 §6.1** of the
   collaboration specification (`wave1.spec_collaboration.webwork.md`), beside
   the existing ones, so the series showing the lag growing with the repository
   stays readable.

**This is a spec amendment, not a build break.** The suite is account-gated and
runs on no commit, and it fails HERE — while the shipped window is still
nominally longer than the observed lag — precisely so that raising it costs
nothing. What it is preventing is a section acquiring two issues, which nothing
merges and no user sees happen.''';
}

/// The ledger's header, written once when the file is created.
const scaleLedgerHeader = '''
# woneprpb20 — GitHub-Issues scale check: run ledger

One row per run of the scale suite, appended.

**The repository this suite measures grows every time it runs.** A single
overwritten report therefore answers "what was the lag" only for the last run,
and cannot show the one thing the numbers exist for: whether the lag is still
inside the window as the corpus gets bigger. The series is the evidence; one
number is an anecdote.

| run (UTC) | repository | corpus | worst lag | window | margin | verdict | retired | after |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
''';

/// The verdict a run reached about the consistency window.
enum ScaleVerdict {
  /// The margin held.
  ok('ok'),

  /// The margin was breached — see [amendmentRequest].
  amend('**AMEND**'),

  /// The lag stage did not run, so this run says nothing about the window.
  ///
  /// Named rather than blank: a blank cell in a series reads as "nothing
  /// changed", which is the one thing an unmeasured run does not claim.
  notMeasured('not measured');

  const ScaleVerdict(this.label);
  final String label;
}

/// One ledger row.
String scaleLedgerRow({
  required DateTime at,
  required String repository,
  required int corpus,
  required Duration? worst,
  required Duration window,
  required ScaleVerdict verdict,
  required int retired,
  required int after,
}) {
  final margin = worst == null
      ? '—'
      : '${marginOf(worst: worst, window: window).toStringAsFixed(2)}×';
  return '| ${_stamp(at)} | `$repository` | $corpus | '
      '${worst == null ? '—' : _s(worst)} | ${_s(window)} | $margin | '
      '${verdict.label} | $retired | $after |';
}

/// Which family-labelled issues a retirement closes: the **newest** beyond
/// [target], by issue number, so the oldest [target] stay as the stable
/// corpus and what goes is what the latest runs added.
///
/// [numbers] in any order; the answer is ascending. Empty at or below the
/// target — a retirement never takes the corpus under what S1 would seed
/// back, which would be paying twice for nothing.
List<int> surplusToRetire({
  required Iterable<int> numbers,
  required int target,
}) {
  final sorted = numbers.toList()..sort();
  if (sorted.length <= target) return const [];
  return sorted.sublist(target);
}

/// The per-run report's file name: one file per run, named by when it ran.
///
/// Per run rather than one file overwritten, for the reason the ledger exists —
/// and named by the clock rather than numbered, so two runs cannot collide and
/// the directory sorts chronologically without anything having to read it.
String scaleReportName(DateTime at) =>
    '${_stamp(at).replaceAll(':', '-').replaceAll(' ', 'T')}.md';

String _stamp(DateTime at) {
  final u = at.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${u.year}-${two(u.month)}-${two(u.day)} '
      '${two(u.hour)}:${two(u.minute)}:${two(u.second)}Z';
}

String _s(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
