/// swd20 — Standalone app smoke test: the composition root boots into the
/// Webwork shell with the welcome pane on an empty workspace.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_app/main.dart';

void main() {
  testWidgets('WebworkApp boots into the shell welcome pane', (tester) async {
    // Three overrides, all for the same reason: each is an edge of this root
    // that reaches outside the process, and a test that let one through would
    // be asserting a property of the machine rather than of the composition.
    // No AI transports (probing one is a port scan); an in-memory secret store
    // (the real one is the platform keychain); a temp data directory (the real
    // one comes from a platform channel `flutter_test` does not answer, and
    // this one also holds the D3 §4 journal, which must not be the developer's).
    final dir = Directory.systemTemp.createTempSync('webwork-smoke-');
    addTearDown(() => dir.deleteSync(recursive: true));

    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: TomInMemorySecretStore(),
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Open or create a document to begin.'), findsOneWidget);
  });
}
