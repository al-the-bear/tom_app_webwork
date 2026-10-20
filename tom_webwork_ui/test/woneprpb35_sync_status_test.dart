/// woneprpb35 — what the shell tells the user once the *workspace* owns the
/// sync clock.
///
/// The core half of this todo (`woneprpb35_scheduler_shell_test.dart` in
/// `tom_webwork_core`) proves the mechanics: one timer and one batched
/// `headsOf` per tick, a refused batch reaching every engine of the backend it
/// refused, and a transport verdict that is assigned whole rather than in
/// pieces. None of that is worth anything unless it comes out the other end as
/// a sentence, and the sentence is the part a user acts on: D-WONEPRP11-1 says
/// a throttled remote is a **wait**, not an outage, and the status line is the
/// only place they learn which of the two they are in.
///
/// So these tests drive the real scheduler through the real controller into the
/// real indicator. Two claims are being defended, and they fail in different
/// ways:
///
/// - **"Paused until 14:20", never "Offline"** — the wrong one of those is not
///   a cosmetic slip. "Offline" invites the user to go looking for a network
///   problem that does not exist, and it hides the one piece of information
///   that would have told them to simply wait.
/// - **Per-document indicators still move independently** — batching the head
///   read is a *transport* economy, and it must not become a shared status. A
///   scheduler that collapsed twenty documents onto one verdict would have
///   bought its request budget with the thing the budget was for.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '8b35c001-0000-4a5b-8c6d-000000000001';
const idIntro = '8b35c001-0000-4a5b-8c6d-000000000002';
const locA = 'mem:/library/a.webwork';
const locB = 'mem:/library/b.webwork';

/// The instant the scheduler believes it is, so a quota that expires at 14:20
/// can be both in the future and reachable without waiting.
DateTime now = DateTime.utc(2026, 9, 5, 12);

/// Local on purpose: `WebworkSyncPresentation` stamps `resetAt.toLocal()`, so
/// building the expectation from a local wall clock keeps the assertion
/// readable — and true — in every timezone a machine might run the suite in.
final resetAt = DateTime(2026, 9, 5, 14, 20);
const resetLabel = 'Paused until 14:20';

// ── Fixtures ───────────────────────────────────────────────────────────────

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
    id: idRoot, headline: 'Root', type: WebworkSectionType.container),
    WebworkSection(
      id: idIntro,
      headline: 'Intro',
      type: WebworkSectionType.text,
      content: {'text': 'live'},
    ),
  ]);
  return d;
}

/// A handle for a document that already exists on the remote — the `head` is
/// what makes a clean document genuinely clean, rather than a whole working
/// copy that has never been pushed.
WebworkOpenDocument opened(String locator) =>
    WebworkOpenDocument(locator: locator, document: doc(), head: 'h0');

/// Dirties an open document through the D2 §2.3 mutation API, the one route
/// from an edit to the sync indicator.
void edit(WebworkOpenDocument open, String headline) =>
    open.document.updateHeadline(idRoot, headline);

/// A backend whose *head read* is the only thing a test steers.
///
/// Everything else is unreachable, which is deliberate: these tests are about
/// the verdict a head read produces, and a storage that could also serve a
/// bundle would let a cycle succeed for reasons unrelated to what is being
/// asserted.
class ThrottledStorage extends TomStorage {
  /// When set, every head read is refused by a quota until this instant.
  DateTime? refuseUntil;
  
  /// Which limit [refuseUntil] stands for. Quota unless a case says otherwise.
  TomRateLimitKind refuseKind = TomRateLimitKind.quota;

  /// When true (and [refuseUntil] is not set), the remote is simply not there.
  bool unreachable = false;

  int headReads = 0;

  @override
  bool handles(String locator) => locator.startsWith('mem:');

  @override
  Future<String?> headOf(String locator) async {
    headReads++;
    final until = refuseUntil;
    if (until != null) {
      throw TomRateLimitException(
        locator,
        kind: refuseKind,
        resetAt: until,
      );
    }
    if (unreachable) throw TomStorageException(locator, 'unreachable');
    return 'h0';
  }

