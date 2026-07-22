/// swd20 — Standalone app smoke test: the composition root boots into the
/// Webwork shell with the welcome pane on an empty workspace.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_app/main.dart';

void main() {
  testWidgets('WebworkApp boots into the shell welcome pane', (tester) async {
    await tester.pumpWidget(const WebworkApp());
    await tester.pumpAndSettle();
    expect(find.text('Open or create a document to begin.'), findsOneWidget);
  });
}
