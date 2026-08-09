/// swd20 — Standalone app smoke test: the composition root boots into the
/// Webwork shell with the welcome pane on an empty workspace.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_app/main.dart';

void main() {
  testWidgets('WebworkApp boots into the shell welcome pane', (tester) async {
    // No AI transports: probing one is a port scan, and a boot test that scans
    // ports asserts something about the machine it runs on rather than about
    // the root. With none configured the shell boots with AI absent — which is
    // the same shape a build without an AI provider has.
    await tester.pumpWidget(const WebworkApp(aiTransports: []));
    await tester.pumpAndSettle();
    expect(find.text('Open or create a document to begin.'), findsOneWidget);
  });
}
