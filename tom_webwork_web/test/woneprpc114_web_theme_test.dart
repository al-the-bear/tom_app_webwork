/// woneprpc114 — the browser root honours a theme it cannot save.
///
/// Until its settings passphrase is typed this root keeps nothing (D3 §1.4:
/// its settings container is locked), so every settings write is refused and
/// the panel says
/// "applied, but not saved". That sentence has two halves and the second one
/// is this root's to keep: the value is *in effect now*. A hardcoded
/// `ThemeMode.system` — which is what stood here — made the first half true
/// and the second half a lie, on this platform alone.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/main.dart';

void main() {
  testWidgets('WONEPRPC114-W1: a theme chosen here applies, and reports '
      'itself unsaved [0923]', (tester) async {
    await tester.pumpWidget(WebworkWebApp(auditLog: AgentMemoryAuditLog()));
    await tester.pumpAndSettle();

    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );

    // No write path is bound here, so this is false — which is the panel's
    // "applied, but not saved".
    expect(
      await app.preferences.apply(
        const WebworkRoamingPreferences(themeMode: WebworkThemeMode.dark),
      ),
      isFalse,
    );
    await tester.pumpAndSettle();

    // …and "applied" is true, which is the half this root owns.
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });
}
