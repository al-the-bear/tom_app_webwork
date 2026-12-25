/// woneqrb10 — the browser root's Settings adds a GitHub repository (D4 §5,
/// D3 §5): one tier, so the place dialog with no sheet in front of it, and
/// the location is kept for the tab.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/main.dart';

void main() {
  testWidgets(
    'WONEQRB10-B8: Add offers the two remote tiers, refuses a document '
    'name, and registers the place for the session [1005]',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(WebworkWebApp(auditLog: AgentMemoryAuditLog()));
      await tester.pumpAndSettle();
      final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
      expect(app.actions, isA<WebworkLocationPicker>());

      app.workspace.setActivityArea(WebworkActivityArea.settings);
      // The Settings activity opens the page in the editing area (wonetestb12).
      app.workspace.openSettings();
      await tester.pumpAndSettle();
      final add = find.byKey(const Key('webwork-settings-location-add'));
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      // Two tiers (D3 §5, §2.5): the sheet asks which, and offers nothing on
      // this computer.
      expect(
        find.byKey(const Key('tom-storage-location-picker')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('tom-storage-elsewhere-localFolder')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('tom-storage-elsewhere-localGit')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('tom-storage-elsewhere-git')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('tom-storage-elsewhere-gitHub')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('tom-storage-github-locator-dialog')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const Key('tom-storage-github-locator')),
        'github:acme/notes/plan.webwork',
      );
      await tester.tap(
        find.byKey(const Key('tom-storage-github-locator-confirm')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('That names a file.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('tom-storage-github-locator')),
        'github:acme/notes@main/docs',
      );
      await tester.tap(
        find.byKey(const Key('tom-storage-github-locator-confirm')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('webwork-location-name')))
            .controller!
            .text,
        'acme/notes/docs',
      );
      await tester.tap(find.byKey(const Key('webwork-location-name-confirm')));
      await tester.pumpAndSettle();

      final browser = app.actions as WebworkLocationBrowser;
      expect(browser.registeredLocations, const [
        TomStorageLocation(
          displayName: 'acme/notes/docs',
          locator: 'github:acme/notes/docs',
        ),
      ]);
      expect(
        find.byKey(
          const Key('webwork-settings-location-github:acme/notes/docs'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('webwork-settings-locations-unsaved')),
        findsOneWidget,
        reason: 'kept for the tab, and the section says so',
      );
    },
  );
}
