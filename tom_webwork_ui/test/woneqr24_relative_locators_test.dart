/// woneqr24 (item 2) — the shell resolves a relative locator from the
/// document that holds it, and the picker writes one.
///
/// D1 §4.1 / D5 §3.2 record a cross-document reference relative to its
/// holder (`../handbook.webwork#<uuid>`). The workspace keys its open
/// documents by the absolute locator each was opened under, so a reference
/// read as written found nothing — and the picker papered over it by writing
/// the workspace's absolute locator, which stops resolving the moment the
/// pair is opened from anywhere else.
///
/// Every check runs under two working locations; the decoys catch a locator
/// taken literally and a nested reference read from the wrong document.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idMain = 'a2400000-0000-4000-8000-0000000000a1';
const idChapter = 'a2400000-0000-4000-8000-0000000000a2';
const idHbRoot = 'a2400000-0000-4000-8000-0000000000b1';
const idHb = 'a2400000-0000-4000-8000-0000000000b2';
const idHbInner = 'a2400000-0000-4000-8000-0000000000b3';
const idApp = 'a2400000-0000-4000-8000-0000000000c1';

WebworkSection text(String id, String headline,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      children: children,
      content: {'format': webworkDocFormat, 'blocks': const []},
    );

WebworkChild embed(String? locator, String id) => WebworkChild(
      ref: WebworkRef(documentLocator: locator, sectionId: id),
      embedded: true,
    );

WebworkDocument document(String rootId, List<WebworkSection> sections) {
  final d = WebworkDocument(rootId: rootId);
  for (final s in sections) {
    d.adoptSection(s);
  }
  return d;
}

/// `docs/main.webwork`: a chapter embedding the handbook part, and an orphan
/// with the handbook's inner id for a nested `#<uuid>` read from the wrong
/// document to land on.
WebworkDocument mainDocument() => document(idMain, [
      WebworkSection(
        id: idMain,
        headline: 'Main',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef.section(idChapter))],
      ),
      text(idChapter, 'Chapter',
          children: [embed('../handbook.webwork', idHb)]),
      text(idHbInner, 'WRONG main inner'),
    ]);

WebworkDocument handbook(String place) => document(idHbRoot, [
      WebworkSection(
        id: idHbRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef.section(idHb))],
      ),
      text(idHb, 'Handbook part $place', children: [
        embed('appendix/app.webwork', idApp),
        embed(null, idHbInner),
      ]),
      text(idHbInner, 'Inner $place'),
    ]);

WebworkDocument appendix(String place) =>
    document(idApp, [text(idApp, 'Appendix $place')]);

/// A text body that draws its embedded children — enough of a body to make
/// the recursion through the frame observable.
WebworkContentViewRegistry registry() => WebworkContentViewRegistry()
  ..register(
    WebworkSectionType.text,
    (context, data) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final child in data.section.children)
          if (child.embedded)
            WebworkEmbedView(
              refString: child.ref.encode(),
              scope: data.scope,
              depth: data.depth + 1,
              ancestors: data.ancestors,
            ),
      ],
    ),
  );

WebworkAppState shell({WebworkContentViewRegistry? views}) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
    ),
    keys: keys,
    registry: views,
  );
  addTearDown(state.dispose);
  return state;
}

void main() {
  for (final (root, place) in [('/a/x', 'at-a'), ('/b/y', 'at-b')]) {
    testWidgets(
        'WONEQR24-L9: the frame renders a relatively referenced section, and '
        'its own references from its own document ($root) [1002]',
        (tester) async {
      final state = shell(views: registry());
      final main = mainDocument();
      state.workspace
        ..openDocument(WebworkOpenDocument(
            locator: '$root/handbook.webwork', document: handbook(place)))
        ..openDocument(WebworkOpenDocument(
            locator: '$root/appendix/app.webwork', document: appendix(place)))
        // The locator taken as written.
        ..openDocument(WebworkOpenDocument(
            locator: '../handbook.webwork', document: handbook('WRONG')))
        // The nested locator joined to main's folder, not the handbook's.
        ..openDocument(WebworkOpenDocument(
            locator: '$root/docs/appendix/app.webwork',
            document: appendix('WRONG')))
        ..openDocument(WebworkOpenDocument(
            locator: '$root/docs/main.webwork', document: main));

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WebworkSectionView(
              section: main.sections[idChapter]!,
              depth: 1,
              scope: state.renderScopeFor(main),
            ),
          ),
        ),
      ));

      expect(find.text('Handbook part $place'), findsOneWidget);
      expect(find.text('Appendix $place'), findsOneWidget);
      expect(find.text('Inner $place'), findsOneWidget);
      expect(find.textContaining('WRONG'), findsNothing);
      expect(find.textContaining('unresolved'), findsNothing);
    });

    testWidgets(
        'WONEQR24-L10: the picker records the target relative to the holding '
        'document ($root) [1002]', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = shell();
      final main = mainDocument();
      final book = handbook(place);
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: const Scaffold(body: SafeArea(child: WebworkShell())),
        ),
      ));
      state.workspace
        ..openDocument(WebworkOpenDocument(
            locator: '$root/handbook.webwork', document: book))
        ..openDocument(WebworkOpenDocument(
            locator: '$root/docs/main.webwork', document: main))
        ..openSection(
            locator: '$root/docs/main.webwork', sectionId: idChapter);
      await tester.pumpAndSettle();

      final action = find.byKey(const Key('webwork-action-insert-reference'));
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      final pick = find.byKey(const Key('webwork-pick-$idHbRoot'));
      await tester.ensureVisible(pick);
      await tester.pumpAndSettle();
      await tester.tap(pick);
      await tester.pumpAndSettle();

      final ref = main.sections[idChapter]!.children.last.ref;
      expect(
          ref,
          const WebworkRef(
              documentLocator: '../handbook.webwork', sectionId: idHbRoot));
      expect(main.resolveRef(ref, resolver: state.workspace.resolver),
          same(book.sections[idHbRoot]));
    });
  }
}
