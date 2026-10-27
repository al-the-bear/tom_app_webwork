/// The D11 §6 GitHub-Issues annotation backend: one issue thread per annotated
/// section.
///
/// Three decisions carry this file, and each of them is a defence against a
/// specific way the correspondence can be lost:
///
/// 1. **A section is identified by a hidden body marker, not by the issue
///    number, title or label.** A number changes on transfer, a title is the
///    first thing a human edits, and GitHub *drops labels the target repository
///    does not have* when an issue is transferred. Only the body survives all
///    three verbatim. The label remains the fast query key; the marker is the
///    truth, and finding an issue by marker re-applies its missing labels.
/// 2. **The fenced `webwork-collaboration` block is authoritative for todos
///    and appointments; issue open/closed is a write-only projection.** Reading
///    state back from a bit would collapse a multi-todo bucket, and reading it
///    back from checkboxes would lose `estimate`, `tags` and `dependencies`
///    outright.
/// 3. **Every write merges before it patches.** GitHub offers no compare-and-
///    swap on an issue body, so the only defence against overwriting a
///    colleague is to re-read, three-way merge with the same D11 §7.2 function
///    the sidecar uses, write, and verify. That is what makes a concurrent
///    remote edit merge rather than vanish.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_basics/utilities.dart';
import 'dart:math' as math;

import 'package:meta/meta.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:uuid/uuid.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../collaboration/annotation_journal.dart';
import '../collaboration/annotation_merge.dart';
import '../collaboration/annotation_store.dart';
import 'package:tom_basics/diagnostics.dart';
import '../model/annotation.dart';
import '../model/appointment.dart';
import '../model/collaboration.dart';
import '../model/comment.dart';
import '../model/ref.dart' show webworkIsUuid;

/// Raised when GitHub answers, but not in a way the backend can act on.
class WebworkGitHubAnnotationException
    implements Exception, TomStructuredFailure {
  final String sectionId;
  final String operation;
  final Object? cause;

  const WebworkGitHubAnnotationException(
    this.sectionId,
    this.operation, {
    this.cause,
  });

  /// The section, the operation (a phrase this file writes), and GitHub's
  /// status — not GitHub's message, which is not this codebase's text.
  @override
  Map<String, Object> get diagnosticFields => {
        'section': sectionId,
        'operation': operation,
        if (cause != null) 'cause': cause.runtimeType.toString(),
        if (cause case final GitHubException github)
          'status': github.statusCode,
      };

  @override
  String toString() => 'Annotations on section $sectionId: could not '
      '$operation${cause == null ? '' : ' ($cause)'}';
}

/// `WebworkAnnotationStore` over GitHub Issues (D11 §6).
final class WebworkGitHubIssueAnnotationStore extends WebworkAnnotationStoreBase {
  /// Put on every Webwork-managed issue so one label query finds the whole
  /// family. Without it, loading a folder would mean either listing every
  /// issue in the repository or issuing one query per known section.
  @visibleForTesting
  static const familyLabel = 'webwork:annotations';

  /// Deliberately terse. **GitHub caps a label name at 50 characters**, and a
  /// section id is a 36-character UUID, so the readable `webwork:section:`
  /// leaves 52 and GitHub answers 422 `resource: Label, code: invalid`. Ten
  /// characters keeps the *whole* id in the label, which is worth more than
  /// legibility: a truncated id would make the label ambiguous and turn every
  /// label hit into a possible mismatch.
  static const _sectionLabelPrefix = 'webwork:s:';

  /// The searchable text of the body marker.
  ///
  /// Separate from [_sectionLabelPrefix] on purpose: the two used to be the same
  /// string, which silently coupled the marker's wording to a label-length
  /// limit that has nothing to do with issue bodies. The body is not capped, so
  /// the marker stays spelled out.
  static const _markerKey = 'webwork:section:';

  static const _markerPrefix = '<!-- $_markerKey';
  static const _markerSuffix = ' -->';

  /// What a D11 §5 retirement rewrites the marker key to.
  ///
  /// Retirement cannot delete anything on this backend — the annotations live
  /// in issue threads a team is reading — so it has to make the issues
  /// *undiscoverable* instead, and the marker is what makes them discoverable
  /// after a label edit or a transfer. Neutralising the key rather than the
  /// whole line keeps the fact legible in the body ("this issue was a Webwork
  /// section, and Webwork let it go") and makes un-retiring a mechanical
  /// reverse rather than a reconstruction.
  static const _retiredMarkerKey = 'webwork:retired-section:';

  static const _retiredMarkerPrefix = '<!-- $_retiredMarkerKey';

  static const _fenceOpen = '```webwork-collaboration';
  static const _fenceClose = '```';

  static const _commentMarkerPrefix = '<!-- webwork:comment=';

  /// Bounded like the D3 §2.3 CAS retries: a body race is rare, and a loop
  /// that never gives up turns a busy issue into a hang.
  static const _maxBodyAttempts = 3;

  /// The namespace a GitHub-authored comment's Webwork id is derived under.
  ///
  /// Derived rather than minted so that two clones — and two runs on one
  /// clone — agree on the id of a comment Webwork did not write. A random id
  /// would make the same human comment a different annotation on every host.
  static final _commentIdNamespace = Namespace.url.value;

  final GitHubApiClient client;
  final String owner;
  final String repo;

  @override
  final WebworkAnnotationScope scope;

  /// Where mutations wait when the transport is unreachable (D11 §7.3).
  final WebworkAnnotationJournal journal;

  final DateTime Function() clock;

  /// Supplies the human hint an issue is titled with. A hint only — the marker
  /// is authoritative — so a caller with no headline to hand may omit it.
  final String Function(String sectionId)? headlineOf;

  /// How long GitHub may take to show a newly created issue in a *list* or
  /// *search* result.
  ///
  /// Measured against a real repository rather than assumed: an issue created
  /// at t=0 was missing from the label-filtered list at 0.9 s, 2.3 s and 3.5 s
  /// and present at 4.8 s; a second run put the unfiltered list at 5.3 s and
  /// the label-filtered one at 5.7 s. `getIssue` by number, by contrast, is
  /// fresh immediately. So this is a property of GitHub's index, not of one
  /// endpoint, and querying differently does not escape it.
  ///
  /// The lag also **grows with the repository**: re-measured against the same
  /// repository once it held ~340 annotated issues, the three samples were
  /// 4.2 s, 5.1 s and 6.1 s. That is not alarming in itself, but it moved the
  /// worst case from 5.7 s to 6.1 s while the default stood still, and the
  /// direction is the one that matters — a bigger repository is the case a
  /// product meets later, not earlier.
  ///
  /// Fifteen seconds is roughly double the worst measurement *at that size*,
  /// which is the margin the design intends: the cost of being wrong is not
  /// symmetric (see [_settleIndex]). Too long costs one extra wait per flush
  /// that creates anything — five seconds, once, and never per section. Too
  /// short costs a section a **second issue**, which nothing afterwards merges
  /// and no user can see happening. Tests set it to zero to skip the settle
  /// entirely.
  @visibleForTesting
  final Duration listConsistencyWindow;

  /// The shipped default for [listConsistencyWindow], named so that a caller
  /// reasoning about the margin — a scale test, say — can compare against the
  /// value that actually ships rather than restating it.
  @visibleForTesting
  static const defaultListConsistencyWindow = Duration(seconds: 15);

  /// sectionId → issue number (the D3 §3 cache §6.1 calls for).
  final Map<String, int> _issueNumbers = {};

  /// sectionId → prose outside the fenced block, preserved across rewrites so
  /// a human's note in the issue body is not collateral damage of a todo edit.
  final Map<String, String> _issueProse = {};

  /// sectionId → the bucket as last seen on GitHub: the **merge ancestor**.
  /// Without it an item a colleague added would be indistinguishable from one
  /// we deleted.
  final Map<String, WebworkSectionAnnotations> _base = {};

  /// sectionId → (Webwork comment id → GitHub comment id). GitHub owns comment
  /// identity; this is the only place the two id spaces meet.
  final Map<String, Map<String, int>> _commentIds = {};

  /// Sections whose native comment thread has been fetched (§3 `loadSection`).
  final Set<String> _threadsLoaded = {};

  /// sectionId → the entity tag of the thread as last read, and the thread it
  /// tagged. A **cache**, deliberately apart from [_base], which is the merge
  /// ancestor: the two coincide only until a merge adopts a colleague's
  /// change, and woneprpc72 showed they must stay apart. A `304` hands back
  /// the cached thread; our own writes drop both, because a tag kept across
  /// `_syncComments` would answer `304` about a thread we just changed.
  final Map<String, String> _threadEtags = {};
  final Map<String, List<WebworkComment>> _threadCache = {};

  /// Mutations applied in memory but not yet pushed, in order — the journal's
  /// input if the push turns out to be impossible.
  final List<_RecordedMutation> _recorded = [];

