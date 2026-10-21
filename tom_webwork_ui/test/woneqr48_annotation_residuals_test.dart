/// woneqr48 — the panel halves of the D11 residuals, and woneqr24 item 7 — the
/// extent of a migration out of GitHub Issues, as the §5 surface states it.
///
/// - WONEQR48-1: an open reply whose thread root is resolved is drawn inside
///   the resolved thread, marked open (§1.2, §8.1 rule 2). It used to be drawn
///   nowhere: not a root, so the open list skipped it; not resolved, so the
///   resolved list skipped it too.
/// - WONEQR48-3: no comment, todo or appointment text reaches `WebworkSearch`
///   (§8), through the shell's own index.
/// - WONEQR48-4: the §5 panel shows the per-section report.
/// - WONEQR48-5: a comment the panel mints carries a UUID id (§1.2).
/// - WONEQR48-6: an edit in the panel keeps the author and names the editor
///   (§8.1 rule 7).
/// - WONEQR24-M: the extent line beside the retirement and in its
///   confirmation, the refusal naming its count, the open documents'
///   sections as the app state reports them, and the same rule on a source a
///   probe found left behind.
///
/// The model and store halves are in `tom_webwork_core`'s
/// `woneqr48_d11_residuals_test.dart`.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'support/durable_annotation_store.dart';

// ── the section annotation panel ─────────────────────────────────────────────

const idRoot = '48480000-0000-4000-8000-0000000000f0';
const idText = '48480000-0000-4000-8000-0000000000f1';
const locator = '/docs/woneqr48.webwork.kdbx';

const idResolvedRoot = '48480000-0000-4000-8000-0000000000c1';
const idOpenReply = '48480000-0000-4000-8000-0000000000c2';
const idResolvedReply = '48480000-0000-4000-8000-0000000000c3';
const idOpenRoot = '48480000-0000-4000-8000-0000000000c4';
const idOpenRootReply = '48480000-0000-4000-8000-0000000000c5';

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

WebworkDocument _doc() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef.section(idText))],
      ),
      WebworkSection(
        id: idText,
        headline: 'Chapter kickoff',
        type: WebworkSectionType.text,
      ),
    ]);

({WebworkAppState app, _MemoryStore store}) _harness() {
  final store = _MemoryStore(WebworkAnnotationScope.forDocument(locator));
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) =>
          WebworkAnnotationStoreResult(store),
      identity: const TomIdentity(displayName: 'Bea', authorId: 'bea'),
    ),
  );
  app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: _doc()));
  return (app: app, store: store);
}

