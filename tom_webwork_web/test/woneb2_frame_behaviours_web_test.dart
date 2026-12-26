// The browser root runs the frame's behaviours (webwork 06_woneb2, D4 §2.6,
// §2.8): the maximize keys over its shell, and the left panel collapsed in
// a narrow window. The layout's own keys are named by their values here:
// this root does not depend on tom_area_layout.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/main.dart';

Future<WebworkAppState> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    WebworkWebApp(
      auditLog: AgentMemoryAuditLog(),
      scriptEditor: (editor: null, unavailableReason: 'not in this test'),
    ),
  );
  await tester.pumpAndSettle();
  return WebworkAppState.of(tester.element(find.byType(WebworkShell)));
}

void main() {
  testWidgets('WFB-1: Ctrl+Shift+M maximizes the middle panel in the '
      'browser, pressed again restores', (tester) async {
    final app = await _pump(tester, const Size(1400, 900));
    app.areaLayout.focusNextRegion();
    await tester.pump();
    Future<void> chord() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await chord();
    expect(find.byKey(const ValueKey('tom.area.maximized')), findsOneWidget);
    await chord();
    expect(find.byKey(const ValueKey('tom.area.maximized')), findsNothing);
  });

  testWidgets('WFB-2: a narrow browser window collapses the left panel to '
      'its strip', (tester) async {
    await _pump(tester, const Size(760, 900));
    expect(
      find.byKey(const ValueKey('tom.area.collapsed.left')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
