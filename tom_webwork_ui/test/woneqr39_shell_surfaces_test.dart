/// woneqr39 items 1, 2, 5 and 6 — the D4 section frame, the canonical source
/// view, the seven-field status line and the View group's source toggle.
///
/// * A1 — §1.2 / W3: the frame bar shows the section's **effective**
///   categories as chips, the inherited ones drawn apart, and the folder's
///   annotation counts.
/// * A2 — §1.3: the source view is the §3.4 fragment with a read-only `id:`
///   line, applied on commit through the D2 API as one undo entry, refusing an
///   invalid edit with its reason, never offered for a password section, side
///   by side on desktop and a toggle on the phone.
/// * A5 — §2.3 / W4: format mode, key lock, section type and short id,
///   last-save time and a clickable view mode, each with a popover; no counts.
/// * A6 — §2.4 / W5: the View group carries the toggle-source button.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _root = '00000000-0000-4000-8000-0000000000a1';
const _notes = '00000000-0000-4000-8000-0000000000a2';
const _solo = '00000000-0000-4000-8000-0000000000a3';
const _secret = '00000000-0000-4000-8000-0000000000a4';

const _kdbx = '/data/handbook.webwork.kdbx';
const _plain = 'mem:/data/plain.webwork';

WebworkDocument _document() => WebworkDocument.of(
  rootId: _root,
  sections: [
    WebworkSection(
      id: _root,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      categories: ['project-alpha'],
      children: [
        WebworkChild(ref: const WebworkRef(sectionId: _notes)),
        WebworkChild(ref: const WebworkRef(sectionId: _solo)),
        WebworkChild(ref: const WebworkRef(sectionId: _secret)),
      ],
    ),
    WebworkSection(
      id: _notes,
      headline: 'Notes',
      type: WebworkSectionType.text,
      // Modify mode: adds one, keeps what is inherited.
      categories: ['+urgent'],
      content: {'text': 'Body.'},
    ),
    WebworkSection(
      id: _solo,
      headline: 'Solo',
      type: WebworkSectionType.text,
      // Replace mode: cuts the inheritance.
      categories: ['solo'],
      content: {'text': 'Alone.'},
    ),
    WebworkSection(
      id: _secret,
      headline: 'Secret',
      type: WebworkSectionType.password,
    ),
  ],
);

WebworkAppState _state({WebworkAnnotationController? annotations}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [TomMemoryStorage(TomMemoryRemote())],
      codecs: const [WebworkBundleDocumentCodec()],
    ),
    keys: keys,
    annotations: annotations,
  );
}

/// The three surfaces under test — icon bar, the active tab's frame, status
/// line — stacked the way the desktop shell stacks them.
///
/// Not the whole `WebworkShell`: the activity panel beside them is another
/// item's surface, and a fault there must not read as one here.
class _Surfaces extends StatelessWidget {
  const _Surfaces();

  @override
  Widget build(BuildContext context) {
    final tab = WebworkAppState.of(context).workspace.activeTab;
    return Column(
      children: [
        const WebworkIconBar(),
        Expanded(
          child: tab == null
              ? const SizedBox.shrink()
              : WebworkSectionEditor(
                  target: tab.target,
                  viewMode: tab.viewMode,
                  onViewMode: (mode) => WebworkAppState.of(context)
                      .workspace
                      .setViewMode(tab, mode),
                ),
        ),
        const WebworkStatusLine(),
      ],
    );
  }
}

Widget _host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(body: SafeArea(child: _Surfaces())),
  ),
);

/// Opens [locator] and shows [sectionId], at a desktop size by default.
Future<(WebworkAppState, WebworkOpenDocument, WebworkTab)> _open(
  WidgetTester tester, {
  String locator = _kdbx,
  String sectionId = _notes,
  Size size = const Size(1400, 900),
  WebworkAnnotationController? annotations,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final state = _state(annotations: annotations);
  addTearDown(state.dispose);
  final open = WebworkOpenDocument(locator: locator, document: _document());
  await tester.pumpWidget(_host(state));
  state.workspace.openDocument(open);
  final tab = state.workspace.openSection(
    locator: locator,
    sectionId: sectionId,
  );
  await tester.pump();
  return (state, open, tab);
}

String _editorText(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const Key('webwork-source-editor')))
    .controller!
    .text;

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('webwork-source-editor')), text);
  await tester.pump();
}

