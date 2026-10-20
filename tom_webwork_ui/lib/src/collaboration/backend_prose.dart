/// Every sentence the D11 §5 / §4.2 backend surface shows an operator.
///
/// One file, because the wire names (`sidecar`, `github-issues`, `kdbx`) are
/// settings vocabulary and turning them into prose is a single job with a
/// single reason to change. A second place that named a backend is how a panel
/// and a settings section come to call the same thing two things.
///
/// ## The failure mapping (woneprpc74)
///
/// The panel used to render `'$_failure'`, so an operator who lost their
/// network halfway through a migration read a Dart exception's `toString()` —
/// in the measured case, `Annotations on section 0771e82f-…: could not create
/// the annotation issue (GitHubSecondaryRateLimitException(403): You have
/// exceeded a secondary rate limit …)`. Every word of that is true and none of
/// it answers the only question the operator has: **is my data still there,
/// and what do I do now?**
///
/// Three branches, and the third is the design rather than a fallback:
///
/// 1. [WebworkAnnotationBackendUnavailable] — the shell's own type, so it is
///    named and re-worded with the remedy attached.
/// 2. [StateError] / [ArgumentError] — the controller's refusals, whose
///    `message` is **already** the operator's sentence. What was wrong was the
///    rendering, not the text: `'$error'` prefixes `Bad state: `, which reads
///    as a crash report about a deliberate refusal.
/// 3. Anything else — a backend's transport exception, which this package
///    **may not name**: every store lives behind an entry point seam S26
///    forbids the shell to import, and D2 §4.2 says a consumer takes the
///    interface and never learns which backend is behind it. So the sentence
///    is derived from the *step* instead, which the panel does know, and the
///    raw exception is kept underneath it as a last resort — hiding it would
///    leave an operator with a reassuring sentence and nothing to report.
///
/// The step matters because the three acts leave the folder in three different
/// states, and the reassurance has to be true of the one that actually failed.
library;

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// A human name for a D11 §5 backend.
///
/// The wire names (`sidecar`, `github-issues`) are settings vocabulary and
/// stay that way; this is the only place they are turned into prose, so the
/// panel and any future settings surface cannot disagree about what to call
/// them.
String webworkBackendLabel(WebworkAnnotationBackend backend) =>
    switch (backend) {
      WebworkAnnotationBackend.sidecar => 'Collaboration file',
      WebworkAnnotationBackend.githubIssues => 'GitHub Issues',
    };

/// A human name for a D11 §4.2 container form.
///
/// Names the *property the user cares about* and then the file, because the
/// property is what they are choosing between and the file name is how they
/// will recognise it on disk.
String webworkCollaborationFormLabel(WebworkCollaborationForm form) =>
    switch (form) {
      WebworkCollaborationForm.kdbx =>
        'Encrypted (${WebworkCollaborationFiles.kdbx})',
      WebworkCollaborationForm.yaml =>
        'Plain text (${WebworkCollaborationFiles.yaml})',
    };

/// What a folder's non-serving backend still holds, said without pretending to
/// be a migration report (woneprpc75).
///
/// The distinction is the point. A [WebworkBackendMigration] can say "copied
/// N comments, M todos" because it did the copying and counted. An orphan
/// found after a restart cannot: the report died with the session, and
/// reprinting numbers nobody can re-verify would be inventing a provenance the
/// surface does not have. So it states the one thing it measured — that the
/// backend still stores for this many sections — and the one thing that makes
/// that safe to act on, which is that nothing is reading it.
String webworkOrphanedSourceMessage({
  required WebworkAnnotationBackend backend,
  required int sections,
}) =>
    '${webworkBackendLabel(backend)} still holds annotations for '
    '${sections == 1 ? '1 section' : '$sections sections'} of this folder, '
    'and nothing is reading them — the folder is served by a different '
    'backend. This is what a backend switch leaves behind when it is not '
    'finished off.';

/// The extent of a copy out of GitHub Issues, said beside the retirement and
/// repeated in its confirmation (D11 §5).
///
/// An Issues store is keyed by section UUID across its whole repository, so
/// the copy covered every annotated section `owner/repo` holds — this folder's
/// and any other folder's in the same repository — and retiring the source
/// retires all of them. The operator has to know that before the verdict,
/// which is why it is a sentence on the surface and not a note in a log.
///
/// [copied] is false for a source a probe found left behind (woneprpc75):
/// nothing was copied in this session, but what the store holds — and what
/// retiring it retires — is the same repository-wide set.
String webworkIssuesExtentMessage({
  required String repository,
  required int sections,
  bool copied = true,
}) =>
    '${copied ? 'The copy covered' : 'GitHub Issues holds'} every annotated '
    'section of $repository — '
    '${sections == 1 ? '1 section' : '$sections sections'} — not only this '
    "folder's: GitHub Issues keeps annotations per repository. Retiring the "
    'GitHub Issues copy retires all of them.';

/// `owner/repo` for a folder on GitHub, or the folder itself.
String webworkRepositoryLabel(WebworkAnnotationScope scope) {
  final repo = webworkGitHubRepoOf(scope);
  return repo == null ? scope.folder : '${repo.owner}/${repo.repo}';
}

