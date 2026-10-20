/// woneprpd75 — the D28 loop wakes work that waits for a transport.
///
/// A D11 §7.3 queue was delivered by the next write or by a gesture, and by
/// nothing else. The scheduler is the product's one "try again later", so
/// the queue is a member of it: not a container, since it has no head.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

final class _Waiting implements TomSyncRetry {
  _Waiting(this.key, {this.pending = 1, this.fails = false});

  @override
  final String key;
  int pending;
  bool fails;
  int woken = 0;

  @override
  bool get hasPending => pending > 0;

  @override
  DateTime? notBefore;

  TomBackoffPolicy? adopted;

  @override
  void adoptBackoff(TomBackoffPolicy policy) => adopted = policy;

  @override
  Future<void> retry() async {
    woken++;
    if (fails) throw StateError('refused: $key');
    pending = 0;
  }
}

void main() {
  test(
      'WONEPRPD75-C1: a member with work waiting is woken by a tick, with '
      'no document open [0930]', () async {
    final scheduler = TomSyncScheduler();
    addTearDown(scheduler.dispose);
    final queue = _Waiting('annotations:notes');
    scheduler.addRetry(queue);

    await scheduler.tick();

    expect(queue.woken, 1);
    expect(queue.hasPending, isFalse);
  });

  test(
      'WONEPRPD75-C2: a member with nothing waiting is not woken [0930]',
      () async {
    final scheduler = TomSyncScheduler();
    addTearDown(scheduler.dispose);
    final queue = _Waiting('annotations:notes', pending: 0);
    scheduler.addRetry(queue);

    await scheduler.tick();
    await scheduler.tick();

    expect(queue.woken, 0);
  });

  test(
      'WONEPRPD75-C3: the timer is armed by a member alone, and disarmed '
      'when it leaves [0930]', () {
    final scheduler = TomSyncScheduler()..start();
    addTearDown(scheduler.dispose);
    expect(scheduler.isPolling, isFalse, reason: 'nothing to wake');

    scheduler.addRetry(_Waiting('annotations:notes'));
    expect(scheduler.isPolling, isTrue);

    scheduler.removeRetry('annotations:notes');
    expect(scheduler.isPolling, isFalse);
  });

  test(
      'WONEPRPD75-C4: a member that throws does not stop the next, and what '
      'it threw is kept [0930]', () async {
    final scheduler = TomSyncScheduler();
    addTearDown(scheduler.dispose);
    final refused = _Waiting('annotations:a', fails: true);
    final fine = _Waiting('annotations:b');
    scheduler
      ..addRetry(refused)
      ..addRetry(fine);

    await scheduler.tick();

    expect(refused.woken, 1);
    expect(fine.woken, 1);
    expect(scheduler.lastError, isA<StateError>());
    expect(refused.hasPending, isTrue, reason: 'it is tried again next tick');
  });

  test(
      'WONEPRPD75-C5: with sync disabled a tick wakes nobody, and "Sync '
      'now" still does [0930]', () async {
    final scheduler = TomSyncScheduler(
      policy: WebworkSyncSettings.defaults.copyWith(enabled: false),
    )..start();
    addTearDown(scheduler.dispose);
    final queue = _Waiting('annotations:notes');
    scheduler.addRetry(queue);
    expect(scheduler.isPolling, isFalse);

    await scheduler.tick();
    expect(queue.woken, 0);

    await scheduler.syncAll();
    expect(queue.woken, 1);
  });
}
