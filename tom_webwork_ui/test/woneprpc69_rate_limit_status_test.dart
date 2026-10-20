/// woneprpc69 — D28 §8 says which limit it met.
///
/// The loop has backed off correctly since woneprpb36: about a minute for a
/// secondary throttle, five minutes for a content-creation block, and
/// the backend's own stated reset for a quota. The status line said the same
/// eleven words to all three — "Paused until 14:20" — which is a sentence that
/// is true of one of them.
///
/// The three differ in what the reader should *do*, which is the only reason a
/// status line exists. A throttle is over before the line has been read; a
/// quota ends at an instant the backend named; a block ends at an instant this
/// side guessed, far enough out that the answer is to go and do something
/// else. So: no time for the throttle (printing a chosen instant for a
/// sub-minute wait is false precision about a number nobody should plan
/// around), the bare time for the quota, and the time with a `~` for the
/// block — the tilde being what separates an estimate from a fact.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpb35_sync_status_test.dart' as b35;

/// Drives one refusal of [kind] through the real scheduler and returns the
/// document's own indicator label.
Future<String> labelFor(
  WidgetTester tester,
  TomRateLimitKind kind, {
  DateTime? until,
}) async {
  final storage = b35.ThrottledStorage()
    ..refuseUntil = until ?? b35.resetAt
    ..refuseKind = kind;
  final state = b35.buildState(storage);
  addTearDown(state.dispose);
  await tester.pumpWidget(b35.host(state));
  state.workspace.openDocument(b35.opened(b35.locA));
  await tester.pump();

  await state.sync.scheduler!.tick();
  await tester.pump();

  return b35.labelOf(tester, b35.locA);
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    b35.now = DateTime.utc(2026, 9, 5, 12);
  });

  group('woneprpc69 the line names the limit', () {
    testWidgets('C69-09: a throttle says it is retrying, and states no time '
        '[0921]', (tester) async {
      final label = await labelFor(tester, TomRateLimitKind.throttle);

      expect(label, 'Throttled — retrying');
      expect(
        label,
        isNot(contains('14:20')),
        reason:
            'the instant is one the storage layer chose for a wait that '
            'is over in about a minute; printing it to the minute claims a '
            'precision nobody has',
      );
    });

    testWidgets('C69-10: a block states the time, marked as an estimate '
        '[0921]', (tester) async {
      final label = await labelFor(tester, TomRateLimitKind.blocked);

      expect(label, 'Blocked until ~14:20');
      expect(
        label,
        contains('~'),
        reason:
            'the tilde is the whole difference from the quota case — '
            'this time is ours, not the backend\'s',
      );
    });

    testWidgets('C69-11: a quota still reads exactly as it did [0921]', (
      tester,
    ) async {
      // No regression: the one case the old single rendering was right about
      // keeps its wording, because the backend stated the instant and naming
      // it is the most useful thing the line can do.
      final label = await labelFor(tester, TomRateLimitKind.quota);

      expect(label, b35.resetLabel);
    });

    testWidgets('C69-12: the three are actually different sentences [0921]', (
      tester,
    ) async {
      // The anti-vacuity guard. Each case above asserts one string; this one
      // asserts they are not the same string, so a future edit that collapses
      // two of the branches fails here rather than quietly returning the
      // product to one rendering.
      final labels = <String>[];
      for (final kind in TomRateLimitKind.values) {
        labels.add(await labelFor(tester, kind));
      }

      expect(labels.toSet(), hasLength(TomRateLimitKind.values.length));
      expect(
        labels,
        hasLength(3),
        reason:
            'and every member of the enum is exercised, so a fourth '
            'limit added later arrives here without a rendering',
      );
    });
  });

  group('woneprpc69 the rollup agrees with the document', () {
    testWidgets('C69-13: the workspace line names the same limit [0921]', (
      tester,
    ) async {
      // The tie that a plain "latest wins" rollup gets wrong. A refused
      // batched head read defers the *scheduler* and tells every document the
      // same instant, so the aggregate is seeded with a time no document can
      // be strictly after — and the scheduler tracks no kind. Without the tie
      // being handled the rollup would show a wait it could not name while
      // every document underneath it could.
      final storage = b35.ThrottledStorage()
        ..refuseUntil = b35.resetAt
        ..refuseKind = TomRateLimitKind.blocked;
      final state = b35.buildState(storage);
      addTearDown(state.dispose);
      await tester.pumpWidget(b35.host(state));
      state.workspace.openDocument(b35.opened(b35.locA));
      state.workspace.openDocument(b35.opened(b35.locB));
      await tester.pump();

      await state.sync.scheduler!.tick();
      await tester.pump();

      expect(state.sync.aggregate.rateLimitKind, TomRateLimitKind.blocked);
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(const Key('webwork-sync-indicator')),
                matching: find.byType(Text),
              ),
            )
            .data,
        'Blocked until ~14:20',
      );
      expect(
        find.text(b35.resetLabel),
        findsNothing,
        reason:
            'the rollup must not fall back to the quota wording for a '
            'limit the documents have named',
      );
    });

    test('C69-14: a wait with no named kind reads as a quota [0921]', () {
      // Reachable rather than defensive: `recordRateLimit` takes the kind as
      // an optional argument, because clearing a limit passes neither, and a
      // caller that has a time but not a kind is therefore a real call shape.
      // Rendering it as the quota case is the conservative reading — it
      // neither invents a block nor hides a time somebody may have stated.
      final presentation = WebworkSyncPresentation.forDocument(
        WebworkSyncStatus(
          locator: b35.locA,
          state: WebworkSyncState.clean,
          pendingCount: 0,
          conflicts: const [],
          offline: false,
          lastSyncedAt: null,
          lastError: null,
          rateLimitedUntil: b35.resetAt,
        ),
      );

      expect(presentation.label, b35.resetLabel);
    });
  });
}