/// Why a probe could not answer for [backend].
///
/// Separate from "nothing found" at every layer, because they are opposite
/// answers that a surface would otherwise render identically: one means there
/// is nothing owed, the other that nobody knows.
String webworkSourceProbeFailureMessage(
  WebworkAnnotationBackend backend,
  Object failure,
) =>
    'Could not check whether ${webworkBackendLabel(backend)} still holds '
    'annotations for this folder. The details were written to the '
    'diagnostics log.';

/// Why a folder's collaboration store could not be opened, as a sentence.
///
/// Never the failure's own text: a `toString()` was written for a developer
/// (a `StateError` prints `Bad state: …`), and a sidecar parse error quotes
/// the file it failed on, which is where people's comments are. What the
/// failure was is in the D3 §7 log as structure ([tomFailureFields]); the
/// dialog says what it means and points there.
String webworkAnnotationOpenFailureMessage(Object error) {
  if (error is WebworkAnnotationBackendUnavailable) {
    return '${webworkBackendLabel(error.requested)} cannot store this '
        "folder's annotations: ${error.reason}.";
  }
  if (error is TomUnreachableException) {
    return 'The service that holds them could not be reached. Check the '
        'connection, then open the document again.';
  }
  // The controller's own refusals: written for a reader, and only the
  // `Bad state: ` prefix is a developer's.
  if (error is StateError) return error.message;
  if (error is TomStructuredFailure) {
    final status = error.diagnosticFields['status'];
    if (status != null) {
      return 'The service that holds them answered with an error '
          '(HTTP $status). The details were written to the diagnostics log.';
    }
  }
  return 'Their collaboration file could not be read. The details were '
      'written to the diagnostics log.';
}

/// Which act of the §5 / §4.2 surface failed.
enum WebworkMigrationStep {
  /// `beginMigration` — the copy onto the target.
  copy,

  /// `convertCollaborationForm` — the §4.2 container-form conversion.
  convert,

  /// `WebworkBackendMigration.retireSource` — the second, separate act.
  retire,

  /// `WebworkOrphanedSource.retireSource` — the same act, reached from durable
  /// state after the session that copied is gone (woneprpc75).
  ///
  /// A member of its own rather than reusing [retire], because the reassurance
  /// differs: there is no fresh copy to point at, so "your annotations are
  /// still in both places" would be a claim about a copy this path never saw.
  retireOrphan,
}

/// What to show an operator for [failure] during [step].
///
/// [active] is the backend the folder is served by *now*, which for a failed
/// copy is still the source — that is the whole point of the swap happening
/// after the copy returns, and it is what makes the reassurance checkable
/// rather than soothing.
String webworkMigrationFailureMessage(
  Object failure, {
  required WebworkMigrationStep step,
  required WebworkAnnotationBackend active,
}) {
  if (failure is WebworkAnnotationBackendUnavailable) {
    return '${webworkBackendLabel(failure.requested)} cannot store this '
        "folder's annotations: ${failure.reason}. Nothing was moved — they "
        'are still in ${webworkBackendLabel(active)}.';
  }
  // `ArgumentError` is not an `Error` subtype we can read uniformly — its
  // `message` is `Object?` — so both are read through their own accessor
  // rather than through a shared supertype that does not exist.
  if (failure is StateError) return failure.message;
  if (failure is ArgumentError) return '${failure.message}';
  // Not the failure's text: it was written for a developer and can quote the
  // file it failed on. The panel logs it as structure (D3 §7.1).
  return '${_stepReassurance(step, active)}\n\nThe details were written to '
      'the diagnostics log.';
}

String _stepReassurance(
  WebworkMigrationStep step,
  WebworkAnnotationBackend active,
) =>
    switch (step) {
      // Two claims, both measured by `woneprpc74`: the swap happens only after
      // the copy returns, so a failure leaves the folder on its source; and
      // `webworkMigrateAnnotations` skips an item whose id the target already holds,
      // so a partial copy is re-run rather than duplicated.
      WebworkMigrationStep.copy =>
        'The copy did not finish, so nothing was switched — this folder still '
            'stores its annotations in ${webworkBackendLabel(active)}. Running '
            'it again is safe: anything already copied is skipped.',
      // Measured (woneprpd93): the converter writes the target, removes the
      // source last, and takes the target back out if that removal fails; the
      // controller then re-opens the folder in a `finally`. So the file it was
      // reading is the file that is still there — and if a discard failed too,
      // the re-open's §4.1 warning names the two files.
      WebworkMigrationStep.convert =>
        'The conversion did not finish. The collaboration file was left as it '
            'was, and the folder is still open on it. If a copy in the new '
            'form survived the failure, the folder says so when it re-opens.',
      // Retirement is the one act that cannot be re-run — but a retirement
      // that failed has not happened, so both copies survive and the handle is
      // still on offer.
      WebworkMigrationStep.retire =>
        'The old copy was not retired, so your annotations are still in both '
            'places. You can retire it again whenever you like.',
      // Says less on purpose. This path never saw the copy, so it can promise
      // what it observed — the backend still holds what it held — and not that
      // the annotations exist twice.
      WebworkMigrationStep.retireOrphan =>
        'That copy was not retired. It still holds what it held before, and '
            'you can try again whenever you like.',
    };
