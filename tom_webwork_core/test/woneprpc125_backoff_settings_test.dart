/// WONEPRPC125 — the secondary-limit fallbacks come from the `sync` settings.
///
/// They decide how long a workspace sits paused after a burst, and the
/// defaults were measured on one account. Before this they were constants on
/// the GitHub backend, so correcting them for a different account needed a
/// rebuild; now they are part of the D3 §1.2 `sync` group and reach a backend
/// that already exists.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_github_api/testing.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'woneprpb36_secondary_backoff_test.dart' as b36;

/// Records every policy a backend was handed, in order.
class _RecordingBackend extends MemoryStorage {
  final List<TomBackoffPolicy> adopted = [];

  _RecordingBackend() : super(MemoryRemote());

  @override
  void adoptBackoff(TomBackoffPolicy policy) => adopted.add(policy);
}

TomSyncEngine _engineOn(TomStorage storage, String locator) {
  final store = WebworkDocumentStore(
    backends: [storage],
    codecs: const [WebworkBundleDocumentCodec()],
  );
  return TomSyncEngine(
    unit: WebworkDocumentSyncUnit(
      store: store,
      open: WebworkOpenDocument(locator: locator, document: b36.seedDoc()),
    ),
    journal: TomMemoryCommitJournal(),
  );
}

const _tuned = TomBackoffPolicy(
  throttleFallback: Duration(seconds: 90),
  blockFallback: Duration(minutes: 40),
  jitterPercent: 50,
);

void main() {
  setUp(() => b36.now = b36.t0);

  group('C125 the codec', () {
    test('C125-1: the defaults are the measured numbers, and a default is not '
        'written [0928]', () {
      expect(WebworkSyncSettings.defaults.backoff.throttleFallback,
          const Duration(minutes: 1));
      expect(WebworkSyncSettings.defaults.backoff.blockFallback,
          const Duration(minutes: 5));
      expect(WebworkSyncSettings.defaults.backoff.jitterPercent, 25);
      expect(WebworkSyncSettings.defaults.encode(), '',
          reason: 'a settings file records what the user chose, so a later '
              'build with better-measured defaults reaches this installation');
    });

    test('C125-2: a tuned policy round-trips, writing only what differs '
        '[0928]', () {
      final only = WebworkSyncSettings(
          backoff: const TomBackoffPolicy(
              blockFallback: Duration(minutes: 40)));
      final fragment = only.encode();
      expect(fragment, contains('blockFallback: 2400'));
      expect(fragment, isNot(contains('throttleFallback')));
      expect(fragment, isNot(contains('jitterPercent')));

      final full = WebworkSyncSettings(backoff: _tuned);
      expect(WebworkSyncSettings.decode(full.encode()).backoff, _tuned);
    });

    test('C125-3: an unusable policy is refused by name [0928]', () {
      for (final bad in [
        'backoff: {throttleFallback: 0}',
        'backoff: {jitterPercent: 101}',
        'backoff: {jitterPercent: -1}',
        'backoff: {throttleFallback: 600, blockFallback: 60}',
        'backoff: {throttleFallback: 1.5}',
        'backoff: {retry: 3}',
        'backoff: 60',
      ]) {
        expect(() => WebworkSyncSettings.decode(bad),
            throwsA(isA<WebworkFormatException>()),
            reason: bad);
      }
    });
  });

  group('C125 the scheduler delivers it', () {
    test('C125-4: a settings change reaches every backend that already '
        'exists [0928]', () async {
      final one = _RecordingBackend();
      final two = _RecordingBackend();
      final scheduler = TomSyncScheduler()
        ..add(_engineOn(one, 'mem:/a.webwork'))
        ..add(_engineOn(two, 'mem:/b.webwork'));
      addTearDown(scheduler.dispose);

      scheduler.applyPolicy(WebworkSyncSettings(backoff: _tuned));

      expect(one.adopted.last, _tuned);
      expect(two.adopted.last, _tuned);
    });

    test('C125-5: a backend that joins later adopts the policy in force '
        '[0928]', () async {
      final scheduler = TomSyncScheduler(
          policy: WebworkSyncSettings(backoff: _tuned));
      addTearDown(scheduler.dispose);
      final late = _RecordingBackend();

      scheduler.add(_engineOn(late, 'mem:/c.webwork'));

      expect(late.adopted, [_tuned],
          reason: 'it never runs on a policy the user has since changed');
    });

    test('C125-7: a document no backend handles neither breaks `add` nor '
        'stops the tick for the others [0928]', () async {
      final ok = _RecordingBackend();
      final store = WebworkDocumentStore(
        backends: [ok],
        codecs: const [WebworkBundleDocumentCodec()],
      );
      TomSyncEngine on(String locator) => TomSyncEngine(
            unit: WebworkDocumentSyncUnit(
              store: store,
              open: WebworkOpenDocument(
                  locator: locator, document: b36.seedDoc()),
            ),
            journal: TomMemoryCommitJournal(),
          );
      final orphan = on('nowhere:/lost.webwork');
      final healthy = on('mem:/fine.webwork');
      final scheduler = TomSyncScheduler();
      addTearDown(scheduler.dispose);

      scheduler
        ..add(orphan)
        ..add(healthy);
      await scheduler.tick();

      expect(ok.headsOfCalls, 1,
          reason: 'the healthy document is still batched on every tick');
      expect(ok.adopted, isNotEmpty);

      await scheduler.syncAll();

      expect(orphan.status.lastError, isA<TomStorageException>(),
          reason: 'a manual sync cycles it, and its own cycle is where the '
              'user is told no backend handles it');
    });

    test('C125-6: end to end — a GitHub backend built before the change '
        'waits the new fallback, spread by the new jitter [0928]', () async {
      final b = b36.backend(jitter: 1);
      final scheduler = TomSyncScheduler(clock: b36.clock)
        ..add(_engineOn(b.storage, 'github:al-the-bear/docs/a.webwork'));
      addTearDown(scheduler.dispose);

      scheduler.applyPolicy(WebworkSyncSettings(backoff: _tuned));
      b.server.canned.add(secondaryRateLimited());

      final throttled = await b36.refused(b);
      expect(throttled.resetAt!.difference(b36.now),
          const Duration(seconds: 135),
          reason: '90 s fallback plus the full 50 % spread');

      b.server.canned.add(secondaryRateLimited(blocked: true));
      final blocked = await b36.refused(b);
      expect(blocked.resetAt!.difference(b36.now), const Duration(minutes: 60),
          reason: '40 min block fallback plus the full 50 % spread');
    });
  });
}
