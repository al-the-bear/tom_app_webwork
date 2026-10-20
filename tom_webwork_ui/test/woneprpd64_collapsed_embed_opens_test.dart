/// woneprpd64 — a collapsed embed opens its section; a cycle offers nothing.
///
/// D5 §6: past a depth of eight an embed is a collapsed marker, "opening the
/// section as its own tab". A cycle is a non-expanding marker. The frame
/// reaches the shell through a callback on its scope, so it still renders
/// with no shell above it.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'd6400000-0000-4000-8000-000000000001';
const idDeep = 'd6400000-0000-4000-8000-000000000002';
const idOther = 'd6400000-0000-4000-8000-000000000003';
const hostLocator = '/docs/host.webwork';
const otherLocator = '/docs/other.webwork';

WebworkSection container(String id, String headline) => WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.container,
    );

WebworkDocument document(String rootId, List<WebworkSection> sections) {
  final doc = WebworkDocument(rootId: rootId);
  for (final section in sections) {
    doc.attachSection(section);
  }
  return doc;
}

WebworkAppState shell() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
  addTearDown(state.dispose);
  return state;
}

Widget host(Widget child) =>
    MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

Finder collapsed() => find.byKey(const Key('webwork-embed-collapsed'));
Finder cycle() => find.byKey(const Key('webwork-embed-cycle'));
Finder opener() => find.byKey(const Key('webwork-embed-open'));

void main() {
  testWidgets(
      'WONEPRPD64-1: a depth-limited embed offers to open its section, and '
      'taking it opens the section as a tab in the active pane [0930]',
      (tester) async {
    final state = shell();
    final deep = container(idDeep, 'Appendix');
    final doc = document(idRoot, [container(idRoot, 'Root'), deep]);
    state.workspace
        .openDocument(WebworkOpenDocument(locator: hostLocator, document: doc));
    expect(state.workspace.activeTab!.sectionId, idRoot);

    await tester.pumpWidget(host(WebworkSectionView(
      section: deep,
      depth: WebworkSectionView.maxEmbedDepth + 1,
      scope: state.renderScopeFor(doc),
    )));

    expect(collapsed(), findsOneWidget);
    expect(find.text('embed too deep: Appendix'), findsOneWidget);
    expect(opener(), findsOneWidget);
    expect(find.byTooltip('Open "Appendix" in a tab'), findsOneWidget);

    await tester.tap(opener());
    await tester.pump();

    final tab = state.workspace.activeTab!;
    expect(tab.documentLocator, hostLocator);
    expect(tab.sectionId, idDeep);
    expect(state.workspace.panes, hasLength(1),
        reason: 'a tab in the active pane, not a new pane');
  });

  testWidgets(
      'WONEPRPD64-2: a collapsed embed reached through another document '
      'opens in the document that holds it [0930]', (tester) async {
    final state = shell();
    final foreign = container(idOther, 'Glossary');
    final hostDoc = document(idRoot, [container(idRoot, 'Root')]);
    final otherDoc = document(idOther, [foreign]);
    state.workspace.openDocument(
        WebworkOpenDocument(locator: otherLocator, document: otherDoc));
    state.workspace.openDocument(
        WebworkOpenDocument(locator: hostLocator, document: hostDoc));

    await tester.pumpWidget(host(WebworkSectionView(
      section: foreign,
      depth: 9,
      scope: state.renderScopeFor(hostDoc),
    )));
    await tester.tap(opener());
    await tester.pump();

    expect(state.workspace.activeTab!.documentLocator, otherLocator,
        reason: 'the rendering is rooted in the host; the section is not');
    expect(state.workspace.activeTab!.sectionId, idOther);
  });

  testWidgets(
      'WONEPRPD64-3: the cycle marker offers nothing, with a shell above it '
      'or without [0930]', (tester) async {
    final state = shell();
    final section = container(idDeep, 'Loop');
    final doc = document(idRoot, [container(idRoot, 'Root'), section]);
    state.workspace
        .openDocument(WebworkOpenDocument(locator: hostLocator, document: doc));

    await tester.pumpWidget(host(WebworkSectionView(
      section: section,
      depth: 3,
      ancestors: const {idDeep},
      scope: state.renderScopeFor(doc),
    )));

    expect(cycle(), findsOneWidget);
    expect(find.text('cycle: Loop'), findsOneWidget);
    expect(opener(), findsNothing);
    expect(find.byIcon(Icons.open_in_new), findsNothing);
    expect(find.byType(InkWell), findsNothing);
  });

  testWidgets(
      'WONEPRPD64-4: a cycle past the depth limit is still a cycle [0930]',
      (tester) async {
    final state = shell();
    final section = container(idDeep, 'Loop');
    final doc = document(idRoot, [container(idRoot, 'Root'), section]);

    await tester.pumpWidget(host(WebworkSectionView(
      section: section,
      depth: 12,
      ancestors: const {idDeep},
      scope: state.renderScopeFor(doc),
    )));

    expect(cycle(), findsOneWidget);
    expect(collapsed(), findsNothing);
    expect(opener(), findsNothing);
  });

  testWidgets(
      'WONEPRPD64-5: with no shell above it the frame renders, and the '
      'collapsed marker names its section and offers nothing [0930]',
      (tester) async {
    final deep = container(idDeep, 'Appendix');
    final doc = document(idRoot, [container(idRoot, 'Root'), deep]);

    await tester.pumpWidget(host(WebworkSectionView(
      section: deep,
      depth: 9,
      scope: WebworkRenderScope(
        document: doc,
        registry: WebworkContentViewRegistry(),
        resolver: doc.resolveRef,
      ),
    )));

    expect(tester.takeException(), isNull);
    expect(find.text('embed too deep: Appendix'), findsOneWidget);
    expect(opener(), findsNothing);
  });

  testWidgets(
      'WONEPRPD64-6: a section no open document holds opens nothing [0930]',
      (tester) async {
    final state = shell();
    final doc = document(idRoot, [container(idRoot, 'Root')]);
    state.workspace
        .openDocument(WebworkOpenDocument(locator: hostLocator, document: doc));
    final stray = container(idDeep, 'Closed since');

    await tester.pumpWidget(host(WebworkSectionView(
      section: stray,
      depth: 9,
      scope: state.renderScopeFor(doc),
    )));
    await tester.tap(opener());
    await tester.pump();

    expect(state.workspace.activeTab!.sectionId, idRoot);
  });

  testWidgets(
      'WONEPRPD64-7: at the limit itself the section is drawn, not collapsed '
      '[0930]', (tester) async {
    final deep = container(idDeep, 'Appendix');
    final doc = document(idRoot, [container(idRoot, 'Root'), deep]);

    await tester.pumpWidget(host(WebworkSectionView(
      section: deep,
      depth: WebworkSectionView.maxEmbedDepth,
      scope: WebworkRenderScope(
        document: doc,
        registry: WebworkContentViewRegistry(),
        resolver: doc.resolveRef,
      ),
    )));

    expect(collapsed(), findsNothing);
    expect(find.byType(WebworkHeadline), findsOneWidget);
  });
}