Future<void> _apply(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-source-apply')));
  await tester.pump();
}

void main() {
  group('WONEQR39-A1 the section frame shows chips and counts', () {
    testWidgets(
      'WONEQR39-A1-1: effective categories as chips, inherited ones apart '
      '[1003]',
      (tester) async {
        final (state, _, _) = await _open(tester);

        expect(
          find.byKey(const Key('webwork-frame-category-own-urgent')),
          findsOneWidget,
          reason: '"+urgent" is set on the section itself',
        );
        expect(
          find.byKey(
            const Key('webwork-frame-category-inherited-project-alpha'),
          ),
          findsOneWidget,
          reason:
              'modify mode keeps the parent\'s category, drawn as '
              'inherited',
        );

        state.workspace.openSection(locator: _kdbx, sectionId: _solo);
        await tester.pump();
        expect(
          find.byKey(const Key('webwork-frame-category-own-solo')),
          findsOneWidget,
        );
        expect(
          find.textContaining('project-alpha'),
          findsNothing,
          reason:
              'replace mode cuts the inheritance, so nothing from above '
              'is effective here',
        );
      },
    );

    test('WONEQR39-A1-2: the resolution behind the chips [1003]', () {
      final doc = _document();
      const tree = WebworkTreeBuilder();
      List<WebworkFrameCategory> chips(String id, List<String> own) {
        doc.updateCategories(id, own);
        return webworkFrameCategories(
          doc,
          doc.sections[id]!,
          tree.pathTo(doc, id),
          documentDefaults: {'inbox'},
        );
      }

      expect(
        chips(_notes, const []),
        [(name: 'project-alpha', inherited: true)],
        reason:
            'an empty list inherits everything — and the root\'s own '
            'list replaced the defaults',
      );
      expect(chips(_notes, const ['-project-alpha', '+x']), [
        (name: 'x', inherited: false),
      ]);
      expect(
        chips(_notes, const ['+project-alpha']),
        [(name: 'project-alpha', inherited: false)],
        reason:
            'a name the section states itself is its own, even when '
            'the parent has it too',
      );
      expect(chips(_root, const []), [
        (name: 'inbox', inherited: true),
      ], reason: 'the root inherits the document defaults');
    });

    testWidgets(
      'WONEQR39-A1-3: the folder\'s annotation counts, only the non-zero '
      'kinds [1003]',
      (tester) async {
        final scope = WebworkAnnotationScope.forDocument(_kdbx);
        final store = WebworkSidecarAnnotationStore(
          scope: scope,
          medium: TomMemoryBundleMedium(),
        );
        final annotations = WebworkAnnotationController(
          settings: WebworkCollaborationSettings(),
          identity: TomIdentity(authorId: 'a', displayName: 'A'),
          createStore: (scope, backend, form) =>
              WebworkAnnotationStoreResult(store),
        );
        await tester.runAsync(() async {
          await store.load();
          for (final id in ['c1', 'c2']) {
            await store.addComment(
              _notes,
              WebworkComment(
                id: id,
                created: DateTime.utc(2026, 10, 3, 9),
                author: 'a',
                body: 'Remark $id',
              ),
            );
          }
          await annotations.retain(_kdbx);
        });
        addTearDown(annotations.dispose);
        await _open(tester, annotations: annotations);
        await tester.pump();

        final comments = find.byKey(const Key('webwork-frame-comments'));
        expect(comments, findsOneWidget);
        expect(
          find.descendant(of: comments, matching: find.text('2')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('webwork-frame-todos')), findsNothing);
        expect(
          find.byKey(const Key('webwork-frame-appointments')),
          findsNothing,
        );
      },
    );
  });

  group('WONEQR39-A2 the canonical source view', () {
    testWidgets(
      'WONEQR39-A2-1: the §3.4 fragment, with the id line fixed above it '
      '[1003]',
      (tester) async {
        final (state, open, tab) = await _open(tester);
        state.workspace.setViewMode(tab, WebworkViewMode.source);
        await tester.pump();

        final section = open.document.sections[_notes]!;
        expect(
          tester.widget<Text>(find.byKey(const Key('webwork-source-id'))).data,
          'id: $_notes',
        );
        final fragment = const WebworkSectionCodec().encode(section);
        expect(
          'id: $_notes\n${_editorText(tester)}',
          fragment,
          reason: 'the editor holds the canonical fragment, less its id line',
        );
        expect(find.byKey(const Key('webwork-source-editor')), findsOneWidget);
      },
    );

    testWidgets(
      'WONEQR39-A2-2: a valid edit is applied on commit as ONE undo entry '
      '[1003]',
      (tester) async {
        final (state, open, tab) = await _open(tester);
        state.workspace.setViewMode(tab, WebworkViewMode.source);
        await tester.pump();
        final before = _editorText(tester);

        await _type(
          tester,
          before
              .replaceFirst('headline: Notes', 'headline: Field notes')
              .replaceFirst('- "+urgent"', '- "+urgent"\n  - "+later"'),
        );
        expect(
          open.document.sections[_notes]!.headline,
          'Notes',
          reason: 'typing alone applies nothing — a commit does',
        );
        await _apply(tester);

        final section = open.document.sections[_notes]!;
        expect(section.headline, 'Field notes');
        expect(section.categories, ['+urgent', '+later']);
        expect(find.byKey(const Key('webwork-source-error')), findsNothing);
        expect(open.document.dirty, isTrue);

        await state.undo(_kdbx);
        await tester.pump();
        expect(section.headline, 'Notes', reason: 'one undo reverses it all');
        expect(section.categories, ['+urgent']);
        expect(
          _editorText(tester),
          before,
          reason: 'the editor follows the model when nothing is pending',
        );
      },
    );

    testWidgets(
      'WONEQR39-A2-3: an invalid edit is refused with the reason and the '
      'model untouched [1003]',
      (tester) async {
        final (state, open, tab) = await _open(tester);
        state.workspace.setViewMode(tab, WebworkViewMode.source);
        await tester.pump();
        final before = _editorText(tester);

        await _type(tester, '$before\nchildren: [unclosed');
        await _apply(tester);
        expect(find.byKey(const Key('webwork-source-error')), findsOneWidget);
        expect(find.textContaining('Not applied'), findsOneWidget);
        expect(open.document.dirty, isFalse);
        expect(
          _editorText(tester),
          contains('[unclosed'),
          reason: 'the rejected text stays for the user to fix',
        );

        await _type(tester, before.replaceFirst('type: text', 'type: todo'));
        await _apply(tester);
        expect(find.textContaining('type cannot be changed'), findsOneWidget);
        expect(open.document.sections[_notes]!.type, WebworkSectionType.text);
      },
    );

    test('WONEQR39-A2-4: identity, type and stamps are never hand-edited '
        '[1003]', () {
      final doc = _document();
      final text = webworkSectionSourceText(doc.sections[_notes]!);
      void refused(String edited, String reason) => expect(
        () => webworkApplySectionSource(doc, _notes, edited),
        throwsA(
          isA<WebworkSourceEditRefused>().having(
            (e) => e.reason,
            'reason',
            contains(reason),
          ),
        ),
      );

      refused('id: $_solo\n$text', 'id is read-only');
      refused(
        text.replaceFirst('type: text', 'type: kanban'),
        'type cannot be changed',
      );
      refused(
        text.replaceFirst(RegExp(r'created: .*'), 'created: 2001-01-01'),
        '"created" is stamped',
      );
      refused(text.replaceFirst('- "+urgent"', '- "a;b"'), 'must not contain');
      refused('- a list', 'not a YAML mapping');
      expect(doc.dirty, isFalse, reason: 'nothing was written');

      // Restating its own id is not an identity edit.
      webworkApplySectionSource(
        doc,
        _notes,
        'id: $_notes\n${text.replaceFirst('Notes', 'N2')}',
      );
      expect(doc.sections[_notes]!.headline, 'N2');
    });

    testWidgets('WONEQR39-A2-5: never offered for a password section [1003]', (
      tester,
    ) async {
      final (state, open, tab) = await _open(tester, sectionId: _secret);
      state.workspace.setViewMode(tab, WebworkViewMode.split);
      await tester.pump();

      expect(find.byType(WebworkSectionSourceView), findsNothing);
      expect(find.byKey(const Key('webwork-view-mode')), findsNothing);
      expect(
        () =>
            webworkApplySectionSource(open.document, _secret, 'type: password'),
        throwsA(isA<WebworkSourceEditRefused>()),
      );
    });

    testWidgets(
      'WONEQR39-A2-6: side by side on desktop; a toggle on the phone [1003]',
      (tester) async {
        final (state, _, tab) = await _open(tester);
        await tester.tap(find.byKey(const Key('webwork-view-mode')).first);
        await tester.pump();
        // The labelled segmented toggle on a wide pane.
        await tester.tap(find.text('Split').first);
        await tester.pump();
        expect(tab.viewMode, WebworkViewMode.split);
        expect(find.byKey(const Key('webwork-split-view')), findsOneWidget);
        expect(find.byType(WebworkSectionSourceView), findsOneWidget);
        expect(find.byType(WebworkSectionBody), findsWidgets);

        // The phone: the split tab shows rendered, and the toggle offers two.
        tester.view.physicalSize = const Size(400, 800);
        await tester.pumpAndSettle();
        expect(find.byType(WebworkSectionSourceView), findsNothing);
        await tester.tap(find.byKey(const Key('webwork-view-mode')).first);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('webwork-view-mode-split')), findsNothing);
        await tester.tap(
          find.byKey(const Key('webwork-view-mode-source')).last,
        );
        await tester.pumpAndSettle();
        expect(tab.viewMode, WebworkViewMode.source);
        expect(find.byType(WebworkSectionSourceView), findsOneWidget);
        state.workspace.setViewMode(tab, WebworkViewMode.rendered);
      },
    );

    testWidgets(
      'WONEQR39-A2-7: an edit in the rendered half shows in the source; a '
      'pending edit is kept [1003]',
      (tester) async {
        final (state, open, tab) = await _open(tester);
        state.workspace.setViewMode(tab, WebworkViewMode.split);
        await tester.pump();

        open.document.updateHeadline(_notes, 'Renamed elsewhere');
        await tester.pump();
        expect(_editorText(tester), contains('headline: Renamed elsewhere'));

        await _type(
          tester,
          _editorText(tester).replaceFirst('Renamed', 'Mine'),
        );
        open.document.updateHeadline(_notes, 'Third');
        await tester.pump();
        expect(
          _editorText(tester),
          contains('headline: Mine elsewhere'),
          reason: 'a pending edit is never overwritten underneath the user',
        );
        await tester.tap(find.byKey(const Key('webwork-source-revert')));
        await tester.pump();
        expect(_editorText(tester), contains('headline: Third'));
      },
    );
  });

  group('WONEQR39-A5 the status line\'s seven fields', () {
    testWidgets(
      'WONEQR39-A5-1: format mode, lock, type and short id, view mode — '
      'and no counts [1003]',
      (tester) async {
        await _open(tester);

        Text text(String key) => tester.widget<Text>(
          find
              .descendant(of: find.byKey(Key(key)), matching: find.byType(Text))
              .first,
        );
        expect(text('webwork-status-document').data, 'handbook (kdbx)');
        expect(find.byKey(const Key('webwork-status-locked')), findsOneWidget);
        expect(
          text('webwork-status-section').data,
          'Notes · text · …--${tomShortId(_notes)}',
        );
        expect(text('webwork-status-view-mode').data, 'rendered');
        expect(find.textContaining('docs ·'), findsNothing);
        expect(find.textContaining('pane(s)'), findsNothing);
      },
    );

    testWidgets('WONEQR39-A5-2: a plaintext document is unlocked [1003]', (
      tester,
    ) async {
      await _open(tester, locator: _plain);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-status-document')),
          matching: find.text('plain (dir)'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('webwork-status-unlocked')), findsOneWidget);
    });

    testWidgets(
      'WONEQR39-A5-3: the last-save time, stamped by the store at the '
      'commit [1003]',
      (tester) async {
        final (state, open, _) = await _open(tester, locator: _plain);
        expect(find.text('not saved yet'), findsOneWidget);

        await tester.runAsync(() => state.lifecycle.save(open));
        final saved = open.savedAt;
        expect(saved, isNotNull, reason: 'the store stamps the handle');
        state.workspace.documentSaved(_plain);
        await tester.pump();
        String two(int n) => n.toString().padLeft(2, '0');
        final clock =
            '${two(saved!.toLocal().hour)}:${two(saved.toLocal().minute)}';
        expect(find.text('saved $clock'), findsOneWidget);
        expect(find.byKey(const Key('webwork-status-clean')), findsOneWidget);

        open.document.updateHeadline(_notes, 'Edited');
        await tester.pump();
        expect(find.text('modified · saved $clock'), findsOneWidget);
        expect(
          find.byKey(const Key('webwork-status-modified')),
          findsOneWidget,
        );
      },
    );

    testWidgets('WONEQR39-A5-4: every field opens its popover [1003]', (
      tester,
    ) async {
      final (state, _, tab) = await _open(tester);

      await tester.tap(find.byKey(const Key('webwork-status-key')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-status-key-popover')),
        findsOneWidget,
      );
      expect(find.textContaining('The default document key'), findsOneWidget);
      await tester.tapAt(const Offset(700, 300));
      await tester.pumpAndSettle();

      state.keys.provider.registerKeyFor(
        _kdbx,
        const TomKeyMaterial(passphrase: 'per-file'),
      );
      // A key registers without a notification of its own; the popover is
      // built from the line's next paint, which any shell change brings.
      state.workspace.setViewMode(tab, WebworkViewMode.rendered);
      await tester.pump();
      await tester.tap(find.byKey(const Key('webwork-status-key')));
      await tester.pumpAndSettle();
      expect(find.textContaining('A per-file key'), findsOneWidget);
      await tester.tapAt(const Offset(700, 300));
      await tester.pumpAndSettle();

      for (final (field, says) in [
        ('webwork-status-document', _kdbx),
        ('webwork-status-section', _notes),
        ('webwork-status-dirty', 'Not saved since it was opened'),
      ]) {
        await tester.tap(find.byKey(Key(field)));
        await tester.pumpAndSettle();
        expect(find.byKey(Key('$field-popover')), findsOneWidget);
        expect(find.textContaining(says), findsWidgets);
        await tester.tapAt(const Offset(700, 300));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('WONEQR39-A5-5: the view-mode field switches the mode [1003]', (
      tester,
    ) async {
      final (_, _, tab) = await _open(tester);

      await tester.tap(find.byKey(const Key('webwork-status-view-mode')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('webwork-status-view-mode-source')),
      );
      await tester.pumpAndSettle();

      expect(tab.viewMode, WebworkViewMode.source);
      expect(find.byType(WebworkSectionSourceView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-status-view-mode')),
          matching: find.text('source'),
        ),
        findsOneWidget,
      );
    });
  });

  group('WONEQR39-A6 the View group carries the source toggle', () {
    testWidgets(
      'WONEQR39-A6-1: on it opens the source beside the rendered view, off '
      'it closes it [1003]',
      (tester) async {
        final (state, _, tab) = await _open(tester);
        final toggle = find.byKey(const Key('webwork-action-toggle-source'));
        expect(toggle, findsOneWidget);
        expect(
          find.byKey(const Key('webwork-action-split-right')),
          findsOneWidget,
          reason: 'the View group\'s other member',
        );

        await tester.tap(toggle);
        await tester.pump();
        expect(tab.viewMode, WebworkViewMode.split);
        expect(find.byKey(const Key('webwork-split-view')), findsOneWidget);

        await tester.tap(toggle);
        await tester.pump();
        expect(tab.viewMode, WebworkViewMode.rendered);
        expect(find.byType(WebworkSectionSourceView), findsNothing);

        state.workspace.openSection(locator: _kdbx, sectionId: _secret);
        await tester.pump();
        expect(
          tester.widget<IconButton>(toggle).onPressed,
          isNull,
          reason: 'a password section has no source view',
        );
      },
    );
  });
}
