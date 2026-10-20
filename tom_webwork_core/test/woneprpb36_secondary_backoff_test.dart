/// woneprpb36 — a **secondary** GitHub rate limit becomes a wait the sync loop
/// can actually act on.
///
/// The chain that carries a refusal was already complete end to end:
/// `WebworkGitHubStorage._wrap` → `TomRateLimitException.resetAt` →
/// `WebworkSyncEngine._verdict` → `status.rateLimitedUntil` →
/// `WebworkSyncScheduler._defer` → `_deferUntil` → the next tick's delay. Every
/// link of it is driven by one value: **a time to wait until.** The primary
/// limit supplies one, because GitHub states it in `x-ratelimit-reset`.
///
/// The secondary limit is the one that did not. It is also the one a polling
/// sync loop earns most often, because it is a judgement about *bursts* — and
/// a burst is what a save is. So on its most likely refusal the whole
/// machinery ran and deferred nothing: `_defer(null)` is a no-op, and the loop
/// came back at the poll interval to be refused again.
///
/// The argument that settles where the wait comes from is that **there was
/// already an invented wait** — the poll interval — it was simply invented
/// silently, by omission, and was wrong. Naming it is the honest version of
/// what was happening anyway. The split this file pins:
///
/// * `tom_github_api` stays literal. `GitHubSecondaryRateLimitException
///   .retryAfter` is what GitHub *said*, and null when it said nothing. A
///   fabricated instruction is indistinguishable from a real one exactly where
///   it does the most harm.
/// * `WebworkGitHubStorage` chooses. It is the layer that owns the loop's
///   cadence, so it is the layer entitled to decide how long the loop waits.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'package:tom_github_api/testing.dart';
import 'support/section_fixtures.dart';

const idRoot = 'b36c9e21-1111-4a5b-8c6d-000000000001';
const idIntro = 'b36c9e21-2222-4a5b-8c6d-000000000002';

final t0 = DateTime.utc(2026, 9, 5, 9);

/// The one clock every component in this file reads — storage, scheduler and
/// engine alike. A wait is the behaviour under test, so it is asserted as an
/// exact instant against this, never as a window against the real clock: a
/// window wide enough to survive a slow machine is wide enough to hide a
/// regression of a few seconds.
DateTime now = t0;
DateTime clock() => now;

String locatorFor(int n) => 'github:al-the-bear/docs/doc$n.webwork';

WebworkDocument seedDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [WebworkChild(ref: WebworkRef(sectionId: idIntro))],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'original'},
  ));
  return doc;
}

/// A GitHub backend over the fake server, with the retry policy switched off.
///
/// The policy's own waiting is tested in `tom_github_api`; here the refusal has
/// to reach the *storage* layer, so the HTTP layer must not absorb it first.
/// [jitter] is pinned so a wait comes out exactly as the storage chose it —
/// the spread is a separate claim, with its own test below.
({FakeGitHubServer server, WebworkGitHubStorage storage}) backend({
  double jitter = 0,
}) {
  final server = FakeGitHubServer();
  server.repo('al-the-bear/docs');
  final storage = WebworkGitHubStorage.withClient(
    GitHubApiClient(
      token: 'test-token',
      httpClient: server.client,
      baseUrl: FakeGitHubServer.baseUrl,
      retryPolicy: GitHubRetryPolicy.none,
      minMutativeInterval: Duration.zero,
    ),
    clock: clock,
  )..jitterSource = () => jitter;
  return (server: server, storage: storage);
}

/// A workspace of [documents] documents on one GitHub backend, under one
/// scheduler — the shape the deferral is a property of.
class Workspace {
  final FakeGitHubServer server;
  final WebworkGitHubStorage storage;
  final WebworkDocumentStore store;
  final WebworkSyncScheduler scheduler;
  final List<WebworkSyncEngine> engines;
  final List<WebworkOpenDocument> opens;

  Workspace._(this.server, this.storage, this.store, this.scheduler,
      this.engines, this.opens);

  static Future<Workspace> of(int documents) async {
    final b = backend();
    final store = WebworkDocumentStore(
      backends: [b.storage],
      codecs: const [WebworkBundleDocumentCodec()],
    );
    final scheduler = WebworkSyncScheduler(clock: clock);
    final engines = <WebworkSyncEngine>[];
    final opens = <WebworkOpenDocument>[];
    for (var n = 1; n <= documents; n++) {
      final open =
          WebworkOpenDocument(locator: locatorFor(n), document: seedDoc());
      await store.save(open, now: t0);
      final engine = WebworkSyncEngine(
        unit: WebworkDocumentSyncUnit(store: store, open: open),
        journal: TomMemoryCommitJournal(),
        clock: clock,
      );
      opens.add(open);
      engines.add(engine);
      scheduler.add(engine);
    }
    b.server.requestLog.clear();
    return Workspace._(b.server, b.storage, store, scheduler, engines, opens);
  }

