/// D11 §5 backend selection and the explicit migration between backends.
///
/// The two rules this file exists to make unbreakable:
///
/// 1. **A folder uses exactly one backend at a time.** The two are never kept
///    in lock-step, so a folder that answers "GitHub Issues" to one caller and
///    "sidecar" to another would show each of them half the annotations.
/// 2. **Selection never silently falls back.** A folder configured for the
///    Issues backend that cannot reach GitHub is *offline* (D11 §7.3 journals
///    the writes), not *sidecar*. Falling back would fork the folder's
///    annotations into two stores that no later reconciliation could tell
///    apart from a genuine concurrent edit.
library;

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import '../model/annotation.dart';
import 'annotation_store.dart';

/// The backends D11 wave 1 defines. A later backend is a new value here plus a
/// new [WebworkAnnotationStore] implementation — never an edit to a consumer.
enum WebworkAnnotationBackend {
  /// The folder-scoped collaboration file (D11 §2, §4).
  sidecar('sidecar'),

  /// One GitHub issue per annotated section (D11 §6).
  githubIssues('github-issues');

  final String wire;

  const WebworkAnnotationBackend(this.wire);

  static WebworkAnnotationBackend fromWire(String value) =>
      WebworkAnnotationBackend.values.firstWhere(
        (b) => b.wire == value,
        orElse: () => throw FormatException(
            'Unknown annotation backend "$value"; expected one of '
            '${WebworkAnnotationBackend.values.map((b) => b.wire).join(', ')}'),
      );
}

/// Raised when a scope cannot serve the backend it was configured for.
///
/// Deliberately an exception rather than a fallback: see the file header.
class WebworkAnnotationBackendUnavailable
    implements Exception, TomStructuredFailure {
  final WebworkAnnotationScope scope;
  final WebworkAnnotationBackend requested;
  final String reason;

  const WebworkAnnotationBackendUnavailable({
    required this.scope,
    required this.requested,
    required this.reason,
  });

  @override
  Map<String, Object> get diagnosticFields => {'requested': requested.wire};

  @override
  String toString() =>
      'Annotation backend "${requested.wire}" is not available for '
      '${scope.folder}: $reason';
}

/// Whether [scope] names a GitHub-hosted folder (D3 §2.3).
bool webworkIsGitHubScope(WebworkAnnotationScope scope) =>
    TomGitHubLocator.matches(scope.folder);

/// The repository [scope] lives in, or null when it is not GitHub-hosted.
///
/// Separate from [TomGitHubLocator.parse] because that parses a *document*
/// locator and rightly insists on a non-empty path: `github:owner/repo` names no
/// file. A scope is exactly that shape — the folder left after D11 §4.1 drops
/// the document — so the issue backend, whose whole need is `owner`/`repo`, has
/// nothing to parse with. It lives here rather than beside the locator because
/// this file already owns what is GitHub-shaped *about a scope*, which is the
/// one place a consumer is allowed to ask.
({String owner, String repo, String? branch})? webworkGitHubRepoOf(
  WebworkAnnotationScope scope,
) {
  if (!webworkIsGitHubScope(scope)) return null;
  final rest = scope.folder.substring(TomGitHubLocator.scheme.length);
  final segments = rest.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.length < 2) return null;

  final owner = segments[0];
  var repo = segments[1];
  String? branch;
  final at = repo.indexOf('@');
  if (at >= 0) {
    branch = repo.substring(at + 1);
    repo = repo.substring(0, at);
    if (branch.isEmpty) branch = null;
  }
  if (owner.isEmpty || repo.isEmpty) return null;
  return (owner: owner, repo: repo, branch: branch);
}

/// The backends [scope] can serve, in preference order.
///
/// A GitHub-hosted folder can serve both; the Issues backend leads because it
/// is the strategy's primary target and gives humans native issue UX. A local
/// folder can only ever serve the sidecar.
List<WebworkAnnotationBackend> webworkAvailableBackends(WebworkAnnotationScope scope) =>
    webworkIsGitHubScope(scope)
        ? const [
            WebworkAnnotationBackend.githubIssues,
            WebworkAnnotationBackend.sidecar,
          ]
        : const [WebworkAnnotationBackend.sidecar];

