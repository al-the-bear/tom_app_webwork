/// The per-document sync state (D28 §3) and the status the shell renders.
library;

import '../model/conflict.dart';
import '../storage/commit_progress.dart';
import '../storage/storage.dart';

/// One open document's position in the D28 §3 state machine.
///
/// Four states, and the reason there are exactly four is that each answers a
/// different question the user actually asks: *is my work saved* (`clean` vs
/// `dirty`), *is something happening right now* (`syncing`), and *does
/// something need me* (`conflicted`).
enum WebworkSyncState {
  /// The working copy and the remote agree; nothing is pending.
  clean,

  /// There are local changes the remote does not have yet — including the
  /// offline case, where they are additionally journaled (D3 §4).
  dirty,

  /// A cycle is in flight. Edits are still accepted; they land in the working
  /// copy and re-dirty the document (D28 §3).
  syncing,

  /// The last cycle auto-settled at least one two-sided divergence and flagged
  /// it for review (D28 §5).
  ///
  /// **Not a dead end.** The document is fully usable — the auto-winner is
  /// live and the loser is retained in history (D1 §8.4) — and the state falls
  /// back to `clean` on the first clean cycle after the D5 §5 merge view
  /// clears the records.
  conflicted,
}

/// A snapshot of one document's sync situation, as the D4 shell shows it.
class WebworkSyncStatus {
  final String locator;
  final WebworkSyncState state;

  /// Journaled commits still awaiting delivery — the "N pending changes" of
  /// D3 §4's UX contract.
  final int pendingCount;

  /// Flagged conflicts awaiting the D5 §5 merge view, in the order found.
  ///
  /// Typed on the anchor rather than on section conflicts, because a D28 §9
  /// sync unit may be a document or a collaboration sidecar and both feed this
  /// one queue — which is what "D28 adds no new conflict UI" requires.
  final List<WebworkSyncConflict> conflicts;

  /// Whether the last cycle failed to reach the transport.
  ///
  /// Distinct from [state] on purpose: an offline document is `dirty`, but so
  /// is one that simply has unpushed edits, and the shell says different
  /// things about the two.
  final bool offline;

  /// End of the last cycle that completed without a transport failure.
  final DateTime? lastSyncedAt;

  /// When the backend's request quota is expected back, or null when the last
  /// cycle was not rate limited.
  ///
  /// Separate from [offline] for the same reason [offline] is separate from
  /// [state]: a throttled remote is reachable and the work is not at risk, and
  /// the honest message is "syncing again at HH:MM", not "you are offline".
  final DateTime? rateLimitedUntil;

  /// Which limit [rateLimitedUntil] belongs to, or null when nothing is
  /// limited.
  ///
  /// Carried beside the time rather than derived from it. The obvious
  /// shortcut — read the *length* of the wait and call a long one a block —
  /// works only while every wait is one this layer chose: GitHub may state a
  /// `Retry-After` on either kind, at which point the duration says nothing
  /// about which it is, and the reading is wrong precisely when the backend
  /// was most explicit.
  final WebworkRateLimitKind? rateLimitKind;

  /// Why the container did not open, or null when a key is not what is missing
  /// (D28 §9 "per-file KDBX keys", constraint 7).
  ///
  /// A **field, not a fifth state**, for the same reason [offline] and
  /// [rateLimitedUntil] are fields: the four states answer *is my work saved*
  /// and *does something need me*, and a locked container does not change
  /// either answer — the working copy is intact and the document is `dirty` or
  /// `clean` exactly as before. What it changes is what the shell should say
  /// and what pressing the indicator should do.
  ///
  /// It is a string rather than the exception because it crosses into the UI,
  /// and what a prompt needs is a sentence — never key material.
  final String? keyRequiredReason;

  /// Why the last cycle did not fully succeed, or null when it did.
  final Object? lastError;

  /// Why an offline commit could not be queued on this device (D3 §4), or
  /// null when it was or none was needed.
  ///
  /// The state the journal exists to prevent, and so the one that must be
  /// said: the commit did not reach the remote **and** could not be recorded
  /// for later — typically a full store. Nothing is lost while the app stays
  /// open, because the work is still in the open document and the next cycle
  /// tries again; closing it before then is what would lose it. A sentence,
  /// for the UI, never the raw error.
  final String? unqueuedReason;

  /// How far this unit's push has got, or null when none is in flight.
  ///
  /// A **field, not a sixth state**, on exactly the terms [offline],
  /// [rateLimitedUntil] and [keyRequiredReason] are: the states answer *is my
  /// work saved* and *does something need me*, and an upload in progress
  /// changes neither — the unit is `syncing` either way. What it changes is
  /// what the shell can say about the wait, which is the whole of D28 §8's
  /// job.
  final WebworkCommitProgress? commitProgress;

  const WebworkSyncStatus({
    required this.locator,
    required this.state,
    required this.pendingCount,
    required this.conflicts,
    required this.offline,
    required this.lastSyncedAt,
    required this.lastError,
    this.rateLimitedUntil,
    this.rateLimitKind,
    this.keyRequiredReason,
    this.unqueuedReason,
    this.commitProgress,
  });

  bool get hasConflicts => conflicts.isNotEmpty;

  bool get isRateLimited => rateLimitedUntil != null;

  /// Whether the loop is blocked waiting for this file's key.
  bool get needsKey => keyRequiredReason != null;

  /// Whether offline work exists only in the open document.
  bool get isUnqueued => unqueuedReason != null;

  @override
  String toString() => 'WebworkSyncStatus($locator: ${state.name}'
      '${offline ? ', offline' : ''}'
      '${keyRequiredReason == null ? '' : ', key required'}'
      '${unqueuedReason == null ? '' : ', not queued'}'
      '${rateLimitedUntil == null ? '' : ', ${rateLimitKind?.name ?? 'rate'} '
          'limited until $rateLimitedUntil'}'
      '${pendingCount == 0 ? '' : ', $pendingCount pending'}'
      '${conflicts.isEmpty ? '' : ', ${conflicts.length} conflicts'})';
}
