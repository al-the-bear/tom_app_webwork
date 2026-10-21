/// woneqr41 — the browser root's Settings (D4 §5): it keeps no device file,
/// so "This device" says that nothing on it is kept and offers no device
/// theme; it opens no encrypted document, so there is no Keys section; its
/// tokens last for the tab.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/main.dart';

void main() {
  testWidgets(
    'WONEQR41-B18: This device says nothing is kept, Keys is absent, and a '
    'token is kept for the tab only [1003]',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(WebworkWebApp(auditLog: AgentMemoryAuditLog()));
      await tester.pumpAndSettle();
      final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
      expect(app.device.location, isNull);

      app.workspace.setActivityArea(WebworkActivityArea.settings);
      // The Settings activity opens the page in the editing area (wonetestb12).
      app.workspace.openSettings();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-settings-tokens')), findsOneWidget);
      expect(find.byKey(const Key('webwork-settings-keys')), findsNothing);

      final keeper = app.tokens!;
      expect(keeper.keepsBeyondSession, isFalse);
      expect(
        await keeper.storeToken(
          const TomToken(host: 'github.com', secret: 'ghp_x'),
        ),
        isFalse,
        reason: 'nothing is recorded beyond the tab',
      );
      expect(await keeper.listTokens(), const [
        TomTokenListing(host: 'github.com'),
      ]);

      await tester.tap(find.byKey(const Key('webwork-settings-tab-device')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-settings-device-none')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('webwork-settings-appearance')),
        findsNothing,
      );
      expect(find.byKey(const Key('webwork-settings-layout')), findsOneWidget);
    },
  );
}