/// Resolves the backend for [scope].
///
/// [configured] is the per-storage-location setting (D3 §1); null means "no
/// preference recorded", which resolves to the scope's default — the first
/// entry of [webworkAvailableBackends].
///
/// A [configured] backend the scope cannot serve throws. It does **not**
/// degrade to the default: a user who pinned a folder to GitHub Issues and got
/// a sidecar instead would not find out until the annotations were in the
/// wrong place.
WebworkAnnotationBackend webworkResolveAnnotationBackend(
  WebworkAnnotationScope scope, {
  WebworkAnnotationBackend? configured,
}) {
  final available = webworkAvailableBackends(scope);
  if (configured == null) return available.first;
  if (!available.contains(configured)) {
    throw WebworkAnnotationBackendUnavailable(
      scope: scope,
      requested: configured,
      reason: configured == WebworkAnnotationBackend.githubIssues
          ? 'the folder is not GitHub-hosted (its locator is not a '
              '"${TomGitHubLocator.scheme}" locator)'
          : 'no sidecar container is reachable',
    );
  }
  return configured;
}

/// What a migration did with one section (D11 §5): how many items of each
/// kind it moved, and which it found already present in the target.
///
/// One entry per section the source held anything for — including a section
/// whose every item was already in the target, because that section was still
/// **carried**: the source holds it, and retiring the source retires it.
class WebworkAnnotationMigrationSection {
  final String sectionId;
  final int comments;
  final int todos;
  final int appointments;

  /// Items already in the target under the same id, as `<kind> <id>`.
  final List<String> skipped;

  const WebworkAnnotationMigrationSection({
    required this.sectionId,
    required this.comments,
    required this.todos,
    required this.appointments,
    required this.skipped,
  });

  int get moved => comments + todos + appointments;

  @override
  String toString() => '$sectionId: $comments comments, $todos todos, '
      '$appointments appointments'
      '${skipped.isEmpty ? '' : ', ${skipped.length} already present'}';
}

/// What a completed backend migration moved (D11 §5), per section and kind.
///
/// Migration is reported rather than silent because it is the one moment the
/// folder's annotations exist in two places, and an operator who cannot see
/// what moved cannot verify that retiring the source is safe. The totals are
/// sums over [bySection] rather than fields of their own, so the summary and
/// the breakdown cannot disagree.
class WebworkAnnotationMigrationReport {
  final WebworkAnnotationBackend from;
  final WebworkAnnotationBackend to;

  /// Every section the copy carried, sorted by section id.
  final List<WebworkAnnotationMigrationSection> bySection;

  WebworkAnnotationMigrationReport({
    required this.from,
    required this.to,
    required List<WebworkAnnotationMigrationSection> bySection,
  }) : bySection = List.unmodifiable(
            [...bySection]..sort((a, b) => a.sectionId.compareTo(b.sectionId)));

  /// The ids of every section the copy carried — what retiring the source
  /// retires.
  Set<String> get sectionIds => {for (final s in bySection) s.sectionId};

  int get sections => bySection.length;
  int get comments => bySection.fold(0, (n, s) => n + s.comments);
  int get todos => bySection.fold(0, (n, s) => n + s.todos);
  int get appointments => bySection.fold(0, (n, s) => n + s.appointments);

  /// Items already present in the target under the same id, left untouched.
  ///
  /// A migration into a non-empty target is not an error — re-running an
  /// interrupted migration must be safe — but it is worth reporting, because
  /// a large number here means the target was not as empty as expected.
  List<String> get skipped => [for (final s in bySection) ...s.skipped];

  int get total => comments + todos + appointments;

  @override
  String toString() => 'Migrated $total annotations ($comments comments, '
      '$todos todos, $appointments appointments) across $sections sections '
      'from ${from.wire} to ${to.wire}'
      '${skipped.isEmpty ? '' : ', ${skipped.length} already present'}';
}

