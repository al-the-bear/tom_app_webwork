/// woneqr44 — the D6 residuals that live in the shell's frame and registry.
///
/// - D6 §1 (item 1): an opaque section — a type this build does not know — is
///   drawn as the "unsupported type" placeholder wherever it is drawn, and its
///   source is shown, never edited.
/// - D5 §3.3 / D6 §3.1 (item 6): an unresolved embed is a marker with the raw
///   reference and a retry, and says whether the document is **not loaded** or
///   the section is **not there**; a malformed `ref` is a marker, not an
///   exception during build.
/// - D6 §5 (item 9): an embed renders under the host path's effective
///   categories, not under its own document's path.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '44550000-0000-4000-8000-000000000001';
const idHost = '44550000-0000-4000-8000-000000000002';
const idPart = '44550000-0000-4000-8000-000000000003';
const idArchive = '44550000-0000-4000-8000-000000000004';
const idMissing = '44550000-0000-4000-8000-000000000005';
const idElsewhere = '44550000-0000-4000-8000-000000000006';
const idDiagram = '44550000-0000-4000-8000-000000000007';

const diagramFragment = 'id: $idDiagram\n'
    'type: diagram\n'
    'headline: Flow chart\n'
    'created: 2026-09-01T10:00:00.000Z\n'
    'modified: 2026-09-01T10:00:00.000Z\n'
    'content: {nodes: []}\n';

WebworkSection section(
  String id,
  WebworkSectionType type, {
  String headline = '',
  List<String> categories = const [],
  List<WebworkChild> children = const [],
}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: type,
      categories: categories,
      children: children,
    );

/// A body that draws its headline's name and nothing else. Its embedded child
/// slots are drawn by `WebworkSectionBody` after it — the frame's own rule
/// (D5 §1.1) — which forwards the path and the categories as a text body's
/// embed block does.
Widget embeddingBody(BuildContext context, WebworkContentViewContext data) =>
    Text('body of ${data.section.headline}');

WebworkRenderScope scopeOver(
  WebworkDocument doc, {
  WebworkDocumentResolver documents = const WebworkNoExternalDocuments(),
  Set<String> categoryDefaults = const {},
}) =>
    WebworkRenderScope.over(
      doc,
      registry: WebworkContentViewRegistry()
        ..register(WebworkSectionType.text, embeddingBody)
        ..register(WebworkSectionType.container, embeddingBody),
      documents: documents,
      categoryDefaults: categoryDefaults,
    );

Widget host(Widget child) =>
    MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

