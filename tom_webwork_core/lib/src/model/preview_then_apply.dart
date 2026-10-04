/// D13 §7's preview-then-apply, as **one** mechanism every proposal goes
/// through (seam S16).
///
/// A proposal is a change somebody other than the user wants to make: a
/// generated paragraph, a set of suggested categories, an agent's sequence of
/// tool calls. Every one of them is shown before it is kept, and every one of
/// them is kept — or not — whole. That is a single shape, so it is a single
/// function, [WebworkPreviewThenApply.run], whatever the proposal is:
///
///  1. **Propose**, inside one D2 §7 group per document the proposal may
///     write. A proposal that writes while it is made (an agent run, whose
///     calls land in the document so the user sees them in place) writes into
///     that group; one that does not (a completion, which is text until it is
///     accepted) simply leaves the group empty.
///  2. **Refuse** without asking, when the proposal cannot be kept — an agent
///     call was refused, so the run is incomplete. Nothing to decide.
///  3. **Confirm** — the user decides, looking at the preview.
///  4. **Apply** on acceptance, still inside the group, so writes made while
///     proposing and writes made on acceptance are one undo entry.
///
/// Rejecting, refusing, and any failure along the way are the same act: the
/// group is rolled back newest-first and records nothing (D2 §7). So "the
/// user said no" leaves the document exactly as "the model never answered"
/// does, by construction rather than by each caller remembering to undo.
///
/// It is general on purpose. A later specification extends a proposal into a
/// multi-step run with a per-step dry-run guard; that is an extension only
/// because the run, the decision and the rollback already live here rather
/// than in one dialog.
library;

import 'dart:async';

import 'document.dart';

/// How a proposal ended.
enum WebworkProposalStatus {
  /// Accepted and applied: one undo entry per document written.
  accepted,

  /// The user declined it. Rolled back; nothing recorded.
  rejected,

  /// It could not be kept — refused, or something threw while proposing,
  /// confirming or applying. Rolled back; nothing recorded.
  failed,
}

/// What [WebworkPreviewThenApply.run] reports.
final class WebworkProposalOutcome<P> {
  final WebworkProposalStatus status;

  /// The proposal, or null when proposing itself failed.
  final P? proposal;

  /// What `refuse` answered, when the proposal was refused.
  final Object? refusal;

  /// What was thrown, when something was — never set together with
  /// [refusal].
  final Object? error;

  const WebworkProposalOutcome({
    required this.status,
    this.proposal,
    this.refusal,
    this.error,
  });

  bool get isAccepted => status == WebworkProposalStatus.accepted;
}

/// Runs a body as one atomic unit — one group per document it may write, all
/// rolled back together if it throws.
///
/// A function rather than a list of documents because the agent run already
/// owns this shape ([WebworkAgentToolContext.runAtomically]) over documents it
/// holds privately; [webworkAtomicOver] builds one from documents in hand.
typedef WebworkAtomicScope = Future<void> Function(
  String label,
  Future<void> Function() body,
);

/// The [WebworkAtomicScope] over [documents]: nested D2 §7 asynchronous
/// groups, outermost first, so a throw anywhere rolls every one of them back.
WebworkAtomicScope webworkAtomicOver(List<WebworkDocument> documents) =>
    (label, body) {
      Future<void> nest(int i) => i == documents.length
          ? body()
          : documents[i].runGroupAsync(label, () => nest(i + 1));
      return nest(0);
    };

/// D13 §7 preview-then-apply (seam S16). See the library doc.
abstract final class WebworkPreviewThenApply {
  /// Proposes, previews, and keeps or discards one proposal as a unit.
  ///
  /// [propose] runs inside [atomically]'s groups and may write. [refuse]
  /// answers non-null when a proposal cannot be kept, and then [confirm] is
  /// not asked. [confirm] answers whether the user keeps it. [apply] writes
  /// an accepted proposal, inside the same groups.
  ///
  /// Never throws: a failure is [WebworkProposalStatus.failed] with the
  /// [WebworkProposalOutcome.error], so a caller has one value to read
  /// whatever happened.
  static Future<WebworkProposalOutcome<P>> run<P>({
    required WebworkAtomicScope atomically,
    required String label,
    required Future<P> Function() propose,
    required Future<bool> Function(P proposal) confirm,
    FutureOr<void> Function(P proposal)? apply,
    Object? Function(P proposal)? refuse,
  }) async {
    P? proposal;
    Object? refusal;
    var status = WebworkProposalStatus.accepted;
    Object? error;
    try {
      await atomically(label, () async {
        final made = await propose();
        proposal = made;
        refusal = refuse?.call(made);
        if (refusal != null) throw const _Discarded();
        if (!await confirm(made)) throw const _Discarded();
        await apply?.call(made);
      });
    } on _Discarded {
      status = refusal == null
          ? WebworkProposalStatus.rejected
          : WebworkProposalStatus.failed;
    } on Object catch (e) {
      status = WebworkProposalStatus.failed;
      error = e;
    }
    return WebworkProposalOutcome(
      status: status,
      proposal: proposal,
      refusal: refusal,
      error: error,
    );
  }
}

/// The internal signal that rolls a proposal back without being a failure.
class _Discarded implements Exception {
  const _Discarded();
}
