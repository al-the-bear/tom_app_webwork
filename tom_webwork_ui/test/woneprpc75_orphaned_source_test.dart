/// woneprpc75 — retiring a migrated source after the session that copied it
/// is gone (D11 §5).
///
/// §5 makes retirement a deliberate, unhurried second act, and woneprpb21
/// honoured that by keeping the source alive until the operator rules on the
/// report. But the handle that can retire it lives in an in-memory map. Close
/// the app between the report and the verdict and the handle is gone for good:
/// the pin says the folder is on the target, the source still holds a full copy
/// of every annotation, and no surface anywhere can retire it.
///
/// Nothing is *lost* — an un-retired source is inert, because a folder's
/// backend comes from the §5 pin and not from §4.1 discovery — which is what
/// makes this quietly worse than a data bug. The operator is told to take their
/// time verifying, and taking their time is exactly what removes the button:
/// the most cautious user is the one who gets stranded. The only way back was
/// to migrate BACK to the old backend and then forward again, purely to re-mint
/// a handle.
///
/// So the offer is rebuilt from **durable state**. Two properties decide the
/// shape and both are pinned below:
///
/// * it is **not** a migration report. There is no copy to report on, so the
///   surface says what it measured — that the backend still stores for N
///   sections — rather than reprinting counts nobody can re-verify;
/// * "could not ask" is **not** "nothing there". A probe that failed must not
///   quietly withdraw a retirement that is still owed.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/durable_annotation_store.dart';

const _doc = 'github:al-the-bear/docs/handbook.webwork.kdbx';
const _folder = 'github:al-the-bear/docs';
const _idIntro = '11111111-1111-4111-8111-111111111111';
const _idTasks = '22222222-2222-4222-8222-222222222222';

final _scope = WebworkAnnotationScope.forDocument(_doc);

WebworkComment _comment(String id, String body) => WebworkComment(
      id: id,
      author: 'alexis',
      created: DateTime.utc(2026, 1, 2, 3, 4),
      body: body,
    );