void main() {
  group('WONEQR44-1: an opaque section is a placeholder (D6 §1)', () {
    WebworkDocument withDiagram() {
      final doc = WebworkDocument(rootId: idRoot)
        ..attachSection(section(idRoot, WebworkSectionType.container,
            headline: 'Root',
            children: [
              WebworkChild(ref: WebworkRef.section(idDiagram), embedded: true),
            ]))
        ..attachSection(const WebworkSectionCodec().decode(diagramFragment));
      return doc;
    }

    testWidgets('WONEQR44-1g: the registry draws the placeholder, embedded '
        'and in a tab, whatever is registered [1004]', (tester) async {
      final doc = withDiagram();
      final scope = scopeOver(doc);
      // A composition root's fallback does not replace it: an opaque section
      // is never handed to an editor.
      scope.registry.fallback = (context, data) => const Text('FALLBACK');

      await tester.pumpWidget(host(WebworkSectionView(
        section: doc.sections[idRoot]!,
        depth: 1,
        scope: scope,
      )));
      expect(find.byKey(const Key('webwork-unsupported-type')), findsOneWidget);
      expect(find.text('[unsupported section type "diagram"]'), findsOneWidget);
      expect(find.text('Flow chart'), findsOneWidget,
          reason: 'its headline is a §3.1 field and is shown');
      expect(find.text('FALLBACK'), findsNothing);

      await tester.pumpWidget(host(WebworkSectionBody(
        data: WebworkContentViewContext(
          scope: scope,
          section: doc.sections[idDiagram]!,
        ),
      )));
      expect(find.byKey(const Key('webwork-unsupported-type')), findsOneWidget);
    });

    testWidgets('WONEQR44-1h: its source is shown read-only, and an edit is '
        'refused [1004]', (tester) async {
      final doc = withDiagram();
      final opaque = doc.sections[idDiagram]!;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WebworkSectionSourceView(document: doc, section: opaque),
        ),
      ));
      final field = tester.widget<TextField>(
          find.byKey(const Key('webwork-source-editor')));
      expect(field.readOnly, isTrue);
      expect(field.controller!.text, contains('type: diagram'));
      expect(
        () => webworkApplySectionSource(
            doc, idDiagram, 'type: diagram\nheadline: Renamed\n'),
        throwsA(isA<WebworkSourceEditRefused>().having(
            (e) => e.reason, 'reason', contains('does not know'))),
      );
      expect(opaque.opaqueFragment, diagramFragment);
    });
  });

  group('WONEQR44-6: the unresolved embed placeholder (D5 §3.3)', () {
    testWidgets('WONEQR44-6b: "not loaded" and "not there" are told apart, '
        'each with the raw reference and a retry [1004]', (tester) async {
      final open = <String, WebworkDocument>{};
      final doc = WebworkDocument(rootId: idHost)
        ..attachSection(section(idHost, WebworkSectionType.text,
            headline: 'Host'));
      final scope = scopeOver(doc, documents: WebworkOpenDocuments(open));

      await tester.pumpWidget(host(Column(children: [
        WebworkEmbedView(refString: '#$idMissing', scope: scope, depth: 1),
        WebworkEmbedView(
            refString: 'other.webwork#$idElsewhere', scope: scope, depth: 1),
      ])));

      final notThere =
          find.byKey(const Key('webwork-embed-unresolved-missingSection'));
      final notLoaded =
          find.byKey(const Key('webwork-embed-unresolved-notLoaded'));
      expect(notThere, findsOneWidget);
      expect(notLoaded, findsOneWidget);
      expect(find.textContaining('not there'), findsOneWidget);
      expect(find.textContaining('#$idMissing'), findsOneWidget,
          reason: 'the marker carries the raw reference');
      expect(find.textContaining('not loaded'), findsOneWidget);
      expect(find.textContaining('other.webwork#$idElsewhere'), findsOneWidget);
      expect(find.byKey(const Key('webwork-embed-retry')), findsNWidgets(2));

      // Both arrive — a merge brings the section, the document is opened —
      // and a retry draws each.
      doc.attachSection(section(idMissing, WebworkSectionType.text,
          headline: 'Arrived here'));
      open['other.webwork'] = WebworkDocument(rootId: idElsewhere)
        ..attachSection(section(idElsewhere, WebworkSectionType.text,
            headline: 'Arrived there'));
      await tester.tap(find.byKey(const Key('webwork-embed-retry')).first);
      await tester.pump();
      expect(find.text('Arrived here'), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-embed-retry')));
      await tester.pump();
      expect(find.text('Arrived there'), findsOneWidget);
      expect(find.byKey(const Key('webwork-embed-retry')), findsNothing);
    });

    testWidgets('WONEQR44-6e: a malformed reference is a marker, not an '
        'exception during build [1004]', (tester) async {
      final doc = WebworkDocument(rootId: idHost)
        ..attachSection(section(idHost, WebworkSectionType.text));
      final scope = scopeOver(doc);
      await tester.pumpWidget(host(Column(children: [
        WebworkEmbedView(refString: 'no fragment', scope: scope, depth: 1),
        WebworkEmbedView(refString: '', scope: scope, depth: 1),
        WebworkEmbedView(refString: 'x.webwork#', scope: scope, depth: 1),
      ])));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('webwork-embed-invalid')), findsNWidgets(3));
      expect(find.textContaining('invalid reference: no fragment'),
          findsOneWidget);
      expect(find.text('[webwork-embed without a reference]'), findsOneWidget);
    });
  });

  group('WONEQR44-9: an embed renders under the host path\'s categories '
      '(D6 §5)', () {
    /// `Root [team]` → `Host [+draft]` embeds `Part [+review]`, and the
    /// document also holds `Part` under `Archive [archived]` (replace mode),
    /// which is its first path in the document's own tree.
    WebworkDocument doc() => WebworkDocument(rootId: idRoot)
      ..attachSection(section(idRoot, WebworkSectionType.container,
          headline: 'Root',
          categories: ['team'],
          children: [
            WebworkChild(ref: WebworkRef.section(idArchive)),
            WebworkChild(ref: WebworkRef.section(idHost), embedded: true),
          ]))
      ..attachSection(section(idArchive, WebworkSectionType.container,
          headline: 'Archive',
          categories: ['archived'],
          children: [WebworkChild(ref: WebworkRef.section(idPart))]))
      ..attachSection(section(idHost, WebworkSectionType.text,
          headline: 'Host',
          categories: ['+draft'],
          children: [
            WebworkChild(ref: WebworkRef.section(idPart), embedded: true),
          ]))
      ..attachSection(section(idPart, WebworkSectionType.text,
          headline: 'Part', categories: ['+review']));

    Finder chip(String section, String name) =>
        find.byKey(Key('webwork-embed-category-$section-$name'));

    testWidgets('WONEQR44-9b: the host path, its own list on top, and not its '
        'own document path [1004]', (tester) async {
      final d = doc();
      // Its own document's primary path says something else entirely.
      expect(
        const WebworkCategoryResolver()
            .effectiveByPrimaryPath(d)[idPart],
        {'archived', 'review'},
      );

      // The host drawn as a tab would hand it: depth 0, its effective set.
      await tester.pumpWidget(host(WebworkSectionBody(
        data: WebworkContentViewContext(
          scope: scopeOver(d),
          section: d.sections[idHost]!,
          ancestors: {idHost},
          categories: {'team', 'draft'},
        ),
      )));
      expect(chip(idPart, 'team'), findsOneWidget);
      expect(chip(idPart, 'draft'), findsOneWidget);
      expect(chip(idPart, 'review'), findsOneWidget);
      expect(chip(idPart, 'archived'), findsNothing);
    });

    testWidgets('WONEQR44-9c: a frame at the root context composes from the '
        'scope\'s defaults, and nests [1004]', (tester) async {
      final d = doc();
      await tester.pumpWidget(host(WebworkSectionView(
        section: d.sections[idRoot]!,
        depth: 1,
        scope: scopeOver(d, categoryDefaults: {'workspace'}),
      )));
      // Root replaces the defaults with [team]; Host adds draft; Part adds
      // review — through two embeds, each resolving against the one above.
      expect(chip(idRoot, 'team'), findsOneWidget);
      expect(chip(idRoot, 'workspace'), findsNothing);
      expect(chip(idHost, 'draft'), findsOneWidget);
      expect(chip(idPart, 'team'), findsOneWidget);
      expect(chip(idPart, 'review'), findsOneWidget);
    });
  });
}