/// A retirement refused because the GitHub Issues source holds sections that
/// none of the folder's open documents hold (D11 §5, woneprpd96 and woneqr24
/// amendments).
///
/// Only a migration **out of GitHub Issues** can be refused this way. An
/// Issues store holds every annotated section of its repository, not of its
/// folder, so retiring it retires the annotations of every other folder of
/// the repository too. The open documents are the only evidence of which
/// sections are this folder's, so a section none of them holds may belong to
/// another folder — and retiring it would leave that folder loading zero
/// buckets. A [StateError] so that a surface renders [message], which is
/// already the operator's sentence.
class WebworkMigrationExtentRefused extends StateError {
  /// `owner/repo`, as the copy covered it.
  final String repository;

  /// How many sections the source holds — what the copy carried, or what a
  /// probe found left behind.
  final int carried;

  /// The carried sections no open document of the folder holds.
  final Set<String> unheld;

  WebworkMigrationExtentRefused({
    required this.repository,
    required this.carried,
    required this.unheld,
  }) : super('Not retired: the GitHub Issues copy holds '
            '${_sections(unheld.length)} of $repository that none of this '
            "folder's open documents hold. They may belong to another folder "
            'of the repository, and retiring the copy would retire them too. '
            "Open the rest of this folder's documents and retire again, or "
            'keep the GitHub Issues copy for now — nothing reads it.');

  static String _sections(int n) => n == 1 ? '1 section' : '$n sections';
}

/// The sections [report] carried that [held] does not contain, or an empty set
/// when the extent rule does not apply (D11 §5).
///
/// It applies only to a migration out of GitHub Issues: every other source is
/// scoped to the folder, so whatever it held is the folder's by construction.
Set<String> webworkUnheldMigratedSections(
  WebworkAnnotationMigrationReport report,
  Set<String> held,
) =>
    report.from == WebworkAnnotationBackend.githubIssues
        ? report.sectionIds.difference(held)
        : const {};

/// Refuses retiring [backend] for [scope] while it holds sections ([carried])
/// that none of the folder's open documents hold ([held]) — D11 §5.
///
/// The one check behind both retirement paths: the second act of a migration,
/// and the retirement of a source a probe found left behind. Both retire the
/// same repository-wide Issues store, so both carry the same hazard. A no-op
/// for every other backend.
void webworkCheckRetirementExtent({
  required WebworkAnnotationScope scope,
  required WebworkAnnotationBackend backend,
  required Set<String> carried,
  required Set<String> held,
}) {
  if (backend != WebworkAnnotationBackend.githubIssues) return;
  final unheld = carried.difference(held);
  if (unheld.isEmpty) return;
  final repo = webworkGitHubRepoOf(scope);
  throw WebworkMigrationExtentRefused(
    repository: repo == null ? scope.folder : '${repo.owner}/${repo.repo}',
    carried: carried.length,
    unheld: unheld,
  );
}

