/// woneprpd13 — the D4 §2.4 Structure group reaches all three operations.
///
/// The conversions are settled in `tom_webwork_core`'s test of the same name.
/// What a running shell adds is reachability and the three things only a
/// dialog can get wrong: a refusal is shown with its reason and changes
/// nothing, a shared part is offered as a copy and never as a move, and a
/// reference that would close a cycle cannot be picked.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idText = '00000000-0000-4000-8000-000000000002';
const _idTodos = '00000000-0000-4000-8000-000000000003';
const _idSecret = '00000000-0000-4000-8000-000000000004';
const _idBoard = '00000000-0000-4000-8000-000000000005';
const _locator = 'a.webwork';

Map<String, Object?> _paragraph(String id, String text) => {
      'id': id,
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef.section(_idText)),
        WebworkChild(ref: WebworkRef.section(_idTodos)),
        WebworkChild(ref: WebworkRef.section(_idSecret)),
        WebworkChild(ref: WebworkRef.section(_idBoard)),
      ],
    ),
    WebworkSection(
      id: _idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          _paragraph('b1', 'Kickoff 2026-08-10'),
          _paragraph('b2', 'No date here'),
          _paragraph('b3', 'Closing words'),
        ],
      },
    ),
    WebworkSection(
      id: _idTodos,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'one', 'title': 'Write the report', 'status': 'not-started'},
        ],
      },
    ),
    WebworkSection(
      id: _idSecret,
      headline: 'Logins',
      type: WebworkSectionType.password,
    ),
    WebworkSection(
      id: _idBoard,
      headline: 'Board',
      type: WebworkSectionType.kanban,
    ),
  ]);
  return d;
}

Future<WebworkAppState> open(
  WidgetTester tester,
  String sectionId, {
  bool phone = false,
}) async {
  tester.view.physicalSize = phone ? const Size(400, 800) : const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
  addTearDown(app.dispose);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  app.workspace
      .openDocument(WebworkOpenDocument(locator: _locator, document: _doc()));
  app.workspace.openSection(locator: _locator, sectionId: sectionId);
  await tester.pumpAndSettle();
  return app;
}

Future<void> press(WidgetTester t, String id) async {
  final button = find.byKey(Key('webwork-action-$id'));
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await t.pumpAndSettle();
}

IconButton button(WidgetTester t, String id) =>
    t.widget<IconButton>(find.byKey(Key('webwork-action-$id')));

WebworkSection section(WebworkAppState app, String id) =>
    app.workspace.documents[_locator]!.sections[id]!;