  /// Whether [_enumerateByMarker] has indexed **every** marker in the
  /// repository.
  ///
  /// False until an enumeration completes, and false again whenever one could
  /// not see everything. Only `true` licenses a resolution to read "the label
  /// found nothing" as "no issue exists" (§6.1.1).
  bool _markerIndexComplete = false;

  /// Whether the last enumeration indexed **every** marker in the repository.
  ///
  /// Exposed so a measurement can *report* it. An incomplete index is a cost
  /// (every resolution pays for its own search again), not a fault, and it
  /// heals itself as GitHub's index catches up — but a suite that cannot see
  /// which of the two regimes it measured is reporting a number without its
  /// units.
  @visibleForTesting
  bool get markerIndexComplete => _markerIndexComplete;

  /// What the marker search claimed to hold, against how many markered issues
  /// the load established exist. Null until a load has run.
  ///
  /// These are the two figures whose disagreement `_enumerateByMarker` refuses
  /// to ignore; see its doc for why `known` counts the enumeration's own
  /// rescues as well as the family-label walk's issues.
  @visibleForTesting
  ({int indexed, int known})? get markerIndexCoverage => _markerIndexCoverage;

  ({int indexed, int known})? _markerIndexCoverage;

  /// Sections the marker enumeration rescued — present in the repository but
  /// absent from the family-label walk, i.e. transferred or label-stripped.
  ///
  /// Healed **lazily**, when the section is actually resolved, rather than in
  /// the enumeration itself. Re-labelling everything it finds would turn a
  /// read-only load into a burst of mutative writes against the ~80/minute
  /// content-creation limit (§6.1.2) — on exactly the path whose cheapness is
  /// the point.
  final Set<String> _needsLabelRestore = {};

  /// sectionId → when we last failed to find an issue for it.
  ///
  /// Negative results need caching as much as positive ones: without this,
  /// every flush of a section whose annotations were all deleted would re-run
  /// the label query *and* the marker search to be told "still nothing".
  ///
  /// A *timestamp* rather than a set, because a negative expires. GitHub's
  /// issue list and search are eventually consistent (see
  /// [listConsistencyWindow]), so "not found" is only ever a statement about
  /// the index at that instant — cached forever, it would make a colleague's
  /// brand-new thread permanently invisible to this store.
  final Map<String, DateTime> _noIssueSince = {};

  /// Conflicts auto-resolved by the last [flush], for the merge view (D4).
  final List<WebworkAnnotationConflict> conflicts = [];

  /// The D3 §7 port. Bound by the composition root; the default discards, so
  /// forgetting to bind it changes what a build *reports* and never what it
  /// does.
  ///
  /// What the store reports here is the one fact it holds at exactly the
  /// moment it matters and that nothing else can see: a marker enumeration
  /// that could **not** complete (§6.1.1). The fallback is correct and silent
  /// — every later resolution pays its own two searches — so a repository
  /// that crosses GitHub's search ceiling gets a create-flush 100× more
  /// expensive per section with nothing said, and the first sign is a bulk
  /// import drawing throttles for no visible reason.
  final TomDiagnostics diagnostics;

  TomBackoffPolicy _backoff = TomBackoffPolicy.defaults;

  /// The D3 §1.2 `sync` group's backoff, which decides how long a pause lasts
  /// when GitHub stated no instant ([pause]).
  TomBackoffPolicy get backoff => _backoff;

  @override
  void adoptBackoff(TomBackoffPolicy policy) => _backoff = policy;

  /// Samples the [backoff] jitter, in `[0, 1)`. Injectable for tests.
  @visibleForTesting
  double Function() jitterSource = _defaultJitter;

  static final _random = math.Random();

  static double _defaultJitter() => _random.nextDouble();

  WebworkAnnotationPause? _pause;

  /// The rate limit this store is waiting out (D11 §7.3).
  ///
  /// This is the backend that meets a content-creation block: an unpaced
  /// burst of comments earns one, and issue and comment writes are what it
  /// refuses. A client that stops at the refusal was measured to see it clear
  /// in a minute or two, so it is a wait and not a failure — the work goes to
  /// the journal, nothing more is sent until the instant has passed, and the
  /// D28 loop delivers it then. Sending on through a block is what extends it.
  @override
  WebworkAnnotationPause? get pause {
    final pause = _pause;
    if (pause == null || !pause.until.isAfter(clock())) return null;
    return pause;
  }

  WebworkGitHubIssueAnnotationStore({
    required this.client,
    required this.owner,
    required this.repo,
    required this.scope,
    WebworkAnnotationJournal? journal,
    DateTime Function()? clock,
    this.headlineOf,
    this.listConsistencyWindow = defaultListConsistencyWindow,
    this.diagnostics = const TomNullDiagnostics(),
  })  : journal = journal ?? WebworkMemoryAnnotationJournal(),
        clock = clock ?? (() => DateTime.now().toUtc());

  @visibleForTesting
  static String sectionLabel(String sectionId) =>
      '$_sectionLabelPrefix$sectionId';

  /// The hidden first line that makes an issue findable after a rename, a
  /// label edit, or a transfer into another repository.
  @visibleForTesting
  static String sectionMarker(String sectionId) =>
      '$_markerPrefix$sectionId$_markerSuffix';

  /// The section a body belongs to, or null if it carries no marker.
  @visibleForTesting
  static String? sectionIdOf(String? body) => _markedSectionIdOf(
        body,
        _markerPrefix,
      );

  /// The marker a retired issue carries in place of [sectionMarker].
  static String _retiredSectionMarker(String sectionId) =>
      '$_retiredMarkerPrefix$sectionId$_markerSuffix';

  /// The section a **retired** body once belonged to, or null.
  ///
  /// The inverse of [sectionIdOf] across a retirement, and the reason the
  /// retired marker keeps the id at all: without it a retirement would be
  /// indistinguishable from a human having deleted the marker line, and there
  /// would be nothing to un-retire against.
  @visibleForTesting
  static String? retiredSectionIdOf(String? body) => _markedSectionIdOf(
        body,
        _retiredMarkerPrefix,
      );