Future<void> _open(WidgetTester tester, WebworkAppState app) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(
        body: SafeArea(
          child: SizedBox(
            width: 380,
            child: WebworkSectionAnnotationPanel(
              documentLocator: locator,
              sectionId: idText,
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

WebworkComment _comment(
  String id, {
  String body = 'a remark',
  String? replyTo,
  bool resolved = false,
  int minute = 0,
}) =>
    WebworkComment(
      id: id,
      created: DateTime.utc(2026, 10, 4, 9, minute),
      author: 'ada',
      body: body,
      replyTo: replyTo,
      resolved: resolved,
    );

// ── the §5 migration panel ───────────────────────────────────────────────────

const _doc5 = 'github:al-the-bear/docs/handbook.webwork.kdbx';
const _idIntro = '11111111-1111-4111-8111-111111111111';
const _idTasks = '22222222-2222-4222-8222-222222222222';
const _idOther = '33333333-3333-4333-8333-333333333333';

final _scope = WebworkAnnotationScope.forDocument(_doc5);

Future<void> _press(WidgetTester tester, String key) async {
  await tester.runAsync(() async {
    await tester.tap(find.byKey(Key(key)));
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pumpAndSettle();
}

Widget _migrationHost(
  WebworkAnnotationController controller,
  Set<String> Function() held,
) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: WebworkBackendMigrationPanel(
            controller: controller,
            scope: _scope,
            heldSections: held,
          ),
        ),
      ),
    );

/// A view tall enough for the whole report, so nothing a test taps is off
/// screen.
void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  // ── 1. an open reply under a resolved root ───────────────────────────────

  group('WONEQR48-1 an open reply under a resolved root is drawn', () {
    Future<_MemoryStore> threads(WidgetTester tester, WebworkAppState app,
        _MemoryStore store) async {
      await tester.runAsync(() async {
        await app.annotations!.retain(locator);
        await store.addComment(
            idText, _comment(idResolvedRoot, body: 'closed?', resolved: true));
        await store.addComment(
            idText,
            _comment(idOpenReply,
                body: 'still open here', replyTo: idResolvedRoot, minute: 1));
        await store.addComment(
            idText,
            _comment(idResolvedReply,
                body: 'agreed', replyTo: idResolvedRoot, resolved: true,
                minute: 2));
        await store.addComment(
            idText, _comment(idOpenRoot, body: 'a live thread', minute: 3));
        await store.addComment(
            idText,
            _comment(idOpenRootReply,
                body: 'a live reply', replyTo: idOpenRoot, minute: 4));
      });
      return store;
    }

    testWidgets(
        'WONEQR48-1a: inside the resolved thread, under its root, marked '
        'open; the disclosure counts it [1004]', (tester) async {
      final h = _harness();
      addTearDown(h.app.dispose);
      await threads(tester, h.app, h.store);
      await _open(tester, h.app);

      // The open thread is drawn as before.
      expect(find.byKey(const Key('webwork-comment-$idOpenRoot')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-comment-reply-$idOpenRootReply')),
          findsOneWidget);
      // The resolved thread is collapsed, and its title says an open reply
      // is inside — "2 resolved" alone would say there is nothing to read.
      expect(
        tester
            .widget<Text>(
                find.byKey(const Key('webwork-resolved-comments-title')))
            .data,
        '2 resolved · 1 open reply',
      );

      await tester.tap(find.byKey(const Key('webwork-resolved-comments')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-comment-$idResolvedRoot')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-comment-reply-$idOpenReply')),
          findsOneWidget,
          reason: 'drawn under its root, as a reply');
      expect(find.text('still open here'), findsOneWidget);
      expect(
          find.byKey(const Key('webwork-comment-open-in-resolved-$idOpenReply')),
          findsOneWidget,
          reason: 'marked open');
      expect(find.byKey(const Key('webwork-comment-reply-$idResolvedReply')),
          findsOneWidget);
      expect(
          find.byKey(
              const Key('webwork-comment-open-in-resolved-$idResolvedReply')),
          findsNothing,
          reason: 'a resolved reply is not marked open');
      expect(find.byKey(const Key('webwork-comment-reply-to-$idResolvedRoot')),
          findsNothing,
          reason: 'a resolved thread takes no new reply');
    });

    testWidgets(
        'WONEQR48-1b: reopening the root brings the open reply back to the '
        'open thread, unmarked [1004]', (tester) async {
      final h = _harness();
      addTearDown(h.app.dispose);
      await threads(tester, h.app, h.store);
      await _open(tester, h.app);
      await tester.tap(find.byKey(const Key('webwork-resolved-comments')));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await tester.tap(
            find.byKey(const Key('webwork-comment-resolve-$idResolvedRoot')));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();

      expect(h.store.annotationsFor(idText).comments
          .singleWhere((c) => c.id == idResolvedRoot).resolved, isFalse);
      expect(find.byKey(const Key('webwork-comment-reply-$idOpenReply')),
          findsOneWidget);
      expect(
          find.byKey(const Key('webwork-comment-open-in-resolved-$idOpenReply')),
          findsNothing);
    });
  });

  // ── 3. no annotation text in search ──────────────────────────────────────

  testWidgets(
      'WONEQR48-3: no comment, todo or appointment text reaches the shell\'s '
      'search index — stored, or written through the panel [1004]',
      (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await tester.runAsync(() async {
      await h.app.annotations!.retain(locator);
      await h.store
          .addComment(idText, _comment(idOpenRoot, body: 'zebracomment'));
      await h.store.addTodo(
        idText,
        WebworkAnnotatedTodo(
          todo: TomTodo(
            id: '48480000-0000-4000-8000-0000000000d1',
            title: 'zebratodo',
            description: 'zebradescription',
          ),
          envelope: WebworkAnnotationEnvelope(
              created: DateTime.utc(2026, 10, 4), author: 'ada'),
        ),
      );
      await h.store.addAppointment(
        idText,
        CalendarAppointment(
          id: '48480000-0000-4000-8000-0000000000a1',
          title: 'zebraappointment',
          location: 'zebralocation',
          start: DateTime.utc(2026, 10, 9, 14),
          end: DateTime.utc(2026, 10, 9, 15),
        ),
      );
    });
    await _open(tester, h.app);
    // And one more through the authoring path the user takes.
    await tester.tap(find.byKey(const Key('webwork-annotation-add-comment')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('webwork-comment-draft')), 'zebrapanel');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('webwork-comment-submit')));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(h.store.annotationsFor(idText).comments, hasLength(2),
        reason: 'the panel write landed, so its absence below means something');

    final search = h.app.search;
    expect(search.query(const WebworkSearchQuery(text: 'kickoff')), isNotEmpty,
        reason: 'the index is live: a section headline is found');
    for (final token in [
      'zebracomment',
      'zebratodo',
      'zebradescription',
      'zebraappointment',
      'zebralocation',
      'zebrapanel',
    ]) {
      expect(search.query(WebworkSearchQuery(text: token)), isEmpty,
          reason: '"$token" is annotation text');
    }
    expect(
      search.entries.where(
          (e) => e.text.contains('zebra') || e.headline.contains('zebra')),
      isEmpty,
    );
  });

  // ── 5 and 6. minted ids, edited comments ─────────────────────────────────

  testWidgets(
      'WONEQR48-5d: a comment the panel writes carries a v4 UUID id [1004]',
      (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await tester.runAsync(() => h.app.annotations!.retain(locator));
    await _open(tester, h.app);
    await tester.tap(find.byKey(const Key('webwork-annotation-add-comment')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('webwork-comment-draft')), 'minted');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('webwork-comment-submit')));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();

    final id = h.store.annotationsFor(idText).comments.single.id;
    expect(webworkIsUuid(id), isTrue);
    expect(id[14], '4', reason: 'version 4');
    expect(WebworkComment.fromMap(
            h.store.annotationsFor(idText).comments.single.toMap()).id,
        id, reason: 'and it reads back');
  });

  testWidgets(
      'WONEQR48-6g: editing somebody else\'s comment keeps them as author and '
      'names the editor, in the store and on the tile [1004]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await tester.runAsync(() async {
      await h.app.annotations!.retain(locator);
      await h.store.addComment(idText, _comment(idOpenRoot, body: 'by ada'));
    });
    await _open(tester, h.app);

    await tester.tap(find.byKey(const Key('webwork-comment-edit-$idOpenRoot')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('webwork-comment-draft')), 'by ada, fixed by bea');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('webwork-comment-submit')));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();

    final edited = h.store.annotationsFor(idText).comments.single;
    expect(edited.body, 'by ada, fixed by bea');
    expect(edited.author, 'ada');
    expect(edited.editedBy, 'bea');
    expect(edited.updated, isNotNull);
    expect(
      tester
          .widget<Text>(
              find.byKey(const Key('webwork-comment-author-$idOpenRoot')))
          .data,
      'ada · edited by bea',
    );
  });

  // ── 4 and woneqr24 item 7: the §5 surface ────────────────────────────────

  group('WONEQR24-M the extent of a migration out of GitHub Issues', () {
    late Map<String, Map<String, WebworkSectionAnnotations>> durable;
    late List<FakeDurableAnnotationStore> built;

    setUp(() {
      durable = {};
      built = [];
    });

    WebworkAnnotationController controllerFor({
      WebworkAnnotationBackend? pinned,
    }) {
      var settings = WebworkCollaborationSettings();
      if (pinned != null) {
        settings = settings.withBackend(_scope.folder, pinned);
      }
      return WebworkAnnotationController(
        settings: settings,
        createStore: (scope, backend, form) {
          final store = FakeDurableAnnotationStore(scope, backend, durable);
          built.add(store);
          return WebworkAnnotationStoreResult(store);
        },
        persistSettings: (_) async => true,
      );
    }

    FakeDurableAnnotationStore sourceOf(WebworkAnnotationBackend backend) =>
        built.firstWhere((s) => s.backend == backend);

    /// Three annotated sections on the live backend, then the copy.
    Future<WebworkAnnotationController> copied(
      WidgetTester tester,
      Set<String> Function() held, {
      WebworkAnnotationBackend? pinned,
    }) async {
      _tall(tester);
      final controller = controllerFor(pinned: pinned);
      await tester.runAsync(() async {
        await controller.retain(_doc5);
        final live = controller.storeFor(_doc5)!;
        await live.addComment(
            _idIntro, _comment('48480000-0000-4000-8000-0000000000e1'));
        await live.addComment(
            _idTasks, _comment('48480000-0000-4000-8000-0000000000e2'));
        await live.addComment(
            _idOther, _comment('48480000-0000-4000-8000-0000000000e3'));
      });
      await tester.pumpWidget(_migrationHost(controller, held));
      await tester.pumpAndSettle();
      await _press(tester, 'webwork-migrate-run');
      return controller;
    }

    testWidgets(
        'WONEQR48-4b: the panel shows what moved per section and kind '
        '[1004]', (tester) async {
      final controller =
          await copied(tester, () => const {_idIntro, _idTasks, _idOther});
      addTearDown(controller.dispose);

      await tester.tap(find.byKey(const Key('webwork-migrate-by-section')));
      await tester.pumpAndSettle();
      for (final id in [_idIntro, _idTasks, _idOther]) {
        expect(
          tester
              .widget<Text>(find.byKey(Key('webwork-migrate-section-$id')))
              .data,
          '${id.substring(0, 8)}: 1 comment, 0 todos, 0 appointments',
        );
      }
    });

    testWidgets(
        'WONEQR24-M1: an Issues source names the repository and the count '
        'beside the Retire button [1004]', (tester) async {
      final controller =
          await copied(tester, () => const {_idIntro, _idTasks, _idOther});
      addTearDown(controller.dispose);

      final line = tester
          .widget<Text>(find.byKey(const Key('webwork-migrate-extent')))
          .data!;
      expect(line, contains('every annotated section of al-the-bear/docs'));
      expect(line, contains('3 sections'));
      expect(find.byKey(const Key('webwork-migrate-extent-refused')),
          findsNothing);
      expect(
        tester
            .widget<FilledButton>(
                find.byKey(const Key('webwork-migrate-retire')))
            .onPressed,
        isNotNull,
      );
    });

    testWidgets(
        'WONEQR24-M2: a sidecar source is scoped to its folder, so the line is '
        'absent [1004]', (tester) async {
      final controller = await copied(tester, () => const {},
          pinned: WebworkAnnotationBackend.sidecar);
      addTearDown(controller.dispose);

      expect(controller.pendingMigration(_scope)!.from,
          WebworkAnnotationBackend.sidecar);
      expect(find.byKey(const Key('webwork-migrate-extent')), findsNothing);
      expect(find.byKey(const Key('webwork-migrate-extent-refused')),
          findsNothing,
          reason: 'nothing to refuse: the source held only this folder');
    });

    testWidgets(
        'WONEQR24-M3: a copied section no open document holds refuses the '
        'retirement, naming the count; keeping it stays open [1004]',
        (tester) async {
      final controller =
          await copied(tester, () => const {_idIntro, _idTasks});
      addTearDown(controller.dispose);

      final refused = tester
          .widget<Text>(
              find.byKey(const Key('webwork-migrate-extent-refused')))
          .data!;
      expect(refused, contains('1 section of al-the-bear/docs'));
      expect(refused, contains("none of this folder's open documents"));
      expect(
        tester
            .widget<FilledButton>(
                find.byKey(const Key('webwork-migrate-retire')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('webwork-migrate-keep')))
            .onPressed,
        isNotNull,
        reason: 'abandoning is the way out, and it leaves the source inert',
      );

      // The handle refuses too, so no path around the surface retires.
      final pending = controller.pendingMigration(_scope)!;
      await tester.runAsync(() async {
        await expectLater(
          pending.retireSource(heldSections: const {_idIntro, _idTasks}),
          throwsA(isA<WebworkMigrationExtentRefused>()
              .having((e) => e.unheld, 'unheld', {_idOther})
              .having((e) => e.carried, 'carried', 3)),
        );
      });
      expect(sourceOf(WebworkAnnotationBackend.githubIssues).retirements, 0);
      expect(pending.isSettled, isFalse,
          reason: 'still on offer once the other documents are open');

      // The per-section list names the section that is not held.
      await tester.tap(find.byKey(const Key('webwork-migrate-by-section')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const Key('webwork-migrate-section-$_idOther')))
            .data,
        contains('in no open document of this folder'),
      );

      // Opening the folder's other document and coming back clears it.
      await tester.pumpWidget(_migrationHost(
          controller, () => const {_idIntro, _idTasks, _idOther}));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-migrate-extent-refused')),
          findsNothing);
    });

    testWidgets(
        'WONEQR24-M4: when every copied section is held, the retirement goes '
        'ahead, and its confirmation repeats the extent [1004]',
        (tester) async {
      final controller =
          await copied(tester, () => const {_idIntro, _idTasks, _idOther});
      addTearDown(controller.dispose);

      await tester.tap(find.byKey(const Key('webwork-migrate-retire')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(
                find.byKey(const Key('webwork-migrate-confirm-extent')))
            .data,
        contains('every annotated section of al-the-bear/docs — 3 sections'),
      );
      await _press(tester, 'webwork-migrate-confirm');

      expect(sourceOf(WebworkAnnotationBackend.githubIssues).retirements, 1);
      expect(controller.pendingMigration(_scope), isNull);
      expect(find.byKey(const Key('webwork-migrate-failure')), findsNothing);
    });
  });

  testWidgets(
      'WONEQR24-M6: a GitHub Issues source a probe found left behind carries '
      'the same extent line and the same refusal [1004]', (tester) async {
    _tall(tester);
    final durable = <String, Map<String, WebworkSectionAnnotations>>{};
    var settings = WebworkCollaborationSettings();
    final built = <FakeDurableAnnotationStore>[];
    WebworkAnnotationController controllerFor() =>
        WebworkAnnotationController(
          settings: settings,
          createStore: (scope, backend, form) {
            final store = FakeDurableAnnotationStore(scope, backend, durable);
            built.add(store);
            return WebworkAnnotationStoreResult(store);
          },
          persistSettings: (next) async {
            settings = next;
            return true;
          },
        );

    // A copy out of Issues whose report died with the session: the pin says
    // sidecar, and the Issues store still holds three sections.
    final first = controllerFor();
    await tester.runAsync(() async {
      await first.retain(_doc5);
      final live = first.storeFor(_doc5)!;
      for (final (id, n) in [(_idIntro, 1), (_idTasks, 2), (_idOther, 3)]) {
        await live.addComment(
            id, _comment('48480000-0000-4000-8000-0000000000b$n'));
      }
      await live.flush();
      await first.beginMigration(
          scope: _scope, to: WebworkAnnotationBackend.sidecar);
    });
    first.dispose();
    built.clear();

    final second = controllerFor();
    addTearDown(second.dispose);
    var held = const {_idIntro, _idTasks};
    await tester.runAsync(() async {
      await second.retain(_doc5);
      await second.probeSources(_scope);
    });
    await tester.pumpWidget(_migrationHost(second, () => held));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const Key('webwork-orphan-extent'))).data,
      contains('every annotated section of al-the-bear/docs — 3 sections'),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('webwork-orphan-extent-refused')))
          .data,
      contains('1 section of al-the-bear/docs'),
    );
    expect(
      tester
          .widget<FilledButton>(
              find.byKey(const Key('webwork-orphan-retire-github-issues')))
          .onPressed,
      isNull,
    );
    final orphan = second.sourceProbe(_scope)!.orphans.single;
    await tester.runAsync(() async {
      await expectLater(
        orphan.retireSource(heldSections: held),
        throwsA(isA<WebworkMigrationExtentRefused>()
            .having((e) => e.unheld, 'unheld', {_idOther})
            .having((e) => e.carried, 'carried', 3)),
      );
    });
    expect(orphan.isRetired, isFalse);

    // The folder's third document opened: the offer is back.
    held = const {_idIntro, _idTasks, _idOther};
    await tester.pumpWidget(_migrationHost(second, () => held));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-orphan-extent-refused')),
        findsNothing);
    await _press(tester, 'webwork-orphan-retire-github-issues');
    await _press(tester, 'webwork-orphan-confirm');
    expect(orphan.isRetired, isTrue);
  });

  test(
      'WONEQR24-M5: the app state reports the sections of the folder\'s OPEN '
      'documents, and of no other folder [1004]', () {
    final keys = WebworkKeyController(
      provider: TomKdbxKeyProvider(),
      store: TomInMemoryKeyStore(),
    );
    final app = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
      keys: keys,
    );
    addTearDown(app.dispose);
    WebworkDocument doc(String root, String child) =>
        WebworkDocument.of(rootId: root, sections: [
          WebworkSection(
            id: root,
            headline: 'R',
            type: WebworkSectionType.container,
            children: [WebworkChild(ref: WebworkRef.section(child))],
          ),
          WebworkSection(id: child, headline: 'C', type: WebworkSectionType.text),
        ]);
    app.workspace.openDocument(WebworkOpenDocument(
        locator: 'github:al-the-bear/docs/a.webwork.kdbx',
        document: doc(_idIntro, _idTasks)));
    app.workspace.openDocument(WebworkOpenDocument(
        locator: 'github:al-the-bear/docs/sub/b.webwork.kdbx',
        document: doc(_idOther, '44444444-4444-4444-8444-444444444444')));

    expect(app.sectionIdsOpenIn(_scope), {_idIntro, _idTasks});
  });
}