/// Copies every annotation from [from] into [to] (D11 §5).
///
/// This is the *whole* migration: it does **not** retire the source. Retiring
/// is a separate, deliberate step by the caller, so that an operator can read
/// the returned report — and, if they choose, diff the two stores — before
/// anything becomes unrecoverable.
///
/// Idempotent: an item whose id already exists in the target is skipped, not
/// overwritten, so an interrupted migration can simply be re-run.
Future<WebworkAnnotationMigrationReport> webworkMigrateAnnotations({
  required WebworkAnnotationStore from,
  required WebworkAnnotationBackend fromBackend,
  required WebworkAnnotationStore to,
  required WebworkAnnotationBackend toBackend,
}) async {
  if (fromBackend == toBackend) {
    throw ArgumentError('Migration source and target backends are both '
        '"${fromBackend.wire}"');
  }
  await from.load();
  await to.load();

  final bySection = <WebworkAnnotationMigrationSection>[];

  // Sorted so a migration report reads the same twice, and so a failure part
  // way through resumes at a predictable point.
  final sectionIds = from.knownSections().toList()..sort();

  for (final sectionId in sectionIds) {
    // `load()` is not enough on the source. A backend may load a section's
    // annotations in more than one act — the Issues backend gets todos and
    // appointments from the issue *body*, which the family query already
    // returned, but comments from the native thread, which §6 fetches lazily
    // per section so that opening a 300-section folder does not cost 300
    // requests. Reading the bucket after `load()` alone therefore carries every
    // todo across and silently drops every comment, and the source is retired
    // straight afterwards.
    //
    // On an eagerly-loading backend this is free: `loadSection` there is
    // `load()`, which has already run.
    await from.loadSection(sectionId);
    final source = from.annotationsFor(sectionId);
    // Checked *after* the load, not before: a section whose only annotations
    // are comments looks empty until its thread arrives.
    if (source.isEmpty) continue;
    await to.loadSection(sectionId);
    final target = to.annotationsFor(sectionId);
    final skipped = <String>[];
    var comments = 0;
    var todos = 0;
    var appointments = 0;

    final haveComments = target.comments.map((c) => c.id).toSet();
    for (final comment in source.comments) {
      if (haveComments.contains(comment.id)) {
        skipped.add('comment ${comment.id}');
        continue;
      }
      await to.addComment(sectionId, comment);
      comments++;
    }

    final haveTodos = target.todos.map((t) => t.id).toSet();
    for (final todo in source.todos) {
      if (haveTodos.contains(todo.id)) {
        skipped.add('todo ${todo.id}');
        continue;
      }
      await to.addTodo(sectionId, todo);
      todos++;
    }

    final haveAppointments = target.appointments.map((a) => a.id).toSet();
    for (final appointment in source.appointments) {
      if (haveAppointments.contains(appointment.id)) {
        skipped.add('appointment ${appointment.id}');
        continue;
      }
      await to.addAppointment(sectionId, appointment);
      appointments++;
    }

    bySection.add(WebworkAnnotationMigrationSection(
      sectionId: sectionId,
      comments: comments,
      todos: todos,
      appointments: appointments,
      skipped: skipped,
    ));
  }

  await to.flush();

  return WebworkAnnotationMigrationReport(
    from: fromBackend,
    to: toBackend,
    bySection: bySection,
  );
}

/// Retires the source of a completed migration (D11 §5, second half).
///
/// Takes the [report] it is retiring against, and refuses when that report did
/// not come from [source]. The parameter is not ceremony: §5 makes the report
/// "what makes it verifiable", and an API that let you retire a store without
/// one lets you retire a store you never copied. The likeliest form of that
/// mistake — running the migration one way and then retiring the *other* end,
/// the store now holding the only copy — is exactly what the check catches.
///
/// [heldSections] is the section ids the folder's **open** documents hold. A
/// migration out of GitHub Issues that carried a section outside it is
/// refused with [WebworkMigrationExtentRefused] (D11 §5); every other source
/// is scoped to the folder and ignores it. Required rather than defaulted,
/// because a caller that forgot it would silently lose the one check that
/// stops a migration retiring a second folder's annotations.
///
/// Delegates the how to [WebworkAnnotationStore.retire]; what "retire" means
/// differs per backend and is the backend's business, not the caller's.
Future<void> webworkRetireMigrationSource({
  required WebworkAnnotationStore source,
  required WebworkAnnotationBackend sourceBackend,
  required WebworkAnnotationMigrationReport report,
  required Set<String> heldSections,
}) async {
  if (report.from != sourceBackend) {
    throw ArgumentError(
        'Refusing to retire the "${sourceBackend.wire}" backend against a '
        'report that migrated from "${report.from.wire}" to '
        '"${report.to.wire}"');
  }
  webworkCheckRetirementExtent(
    scope: source.scope,
    backend: sourceBackend,
    carried: report.sectionIds,
    held: heldSections,
  );
  await source.retire();
}