  WebworkSyncEngine engine(int n) => engines[n - 1];

  void edit(int n, String body, {required DateTime when}) {
    final doc = opens[n - 1].document;
    doc.updateContent(
        idIntro, {...doc.sections[idIntro]!.content, 'text': body});
    restateSection(doc, idIntro, modified: when);
  }

  Future<void> dispose() async {
    await scheduler.dispose();
    for (final engine in engines) {
      await engine.dispose();
    }
    store.close();
  }
}

/// The wait [error] asks for, measured from the test clock — exactly.
Duration _wait(TomRateLimitException error) =>
    error.resetAt!.difference(now);

Future<TomRateLimitException> refused(
  ({FakeGitHubServer server, WebworkGitHubStorage storage}) b,
) async {
  try {
    await b.storage.headOf('github:al-the-bear/docs/a.webwork');
    fail('the canned refusal was not raised');
  } on TomRateLimitException catch (error) {
    return error;
  }
}

void main() {
  setUp(() => now = t0);

  group('B36 a secondary limit states a wait', () {
    test(
        'B36-1: a Retry-After is obeyed to the second — it is the backend\'s '
        'own instruction [0905]', () async {
      // The one case where nothing has to be chosen: GitHub said how long.
      // Obeying it is not merely polite, it is the only wait known to be
      // long enough *and* not longer than necessary.
      final b = backend();
      b.server.canned
          .add(secondaryRateLimited(retryAfter: const Duration(seconds: 60)));

      final error = await refused(b);

      expect(_wait(error), const Duration(seconds: 60));
    });

    test(
        'B36-2: a refusal with no Retry-After still states a wait — silence is '
        'not "retry immediately" [0905]', () async {
      // The case that used to defer nothing. GitHub omits the header on many
      // secondary refusals, and the headers are then byte-for-byte an
      // authorization failure. Without a chosen wait the loop returned at its
      // poll interval to be refused again — a wait invented out of the poll
      // cadence, which is both silent and wrong. A minute is GitHub's own
      // guidance ("wait at least one minute before retrying").
      final b = backend();
      b.server.canned.add(secondaryRateLimited());

      final error = await refused(b);

      expect(_wait(error), b.storage.backoff.throttleFallback);
      expect(_wait(error), const Duration(minutes: 1));
    });

    test(
        'B36-3: an abuse-detection block waits far longer than a throttle — '
        'they are not the same refusal [0905]', () async {
      // The ordinary throttle clears in about a minute; a content-creation
      // block, for a client that stops at the refusal, in one to two
      // (woneprpc126) — and holds for a quarter of an hour for one that keeps
      // sending. Treating the block as a throttle returns to it while it is
      // still in force, which is the one thing that keeps it there.
      final b = backend();
      b.server.canned.add(secondaryRateLimited(blocked: true));

      final error = await refused(b);

      expect(_wait(error), b.storage.backoff.blockFallback);
      expect(_wait(error), const Duration(minutes: 5));
    });

    test(
        'B36-4: a stated Retry-After outranks the block fallback — GitHub is '
        'allowed to say the block is short [0905]', () async {
      // The fallbacks exist because GitHub said nothing. When it does speak,
      // a measured average must not overrule it.
      final b = backend();
      b.server.canned.add(secondaryRateLimited(
          blocked: true, retryAfter: const Duration(seconds: 30)));

      final error = await refused(b);

      expect(_wait(error), const Duration(seconds: 30));
    });

    test(
        'B36-5: the wait is spread, and the spread only ever lengthens it '
        '[0905]', () async {
      // A secondary limit is earned by the *account's* aggregate request rate,
      // so a fleet trips it together, computes the identical wait from the
      // identical inputs, and retries in lockstep — re-earning the limit with
      // the same burst that earned it. The spread is additive only: these
      // waits are floors, and a client moved earlier is a client guaranteed a
      // second refusal.
      final wide = backend(jitter: 1);
      wide.server.canned.add(secondaryRateLimited());
      expect(_wait(await refused(wide)), const Duration(seconds: 75),
          reason: 'the full spread is a quarter of the base wait, added');

      final narrow = backend(jitter: 0);
      narrow.server.canned.add(secondaryRateLimited());
      expect(_wait(await refused(narrow)), const Duration(seconds: 60),
          reason: 'no spread is no change — never shorter');
    });

    test(
        'B36-6: a primary limit still reports the reset GitHub stated, not a '
        'chosen wait [0905]', () async {
      // The two are answered differently on purpose. A primary reset is a
      // stated instant after which quota genuinely exists; there is nothing to
      // choose and nothing to spread.
      final b = backend(jitter: 1);
      b.server.canned
          .add(rateLimited(now.add(const Duration(minutes: 3))));

      final error = await refused(b);

      expect(error.resetAt, now.add(const Duration(minutes: 3)),
          reason: 'the stated instant, untouched — even with the jitter '
              'source pinned to its maximum');
    });
  });

  group('B36 the sync loop acts on the wait', () {
    test(
        'B36-7: a secondary refusal on a push is a wait, not an outage, and is '
        'not journaled [0905]', () async {
      // D11 §7.3 journals an *undeliverable* write. This one is perfectly
      // deliverable a minute from now, and the working copy still holds it —
      // journaling would queue a duplicate of the very next push.
      final ws = await Workspace.of(1);
      addTearDown(ws.dispose);
      ws.storage.jitterSource = () => 0;
      ws.edit(1, 'local edit', when: t0.add(const Duration(minutes: 2)));
      ws.server.canned
          .add(secondaryRateLimited(retryAfter: const Duration(seconds: 60)));

      await ws.engine(1).syncNow();

      final status = ws.engine(1).status;
      expect(status.offline, isFalse,
          reason: 'the remote answered — it is refusing, not absent');
      expect(status.isRateLimited, isTrue);
      expect(status.rateLimitedUntil, now.add(const Duration(seconds: 60)));
      expect(status.pendingCount, 0,
          reason: 'a wait is not a lost write');
      expect(status.state, WebworkSyncState.dirty,
          reason: 'the edit is still owed to the remote');
    });

    test(
        'B36-8: one secondary refusal defers the whole backend group, not just '
        'the document that met it [0905]', () async {
      // The refusal is a judgement about the *account*, so every document on
      // that backend is equally refused. Cycling the other three would spend
      // three more requests to be told the same thing — and each of those
      // requests is itself what the limit is counting.
      final ws = await Workspace.of(4);
      addTearDown(ws.dispose);
      ws.storage.jitterSource = () => 0;
      for (var n = 1; n <= 4; n++) {
        ws.edit(n, 'local $n', when: t0.add(const Duration(minutes: 2)));
      }
      ws.server.canned
          .add(secondaryRateLimited(retryAfter: const Duration(seconds: 60)));

      await ws.scheduler.tick();

      expect(ws.scheduler.deferredUntil, now.add(const Duration(seconds: 60)));
      for (final engine in ws.engines) {
        expect(engine.status.pendingCount, 0,
            reason: 'nothing was journaled — nothing was lost');
      }
    });

    test(
        'B36-9: the header-less refusal defers too — the case that previously '
        'deferred nothing [0905]', () async {
      // This is the todo\'s whole point. Before woneprpb36 this response
      // produced a `TomRateLimitException` with a null `resetAt`, and
      // `_defer(null)` is a no-op — so the loop returned at the poll interval,
      // to be refused again, for as long as the limit held.
      final ws = await Workspace.of(3);
      addTearDown(ws.dispose);
      ws.storage.jitterSource = () => 0;
      ws.server.canned.add(secondaryRateLimited());

      await ws.scheduler.tick();

      expect(ws.scheduler.deferredUntil, now.add(const Duration(seconds: 60)));
    });

    test(
        'B36-10: a tick inside the deferral window spends no request at all '
        '[0905]', () async {
      // The deferral is only worth having if it is honoured. A second tick
      // that re-asked would make the whole mechanism cosmetic.
      final ws = await Workspace.of(2);
      addTearDown(ws.dispose);
      ws.server.canned.add(secondaryRateLimited());
      await ws.scheduler.tick();
      expect(ws.scheduler.deferredUntil, isNotNull);
      final spent = ws.server.requestLog.length;

      await ws.scheduler.tick();

      expect(ws.server.requestLog.length, spent,
          reason: 'the second tick must not spend a request to be refused '
              'again');
    });

    test(
        'B36-11: the wait is honoured to the second and not a second longer '
        '[0928]', () async {
      // Only assertable with an injected clock: the boundary is the behaviour,
      // and a real clock can only approach it from one side with slack.
      final ws = await Workspace.of(2);
      addTearDown(ws.dispose);
      ws.storage.jitterSource = () => 0;
      ws.server.canned.add(secondaryRateLimited());
      await ws.scheduler.tick();
      final reset = now.add(const Duration(minutes: 1));
      expect(ws.scheduler.deferredUntil, reset);

      now = reset.subtract(const Duration(seconds: 1));
      final before = ws.server.requestLog.length;
      await ws.scheduler.tick();
      expect(ws.server.requestLog.length, before,
          reason: 'one second early is still inside the wait');

      now = reset;
      await ws.scheduler.tick();
      expect(ws.server.requestLog.length, greaterThan(before),
          reason: 'at the reset instant the backend is asked again');
      expect(ws.scheduler.deferredUntil, isNull);
    });
  });
}