void main() {
  group('WONEPRPD13 — the group is there, with no host supplied', () {
    testWidgets('WONEPRPD13-U1: the icon bar offers all three, in order',
        (t) async {
      await open(t, _idText);
      final ids = ['webwork.extract', 'webwork.inline', 'webwork.insertReference'];
      for (final id in ids) {
        expect(find.byKey(Key('webwork-action-$id')), findsOneWidget);
      }
      final xs = [
        for (final id in ids)
          t.getTopLeft(find.byKey(Key('webwork-action-$id'))).dx,
      ];
      expect(xs, [...xs]..sort());
      expect(button(t, 'webwork.extract').onPressed, isNotNull);
      expect(button(t, 'webwork.insertReference').onPressed, isNotNull);
    });

    testWidgets('WONEPRPD13-U2: inline is disabled, with the reason, on a '
        'section that holds no reference', (t) async {
      await open(t, _idText);
      expect(button(t, 'webwork.inline').onPressed, isNull);
      expect(button(t, 'webwork.inline').tooltip, contains('holds no embedded'));
    });

    testWidgets('WONEPRPD13-U3: a password section offers none of them, and '
        'says why', (t) async {
      await open(t, _idSecret);
      expect(button(t, 'webwork.extract').onPressed, isNull);
      expect(button(t, 'webwork.extract').tooltip, contains('never extracted'));
      expect(button(t, 'webwork.insertReference').onPressed, isNull);
    });

    testWidgets('WONEPRPD13-U4: a board sends the reader to the card',
        (t) async {
      await open(t, _idBoard);
      expect(button(t, 'webwork.extract').onPressed, isNull);
      expect(button(t, 'webwork.extract').tooltip, contains('Promote to section'));
    });

    testWidgets('WONEPRPD13-U5: the phone row holds them in its overflow menu',
        (t) async {
      await open(t, _idText, phone: true);
      expect(find.byKey(const Key('webwork-action-webwork.extract')), findsNothing);
      await t.tap(find.byKey(const Key('webwork-action-overflow')));
      await t.pumpAndSettle();
      for (final id in ['webwork.extract', 'webwork.inline', 'webwork.insertReference']) {
        expect(find.byKey(Key('webwork-action-$id')), findsOneWidget);
      }
    });
  });

  group('WONEPRPD13 — extract', () {
    testWidgets('WONEPRPD13-U6: the selected blocks leave for a new section, '
        'as one undo entry', (t) async {
      final app = await open(t, _idText);
      await press(t, 'webwork.extract');
      expect(find.byKey(const Key('webwork-extract-dialog')), findsOneWidget);
      // The first block is selected to begin with.
      await t.tap(find.byKey(const Key('webwork-extract-confirm')));
      await t.pumpAndSettle();

      final host = section(app, _idText);
      final blocks = host.content['blocks'] as List;
      expect((blocks.first as Map)['type'], webworkEmbedBlockType);
      expect(blocks, hasLength(3));
      final part = app.workspace.documents[_locator]!
          .resolveRef(host.children.single.ref)!;
      expect(part.headline, 'Kickoff 2026-08-10');
      expect(find.textContaining('Extracted to'), findsOneWidget);

      final undo = app.undoFor(_locator)!;
      expect(undo.undoCount, 1);
      await app.undo(_locator);
      await t.pumpAndSettle();
      expect((section(app, _idText).content['blocks'] as List), hasLength(3));
      expect(section(app, _idText).children, isEmpty);
    });

    testWidgets(
        'D107-X1: an extraction leaves the view on the host and names the new '
        'section, with Open (woneprpd107) [0930]', (t) async {
      final app = await open(t, _idText);
      await press(t, 'webwork.extract');
      await t.tap(find.byKey(const Key('webwork-extract-confirm')));
      await t.pumpAndSettle();

      expect(app.workspace.activeTab!.sectionId, _idText,
          reason: 'the rule: the view stays where it is');
      expect(find.text('Extracted to "Kickoff 2026-08-10".'), findsOneWidget);
      final part = app.workspace.documents[_locator]!
          .resolveRef(section(app, _idText).children.single.ref)!;
      await t.tap(find.byKey(const Key('webwork-created-section-open')));
      await t.pumpAndSettle();
      expect(app.workspace.activeTab!.sectionId, part.id);
    });

    testWidgets('WONEPRPD13-U7: a selection with a gap is not sent',
        (t) async {
      final app = await open(t, _idText);
      await press(t, 'webwork.extract');
      await t.tap(find.byKey(const Key('webwork-extract-unit-b3')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webwork-extract-confirm')));
      await t.pumpAndSettle();

      expect(find.byKey(const Key('webwork-extract-problem')), findsOneWidget);
      expect(find.byKey(const Key('webwork-extract-dialog')), findsOneWidget);
      expect(section(app, _idText).children, isEmpty);
    });

    testWidgets('WONEPRPD13-U8: a refusal is shown with its reason and what '
        'it is about, and nothing changes', (t) async {
      final app = await open(t, _idText);
      final before =
          Map<String, Object?>.of(section(app, _idText).content);
      await press(t, 'webwork.extract');
      await t.tap(find.byKey(const Key('webwork-extract-unit-b2')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webwork-extract-target')));
      await t.pumpAndSettle();
      await t.tap(
          find.byKey(const Key('webwork-extract-target-calendar')).last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webwork-extract-confirm')));
      await t.pumpAndSettle();

      expect(find.byKey(const Key('webwork-structure-notice')), findsOneWidget);
      expect(find.textContaining('needs a date'), findsOneWidget);
      expect(find.text('Affected: 1'), findsOneWidget);
      expect(section(app, _idText).content, before);
      expect(app.undoFor(_locator)!.undoCount, 0);
    });

    testWidgets('WONEPRPD13-U9: a target that needs completing opens its '
        'editor', (t) async {
      final app = await open(t, _idText);
      await press(t, 'webwork.extract');
      await t.tap(find.byKey(const Key('webwork-extract-target')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webwork-extract-target-script')).last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webwork-extract-confirm')));
      await t.pumpAndSettle();

      final active = app.workspace.activeTab!;
      expect(section(app, active.sectionId).type, WebworkSectionType.script);
    });

    testWidgets('WONEPRPD13-U10: the targets offered are the matrix row',
        (t) async {
      await open(t, _idTodos);
      await press(t, 'webwork.extract');
      await t.tap(find.byKey(const Key('webwork-extract-target')));
      await t.pumpAndSettle();
      for (final type in WebworkSectionType.values) {
        expect(
          find.byKey(Key('webwork-extract-target-${type.name}')),
          webworkExtractionTargets(WebworkSectionType.todo).contains(type)
              ? findsWidgets
              : findsNothing,
          reason: type.name,
        );
      }
    });
  });

  group('WONEPRPD13 — inline', () {
    Future<WebworkAppState> extracted(WidgetTester t) async {
      final app = await open(t, _idText);
      await press(t, 'webwork.extract');
      await t.tap(find.byKey(const Key('webwork-extract-confirm')));
      await t.pumpAndSettle();
      return app;
    }

    testWidgets('WONEPRPD13-U11: inlining folds the part back and deletes it, '
        'and says what cannot be seen', (t) async {
      final app = await extracted(t);
      final partId = section(app, _idText).children.single.ref.sectionId;
      await press(t, 'webwork.inline');

      expect(find.byKey(const Key('webwork-inline-unloaded-caveat')),
          findsOneWidget);
      expect(find.textContaining('not open may still reference'),
          findsOneWidget);
      await t.tap(find.byKey(const Key('webwork-inline-move')));
      await t.pumpAndSettle();

      final host = section(app, _idText);
      expect([
        for (final b in host.content['blocks'] as List) (b as Map)['id'],
      ], [
        'b1',
        'b2',
        'b3',
      ]);
      expect(host.children, isEmpty);
      expect(app.workspace.documents[_locator]!.sections.containsKey(partId),
          isFalse);
    });

    testWidgets('WONEPRPD13-U12: a shared part is offered as a copy and not as '
        'a move, and names who shares it', (t) async {
      final app = await extracted(t);
      final partId = section(app, _idText).children.single.ref.sectionId;
      app.workspace.documents[_locator]!
          .insertChild(_idRoot, null, WebworkRef.section(partId));
      await t.pumpAndSettle();
      await press(t, 'webwork.inline');

      expect(find.byKey(const Key('webwork-inline-shared-warning')),
          findsOneWidget);
      expect(find.textContaining('Handbook'), findsWidgets);
      expect(find.byKey(const Key('webwork-inline-move')), findsNothing);
      await t.tap(find.byKey(const Key('webwork-inline-copy')));
      await t.pumpAndSettle();

      expect(app.workspace.documents[_locator]!.sections.containsKey(partId),
          isTrue);
      final ids = [
        for (final b in section(app, _idText).content['blocks'] as List)
          (b as Map)['id'],
      ];
      expect(ids, hasLength(3));
      expect(ids.first, isNot('b1'),
          reason: 'a copy is inlined under new block identity');
    });
  });

  group('WONEPRPD13 — insert reference', () {
    testWidgets('WONEPRPD13-U13: the picker lists the open sections, filters '
        'them, and inserts the pick', (t) async {
      final app = await open(t, _idText);
      await press(t, 'webwork.insertReference');

      expect(find.byKey(const Key('webwork-section-picker')), findsOneWidget);
      expect(find.byKey(const Key('webwork-pick-$_idTodos')), findsOneWidget);
      // D10 §3.4 (woneqr49): a password section is a reference target like
      // any other; the frame draws it as its projection, the headline alone.
      expect(find.byKey(const Key('webwork-pick-$_idSecret')), findsOneWidget,
          reason: 'a password section is offered as a reference target');
      expect(find.byKey(const Key('webwork-pick-$_idText')), findsNothing,
          reason: 'nor is the section the reference goes into');

      await t.enterText(find.byKey(const Key('webwork-pick-filter')), 'task');
      await t.pumpAndSettle();
      expect(find.byKey(const Key('webwork-pick-$_idBoard')), findsNothing);
      await t.tap(find.byKey(const Key('webwork-pick-$_idTodos')));
      await t.pumpAndSettle();

      final host = section(app, _idText);
      expect(host.children.single,
          const WebworkChild(ref: WebworkRef.section(_idTodos), embedded: true));
      expect(((host.content['blocks'] as List).last as Map)['type'],
          webworkEmbedBlockType);
      expect(app.undoFor(_locator)!.undoCount, 1);
    });

    testWidgets('WONEPRPD13-U14: a pick that would close a cycle cannot be '
        'made, and the cycle is named', (t) async {
      final app = await open(t, _idText);
      await press(t, 'webwork.insertReference');

      final root = t.widget<ListTile>(
          find.byKey(const Key('webwork-pick-$_idRoot')));
      expect(root.enabled, isFalse);
      expect(find.textContaining('Would embed itself: Chapter 1 → Handbook'),
          findsOneWidget);
      await t.tap(find.byKey(const Key('webwork-pick-$_idRoot')),
          warnIfMissed: false);
      await t.pumpAndSettle();
      expect(section(app, _idText).children, isEmpty);
    });

    testWidgets('WONEPRPD13-U15: a document that cannot be opened offers no '
        'section, and says so', (t) async {
      final app = await open(t, _idText);
      await press(t, 'webwork.insertReference');
      await t.enterText(find.byKey(const Key('webwork-pick-locator')),
          'ztmp/no-such-document.webwork');
      await t.runAsync(() async {
        await t.tap(find.byKey(const Key('webwork-pick-open')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await t.pumpAndSettle();

      expect(find.byKey(const Key('webwork-pick-problem')), findsOneWidget);
      expect(app.workspace.documents.keys, [_locator]);
    });

    testWidgets('WONEPRPD13-U16: a reference into another open document '
        'carries the locator the workspace resolves', (t) async {
      final app = await open(t, _idText);
      final other = WebworkDocument.of(rootId: 'r2', sections: [
        WebworkSection(
          id: 'r2',
          headline: 'Appendix',
          type: WebworkSectionType.text,
        ),
      ]);
      app.workspace.openDocument(
          WebworkOpenDocument(locator: 'b.webwork', document: other));
      app.workspace.openSection(locator: _locator, sectionId: _idText);
      await t.pumpAndSettle();
      await press(t, 'webwork.insertReference');
      // The list is built lazily, so the row is scrolled to rather than
      // assumed to be built.
      await t.scrollUntilVisible(
        find.byKey(const Key('webwork-pick-r2')),
        80,
        scrollable: find
            .descendant(
              of: find.descendant(
                of: find.byKey(const Key('webwork-section-picker')),
                matching: find.byType(ListView),
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webwork-pick-r2')));
      await t.pumpAndSettle();

      final ref = section(app, _idText).children.single.ref;
      expect(ref, const WebworkRef(documentLocator: 'b.webwork', sectionId: 'r2'));
      expect(
        app.workspace.documents[_locator]!
            .resolveRef(ref, resolver: app.workspace.resolver),
        same(other.root),
      );
    });
  });
}