  static String? _markedSectionIdOf(String? body, String prefix) {
    if (body == null) return null;
    for (final line in body.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith(prefix) && trimmed.endsWith(_markerSuffix)) {
        return trimmed
            .substring(prefix.length, trimmed.length - _markerSuffix.length)
            .trim();
      }
    }
    return null;
  }

  /// [body] with its live section marker replaced by the retired one.
  ///
  /// Only the marker line is touched: the prose, the §6.2 fenced block and the
  /// comment thread are the annotations themselves, and retirement is required
  /// not to destroy them.
  @visibleForTesting
  static String retireIssueBody(String body, String sectionId) {
    final lines = body.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (trimmed.startsWith(_markerPrefix) &&
          trimmed.endsWith(_markerSuffix)) {
        lines[i] = _retiredSectionMarker(sectionId);
        break;
      }
    }
    return lines.join('\n');
  }

  /// The issue number currently cached for [sectionId]; for diagnostics and
  /// for a test that wants to assert the correspondence directly.
  @visibleForTesting
  int? issueNumberFor(String sectionId) => _issueNumbers[sectionId];

  /// Every section with an annotation issue, plus anything already in memory.
  ///
  /// The correspondence cache, not the buckets, is what this backend knows: a
  /// section whose only annotations are comments has an issue and no bucket
  /// until its thread is fetched. Falling back to the inherited
  /// `state.sections.keys` would make such a section invisible to the §5
  /// migration — which retires this store immediately afterwards.
  @override
  Iterable<String> knownSections() =>
      {..._issueNumbers.keys, ...state.sections.keys};

  // ── Loading ─────────────────────────────────────────────────────────────

  @override
  @protected
  Future<void> loadAll() async {
    // One paginated label query rather than one query per section: the family
    // label exists precisely so this is O(pages), not O(sections).
    final issues = await _guard('*', 'list the annotation issues', () {
      return client.listAllIssues(
        owner: owner,
        repo: repo,
        state: 'all',
        labels: const [familyLabel],
      );
    });

    for (final issue in issues) {
      final sectionId = sectionIdOf(issue.body);
      if (sectionId == null) continue;
      _issueNumbers[sectionId] = issue.number;
      _absorbBody(sectionId, issue.body);
      // A transfer keeps the labels the target repository already defines, so
      // an issue can arrive with the family label and without its section
      // label. The walk finds it all the same; the missing label is restored
      // on its first resolution, as for an issue only the marker found.
      if (!issue.labels.any((label) => label.name == sectionLabel(sectionId))) {
        _needsLabelRestore.add(sectionId);
      }
    }

    // The label walk cannot see an issue that arrived by transfer into a
    // repository without the family label, because GitHub drops the labels the
    // target does not define — which is the whole reason §6.1 has a marker
    // step at all. Enumerating the marker *here*, once, is what
    // lets every later resolution skip its own search.
    await _enumerateByMarker();
  }

  /// Indexes every issue in the repository carrying a section marker, in one
  /// paginated search, and records whether that enumeration was **complete**.
  ///
  /// This is the warm index §6.1.1 permits a resolution to trust, and it is
  /// built from the *marker* rather than from the family label deliberately.
  /// A label-built index cannot answer the question the per-section search
  /// asks: a transferred issue arrives with its labels dropped (WONEPRP6-30
  /// measures exactly that), so it is absent from the label walk and present
  /// in the repository. An index that missed it would turn "the label found
  /// nothing" into "no issue exists" and create a duplicate — losing §6.1's
  /// guarantee that a transfer cannot orphan a section, silently, in the
  /// **normal** case of a store that has loaded.
  ///
  /// Cost moves rather than appearing: a create-flush of *n* new sections paid
  /// 2*n* searches (§6.1.1), and pays this enumeration's pages instead — one
  /// per 100 annotated sections, once.
  ///
  /// **Completeness is checked, not assumed.** GitHub's search caps at 1000
  /// results and may answer `incomplete_results` under load, so an enumeration
  /// that could not see everything leaves [_markerIndexComplete] false and
  /// every resolution goes on paying for its own search. A partial index that
  /// claimed to be whole would be worse than none: it would answer "no issue"
  /// for sections it simply never reached.
  ///
  /// **`total_count` describes the search index, not the repository**, and the
  /// two are not the same set. Measured against a real repository holding 460
  /// markered issues, the marker search answered `total_count: 283` with
  /// `incomplete_results: false` — a third of the repository missing, reported
  /// as a complete answer, because from search's point of view it *was* one.
  /// An enumeration that terminated on `seen >= total_count` alone therefore
  /// indexed 283 issues and set [_markerIndexComplete], which licenses a
  /// resolution to read "the label found nothing" as "no issue exists" — the
  /// duplicate this design exists to prevent, reintroduced by believing a
  /// figure that was never about the repository.
  ///
  /// So completeness needs a second, *local* witness, and one is available
  /// without another request: **every markered issue this load has already
  /// established exists** — the family-label walk's, plus whatever this
  /// enumeration itself rescued. If search's own `total_count` does not reach
  /// that number, search is demonstrably missing issues that are demonstrably
  /// there.
  ///
  /// The witness has to include the rescues, and the reason is not symmetry.
  /// Compare against the labelled set alone and search's rescues count toward
  /// covering it: three labelled issues search has not absorbed, plus three
  /// transferred ones it has, is `total_count: 3` against six known — which
  /// reads as complete while search holds *none* of the three it was being
  /// checked against.
  ///
  /// It is a necessary condition and not a sufficient one: an issue that is
  /// in neither index is in neither count, so nothing local can see it. What
  /// this removes is the silent failure; what survives is the honest expense
  /// of paying for a search per resolution while the index catches up.
  Future<void> _enumerateByMarker() async {
    const perPage = 100;
    // Capped where GitHub caps: past 1000 results the API stops paginating, so
    // asking for page 11 answers nothing useful and spends search budget.
    const maxPages = 10;

    var seen = 0;
    for (var page = 1; page <= maxPages; page++) {
      final result = await _guard(
        '*',
        'enumerate the section markers',
        () => client.searchIssues(
          query: 'repo:$owner/$repo is:issue "$_markerKey" in:body',
          perPage: perPage,
          page: page,
        ),
      );
      if (result.incompleteResults) {
        _markerIndexCoverage =
            (indexed: result.totalCount, known: _issueNumbers.length);
        _markerIndexComplete = false;
        _reportIncompleteEnumeration(
          cause: markerEnumerationIncompleteResults,
          reportedTotal: result.totalCount,
          page: page,
        );
        return;
      }
      for (final issue in result.items) {
        final sectionId = sectionIdOf(issue.body);
        if (sectionId == null) continue;
        // `putIfAbsent`: the label walk ran first and its issues are the same
        // ones, so this only adds what the labels could not see.
        if (_issueNumbers.containsKey(sectionId)) continue;
        _issueNumbers[sectionId] = issue.number;
        _absorbBody(sectionId, issue.body);
        // The label walk ran first and missed it, so its labels are gone.
        _needsLabelRestore.add(sectionId);
      }
      seen += result.items.length;
      // Terminated on the **total**, not on "the page came back smaller than I
      // asked for". A server is free to answer with a shorter page than
      // `per_page` requested — GitHub caps it, and does so silently — so
      // reading a short page as the last one stops the walk early and calls a
      // prefix complete. `total_count` is the only figure that says how much
      // there is; an empty page is the belt-and-braces stop, so a server that
      // reported a total it cannot deliver ends the loop rather than spinning
      // it to `maxPages`.
      if (result.items.isEmpty || seen >= result.totalCount) {
        // Counted HERE, after the rescues have been absorbed, so the witness
        // is everything this load knows exists rather than the half of it the
        // labels happened to show.
        final known = _issueNumbers.length;
        _markerIndexCoverage = (indexed: result.totalCount, known: known);
        _markerIndexComplete = result.totalCount >= known;
        if (!_markerIndexComplete) {
          _reportIncompleteEnumeration(
            cause: markerEnumerationBehindWitness,
            reportedTotal: result.totalCount,
            page: page,
          );
        }
        return;
      }
    }
    // Ran out of pages with more still to come: the repository holds more
    // annotated sections than search will enumerate.
    _markerIndexCoverage = (indexed: seen, known: _issueNumbers.length);
    _markerIndexComplete = false;
    _reportIncompleteEnumeration(
      cause: markerEnumerationPageCeiling,
      reportedTotal: seen,
      page: maxPages,
    );
  }

  /// GitHub answered `incomplete_results`: the search index was under load
  /// and declined to finish. Transient; a later load may complete.
  @visibleForTesting
  static const markerEnumerationIncompleteResults = 'incomplete-results';

  /// The walk ran out of pages with more to come: the repository holds more
  /// annotated sections than search will enumerate (the 1000-result ceiling).
  /// Permanent for this repository, and the cost law changes with it.
  @visibleForTesting
  static const markerEnumerationPageCeiling = 'page-ceiling';

  /// Search's total fell short of the markered issues this load already
  /// knew of (the §6.1.1 local witness): the index is behind the repository.
  @visibleForTesting
  static const markerEnumerationBehindWitness = 'behind-witness';

  /// One D3 §7 finding per enumeration that could not complete, at `warn` —
  /// worth recording, not worth interrupting anybody over. Locators and counts
  /// only; never a body.
  ///
  /// The three causes are reported apart because their remedies differ: an
  /// `incomplete-results` answer is GitHub under load and clears on its own;
  /// `behind-witness` is an index that has not caught up with a transfer or a
  /// burst of creation and will; `page-ceiling` is the repository's size and
  /// does not, so from here every new section costs two searches and a
  /// create-flush is bound at fifteen sections a minute.
  void _reportIncompleteEnumeration({
    required String cause,
    required int reportedTotal,
    required int page,
  }) {
    diagnostics.log(TomDiagnosticEvent(
      operation: 'annotation.marker-index.incomplete',
      level: TomDiagnosticLevel.warn,
      at: clock(),
      fields: {
        'repository': '$owner/$repo',
        'scope': scope.folder,
        'cause': cause,
        'reportedTotal': reportedTotal,
        'known': _issueNumbers.length,
        'page': page,
      },
    ));
  }

  /// Fetches [sectionId]'s native comment thread, once.
  ///
  /// Deferred out of [loadAll] deliberately: comments are one request per
  /// issue, so an eager fetch would make opening a folder with 300 annotated
  /// sections cost 300 requests to show a panel the user may never open.
  @override
  Future<void> loadSection(String sectionId) async {
    await load();
    if (_threadsLoaded.contains(sectionId)) return;

    final int? number;
    final List<WebworkComment> remote;
    try {
      number = await _resolveIssue(sectionId);
      remote = number == null
          ? const []
          : await _fetchComments(sectionId, number);
    } on WebworkGitHubAnnotationException {
      rethrow;
    } catch (error) {
      // The request never landed. Every mutation goes through here, so a
      // strict `loadSection` would make "no network" mean "no annotating" —
      // exactly the case the journal (§7.3) exists to survive. The section is
      // deliberately left un-loaded, so the thread is fetched for real once the
      // transport is back.
      offlineFailures[sectionId] = error;
      return;
    }

    if (number == null) {
      // Deliberately *not* marked loaded. "No issue" is the one answer here
      // that can be wrong — GitHub's index lags its writes — and
      // `_threadsLoaded` never expires, so caching a lagged miss in it would
      // hide a colleague's brand-new thread from this store for its whole life.
      // The expiring negative in `_noIssueSince` is what keeps this from
      // costing a request per keystroke; it just stops costing one *forever*.
      return;
    }
    _threadsLoaded.add(sectionId);

    final bucket = state.bucketFor(sectionId);
    final have = bucket.comments.map((c) => c.id).toSet();
    for (final comment in remote) {
      if (!have.contains(comment.id)) bucket.comments.add(comment);
    }
    _base[sectionId] = _baseOf(sectionId).copy()
      ..comments.clear()
      ..comments.addAll(remote);
    state.pruneEmpty();
  }

  // ── Persisting ──────────────────────────────────────────────────────────

  @override
  @protected
  Future<void> persist(Set<String> sections) async {
    conflicts.clear();
    offlineFailures.clear();
    try {
      await _persist(sections);
    } finally {
      // The count is what the user reads, and the queue is what is owed: a
      // section held by an earlier flush is still owed while the pause lasts.
      if (pause != null) {
        for (final entry in await journal.pending()) {
          offlineFailures[entry.sectionId] = _pause!;
        }
      }
    }
  }

  Future<void> _persist(Set<String> sections) async {
    // Nothing is sent while a rate limit is being waited out: the writes are
    // kept, durably, for the loop to deliver once it is over.
    if (pause != null) return _holdAll(sections);
    // The queue goes first (§7.3). A flush is the moment this store next talks
    // to GitHub, so it is also the moment it finds out the transport came back
    // — and delivering the new write while last week's is still queued would
    // publish a thread out of the order it was written in.
    await _drainJournal();
    if (pause != null) return _holdAll(sections);
    // Sorted so a failure part way through a multi-section flush resumes at a
    // predictable point and a request log reads the same twice.
    final ordered = sections.toList()..sort();

    // Two passes. The first writes everything that already has an issue and
    // collects the sections that would need a new one; the second creates them,
    // but only after [_settleIndex] has made "not found" mean something.
    final pending = <String>[];
    for (final sectionId in ordered) {
      // A section after the one that met a limit is not sent either: the
      // refusal is account-wide, and sending on is what extends it.
      if (pause != null) {
        await _hold(sectionId);
        continue;
      }
      if (await _push(sectionId, mayCreate: false) ==
          _SectionOutcome.needsIssue) {
        pending.add(sectionId);
      }
    }
    if (pending.isEmpty) return;
    if (pause != null) return _holdAll(pending);

    await _settleIndex();
    for (final sectionId in pending) {
      if (pause != null) {
        await _hold(sectionId);
        continue;
      }
      await _push(sectionId, mayCreate: true);
    }
  }

  /// Keeps [sectionId]'s writes for the loop while a [pause] is in force.
  Future<void> _hold(String sectionId) async {
    offlineFailures[sectionId] = _pause!;
    await _journalSection(sectionId);
  }

  Future<void> _holdAll(Iterable<String> sections) async {
    for (final sectionId in sections.toList()..sort()) {
      await _hold(sectionId);
    }
  }

  /// Whether [error] is a rate limit, recording the [pause] it calls for.
  bool _pauseFor(WebworkGitHubAnnotationException error) {
    final cause = error.cause;
    if (cause == null) return false;
    final wait = tomGitHubWaitOf(
      cause,
      backoff: _backoff,
      now: clock(),
      jitterSample: jitterSource(),
    );
    if (wait == null) return false;
    _pause = WebworkAnnotationPause(kind: wait.kind, until: wait.until);
    diagnostics.log(TomDiagnosticEvent(
      operation: 'annotation.paused',
      level: TomDiagnosticLevel.warn,
      at: clock(),
      fields: {
        'repository': '$owner/$repo',
        'scope': scope.folder,
        'section': error.sectionId,
        'kind': wait.kind.name,
        'until': wait.until.toIso8601String(),
      },
    ));
    return true;
  }

  /// Reconciles one section under the D11 §7.3 offline rule.
  Future<_SectionOutcome> _push(String sectionId,
      {required bool mayCreate}) async {
    try {
      if (await _reconcile(sectionId, mayCreate: mayCreate)) {
        // Deliberately *not* clearing `_recorded`: the mutations have not been
        // pushed yet, and forgetting them here would leave the second pass with
        // nothing to journal if the transport dies in between.
        return _SectionOutcome.needsIssue;
      }
    } on WebworkGitHubAnnotationException catch (error) {
      // GitHub answered and refused. A rate limit is a wait: the work is kept
      // for the loop, which sends it once the limit is over. Anything else —
      // auth, validation — is not an offline condition, and journalling it
      // would hide a request that will fail identically on replay.
      if (!_pauseFor(error)) rethrow;
      await _hold(sectionId);
      return _SectionOutcome.journalled;
    } catch (error) {
      // Not a GitHub answer — the request never landed. That is the offline
      // case D11 §7.3 owns: queue this section's mutations and let the flush
      // succeed, because the work is now durable in the journal rather than
      // only in memory.
      offlineFailures[sectionId] = error;
      await _journalSection(sectionId);
      return _SectionOutcome.journalled;
    }
    _recorded.removeWhere((m) => m.sectionId == sectionId);
    return _SectionOutcome.written;
  }

  /// Re-reads [sectionId]'s issue, merges, and writes the difference back.
  ///
  /// Returns true when the section needs an issue that this call declined to
  /// create, which only ever happens with `mayCreate: false`.
  Future<bool> _reconcile(String sectionId, {required bool mayCreate}) async {
    if (mayCreate) {
      // The negative recorded by the first pass is precisely what must not be
      // trusted, so it is dropped rather than left to age out: re-asking is the
      // entire reason for coming back here.
      _noIssueSince.remove(sectionId);
    }
    // The first pass asks the label and nothing more. A section the label
    // does not find comes back as "needs an issue", and the second pass asks
    // the marker after the shared wait — so a marker search here could only
    // ever decide what the second pass decides again. It was the third search
    // per new section (see [_settleIndex]).
    final missedAt = _noIssueSince[sectionId];
    final knownAbsent = _markerIndexComplete ||
        (missedAt != null &&
            clock().difference(missedAt) < listConsistencyWindow);
    final resolved = await _resolveIssue(sectionId, searchMarker: mayCreate);

    final int number;
    if (resolved == null) {
      final local = state.sections[sectionId] ?? WebworkSectionAnnotations();
      // Deferred even with nothing local to write, unless absence is already
      // established: without the marker search this pass cannot know that no
      // issue exists, and an issue the label lost (a transfer) may be owed a
      // deletion.
      if (!mayCreate) return !(local.isEmpty && knownAbsent);
      if (local.isEmpty) return false; // Nothing to say and nowhere to say it.
      await _createIssue(sectionId, local);
      return false;
    } else {
      number = resolved;
    }

    for (var attempt = 1;; attempt++) {
      // Re-read per attempt rather than once: the previous attempt adopted its
      // merge into `state`, and *that* is what this attempt has to defend.
      final local = state.sections[sectionId] ?? WebworkSectionAnnotations();
      final issue = await _guard(
        sectionId,
        'read issue #$number',
        () => client.getIssue(owner: owner, repo: repo, number: number),
      );
      _absorbProse(sectionId, issue.body);
      final remote = _structuredOf(issue.body)
        ..comments.addAll(await _threadOf(sectionId, number));

      final result = webworkMergeAnnotations(
        WebworkCollaboration(sections: {sectionId: local}),
        WebworkCollaboration(sections: {sectionId: remote}),
        base: WebworkCollaboration(sections: {sectionId: _baseOf(sectionId)}),
      );
      conflicts.addAll(result.conflicts);
      final merged =
          result.merged.sections[sectionId] ?? WebworkSectionAnnotations();

      await _syncComments(sectionId, number, merged: merged, remote: remote);

      final wroteBody =
          await _syncBody(sectionId, number, issue: issue, merged: merged);

      // The merge is the store's new truth — including anything the remote
      // contributed — so the caller's next read sees the colleague's edit.
      // Adopted before the race check, which reads `state`.
      adoptBucket(sectionId, merged.copy());

      if (wroteBody &&
          attempt < _maxBodyAttempts &&
          await _bodyRaced(sectionId, number)) {
        // Somebody patched the same body between our read and our write. Loop:
        // re-read, merge their version in, write again. The ancestor stays
        // where it was on purpose — an unverified write is not something
        // GitHub is known to hold, and recording it as the ancestor would make
        // the next attempt see our own losing edit as "unchanged" and drop it.
        continue;
      }
      _base[sectionId] = merged.copy();
      return false;
    }
  }

  // ── Retirement (D11 §5) ─────────────────────────────────────────────────

  /// Retires every annotation issue this folder owns: neutralise the marker,
  /// then drop the two Webwork labels.
  ///
  /// The other two backends retire by moving a file into `.history/`. This one
  /// cannot: the annotations are issue threads a team is reading and GitHub is
  /// the system of record for them, so "without destroying it" here means
  /// **touch nothing but the two things that make the issue ours** — the body
  /// marker and the labels. Prose, the §6.2 fenced block, the comment thread
  /// and the open/closed state are left exactly as they are.
  ///
  /// **Marker first, labels second**, and the order is load-bearing in one
  /// direction only. Interrupted after the marker, the issue still carries the
  /// labels but every resolution path verifies `sectionIdOf` before accepting a
  /// hit, so it is already invisible; the retirement simply resumes. Interrupted
  /// the other way round, the labels are gone but the marker is intact — and
  /// [_resolveIssue]'s marker path *restores the labels* as self-healing, so
  /// the folder would put itself straight back into discovery.
  ///
  /// Stripping the labels alone would be self-undoing for exactly that reason,
  /// which is why the marker is the part that matters.
  @override
  @protected
  Future<void> retireSource() async {
    // Load first: `_issueNumbers` is what we retire, and a store retired
    // without loading would leave every issue it never resolved discoverable.
    await load();

    // Sorted so an interrupted retirement resumes at a predictable point and a
    // request log reads the same twice.
    final ordered = _issueNumbers.keys.toList()..sort();
    for (final sectionId in ordered) {
      await retireIssue(sectionId: sectionId, number: _issueNumbers[sectionId]!);
    }

    // Every cache keyed by section is now a claim about a folder this store no
    // longer serves. Left behind, `_issueNumbers` alone would let a stray
    // `flush` write annotations back into issues we just retired.
    _issueNumbers.clear();
    _issueProse.clear();
    _base.clear();
    _threadEtags.clear();
    _threadCache.clear();
    _commentIds.clear();
    _threadsLoaded.clear();
    _noIssueSince.clear();
    _recorded.clear();
    _reflectedInMemory.clear();
    _markerIndexComplete = false;
    _needsLabelRestore.clear();

    // **Wait out the consistency window before returning** (woneprpc76).
    //
    // D11 §5 states retirement as an observable — "a freshly constructed store
    // of the source backend on the same folder loads zero buckets" — and that
    // is the sentence the retirement UI asks an operator to verify. Measured
    // against a real repository with both indexes holding every section
    // beforehand, it was **not** true at t=0: one of three sections still
    // resolved the instant `retire()` returned, and convergence took 13.7 s.
    // An operator who verified in that gap would be told the retirement had
    // failed when it had not, and the likely next act is to retire again or
    // migrate back.
    //
    // Paid **once**, after the last write, exactly as §6.1's create path pays
    // its wait once per flush rather than once per section — a retirement of
    // three hundred sections waits one window, not three hundred. The constant
    // is the same one, so the standing scale check that re-validates it
    // (woneprpc73) re-validates this too.
    //
    // A poll would return a second or two sooner and cost a request per
    // section to find that out; on a large retirement that is hundreds of
    // requests to save seconds on an act that already rewrote every issue.
    //
    // The surprise the measurement removed: the **search** index cleared as
    // fast as the label list. A neutralised body propagates in seconds, where
    // a newly created one can take minutes (woneprpc73 measured search holding
    // 283 of 460 markered issues) — so a retirement does not have to outwait
    // the lag that makes creation expensive.
    if (listConsistencyWindow > Duration.zero) {
      await Future<void>.delayed(listConsistencyWindow);
    }
  }

  // ── Issue resolution ────────────────────────────────────────────────────

  /// The issue carrying [sectionId]'s annotations, or null if none exists yet.
  ///
  /// [searchMarker] false asks the label alone and answers null for "the label
  /// found nothing", without recording a negative — a caller that has not
  /// searched has not learned that no issue exists.
  Future<int?> _resolveIssue(String sectionId,
      {bool searchMarker = true}) async {
    final cached = _issueNumbers[sectionId];
    if (cached != null) {
      if (_needsLabelRestore.contains(sectionId)) {
        await _restoreLabels(sectionId, cached);
      }
      return cached;
    }
    final missedAt = _noIssueSince[sectionId];
    if (missedAt != null &&
        clock().difference(missedAt) < listConsistencyWindow) {
      return null;
    }
    _noIssueSince.remove(sectionId);

    final byLabel = await _guard(
      sectionId,
      'query the section label',
      () => client.listAllIssues(
        owner: owner,
        repo: repo,
        state: 'all',
        labels: [sectionLabel(sectionId)],
      ),
    );
    for (final issue in byLabel) {
      if (sectionIdOf(issue.body) == sectionId) {
        _issueNumbers[sectionId] = issue.number;
        _absorbBody(sectionId, issue.body);
        return issue.number;
      }
    }

    // The label found nothing. Either the issue does not exist, or it was
    // transferred here — in which case GitHub dropped the labels the target
    // repository did not already have, and the marker is all that is left.
    //
    // Unless the markers have already been enumerated whole (§6.1.1). That
    // index was built from the same query this search would run, so a section
    // missing from it is a section with no issue, and searching again asks a
    // question already answered — 2 searches per new section, which is what
    // binds a create-flush to 15 sections a minute against the 30/minute
    // search budget.
    if (_markerIndexComplete) {
      _noIssueSince[sectionId] = clock();
      return null;
    }
    if (!searchMarker) return null;

    final found = await _findByMarker(sectionId);
    if (found == null) {
      _noIssueSince[sectionId] = clock();
      return null;
    }

    _issueNumbers[sectionId] = found.number;
    _absorbBody(sectionId, found.body);
    await _restoreLabels(sectionId, found.number);
    return found.number;
  }

  /// Puts the family and section labels back on an issue the marker found.
  ///
  /// Self-healing, so the next lookup is a cheap label query instead of a
  /// search — and so the issue rejoins the family-label walk, which is the
  /// O(pages) index §6.1 credits. An issue rescued only by the marker and
  /// never re-labelled would depend on the search enumeration forever.
  Future<void> _restoreLabels(String sectionId, int number) async {
    _needsLabelRestore.remove(sectionId);
    await _guard(
      sectionId,
      'restore the labels on issue #$number',
      () => client.addLabelsToIssue(
        owner: owner,
        repo: repo,
        issueNumber: number,
        labels: [familyLabel, sectionLabel(sectionId)],
      ),
    );
  }

  /// Waits out [listConsistencyWindow] so that the queries which follow see
  /// every issue that already existed when this flush began.
  ///
  /// Why a create needs this at all: "the query found nothing" and "no issue
  /// exists" are indistinguishable at the moment of asking, because the index
  /// lags. The *read* path can live with the ambiguity — a colleague's
  /// brand-new thread arriving a few seconds late is a delay, and it heals
  /// itself. The *write* path cannot: creating on a stale negative gives one
  /// section **two** issues, nothing afterwards merges them, and the
  /// correspondence is split for good. The damage is asymmetric, so the rule
  /// is asymmetric.
  ///
  /// What makes a negative trustworthy is the gap, not its age. A query issued
  /// at t + window reflects every write made before t, so a second negative
  /// after the wait *proves* no issue existed when the flush started — the
  /// strongest claim available, since a genuinely simultaneous create by
  /// another clone is a real race that no amount of polling resolves.
  ///
  /// One wait serves the whole flush rather than one per section, which is the
  /// difference between importing fifty freshly annotated sections in one
  /// window and in fifty.
  ///
  /// **What a new section costs in searches**, the budget that binds (D11
  /// §6.1: 30 a minute). With a complete marker index, none: the enumeration
  /// already answered every section. With an incomplete one, exactly two —
  /// the marker search the edit makes when it loads the section, and the
  /// confirming negative after this wait. The flush's first pass asks the
  /// label only and never searches. It used to search too, and that was the
  /// third search a 50-section import measured live (woneprpc141: 1 → 2,
  /// 10 → 20, 50 → ~150): the edit's cached negative expires after
  /// [listConsistencyWindow], fifty edits that each pay for a search outlast
  /// it, and so the first pass searched again for an answer the second pass
  /// was always going to ask for after the wait. Re-measured live on
  /// 2026-10-01 with the index behind (187 of 298 markers indexed): fifty new
  /// sections cost 102 searches on a loaded store and 104 on a cold one (the
  /// extra four are the enumeration's pages), with 2 throttled instead of 6.
  ///
  /// **Why not one enumeration after the wait instead of a search per
  /// section.** In the regime where these searches happen at all, the
  /// enumeration has just declined to vouch for itself — `incomplete_results`,
  /// a total behind the issues the load knows exist, or the 1000-result
  /// ceiling — so a section missing from it is not shown to be absent, and a
  /// create on that negative is how a section gets a second issue. A search
  /// for one marker returns a handful of results and is not subject to
  /// either limit. Where the enumeration *is* complete, the per-section
  /// searches are already skipped.
  Future<void> _settleIndex() async {
    if (listConsistencyWindow == Duration.zero) return;
    await Future<void>.delayed(listConsistencyWindow);
  }

  Future<GitHubIssue?> _findByMarker(String sectionId) async {
    final result = await _guard(
      sectionId,
      'search for the section marker',
      () => client.searchIssues(
        query: 'repo:$owner/$repo is:issue "$_markerKey$sectionId" in:body',
        perPage: 100,
      ),
    );
    for (final issue in result.items) {
      // Verified rather than trusted: GitHub's code search is fuzzy, and a
      // near-match would attach a section's annotations to a stranger's issue.
      if (sectionIdOf(issue.body) == sectionId) return issue;
    }
    return null;
  }

  Future<int> _createIssue(
      String sectionId, WebworkSectionAnnotations bucket) async {
    final headline = headlineOf?.call(sectionId);
    final issue = await _guard(
      sectionId,
      'create the annotation issue',
      () => client.createIssue(
        owner: owner,
        repo: repo,
        title: headline == null || headline.isEmpty
            ? 'Webwork section $sectionId'
            : headline,
        body: encodeIssueBody(sectionId, _issueProse[sectionId], bucket),
        labels: [familyLabel, sectionLabel(sectionId)],
      ),
    );
    _issueNumbers[sectionId] = issue.number;
    _noIssueSince.remove(sectionId);
    _threadsLoaded.add(sectionId);

    // The body carried todos/appointments; comments still need their thread.
    final posted = <WebworkComment>[];
    for (final comment in WebworkComment.sorted(bucket.comments)) {
      posted.add(await _createComment(sectionId, issue.number, comment));
    }
    await _project(sectionId, issue.number, bucket, currentState: issue.state);

    // The ancestor is what GitHub holds, which for comments is the posted form,
    // not the one we handed over. Adopted too, so a reader of this store sees
    // the same annotation a second clone would fetch.
    final stored = bucket.copy()
      ..comments.clear()
      ..comments.addAll(posted);
    adoptBucket(sectionId, stored.copy());
    _base[sectionId] = stored;
    return issue.number;
  }

  // ── Comments (canonical: the native thread) ──────────────────────────────

  Future<List<WebworkComment>> _threadOf(String sectionId, int number) {
    _threadsLoaded.add(sectionId);
    return _fetchComments(sectionId, number);
  }

  /// The thread, read **conditionally** (D11 §6.1.1 as amended, woneprpd90).
  ///
  /// The request is spent either way — this is the read woneprpc72 showed
  /// must not be skipped — but a `304` costs no quota and carries no body,
  /// and it witnesses the thread itself rather than the issue around it.
  Future<List<WebworkComment>> _fetchComments(
      String sectionId, int number) async {
    final result = await _guard(
      sectionId,
      'read the comments of issue #$number',
      () => client.listAllCommentsConditional(
        owner: owner,
        repo: repo,
        issueNumber: number,
        ifNoneMatch: _threadEtags[sectionId],
      ),
    );
    if (result.notModified) {
      // Unchanged since the tagged read: the cached thread is the thread.
      // Copied out, because the caller's merge mutates what it is handed.
      return [for (final c in _threadCache[sectionId]!) c.copyWith()];
    }
    final ids = _commentIds.putIfAbsent(sectionId, () => {})..clear();
    final comments = <WebworkComment>[];
    for (final gh in result.value!) {
      final comment = _decodeComment(gh);
      ids[comment.id] = gh.id;
      comments.add(comment);
    }
    final etag = result.etag;
    if (etag == null) {
      _threadEtags.remove(sectionId);
      _threadCache.remove(sectionId);
    } else {
      _threadEtags[sectionId] = etag;
      _threadCache[sectionId] = [for (final c in comments) c.copyWith()];
    }
    return comments;
  }

  /// Our own write changed the thread: the tag no longer witnesses it.
  void _threadChanged(String sectionId) {
    _threadEtags.remove(sectionId);
    _threadCache.remove(sectionId);
  }

  Future<void> _syncComments(
    String sectionId,
    int number, {
    required WebworkSectionAnnotations merged,
    required WebworkSectionAnnotations remote,
  }) async {
    final ids = _commentIds.putIfAbsent(sectionId, () => {});
    final remoteById = {for (final c in remote.comments) c.id: c};
    final mergedIds = merged.comments.map((c) => c.id).toSet();

    // Iteration is over a fresh sorted list, so replacing entries of
    // `merged.comments` inside the loop is safe — and necessary: every write
    // has to leave `merged` holding what GitHub now holds, because `merged`
    // becomes both the adopted state and the merge ancestor.
    for (final comment in WebworkComment.sorted(merged.comments)) {
      final existing = remoteById[comment.id];
      if (existing == null) {
        _replaceComment(
            merged, await _createComment(sectionId, number, comment));
        _threadChanged(sectionId);
        continue;
      }
      if (existing == comment) continue;
      // Non-null by construction: `remote` came from `_fetchComments`, which
      // records a GitHub id for every comment it decoded.
      final githubId = ids[comment.id]!;
      final updated = await _guard(
        sectionId,
        'edit comment $githubId',
        () => client.updateComment(
          owner: owner,
          repo: repo,
          commentId: githubId,
          body: _encodeCommentBody(comment),
        ),
      );
      _replaceComment(merged, _decodeComment(updated));
      _threadChanged(sectionId);
    }

    for (final comment in remote.comments) {
      if (mergedIds.contains(comment.id)) continue;
      final githubId = ids[comment.id]!;
      await _guard(
        sectionId,
        'delete comment $githubId',
        () => client.deleteComment(
          owner: owner,
          repo: repo,
          commentId: githubId,
        ),
      );
      ids.remove(comment.id);
      _threadChanged(sectionId);
    }
  }

  /// Makes one issue undiscoverable as [sectionId]'s annotation source: the
  /// body marker is neutralised (so the marker search stops matching it) and
  /// the family and section labels are removed (so the label walk stops
  /// listing it). The thread and its prose survive; nothing is deleted, and
  /// the issue is not closed — that is a caller's decision, not a
  /// retirement's.
  ///
  /// Public because a **corpus** has to be brought back to size the same way
  /// a folder is retired (D11 §5): the scale suite grows its repository by
  /// ~130 issues a run and GitHub cannot delete one, so the only way down is
  /// this, per surplus issue, and a second copy of these steps would be the
  /// one that stopped agreeing with the walk and the search (woneprpd91).
  @visibleForTesting
  Future<void> retireIssue({
    required String sectionId,
    required int number,
  }) async {
    final issue = await _guard(
      sectionId,
      'read issue #$number before retiring it',
      () => client.getIssue(owner: owner, repo: repo, number: number),
    );

    final body = issue.body ?? '';
    if (sectionIdOf(body) == sectionId) {
      await _guard(
        sectionId,
        'neutralise the section marker on issue #$number',
        () => client.updateIssue(
          owner: owner,
          repo: repo,
          number: number,
          body: retireIssueBody(body, sectionId),
        ),
      );
    }

    // Only the labels the issue actually carries: GitHub answers 404 for a
    // label that is not on the issue, so removing blind would turn a resumed
    // retirement into a failure.
    final present = issue.labels.map((l) => l.name).toSet();
    for (final label in [familyLabel, sectionLabel(sectionId)]) {
      if (!present.contains(label)) continue;
      await _guard(
        sectionId,
        'remove the label "$label" from issue #$number',
        () => client.removeLabelFromIssue(
          owner: owner,
          repo: repo,
          issueNumber: number,
          label: label,
        ),
      );
    }
  }

  /// Swaps the entry sharing [stored]'s annotation id for [stored] itself.
  static void _replaceComment(
      WebworkSectionAnnotations bucket, WebworkComment stored) {
    final index = bucket.comments.indexWhere((c) => c.id == stored.id);
    if (index < 0) {
      bucket.comments.add(stored);
    } else {
      bucket.comments[index] = stored;
    }
  }

  /// Posts [comment] and returns it **as GitHub now holds it**.
  ///
  /// The returned form matters: GitHub owns `author`, `created` and `updated`
  /// (§6.2), so the comment we sent and the comment that exists differ in three
  /// fields. Recording the sent form as the merge ancestor would make the very
  /// next reconcile see a phantom remote edit — and, because GitHub's clock is
  /// the later one, resolve it against us and discard the local edit.
  Future<WebworkComment> _createComment(
      String sectionId, int number, WebworkComment comment) async {
    final created = await _guard(
      sectionId,
      'post a comment on issue #$number',
      () => client.addComment(
        owner: owner,
        repo: repo,
        issueNumber: number,
        body: _encodeCommentBody(comment),
      ),
    );
    _commentIds.putIfAbsent(sectionId, () => {})[comment.id] = created.id;
    return _decodeComment(created);
  }

  /// The comment body as GitHub stores it: the text, then a hidden marker
  /// carrying what GitHub has no field for.
  ///
  /// `author`, `created` and `updated` are **not** in the marker — GitHub owns
  /// them, and a second copy would be a second truth to keep in step. The
  /// editor is: GitHub's REST surface names a comment's author and not who
  /// last edited it, so `editedBy` (D11 §8.1 rule 7) rides here,
  /// percent-encoded so that an id holding `;` or `-->` cannot end the marker.
  static String _encodeCommentBody(WebworkComment comment) {
    final parts = <String>[
      'webwork:comment=${comment.id}',
      if (comment.editedBy != null)
        'edited=${Uri.encodeComponent(comment.editedBy!)}',
      if (comment.blockId != null) 'block=${comment.blockId}',
      if (comment.replyTo != null) 'reply=${comment.replyTo}',
      if (comment.resolved) 'resolved=1',
    ];
    return '${comment.body}\n\n<!-- ${parts.join(';')} -->';
  }

  /// Reads a GitHub comment back, whether or not Webwork wrote it.
  ///
  /// A comment authored directly in the GitHub UI has no marker; it is ingested
  /// as a plain section-level comment (D11 §6.3) under a **derived** id, so
  /// every clone calls it the same annotation.
  ///
  /// A marker whose id is not a UUID is **refused** as a marker (D11 §1.2) and
  /// the comment is read the way an unmarked one is. Refusing the comment
  /// itself, as a sidecar refuses a malformed file, is not open here: an issue
  /// thread is text anyone with access can type into, and one hand-written
  /// marker would otherwise take a whole section's thread down with it. What
  /// is refused is the identity the marker claimed, not what the person wrote.
  WebworkComment _decodeComment(GitHubComment gh) {
    final lines = gh.body.split('\n');
    var markerIndex = -1;
    for (var i = lines.length - 1; i >= 0; i--) {
      final trimmed = lines[i].trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith(_commentMarkerPrefix) &&
          trimmed.endsWith(_markerSuffix)) {
        markerIndex = i;
      }
      break;
    }

    final fields = <String, String>{};
    if (markerIndex >= 0) {
      final marker = lines[markerIndex].trim();
      for (final part in marker
          .substring('<!-- '.length, marker.length - _markerSuffix.length)
          .split(';')) {
        final eq = part.indexOf('=');
        if (eq < 0) continue;
        fields[part.substring(0, eq).trim()] = part.substring(eq + 1).trim();
      }
      if (!webworkIsUuid(fields['webwork:comment'] ?? '')) markerIndex = -1;
    }

    if (markerIndex < 0) {
      return WebworkComment(
        id: const Uuid().v5(
          _commentIdNamespace,
          'webwork:github-comment:$owner/$repo#${gh.id}',
        ),
        created: gh.createdAt,
        updated: gh.updatedAt == gh.createdAt ? null : gh.updatedAt,
        author: gh.user.login,
        body: gh.body.trimRight(),
      );
    }

    final edited = fields['edited'];
    return WebworkComment(
      id: fields['webwork:comment']!.toLowerCase(),
      created: gh.createdAt,
      updated: gh.updatedAt == gh.createdAt ? null : gh.updatedAt,
      author: gh.user.login,
      editedBy: edited == null ? null : _decodeEditor(edited),
      blockId: fields['block'],
      body: lines.sublist(0, markerIndex).join('\n').trimRight(),
      replyTo: fields['reply'],
      resolved: fields['resolved'] == '1',
    );
  }

  /// The marker's `edited=` value, or null when it is not valid
  /// percent-encoding — a hand-edited marker loses its editor, not its comment.
  static String? _decodeEditor(String encoded) {
    try {
      return Uri.decodeComponent(encoded);
    } on ArgumentError {
      return null;
    }
  }

  // ── Body (canonical: the fenced block) ──────────────────────────────────

  /// Rewrites the issue body if the fenced block changed. Returns whether it
  /// issued a patch.
  Future<bool> _syncBody(
    String sectionId,
    int number, {
    required GitHubIssue issue,
    required WebworkSectionAnnotations merged,
  }) async {
    final wanted = encodeIssueBody(sectionId, _issueProse[sectionId], merged);
    if (wanted == (issue.body ?? '')) {
      await _project(sectionId, number, merged, currentState: issue.state);
      return false;
    }
    await _guard(
      sectionId,
      'rewrite the body of issue #$number',
      () => client.updateIssue(
        owner: owner,
        repo: repo,
        number: number,
        body: wanted,
      ),
    );
    await _project(sectionId, number, merged, currentState: issue.state);
    return true;
  }

  /// Whether the issue moved under us between the read and the write.
  ///
  /// GitHub offers no If-Match on an issue patch, so the only honest check is
  /// to read the body back and see whether it is the one we sent.
  Future<bool> _bodyRaced(String sectionId, int number) async {
    final issue = await _guard(
      sectionId,
      'verify the body of issue #$number',
      () => client.getIssue(owner: owner, repo: repo, number: number),
    );
    final merged = state.sections[sectionId] ?? WebworkSectionAnnotations();
    return encodeIssueBody(sectionId, _issueProse[sectionId], merged) !=
        (issue.body ?? '');
  }

  /// Issue open/closed as a projection of todo state (D11 §6.2).
  ///
  /// **Only when the bucket has todos.** A comments-only issue carries no todo
  /// obligation, so Webwork has no opinion about whether it is open — and a
  /// store that closed it would be overruling the human who opened it.
  Future<void> _project(
    String sectionId,
    int number,
    WebworkSectionAnnotations bucket, {
    required String currentState,
  }) async {
    if (bucket.todos.isEmpty) return;
    final done = bucket.todos.every((t) => t.todo.isDone);
    final obligated = bucket.appointments.any(_isOutstanding);
    final wanted = done && !obligated ? 'closed' : 'open';
    if (wanted == currentState) return;
    await _guard(
      sectionId,
      'set issue #$number to $wanted',
      () => client.updateIssue(
        owner: owner,
        repo: repo,
        number: number,
        state: wanted,
      ),
    );
  }

  /// A recurring appointment is outstanding unconditionally: a series with no
  /// end never stops obliging, and expanding one to prove otherwise would cost
  /// a full recurrence walk on every write.
  bool _isOutstanding(CalendarAppointment appointment) =>
      appointment.recurrence != null || appointment.end.isAfter(clock());

  /// Marker line, then the human prose, then the fenced block.
  /// The issue body for [sectionId]: the marker line, whatever prose a human
  /// put outside the fence, and the §6.2 fenced block holding the structured
  /// half of [bucket].
  ///
  /// Public because it is the canonical section-bucket → issue-body encoding,
  /// and a caller that has to *produce* one without driving a whole flush —
  /// a fixture seeding a repository, a migration, a diagnostic — would
  /// otherwise reimplement it, and a second encoding is a second format.
  @visibleForTesting
  static String encodeIssueBody(
    String sectionId,
    String? prose,
    WebworkSectionAnnotations bucket,
  ) {
    final structured = <String, Object?>{
      if (bucket.todos.isNotEmpty)
        'todos': [
          for (final t in WebworkAnnotatedTodo.sorted(bucket.todos)) t.toMap()
        ],
      if (bucket.appointments.isNotEmpty)
        'appointments': [
          for (final a
              in WebworkCalendarCodec.sortedAppointments(bucket.appointments))
            a.toMap()
        ],
    };

    final buffer = StringBuffer(sectionMarker(sectionId))..write('\n');
    final trimmed = prose?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      buffer
        ..write('\n')
        ..write(trimmed)
        ..write('\n');
    }
    if (structured.isNotEmpty) {
      buffer
        ..write('\n')
        ..write(_fenceOpen)
        ..write('\n')
        ..write(tomEmitYamlDocument(structured))
        ..write(_fenceClose)
        ..write('\n');
    }
    return buffer.toString();
  }

  void _absorbBody(String sectionId, String? body) {
    _absorbProse(sectionId, body);
    final bucket = _structuredOf(body);
    final existing = state.sections[sectionId];
    if (existing == null) {
      if (bucket.isNotEmpty) state.sections[sectionId] = bucket;
    } else {
      existing.todos
        ..clear()
        ..addAll(bucket.todos);
      existing.appointments
        ..clear()
        ..addAll(bucket.appointments);
    }
    final base = _baseOf(sectionId);
    base.todos
      ..clear()
      ..addAll(bucket.todos);
    base.appointments
      ..clear()
      ..addAll(bucket.appointments);
    _base[sectionId] = base;
    state.pruneEmpty();
  }

  /// Keeps whatever a human wrote in the body outside the fence, so a todo
  /// edit does not silently delete their note.
  void _absorbProse(String sectionId, String? body) {
    if (body == null) {
      _issueProse.remove(sectionId);
      return;
    }
    final lines = body.split('\n');
    final kept = <String>[];
    var inFence = false;
    for (final line in lines) {
      final trimmed = line.trim();
      if (!inFence && trimmed == _fenceOpen) {
        inFence = true;
        continue;
      }
      if (inFence) {
        if (trimmed == _fenceClose) inFence = false;
        continue;
      }
      if (trimmed.startsWith(_markerPrefix) && trimmed.endsWith(_markerSuffix)) {
        continue;
      }
      kept.add(line);
    }
    final prose = kept.join('\n').trim();
    if (prose.isEmpty) {
      _issueProse.remove(sectionId);
    } else {
      _issueProse[sectionId] = prose;
    }
  }

  /// The todos and appointments the fenced block holds. A body with no fence
  /// yields an empty bucket, which is how a comments-only issue reads.
  static WebworkSectionAnnotations _structuredOf(String? body) {
    if (body == null) return WebworkSectionAnnotations();
    final lines = body.split('\n');
    final open = lines.indexWhere((l) => l.trim() == _fenceOpen);
    if (open < 0) return WebworkSectionAnnotations();
    var close = -1;
    for (var i = open + 1; i < lines.length; i++) {
      if (lines[i].trim() == _fenceClose) {
        close = i;
        break;
      }
    }
    if (close < 0) return WebworkSectionAnnotations();
    final text = lines.sublist(open + 1, close).join('\n');
    final parsed = yaml.loadYaml(text);
    if (parsed is! Map) return WebworkSectionAnnotations();
    return WebworkSectionAnnotations.fromMap(parsed);
  }

  WebworkSectionAnnotations _baseOf(String sectionId) =>
      _base.putIfAbsent(sectionId, WebworkSectionAnnotations.new);

  // ── Offline (D11 §7.3) ──────────────────────────────────────────────────

  /// Journal entries **this instance** queued, and whose effect memory already
  /// carries.
  ///
  /// A replay applies its entries into memory, which is right when the queue
  /// outlived the process that wrote it — memory is then a fresh read of the
  /// remote and the entries are the only record of the work. It is wrong when
  /// the queue was written by *this* run, because the mutation was applied to
  /// memory when the user made it, and memory may since have moved past it.
  ///
  /// Undo is exactly that case and is not an edge of it. A delete that failed
  /// offline sits in the queue; the user presses Ctrl-Z, the store restores
  /// the comment, and the flush that follows re-applies the queued delete on
  /// top — so the store shows the comment gone while the queue's net effect is
  /// that it exists, and whichever of the two a later replay consults wins.
  /// The store and the journal must agree, and memory is the one the user is
  /// looking at.
  final Set<String> _reflectedInMemory = {};

  /// Moves [sectionId]'s recorded mutations into the durable queue.
  Future<void> _journalSection(String sectionId) async {
    for (final mutation in _recorded.where((m) => m.sectionId == sectionId)) {
      final entry = await journal.append(
        sectionId: mutation.sectionId,
        kind: mutation.kind,
        change: mutation.change,
        id: mutation.id,
        payload: mutation.payload,
      );
      _reflectedInMemory.add(entry.key);
    }
    _recorded.removeWhere((m) => m.sectionId == sectionId);
  }

  /// §7.3's retry: deliver the queue, and stay quiet when the transport is
  /// still down.
  ///
  /// The distinction [_push] draws is drawn again here, and it has to be: a
  /// GitHub *refusal* will refuse identically on every replay, so it propagates
  /// and the user is told; a request that never landed leaves the entries
  /// pending and reports them as the same offline failure they already were.
  /// What a queue that outlived its process reports as its failure.
  ///
  /// The original transport error died with the process that saw it, and
  /// inventing one would be worse than saying so.
  @visibleForTesting
  static const queuedBeforeThisSession =
      'queued before this session and not yet delivered';

  bool _reportedQueue = false;

  /// Makes a queue that outlived its process visible again.
  ///
  /// Without this the durability is pointless. `offlineFailures` is written on
  /// the *flush* path, so after a restart the entries are pending and the
  /// status line is empty: the user has a durable queue, no way to learn it
  /// exists, and therefore no way to retry it.
  ///
  /// It **reports** rather than delivering, which is the deliberate half. A
  /// drain here would have to decide what opening a folder should do about a
  /// GitHub *refusal*, and §7.3 has already answered that — a refusal is the
  /// user's to see, not the open path's to absorb into "annotations are
  /// unavailable for this folder". So the indicator appears, and the retry it
  /// offers is the path that already tells the two failure shapes apart.
  @override
  Future<void> load() async {
    await super.load();
    if (_reportedQueue) return;
    _reportedQueue = true;
    for (final entry in await journal.pending()) {
      offlineFailures.putIfAbsent(
          entry.sectionId, () => queuedBeforeThisSession);
    }
  }

  @override
  Future<void> retryUndelivered() async {
    // Asked for, so a throttle is asked through — an instant this side chose,
    // short, and retired by an answer — and a quota or a block is not: a quota
    // refuses until its stated reset, and sending into a block is what extends
    // it. The D28 §8 "Sync now" draws the same line (woneprpd86), so the two
    // indicators do not answer one refusal two ways.
    final waiting = pause;
    if (waiting != null && waiting.kind != TomRateLimitKind.throttle) {
      return;
    }
    _pause = null;
    // Cleared here rather than inside the drain, because [persist] has already
    // cleared it and doing it twice would discard failures the first pass of a
    // flush had just recorded. A retry that succeeds must leave the indicator
    // empty; one that does not re-fills it below.
    offlineFailures.clear();
    await _drainJournal();
  }

  Future<void> _drainJournal() async {
    if ((await journal.pending()).isEmpty) return;
    try {
      await replayJournal();
    } on WebworkGitHubAnnotationException catch (error) {
      if (!_pauseFor(error)) rethrow;
      for (final entry in await journal.pending()) {
        offlineFailures[entry.sectionId] = _pause!;
      }
    } catch (error) {
      // Still offline. Every entry the replay did not complete is still owed,
      // and it is re-reported per section rather than once, because the status
      // line counts sections and a silent retry would empty it.
      for (final entry in await journal.pending()) {
        offlineFailures[entry.sectionId] = error;
      }
    }
  }

  /// Replays everything the journal holds, then pushes it (D11 §7.3).
  ///
  /// Entries are applied into memory first and completed **only after** the
  /// section's push succeeds, so a network that drops again mid-replay costs a
  /// repeat, never a loss.
  @visibleForTesting
  Future<void> replayJournal() async {
    final entries = await journal.pending();
    if (entries.isEmpty) return;
    await load();

    final bySection = <String, List<WebworkAnnotationJournalEntry>>{};
    for (final entry in entries) {
      bySection.putIfAbsent(entry.sectionId, () => []).add(entry);
    }

    final ordered = bySection.keys.toList()..sort();
    for (final sectionId in ordered) {
      await loadSection(sectionId);
      for (final entry in bySection[sectionId]!) {
        // Skipped when memory already carries it — see [_reflectedInMemory].
        // The push below writes memory either way, so a skipped entry is still
        // delivered; what is skipped is overwriting the user's current state
        // with a snapshot of what it was when the request failed.
        if (_reflectedInMemory.contains(entry.key)) continue;
        applyJournalEntry(entry);
      }
    }

    // The same two passes [persist] uses, for the same reason: a section whose
    // *first* annotation was authored offline is exactly the one that arrives
    // here without an issue, and creating it on an unconfirmed negative is how
    // a replay would duplicate a thread a colleague created meanwhile.
    final pending = <String>[];
    for (final sectionId in ordered) {
      if (await _reconcile(sectionId, mayCreate: false)) {
        pending.add(sectionId);
        continue;
      }
      await _completeReplay(sectionId, bySection[sectionId]!);
    }
    if (pending.isEmpty) return;

    await _settleIndex();
    for (final sectionId in pending) {
      await _reconcile(sectionId, mayCreate: true);
      await _completeReplay(sectionId, bySection[sectionId]!);
    }
  }

  Future<void> _completeReplay(
      String sectionId, List<WebworkAnnotationJournalEntry> entries) async {
    for (final entry in entries) {
      await journal.complete(entry.key);
      _reflectedInMemory.remove(entry.key);
    }
    dirtySections.remove(sectionId);
  }

  @override
  void onMutation(WebworkAnnotationChange change) {
    // Captured now, not at flush time: if the flush turns out to be impossible
    // the state is all we have, and an entry whose payload was resolved later
    // could have been overwritten by a subsequent edit.
    _recorded.add(_RecordedMutation(
      sectionId: change.sectionId,
      kind: change.kind,
      change: change.change,
      id: change.id,
      payload: change.change == WebworkAnnotationChangeKind.removed
          ? null
          : payloadOf(change),
    ));
  }

  @override
  Future<void> dispose() async {
    await super.dispose();
    client.close();
  }

  /// Adds the section to every GitHub failure, so a caller reading a log knows
  /// *which* section's annotations are stuck rather than only which endpoint.
  Future<T> _guard<T>(
    String sectionId,
    String operation,
    Future<T> Function() body,
  ) async {
    try {
      return await body();
    } on GitHubException catch (error) {
      throw WebworkGitHubAnnotationException(
        sectionId,
        operation,
        cause: error,
      );
    }
  }
}

/// How one section fared in one pass of a flush.
enum _SectionOutcome {
  /// Reconciled against its issue; the recorded mutations can be forgotten.
  written,

  /// It has annotations but no issue, and this pass was not allowed to create
  /// one. Its mutations stay recorded for the second pass.
  needsIssue,

  /// The transport never landed; the mutations are in the journal.
  journalled,
}

/// One mutation held for the journal, payload captured at the moment it was
/// applied.
class _RecordedMutation {
  final String sectionId;
  final WebworkAnnotationKind kind;
  final WebworkAnnotationChangeKind change;
  final String id;
  final Map<String, Object?>? payload;

  const _RecordedMutation({
    required this.sectionId,
    required this.kind,
    required this.change,
    required this.id,
    this.payload,
  });
}
