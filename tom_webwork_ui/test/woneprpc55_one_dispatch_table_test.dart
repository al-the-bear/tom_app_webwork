/// woneprpc55 — one type-dispatch table in the shell.
///
/// `woneprpb16` moved `WebworkSectionView` next to `WebworkContentViewRegistry`
/// and exposed what the move had been hiding: the two files did the same job
/// twice. The registry dispatched on `WebworkSection.type` to a registered
/// editor; the §3.7 renderer dispatched on the same enum to a `switch` of its
/// own that knew `text` and `todo` and answered `[<type> section <uuid>]` for
/// the other seven. Two tables meant two places a content type had to be
/// registered, and **one of them failed soft** — an embedded spreadsheet
/// looked like a deliberate placeholder rather than a missing registration.
///
/// The registry's own doc comment already argued the general case: rather than
/// grow a second, read-only renderer per content type — which drifts from the
/// real one and is wrong exactly where it matters — the one registered builder
/// takes a flag. This suite pins the same position about *depth*.
///
/// What is asserted, and why each case is not redundant:
///
///  * the frame delegates, so an unregistered type reaches the **one**
///    failure (C55-01/02) rather than a second, softer one;
///  * `depth` reaches the registered body (C55-03) — without it the frame
///    could rebase its own headline and still hand the body a scope it cannot
///    see, which is how §3.7 rebasing silently stops one level down;
///  * a tab and a merge pane render at depth 0 (C55-05/06), which is what the
///    todo means by "the merge view is unchanged";
///  * the recursion carries the registry (C55-04), because that is the whole
///    reason `WebworkRenderScope` exists rather than three parameters.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idHost = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idChild = '7f3c9e21-2222-4a5b-8c6d-000000000002';

WebworkSection section(
  String id,
  WebworkSectionType type, {
  String headline = '',
  Map<String, dynamic> content = const {},
}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: type,
      created: DateTime.utc(2026),
      modified: DateTime.utc(2026),
      content: content,
    );

/// A document holding [sections], so the resolver has something to resolve.
WebworkDocument documentOf(List<WebworkSection> sections) {
  final doc = WebworkDocument(rootId: sections.first.id);
  for (final s in sections) {
    doc.adoptSection(s);
  }
  return doc;
}

WebworkRenderScope scopeOf(
  WebworkDocument doc, {
  void Function(WebworkContentViewRegistry registry)? register,
}) {
  final registry = WebworkContentViewRegistry();
  register?.call(registry);
  return WebworkRenderScope(
    document: doc,
    registry: registry,
    resolver: (ref) => doc.resolveRef(ref),
  );
}

Widget host(Widget child) =>
    MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

