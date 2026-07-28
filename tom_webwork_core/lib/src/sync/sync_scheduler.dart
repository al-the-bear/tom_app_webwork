/// One clock and one head check for a whole workspace of open documents.
///
/// D28 §9 makes each document an independent sync unit, and
/// [WebworkSyncEngine] honours that: its state, its conflicts, its journal.
/// What it must *not* also mean is an independent request budget. An engine
/// polling on its own timer costs one head read per document per tick whether
/// or not anything moved, so a workspace of twenty documents spends twenty
/// requests a tick to learn "nothing happened" — which is how a background
/// loop exhausts a rate limit while doing no work at all.
///
/// This scheduler is the fix, and it is deliberately thin: it owns the timer
/// and the batched [WebworkStorage.headsOf] call, and then hands each engine
/// the head it already read. It contains **no merge, no commit and no state
/// machine** — asked what a document's situation is, it forwards the question.
library;

import 'dart:async';

import '../storage/document_store.dart';
import '../storage/storage.dart';
import 'sync_engine.dart';
import 'sync_state.dart';

/// Drives many [WebworkSyncEngine]s off one timer and one head check per tick.
class WebworkSyncScheduler {
  final WebworkDocumentStore store;

  /// The shared cadence, clamped to [WebworkSyncEngine.minPollInterval].
  final Duration pollInterval;

  final DateTime Function() _clock;

  final Map<String, WebworkSyncEngine> _engines = {};
  final StreamController<WebworkSyncStatus> _statuses =
      StreamController<WebworkSyncStatus>.broadcast();
  final Map<String, StreamSubscription<WebworkSyncStatus>> _forwards = {};

  Timer? _timer;
  bool _running = false;
  Future<void>? _inFlight;
  DateTime? _deferUntil;
  Object? _lastError;

  WebworkSyncScheduler({
    required this.store,
    Duration pollInterval = WebworkSyncEngine.defaultPollInterval,
    DateTime Function()? clock,
  })  : pollInterval = pollInterval < WebworkSyncEngine.minPollInterval
            ? WebworkSyncEngine.minPollInterval
            : pollInterval,
        _clock = clock ?? (() => DateTime.now().toUtc());

  // ── Membership ──────────────────────────────────────────────────────────

  Iterable<WebworkSyncEngine> get engines => _engines.values;

  WebworkSyncEngine? engineFor(String locator) => _engines[locator];

  /// Every engine's status transitions, on one stream.
  Stream<WebworkSyncStatus> get statuses => _statuses.stream;

  /// When the backend's quota is expected back, or null when not throttled.
  DateTime? get deferredUntil => _deferUntil;

  /// Why the last tick could not read heads, or null when it could.
  Object? get lastError => _lastError;

  /// Puts [engine] under this scheduler's clock.
  ///
  /// The engine's own timer is stopped: two clocks over one document would
  /// each read the head the other just read.
  void add(WebworkSyncEngine engine) {
    engine.stop();
    _engines[engine.open.locator] = engine;
    _forwards[engine.open.locator] = engine.statuses.listen((status) {
      if (!_statuses.isClosed) _statuses.add(status);
    });
  }

  /// Stops driving the document at [locator]. The engine itself is not
  /// disposed — whoever created it owns it.
  Future<void> remove(String locator) async {
    _engines.remove(locator);
    await _forwards.remove(locator)?.cancel();
  }

  // ── Scheduling ──────────────────────────────────────────────────────────

  bool get isRunning => _running;

  void start() {
    if (_running) return;
    _running = true;
    _schedule(pollInterval);
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () {
      // A timer tick has no caller to throw to; every failure is already on
      // the status stream or in [lastError].
      unawaited(tick().whenComplete(() {
        if (_running) _schedule(_nextDelay());
      }));
    });
  }

  Duration _nextDelay() {
    final until = _deferUntil;
    if (until == null) return pollInterval;
    final wait = until.difference(_clock());
    return wait > pollInterval ? wait : pollInterval;
  }

  /// Runs one batched tick now. Concurrent calls share the one in flight.
  Future<void> tick() => _inFlight ??= _tick().whenComplete(() {
        _inFlight = null;
      });

  Future<void> _tick() async {
    if (_engines.isEmpty) return;

    final until = _deferUntil;
    if (until != null && until.isAfter(_clock())) return;
    _deferUntil = null;

    final heads = <String, String?>{};
    final throttled = <String>{};

    // One request per backend, not per document — the whole point.
    final byBackend = <WebworkStorage, List<String>>{};
    for (final locator in _engines.keys) {
      byBackend.putIfAbsent(store.storageFor(locator), () => []).add(locator);
    }

    for (final group in byBackend.entries) {
      try {
        heads.addAll(await group.key.headsOf(group.value));
        _lastError = null;
      } on WebworkRateLimitException catch (error) {
        // Do not cycle this backend's documents at all: every one of them
        // would spend a request to be refused the same way.
        _defer(error.resetAt);
        _lastError = error;
        throttled.addAll(group.value);
      } on WebworkStorageException catch (error) {
        // Unreachable. Leave the heads unknown; an engine with local work
        // will cycle, fail its own request and record its own `offline`,
        // and an engine with nothing at stake correctly does nothing.
        _lastError = error;
      }
    }

    // Sequentially, on purpose: firing every due document's cycle at once is
    // precisely the burst that trips a secondary rate limit, and the work is
    // not latency-critical.
    for (final entry in _engines.entries.toList()) {
      if (throttled.contains(entry.key)) continue;
      final engine = entry.value;
      final head = heads[entry.key];
      if (!engine.needsCycle(head)) continue;
      await engine.syncNow(knownRemoteHead: head);
      _defer(engine.status.rateLimitedUntil);
    }
  }

  void _defer(DateTime? until) {
    if (until == null) return;
    final current = _deferUntil;
    if (current == null || until.isAfter(current)) _deferUntil = until;
  }

  Future<void> dispose() async {
    stop();
    for (final forward in _forwards.values) {
      await forward.cancel();
    }
    _forwards.clear();
    _engines.clear();
    await _statuses.close();
  }
}