Future<void> _press(WidgetTester tester, String key) async {
  await tester.runAsync(() async {
    await tester.tap(find.byKey(Key(key)));
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pumpAndSettle();
}

/// Runs [body] on the real event loop and hands back what it made.
///
/// Every piece of setup here — a migration, a folder open, the panel's probe —
/// is a chain of futures that schedules **no frames** while it is in flight,
/// so under `testWidgets`' fake clock there is nothing to advance and the
/// chain simply stalls. Measured: `beginMigration` stopped immediately after
/// `_untrackSync` returned and never resumed. That is the same shape
/// `woneprpb21`'s `_press` exists for, and the reason every widget case below
/// sets up through here.
Future<T> _realAsync<T>(WidgetTester tester, Future<T> Function() body) async {
  late T made;
  await tester.runAsync(() async {
    made = await body();
  });
  return made;
}

/// Mounts the panel over a folder whose probe has already run.
///
/// The probe is driven on the real loop **before** the mount rather than left
/// to the panel's own post-frame callback, because that callback runs inside
/// the fake zone where the same stall applies — and a chain started in the
/// fake zone does not resume just because `runAsync` turns the real one.
///
/// What the panel does on appear is therefore asserted separately, by
/// `C75-13`, where the only question is whether mounting *causes* a probe.
/// Here the subject is what the panel RENDERS, and pre-probing makes the mount
/// synchronous — which is what a widget test can actually drive.
Future<void> _show(
  WidgetTester tester,
  WebworkAnnotationController controller,
) async {
  await tester.runAsync(() => controller.probeSources(_scope));
  await tester.pumpWidget(_host(controller));
  await tester.pump();
}

Widget _host(WebworkAnnotationController controller) => MaterialApp(
      home: Scaffold(
        body: WebworkBackendMigrationPanel(
          controller: controller,
          scope: _scope,
          heldSections: () => const {_idIntro, _idTasks},
        ),
      ),
    );

void main() {
  late List<FakeDurableAnnotationStore> built;
  late Map<String, Map<String, WebworkSectionAnnotations>> durable;
  late void Function(FakeDurableAnnotationStore store) arm;

  /// Settings, kept across "restarts" so the §5 pin survives one — which is
  /// what makes the folder reopen on the target and the source an orphan.
  late WebworkCollaborationSettings settings;

  WebworkAnnotationController controllerFor() => WebworkAnnotationController(
        settings: settings,
        createStore: (scope, backend, form) {
          final store = FakeDurableAnnotationStore(scope, backend, durable);
          built.add(store);
          arm(store);
          return WebworkAnnotationStoreResult(store);
        },
        persistSettings: (next) async {
          settings = next;
          return true;
        },
      );

  FakeDurableAnnotationStore live(WebworkAnnotationController controller) =>
      controller.storeFor(_doc)! as FakeDurableAnnotationStore;

  setUp(() {
    built = [];
    durable = {};
    arm = (_) {};
    settings = WebworkCollaborationSettings();
  });

  /// Runs a real migration and then throws the session away, keeping only what
  /// survives a restart: the durable stores and the persisted settings.
  ///
  /// This is the whole fixture. A test that *simulated* the restart by clearing
  /// a private map would be asserting about the map; what has to be true is
  /// that a controller built from nothing but the durable state finds the
  /// source — which is exactly what the app does on launch.
  Future<void> migrateThenRestart() async {
    final first = controllerFor();
    await first.retain(_doc);
    final source = live(first);
    await source.addComment(_idIntro, _comment('c-1', 'first'));
    await source.addComment(_idTasks, _comment('c-2', 'second'));
    // Flushed, because the source's durable state is what survives the
    // restart and an unflushed write lives only in the store object. The panel
    // flushes on every mutation for the same reason; a fixture that skipped it
    // would leave an empty source and then "find no orphan" for a reason that
    // has nothing to do with the code under test.
    await source.flush();
    await first.beginMigration(
      scope: _scope,
      to: WebworkAnnotationBackend.sidecar,
    );
    // No retirement, no abandon — the operator is still reading the report.
    first.dispose();
    built.clear();
  }

  group('woneprpc75 the offer survives the session (D11 §5)', () {
    test(
        'C75-01: after a restart the pin points at the target and the source '
        'still holds everything [0921]', () async {
      await migrateThenRestart();
      expect(settings.backendFor(_folder), WebworkAnnotationBackend.sidecar,
          reason: 'the pin is what makes the folder reopen on the target');
      // The CONTENTS, not the key. `loadAll` creates the map entry on sight,
      // so asserting the key is satisfied by an empty store — which is exactly
      // the state an unflushed source leaves, and exactly the bug that would
      // make every later case fail for an unrelated reason.
      expect(durable['$_folder|github-issues'], hasLength(2),
          reason: 'the source still holds a full copy, unread');

      final second = controllerFor();
      await second.retain(_doc);
      expect(second.backendOf(_scope), WebworkAnnotationBackend.sidecar);
      expect(second.pendingMigration(_scope), isNull,
          reason: 'THE DEFECT: the handle died with the session');
      second.dispose();
    });

    test(
        'C75-02: the probe finds the source and says what it measured [0921]',
        () async {
      await migrateThenRestart();
      final second = controllerFor();
      await second.retain(_doc);

      expect(second.sourceProbe(_scope), isNull,
          reason: '"not asked" is a third state, kept apart from "nothing '
              'there" — only one of them is worth a button');

      final probe = await second.probeSources(_scope);
      expect(probe.isConclusive, isTrue);
      expect(probe.orphans, hasLength(1));
      final orphan = probe.orphans.single;
      expect(orphan.backend, WebworkAnnotationBackend.githubIssues);
      expect(orphan.sections, 2,
          reason: 'sections the backend still stores for — measured now, not '
              'copied from a report that died');
      expect(second.sourceProbe(_scope), same(probe), reason: 'memoised');
      second.dispose();
    });

    test(
        'C75-03: the probe never offers the backend serving the folder [0921]',
        () async {
      // The one act this path must be unable to reach. The live store holds
      // every annotation the folder has; offering to retire it would be
      // offering to make the folder's own annotations undiscoverable.
      await migrateThenRestart();
      final second = controllerFor();
      await second.retain(_doc);
      final probe = await second.probeSources(_scope);

      expect(
        probe.orphans.map((o) => o.backend),
        isNot(contains(second.backendOf(_scope))),
      );
      // And the refusal is enforced, not merely not-offered: an orphan handle
      // held across a migration back would name the live backend.
      await expectLater(
        second.beginMigration(
          scope: _scope,
          to: WebworkAnnotationBackend.githubIssues,
        ),
        completes,
      );
      await expectLater(probe.orphans.single
          .retireSource(heldSections: const {_idIntro, _idTasks}), throwsStateError,
          reason: 'the folder moved back onto it in the meantime');
      second.dispose();
    });

    test(
        'C75-04: retiring by this path gives the SAME observable as the fresh '
        'one [0921]', () async {
      // §5 states retirement as an observable rather than a mechanism, so this
      // is the assertion that the two routes agree: a freshly constructed store
      // on that backend loads zero buckets.
      await migrateThenRestart();
      final second = controllerFor();
      await second.retain(_doc);
      final probe = await second.probeSources(_scope);
      await probe.orphans.single
          .retireSource(heldSections: const {_idIntro, _idTasks});

      // Asserted as the OBSERVABLE §5 states, not as the fixture's bookkeeping:
      // the map key is recreated on sight by the very next `load`, so
      // `containsKey` answers a question about the fake rather than about the
      // retirement. What §5 asks is that a freshly constructed store loads
      // zero buckets.
      expect(durable['$_folder|github-issues'] ?? const {}, isEmpty);
      final check = FakeDurableAnnotationStore(
        _scope,
        WebworkAnnotationBackend.githubIssues,
        durable,
      );
      await check.load();
      expect(check.knownSections(), isEmpty);
      await check.dispose();

      // And the live store is untouched.
      expect(live(second).annotationsFor(_idIntro).comments, hasLength(1));
      second.dispose();
    });

    test(
        'C75-05: the offer is withdrawn by a fresh read, not by bookkeeping '
        '[0921]', () async {
      await migrateThenRestart();
      final second = controllerFor();
      await second.retain(_doc);
      final probe = await second.probeSources(_scope);
      await probe.orphans.single
          .retireSource(heldSections: const {_idIntro, _idTasks});

      final after = second.sourceProbe(_scope);
      expect(after, isNotNull);
      expect(after!.orphans, isEmpty,
          reason: 'the re-probe actually asked again — a surface that removed '
              'the button from its own memo would say "done" whether or not '
              'it was');
      expect(after.isConclusive, isTrue);
      expect(probe.orphans.single.isRetired, isTrue);
      second.dispose();
    });

    test(
        'C75-06: a probe that could not ask is NOT "nothing there" [0921]',
        () async {
      // The silent-pass shape, and the reason `unreachable` exists. Without it
      // an unreachable backend and a retired one render identically, and the
      // surface quietly stops offering a retirement that is still owed.
      await migrateThenRestart();
      arm = (store) {
        if (store.backend == WebworkAnnotationBackend.githubIssues) {
          store.failLoad = true;
        }
      };
      final second = controllerFor();
      await second.retain(_doc);
      final probe = await second.probeSources(_scope);

      expect(probe.orphans, isEmpty);
      expect(probe.isConclusive, isFalse);
      expect(probe.unreachable, hasLength(1));
      expect(probe.unreachable[WebworkAnnotationBackend.githubIssues],
          isA<FakeAnnotationTransportFailure>());
      second.dispose();
    });

    test(
        'C75-07: a folder with nothing left behind reports an empty, '
        'CONCLUSIVE probe [0921]', () async {
      // The ordinary case. It must be distinguishable from C75-06 at the type
      // level, or the panel cannot decide whether to say anything at all.
      final controller = controllerFor();
      await controller.retain(_doc);
      await live(controller).addComment(_idIntro, _comment('c-1', 'only'));

      final probe = await controller.probeSources(_scope);
      expect(probe.orphans, isEmpty);
      expect(probe.isConclusive, isTrue);
      controller.dispose();
    });

    test(
        'C75-08: the memo does not outlive the arrangement it describes '
        '[0921]', () async {
      // It is an answer about which backends are NOT serving a folder, so a
      // migration makes every previous answer about the other arrangement.
      await migrateThenRestart();
      final second = controllerFor();
      await second.retain(_doc);
      await second.probeSources(_scope);
      expect(second.sourceProbe(_scope)!.orphans, hasLength(1));

      await second.beginMigration(
        scope: _scope,
        to: WebworkAnnotationBackend.githubIssues,
      );
      expect(second.sourceProbe(_scope), isNull,
          reason: 'the live backend moved; the old answer is about the other '
              'arrangement');

      // And closing the folder drops it too: the memo is about an open folder.
      //
      // The migration is abandoned FIRST, deliberately. A close settles any
      // pending migration, and settling clears the memo as well — so without
      // this line the close's own clearing is shadowed by another mechanism
      // and could be deleted with every assertion still green.
      await second.pendingMigration(_scope)!.abandon();
      await second.probeSources(_scope);
      expect(second.sourceProbe(_scope), isNotNull);
      await second.release(_doc);
      expect(second.sourceProbe(_scope), isNull);
      second.dispose();
    });
  });

  group('woneprpc75 what the panel offers', () {
    testWidgets(
        'C75-09: the panel probes when it appears and offers the retirement '
        '[0921]', (tester) async {
      final second = await _realAsync(tester, () async {
        await migrateThenRestart();
        final controller = controllerFor();
        await controller.retain(_doc);
        return controller;
      });
      await _show(tester, second);

      expect(find.byKey(const Key('webwork-orphan-section')), findsOneWidget);
      final said = tester.widget<Text>(
        find.byKey(const Key('webwork-orphan-github-issues')),
      );
      expect(said.data, contains('still holds annotations for 2 sections'));
      expect(said.data, contains('nothing is reading them'));
      // It must NOT pretend to be a report: those counts died with the session.
      expect(said.data, isNot(contains('comment')));
      expect(said.data, isNot(contains('Copied')));
      expect(
        find.byKey(const Key('webwork-orphan-retire-github-issues')),
        findsOneWidget,
      );
      second.dispose();
    });

    testWidgets(
        'C75-10: retiring from the panel takes the same second confirmation, '
        'and declining leaves the offer [0921]', (tester) async {
      final second = await _realAsync(tester, () async {
        await migrateThenRestart();
        final controller = controllerFor();
        await controller.retain(_doc);
        return controller;
      });
      await _show(tester, second);

      await _press(tester, 'webwork-orphan-retire-github-issues');
      await _press(tester, 'webwork-orphan-cancel');
      expect(durable['$_folder|github-issues'], hasLength(2),
          reason: 'declining is not retiring');
      expect(
        find.byKey(const Key('webwork-orphan-retire-github-issues')),
        findsOneWidget,
      );

      await _press(tester, 'webwork-orphan-retire-github-issues');
      await _press(tester, 'webwork-orphan-confirm');
      expect(durable['$_folder|github-issues'] ?? const {}, isEmpty);
      expect(
        find.byKey(const Key('webwork-orphan-retire-github-issues')),
        findsNothing,
        reason: 'the re-probe withdrew the offer',
      );
      second.dispose();
    });

    testWidgets(
        'C75-11: a folder with nothing left behind renders NO orphan section '
        '[0921]', (tester) async {
      // Absent, not disabled and not an empty row saying so: a permanently
      // present line reading "nothing to retire" is a line the eye learns to
      // skip, and it would then be skipped on the day it said something else.
      final controller = await _realAsync(tester, () async {
        final built = controllerFor();
        await built.retain(_doc);
        return built;
      });
      await _show(tester, controller);

      expect(find.byKey(const Key('webwork-orphan-github-issues')),
          findsNothing);
      expect(find.byKey(const Key('webwork-orphan-retire-github-issues')),
          findsNothing);
      // The section itself, not just its contents. Without this the guard
      // could be deleted and the panel would render an empty divider and a
      // gap — which is the "permanently present row that says nothing" the
      // guard exists to prevent, and which asserting only on the keys above
      // cannot see.
      expect(find.byKey(const Key('webwork-orphan-section')), findsNothing);
      controller.dispose();
    });

    testWidgets(
        'C75-12: a probe that could not ask SAYS so, where a retired one says '
        'nothing [0921]', (tester) async {
      final second = await _realAsync(tester, () async {
        await migrateThenRestart();
        arm = (store) {
          if (store.backend == WebworkAnnotationBackend.githubIssues) {
            store.failLoad = true;
          }
        };
        final controller = controllerFor();
        await controller.retain(_doc);
        return controller;
      });
      await _show(tester, second);

      final said = tester.widget<Text>(
        find.byKey(const Key('webwork-orphan-unreachable-github-issues')),
      );
      expect(said.data, contains('Could not check'));
      expect(said.data, contains('GitHub Issues'));
      expect(said.data, contains('diagnostics log'));
      expect(said.data, isNot(contains('connection closed')),
          reason: 'the failure is logged as structure, never shown as its '
              'text (woneprpd166)');
      // No button: there is nothing established to retire.
      expect(find.byKey(const Key('webwork-orphan-retire-github-issues')),
          findsNothing);
      second.dispose();
    });

    testWidgets(
        'C75-13: mounting the panel is what CAUSES the probe, and mounting it '
        'again does not re-ask [0921]', (tester) async {
      // The one thing `_show` cannot assert, because it pre-probes. Split out
      // rather than dropped: "the offer appears without anyone asking for it"
      // is the whole of woneprpc75's answer to "the button is gone after a
      // restart", and a suite that only proved the rendering would have moved
      // the defect into the wiring.
      final second = await _realAsync(tester, () async {
        await migrateThenRestart();
        final controller = controllerFor();
        await controller.retain(_doc);
        return controller;
      });
      expect(second.sourceProbe(_scope), isNull, reason: 'nothing asked yet');

      // Mounted WITHOUT a pre-probe, then given the real loop a turn — which
      // is the closest a widget test gets to "the panel appeared and the
      // probe it started finished".
      await tester.pumpWidget(_host(second));
      await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 50)));
      await tester.pump();

      final probe = second.sourceProbe(_scope);
      expect(probe, isNotNull,
          reason: 'mounting the panel is what asks — nothing else in the '
              'shell does, which is the whole point of doing it here rather '
              'than on every folder open');
      expect(probe!.orphans, hasLength(1));

      // And the memo is what stops a second mount paying for it again: on the
      // Issues backend the probe is a paginated repository walk, and a panel
      // that re-asked on every rebuild would turn a rare question into a
      // per-frame one.
      final before = built.length;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_host(second));
      await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 50)));
      await tester.pump();
      expect(built.length, before,
          reason: 'the memoised answer was reused; no second store was built');
      second.dispose();
    });
  });
}
