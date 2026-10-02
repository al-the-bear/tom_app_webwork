/// woneprpd82 — the two bodies the shell owns render where nothing bounds
/// their height: the D33 §3.7 script editor and the fallback body (which
/// draws `container`, `password` and, in wave 1, `dataset`).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const id = 'd8200000-0000-4000-8000-000000000001';

WebworkContentViewContext context(WebworkSection section) {
  final doc = WebworkDocument.of(rootId: id, sections: [
    section,
  ]);
  return WebworkContentViewContext(
    scope: WebworkRenderScope(
      document: doc,
      registry: WebworkContentViewRegistry(),
      resolver: doc.resolveRef,
    ),
    section: section,
    mode: WebworkViewMode.rendered,
    depth: 1,
  );
}

Widget unbounded(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets('D82-06: the script body renders inside a scroll view [0930]', (
    tester,
  ) async {
    final section = WebworkSection(
      id: id,
      headline: 'Script',
      type: WebworkSectionType.script,
      content: const {'language': 'dart', 'source': 'print(8206);\n'},
    );
    await tester.pumpWidget(
      unbounded(WebworkScriptSectionBody(data: context(section))),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('print(8206);\n'), findsOneWidget);
  });

  testWidgets('D82-07: the fallback body renders a dataset inside a scroll '
      'view [0930]', (tester) async {
    final section = WebworkSection(
      id: id,
      headline: 'Clients',
      type: WebworkSectionType.dataset,
      content: const {
        'schema': [
          {'name': 'name', 'type': 'text'},
        ],
        'records': [
          {'id': 'r1', 'name': 'Acme 8207'},
        ],
      },
    );
    await tester.pumpWidget(
      unbounded(WebworkFallbackSectionBody(data: context(section))),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Acme 8207'), findsOneWidget);
  });
}
