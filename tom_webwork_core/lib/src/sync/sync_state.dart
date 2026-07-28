/// The per-document sync state (D28 §3) and the status the shell renders.
library;

import '../store/merge.dart';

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
  final List<WebworkMergeConflict> conflicts;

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

  /// Why the last cycle did not fully succeed, or null when it did.
  final Object? lastError;

  const WebworkSyncStatus({
    required this.locator,
    required this.state,
    required this.pendingCount,
    required this.conflicts,
    required this.offline,
    required this.lastSyncedAt,
    required this.lastError,
    this.rateLimitedUntil,
  });

  bool get hasConflicts => conflicts.isNotEmpty;

  bool get isRateLimited => rateLimitedUntil != null;

  @override
  String toString() => 'WebworkSyncStatus($locator: ${state.name}'
      '${offline ? ', offline' : ''}'
      '${rateLimitedUntil == null ? '' : ', rate limited until $rateLimitedUntil'}'
      '${pendingCount == 0 ? '' : ', $pendingCount pending'}'
      '${conflicts.isEmpty ? '' : ', ${conflicts.length} conflicts'})';
}
