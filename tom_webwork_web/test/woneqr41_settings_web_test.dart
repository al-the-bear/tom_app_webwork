/// woneqr41 — the browser root's Settings (D4 §5): it keeps no device file,
/// so "This device" says that nothing on it is kept and offers no device
/// theme; it opens encrypted documents (kpass2), so there is a Keys section;
/// until the settings passphrase is typed its tokens last for the tab.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/main.dart';

void main() {
  testWidgets(
    'WONEQR41-B18: This device says nothing is kept, Keys is present, and a '
    'token is kept for the tab only while the settings are locked [1113]',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(WebworkWebApp(auditLog: AgentMemoryAuditLog()));
      await tester.pumpAndSettle();
      final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
      expect(app.device.location, isNull);

      app.areaLayout.showPinned(TomPinnedAreaKind.configuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-settings-keys')), findsOneWidget);
      // Tokens are the Account area's (D4 §2.1).
      app.areaLayout.showPinned(TomPinnedAreaKind.account);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-settings-tokens')), findsOneWidget);
      app.areaLayout.showPinned(TomPinnedAreaKind.configuration);
      await tester.pumpAndSettle();

      final keeper = app.tokens!;
      expect(keeper.keepsBeyondSession, isFalse);
      expect(
        await keeper.storeToken(
          const TomToken(host: 'github.com', secret: 'ghp_x'),
        ),
        isFalse,
        reason: 'nothing is recorded beyond the tab until the settings open',
      );
      expect(await keeper.listTokens(), const [
        TomTokenListing(host: 'github.com'),
      ]);

      expect(
        find.byKey(const Key('webwork-settings-device-none')),
        findsOneWidget,
      );
      // No device file, no device theme to keep.
      expect(
        find.byKey(
          const ValueKey(
            'forge.configuration.tile.webwork.appearance/appearance',
          ),
        ),
        findsNothing,
      );
      // The live layout can still be reset.
      expect(
        find.byKey(
          const ValueKey('forge.configuration.tile.webwork.layout/layout'),
        ),
        findsOneWidget,
      );
    },
  );
}