  @override
  Future<List<TomStorageEntry>> list(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<Uint8List> readBytes(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<String> commit(String locator, TomChangeset changeset,
          {String? expectedHead, String? message, TomCommitProgressSink? onProgress}) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<void> delete(String locator) async {}
}

/// An app state whose scheduler runs on [now] rather than the wall clock.
///
/// The clock is injected for one reason: `TomSyncScheduler` sits out a
/// quota until it expires, so without a movable now the recovery test would
/// have to sleep until 14:20.
WebworkAppState buildState(ThrottledStorage storage) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    sync: WebworkSyncController(
      scheduler: TomSyncScheduler(clock: () => now),
      journal: TomMemoryCommitJournal(),
      documentStore: WebworkDocumentStore(backends: [storage]),
    ),
  );
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// Hosts both documents' indicators side by side.
///
/// The desktop status line only ever shows the *active* tab's indicator plus
/// the workspace rollup, which is right for the shell and useless for the
/// independence claim — two indicators have to be on screen at the same moment
/// for "at the same moment" to mean anything.
Widget hostBoth(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                WebworkSyncIndicator(locator: locA),
                WebworkSyncIndicator(locator: locB),
              ],
            ),
          ),
        ),
      ),
    );

/// The label rendered by the indicator for [locator].
String labelOf(WidgetTester tester, String locator) => tester
    .widget<Text>(find.descendant(
      of: find.byKey(Key('webwork-sync-indicator-$locator')),
      matching: find.byType(Text),
    ))
    .data!;

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    now = DateTime.utc(2026, 9, 5, 12);
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('a throttled backend reads as a wait, not an outage', () {
    testWidgets('B35-14: a refused batched head read reads "Paused until"',
        (tester) async {
      final storage = ThrottledStorage()..refuseUntil = resetAt;
      final state = buildState(storage);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      await tester.pump();

      await state.sync.scheduler!.tick();
      await tester.pump();

      // The document's own indicator, not merely the workspace rollup. Before
      // this todo the refusal was met by the *scheduler*, which meant the
      // engines never heard it and every document on a throttled backend read
      // "Synced" while nothing synced — a regression introduced by the very
      // batching that made the loop affordable.
      expect(labelOf(tester, locA), resetLabel);
      expect(find.text('Offline'), findsNothing);
      expect(find.byIcon(Icons.hourglass_bottom), findsWidgets);
    });

    testWidgets('B35-15: the workspace rollup says the same thing',
        (tester) async {
      final storage = ThrottledStorage()..refuseUntil = resetAt;
      final state = buildState(storage);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      state.workspace.openDocument(opened(locB));
      await tester.pump();

      await state.sync.scheduler!.tick();
      await tester.pump();

      // The refusal was met by the scheduler, on behalf of a backend, for two
      // documents at once — and it still has to arrive as a per-document fact,
      // because that is what the rollup rolls up. Asserting the rollup is
      // therefore asserting that neither document was left out of it.
      expect(
        tester
            .widget<Text>(find.descendant(
              of: find.byKey(const Key('webwork-sync-indicator')),
              matching: find.byType(Text),
            ))
            .data,
        resetLabel,
      );
      expect(state.sync.statusFor(locA)!.rateLimitedUntil, resetAt);
      expect(state.sync.statusFor(locB)!.rateLimitedUntil, resetAt);
    });

    testWidgets('B35-16: an outage that becomes a quota stops reading offline',
        (tester) async {
      final storage = ThrottledStorage()..unreachable = true;
      final state = buildState(storage);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      final open = opened(locA);
      state.workspace.openDocument(open);
      await tester.pump();

      edit(open, 'edited');
      await state.sync.syncNow(locator: locA);
      await tester.pump();
      expect(labelOf(tester, locA), 'Offline');

      // The remote comes back far enough to answer, and what it answers is
      // "not now". Two verdicts about one transport, of which at most one can
      // be true — so the second must retract the first. Assigning them
      // separately is what used to leave "Offline" on screen for a remote that
      // had just spoken.
      storage
        ..unreachable = false
        ..refuseUntil = resetAt;
      await state.sync.scheduler!.tick();
      await tester.pump();

      expect(labelOf(tester, locA), resetLabel);
      expect(find.text('Offline'), findsNothing);
    });

    testWidgets('B35-17: a returning quota clears the wait on a quiet document',
        (tester) async {
      final storage = ThrottledStorage()..refuseUntil = resetAt;
      final state = buildState(storage);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      await tester.pump();

      await state.sync.scheduler!.tick();
      await tester.pump();
      expect(labelOf(tester, locA), resetLabel);

      // A document with nothing to say never cycles on its own, so nothing but
      // the next successful *batch* can retire its wait. Without
      // `recordHeadsAnswered` the indicator would read "Paused until 14:20" at
      // half past three.
      now = DateTime.utc(2026, 9, 5, 15, 30);
      storage.refuseUntil = null;
      await state.sync.scheduler!.tick();
      await tester.pump();

      expect(labelOf(tester, locA), 'Synced');
      expect(find.text(resetLabel), findsNothing);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('an unreachable backend reads as an outage, even on a quiet document',
      () {
    testWidgets(
        'WONEPRPC121-1: a document with nothing to push reads "Offline" once '
        'the batch cannot reach its backend', (tester) async {
      final storage = ThrottledStorage();
      final state = buildState(storage);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      await tester.pump();
      await state.sync.scheduler!.tick();
      await tester.pump();
      expect(labelOf(tester, locA), 'Synced');

      // Nothing local to push, so this document never cycles: the batch is the
      // only thing that meets the outage, and without being told it would go
      // on reading "Synced" against a remote nobody has reached.
      storage.unreachable = true;
      await state.sync.scheduler!.tick();
      await tester.pump();

      expect(labelOf(tester, locA), 'Offline');
    });

    testWidgets(
        'WONEPRPC121-2: the backend coming back returns it to "Synced" without '
        'the document cycling', (tester) async {
      final storage = ThrottledStorage()..unreachable = true;
      final state = buildState(storage);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      await tester.pump();
      await state.sync.scheduler!.tick();
      await tester.pump();
      expect(labelOf(tester, locA), 'Offline');

      // An outage has no reset instant, so the next answered batch is the only
      // retraction a quiet document ever receives.
      storage.unreachable = false;
      now = now.add(const Duration(minutes: 5));
      await state.sync.scheduler!.tick();
      await tester.pump();

      expect(labelOf(tester, locA), 'Synced');
      expect(find.text('Offline'), findsNothing);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('one clock, separate verdicts', () {
    testWidgets('B35-18: per-document indicators move independently',
        (tester) async {
      final storage = ThrottledStorage();
      final state = buildState(storage);
      addTearDown(state.dispose);
      await tester.pumpWidget(hostBoth(state));
      final a = opened(locA);
      state.workspace.openDocument(a);
      state.workspace.openDocument(opened(locB));
      await tester.pump();

      expect(labelOf(tester, locA), 'Synced');
      expect(labelOf(tester, locB), 'Synced');

      edit(a, 'edited');
      // Two frames, and the reason is worth naming: the D2 §8.2 relay into the
      // engine is synchronous, but the engine's status reaches the controller
      // over a broadcast stream, so the first pump is the one the transition
      // lands in and the second is the one that paints it.
      await tester.pump();
      expect(state.sync.statusFor(locA)!.state, TomSyncState.dirty);
      await tester.pump();

      // The whole point of sharing a timer rather than a status: both documents
      // are driven by one clock and one head read, and they still disagree
      // about their own state in the same frame.
      expect(labelOf(tester, locA), 'Unsynced changes');
      expect(labelOf(tester, locB), 'Synced');
    });

    testWidgets('B35-19: closing a document stops it being driven',
        (tester) async {
      final storage = ThrottledStorage();
      final state = buildState(storage);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      state.workspace.openDocument(opened(locA));
      state.workspace.openDocument(opened(locB));
      await tester.pump();
      expect(state.sync.scheduler!.engines.length, 2);

      state.workspace.closeDocument(locB);
      // `runAsync` rather than `pumpAndSettle`: untracking closes the engine's
      // and the unit's stream controllers, and a controller's `done` future
      // needs a real event-loop turn that the fake clock a widget test runs on
      // does not provide. Settling frames would leave the tail half-run and the
      // closed document still holding a status.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      expect(state.sync.scheduler!.engineFor(locB), isNull);
      expect(state.sync.statusFor(locB), isNull);
      // The rollup has to shrink with it: a closed document that kept a status
      // would keep a vote in the workspace verdict for ever.
      expect(state.sync.aggregate.documentCount, 1);

      storage.headReads = 0;
      await state.sync.scheduler!.tick();
      await tester.pump();
      // Still one request — but for one document now, not two. A closed
      // document that kept costing a head read would be the per-document
      // budget back again, only invisible.
      expect(storage.headReads, 1);
      expect(labelOf(tester, locA), 'Synced');
    });
  });
}