void main() {
  group('WONEPRPC55 the §3.7 frame delegates to the one table', () {
    testWidgets(
        'C55-01: an unregistered type reaches the registry fallback, not a '
        'second placeholder [0921]', (tester) async {
      final host_ = section(idHost, WebworkSectionType.spreadsheet,
          headline: 'Budget');
      final doc = documentOf([host_]);

      await tester.pumpWidget(host(WebworkSectionView(
        section: host_,
        depth: 1,
        scope: scopeOf(doc),
      )));

      expect(find.byType(WebworkFallbackSectionBody), findsOneWidget,
          reason: 'one failure, in one place — the registry says which type '
              'has no editor, which the old `[spreadsheet section <uuid>]` '
              'read as a deliberate placeholder instead');
      expect(find.textContaining('No editor registered'), findsOneWidget);
      expect(find.textContaining('[spreadsheet section'), findsNothing);
    });

    testWidgets('C55-02: a registered type is drawn by its builder [0921]',
        (tester) async {
      final host_ = section(idHost, WebworkSectionType.spreadsheet,
          headline: 'Budget');
      final doc = documentOf([host_]);

      await tester.pumpWidget(host(WebworkSectionView(
        section: host_,
        depth: 1,
        scope: scopeOf(doc,
            register: (r) => r.register(WebworkSectionType.spreadsheet,
                (context, data) => const Text('the grid'))),
      )));

      expect(find.text('the grid'), findsOneWidget);
      expect(find.byType(WebworkFallbackSectionBody), findsNothing);
      expect(find.text('Budget'), findsOneWidget,
          reason: 'the frame still owns the headline; only the body moved');
    });

    testWidgets('C55-03: the frame hands its depth to the body [0921]',
        (tester) async {
      final host_ = section(idHost, WebworkSectionType.text, headline: 'H');
      final doc = documentOf([host_]);
      final seen = <int>[];

      await tester.pumpWidget(host(WebworkSectionView(
        section: host_,
        depth: 3,
        scope: scopeOf(doc,
            register: (r) => r.register(WebworkSectionType.text,
                (context, data) {
              seen.add(data.depth);
              return const SizedBox.shrink();
            })),
      )));

      expect(seen, [3],
          reason: 'a body that cannot see the depth cannot rebase its own '
              'headings, and §3.7 would stop one level below the frame');
      final headline = tester.widget<WebworkHeadline>(
          find.byType(WebworkHeadline));
      expect(headline.level, 3);
    });

    testWidgets(
        'C55-04: the recursion carries the registry, so a nested embed of a '
        'third type is dispatched too [0921]', (tester) async {
      final child = section(idChild, WebworkSectionType.calendar,
          headline: 'Sprint');
      final host_ = section(idHost, WebworkSectionType.text, headline: 'Host');
      final doc = documentOf([host_, child]);

      await tester.pumpWidget(host(WebworkSectionView(
        section: host_,
        depth: 1,
        scope: scopeOf(doc, register: (r) {
          r.register(
            WebworkSectionType.text,
            // A body that draws an embed the way the D6 blocks body does.
            (context, data) => WebworkEmbedView(
              refString: '#$idChild',
              scope: data.scope,
              depth: data.depth + 1,
            ),
          );
          r.register(WebworkSectionType.calendar,
              (context, data) => Text('calendar @${data.depth}'));
        }),
      )));

      expect(find.text('calendar @2'), findsOneWidget,
          reason: 'the embedded section is one level below its host, and the '
              'registry reached it through the scope rather than through a '
              'parameter the host had to remember to pass');
      expect(find.text('Sprint'), findsOneWidget);
    });

    testWidgets('C55-05: an unresolvable ref says so [0921]', (tester) async {
      final doc = documentOf([section(idHost, WebworkSectionType.text)]);
      await tester.pumpWidget(host(WebworkEmbedView(
        refString: '#00000000-0000-4000-8000-000000000000',
        scope: scopeOf(doc),
        depth: 2,
      )));
      expect(find.textContaining('unresolved reference'), findsOneWidget);
    });
  });

  group('WONEPRPC55 depth 0 is "as itself"', () {
    test('C55-06: a context defaults to depth 0 [0921]', () {
      final host_ = section(idHost, WebworkSectionType.text);
      final doc = documentOf([host_]);
      final data = WebworkContentViewContext(
        scope: scopeOf(doc),
        section: host_,
        mode: WebworkViewMode.rendered,
        onChanged: () {},
      );
      expect(data.depth, 0,
          reason: 'a tab and a merge pane draw a section as itself; only an '
              'embed is in somebody else\'s scope');
      expect(data.document, same(doc),
          reason: 'still reachable, now off the scope — every builder that '
              'read `data.document` keeps working');
    });

    test(
        'C55-07: `embed` steps one level down and is read-only and '
        'annotation-free [0921]', () {
      final host_ = section(idHost, WebworkSectionType.text);
      final child = section(idChild, WebworkSectionType.todo);
      final doc = documentOf([host_, child]);
      final data = WebworkContentViewContext(
        scope: scopeOf(doc),
        section: host_,
        mode: WebworkViewMode.source,
        onChanged: () {},
        annotations: null,
        author: 'someone',
      );

      final nested = data.embed(child);

      expect(nested.depth, 1);
      expect(nested.section, same(child));
      expect(nested.readOnly, isTrue,
          reason: 'an embed is a view of a section that lives elsewhere; '
              'editing it here would write through a host that does not own '
              'it');
      expect(nested.annotations, isNull);
      expect(nested.mode, WebworkViewMode.rendered,
          reason: 'a source dump of the host says nothing about how an '
              'embedded section of another type should be drawn');
      expect(data.embed(child, depth: 4).depth, 4);
    });
  });

  group('WONEPRPC55 exactly one table exists', () {
    test(
        'C55-08: no type dispatch in the shell has a fallback arm [0921]',
        () {
      // The rule is **totality**, not "only one switch exists", and the first
      // aim at this case is why. A walk for any `switch` on a section type
      // found `_iconFor` in the explorer panel — which is a second table, and
      // a perfectly good one: it is exhaustive, with no `default` and no `_`,
      // so a tenth section type breaks the build rather than quietly drawing
      // a question mark.
      //
      // What the deleted renderer had was the other kind. Its
      // `_ => Text('[\${type.name} section \${id}]')` meant a content type
      // nobody had taught it about rendered as something that *looked
      // deliberate*, which is how an unregistered spreadsheet came to be
      // indistinguishable from a placeholder somebody had chosen. That arm is
      // the defect; the switch was only where it lived.
      final offenders = <String>[];
      var dispatches = 0;
      final dispatch = RegExp(
          r'switch\s*\(\s*[\w.]*\btype\b\s*\)\s*\{(.*?)\n(\s*)\}',
          dotAll: true);
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        final source = file.readAsStringSync();
        if (!source.contains('WebworkSectionType')) continue;
        for (final match in dispatch.allMatches(source)) {
          dispatches++;
          final body = match.group(1)!;
          if (!body.contains('WebworkSectionType')) continue;
          if (RegExp(r'^\s*(default:|_\s*=>)', multiLine: true)
              .hasMatch(body)) {
            offenders.add(file.path);
          }
        }
      }

      expect(dispatches, greaterThanOrEqualTo(1),
          reason: 'anti-vacuity: a regex that matched no dispatch at all '
              'would pass this whatever the shell did');
      expect(offenders, isEmpty,
          reason: 'a fallback arm on a section-type dispatch is how a missing '
              'registration becomes invisible — the registry has exactly one '
              'fallback, and it says which type has no editor');
    });

    test(
        'C55-09: the registry fallback names the type, so the one soft answer '
        'left is an informative one [0921]', () {
      // The counterpart to C55-08. Totality everywhere else is only worth
      // having if the single deliberate fallback reports what it caught.
      final source =
          File('lib/src/content/content_view_registry.dart').readAsStringSync();
      expect(source, contains('No editor registered'));
      expect(source.contains('section.type.name'), isTrue,
          reason: 'naming the type is the difference between a diagnostic and '
              'a placeholder');
    });
  });
}
