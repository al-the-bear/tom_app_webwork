/// woneprpd161 — a rate limit on the annotation path is shown as a wait.
///
/// The D11 Issues store now waits out a rate limit instead of failing: the
/// writes are held and the D28 loop sends them when the limit is over. This
/// is the half a user sees. The indicator used to say "undelivered" — the
/// words for a dead network — for a limit that ends on its own, and its
/// "retry" met the same limit a minute later. And the loop has to learn the
/// instant from the folder's retry member, or the held writes wait for the
/// next poll rather than for the end of the limit.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

final class _PausingStore extends WebworkAnnotationStoreBase {
  _PausingStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  WebworkAnnotationPause? pause;

  TomBackoffPolicy? adopted;

  @override
  void adoptBackoff(TomBackoffPolicy policy) => adopted = policy;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

final _until = DateTime(2026, 10, 1, 14, 5);

void main() {
  late List<_PausingStore> built;

  WebworkAnnotationController controllerFor({WebworkSyncController? sync}) =>
      WebworkAnnotationController(
        settings: WebworkCollaborationSettings(),
        sync: sync,
        createStore: (scope, backend, form) {
          final store = _PausingStore(scope);
          built.add(store);
          return WebworkAnnotationStoreResult(store);
        },
      );

  setUp(() => built = []);

  group('the words', () {
    test('WONEPRPD161-U1: each limit is said as the wait it is, and anything '
        'else is still undelivered [1001]', () {
      expect(webworkAnnotationIndicatorText(count: 2, pause: null), (
        label: '2 undelivered',
        tooltip:
            'Annotation changes are saved locally and have not reached '
            'the backend yet. Select to try again.',
        waiting: false,
        canRetry: true,
      ));

      final blocked = webworkAnnotationIndicatorText(
        count: 2,
        pause: WebworkAnnotationPause(
          kind: TomRateLimitKind.blocked,
          until: _until,
        ),
      );
      expect(
        blocked.label,
        '2 waiting until ~14:05',
        reason: 'our estimate, so it carries the ~',
      );
      expect(blocked.tooltip, contains('sent on their own around 14:05'));
      expect(blocked.waiting, isTrue);
      expect(
        blocked.canRetry,
        isFalse,
        reason: 'a block is waited out; selecting it would send nothing',
      );
      expect(blocked.tooltip, isNot(contains('Select')));

      final quota = webworkAnnotationIndicatorText(
        count: 1,
        pause: WebworkAnnotationPause(
          kind: TomRateLimitKind.quota,
          until: _until,
        ),
      );
      expect(
        quota.label,
        '1 waiting until 14:05',
        reason: "GitHub's own instant, so no ~",
      );
      expect(quota.canRetry, isFalse);

      final throttle = webworkAnnotationIndicatorText(
        count: 1,
        pause: WebworkAnnotationPause(
          kind: TomRateLimitKind.throttle,
          until: _until,
        ),
      );
      expect(
        throttle.label,
        '1 waiting — retrying',
        reason: 'over before it is read: no time',
      );
      expect(throttle.canRetry, isTrue);
    });
  });

  group('the controller', () {
    test('WONEPRPD161-U2: the open folders report the latest pause, so "until" '
        'never promises what another folder will refuse [1001]', () async {
      final controller = controllerFor();
      addTearDown(controller.dispose);
      await controller.retain('github:al-the-bear/a/one.webwork.kdbx');
      await controller.retain('github:al-the-bear/b/two.webwork.kdbx');
      expect(controller.pause, isNull);

      built[0].pause = WebworkAnnotationPause(
        kind: TomRateLimitKind.throttle,
        until: _until,
      );
      built[1].pause = WebworkAnnotationPause(
        kind: TomRateLimitKind.blocked,
        until: _until.add(const Duration(minutes: 4)),
      );

      expect(controller.pause, built[1].pause);
    });

    test("WONEPRPD161-U3: the folder's retry member carries the store's pause "
        'to the loop, and the loop its backoff to the store [1001]', () async {
      final scheduler = TomSyncScheduler();
      final sync = WebworkSyncController(
        scheduler: scheduler,
        journal: TomMemoryCommitJournal(),
      );
      addTearDown(sync.dispose);
      final controller = controllerFor(sync: sync);
      addTearDown(controller.dispose);
      await controller.retain('github:al-the-bear/a/one.webwork.kdbx');

      final member = scheduler.retries.single;
      expect(member.notBefore, isNull);
      expect(built.single.adopted, scheduler.policy.backoff);

      built.single.pause = WebworkAnnotationPause(
        kind: TomRateLimitKind.blocked,
        until: _until,
      );
      expect(member.notBefore, _until);
    });
  });

  group('the indicator', () {
    testWidgets(
      'WONEPRPD161-U4: a held write under a block reads as a wait, with its '
      'time, and not as undelivered [1001]',
      (tester) async {
        final controller = controllerFor();
        await controller.retain('github:al-the-bear/a/one.webwork.kdbx');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WebworkAnnotationIndicator(controller: controller),
            ),
          ),
        );

        final store = built.single;
        store.pause = WebworkAnnotationPause(
          kind: TomRateLimitKind.blocked,
          until: _until,
        );
        store.offlineFailures['sec-1'] = store.pause!;
        controller.refresh();
        await tester.pump();

        expect(find.text('1 waiting until ~14:05'), findsOneWidget);
        expect(find.textContaining('undelivered'), findsNothing);
        expect(find.byIcon(Icons.hourglass_bottom), findsOneWidget);
        expect(
          tester
              .widget<InkWell>(
                find.byKey(const Key('webwork-annotation-indicator')),
              )
              .onTap,
          isNull,
          reason: 'nothing to send into a block, so nothing to select',
        );
        controller.dispose();
      },
    );
  });
}
