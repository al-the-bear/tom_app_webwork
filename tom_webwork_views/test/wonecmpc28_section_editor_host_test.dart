/// A section frame and its bodies run with only a WebworkSectionEditorHost
/// above them — no WebworkAppState, no pane or tab (wonecmpc28): the frame
/// reads the host's documents, draws the host's actions and commands, hands
/// view-mode changes and navigation back to it, and a body copies through
/// the host's clipboard port.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_formula/tom_formula.dart' show CellRect;
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

import 'content_views_test.dart' show doc, idSheet, idText;

class _Clipboard implements WebworkTextClipboard {
  String? text;

  @override
  Future<void> setText(String value) async => text = value;

  @override
  Future<String?> getText() async => text;
}

/// A host with one document and nothing of Webwork's shell.
class _Host extends ChangeNotifier implements WebworkSectionEditorHost {
  _Host(this.document) {
    registerWebworkContentViews(this);
  }

  final WebworkDocument document;
  static const locator = 'memory:/a.webwork';
  final opened = <WebworkSectionTarget>[];
  final ran = <String>[];
  final focus = <WebworkBodyFocus?>[];
  @override
  final _Clipboard clipboard = _Clipboard();
  @override
  final WebworkContentViewRegistry registry = WebworkContentViewRegistry();
  @override
  final WebworkAnnotationEditorRegistry annotationEditors =
      WebworkAnnotationEditorRegistry();
  @override
  final WebworkRichTextFocus richText = WebworkRichTextFocus();
  @override
  final WebworkScriptController scripts = WebworkScriptController();

  @override
  WebworkDocument? documentAt(String l) => l == locator ? document : null;
  @override
  String? locatorOf(WebworkDocument d) =>
      identical(d, document) ? locator : null;
  @override
  WebworkRenderScope renderScopeFor(WebworkDocument d) =>
      WebworkRenderScope.over(d, registry: registry, host: this);
  @override
  WebworkHistoryCommandSink? historyFor(String l) => null;
  @override
  WebworkAnnotationStore? annotationsFor(String l) => null;
  @override
  String get authorId => 'tester';
  @override
  void reportBodyFocus(WebworkSectionTarget t, WebworkBodyFocus? f) =>
      focus.add(f);
  @override
  void clearTreeFocus() {}
  @override
  void setBlockSelection(WebworkBlockSelection? selection) {}
  @override
  WebworkBodyContextMenu? contextMenuFor(
    BuildContext c,
    WebworkSectionTarget t,
  ) => null;
  @override
  void openSection(WebworkSectionTarget target) => opened.add(target);
  @override
  Set<String> get categoryDefaults => const {};
  @override
  List<WebworkTreeNode> pathTo(WebworkDocument d, String sectionId) =>
      const WebworkTreeBuilder().pathTo(d, sectionId);
  @override
  Widget breadcrumbSiblings(
    BuildContext c,
    WebworkSectionTarget t,
    List<WebworkTreeNode> trail,
  ) => const SizedBox.shrink();
  @override
  List<Widget> frameActions(BuildContext c, WebworkSectionTarget t) => [
    const Text('host action', key: Key('host-action')),
  ];
  @override
  List<WebworkHostFrameCommand> sharedFrameCommands(
    BuildContext c,
    WebworkSectionTarget t,
  ) => [
    WebworkHostFrameCommand(
      WebworkFrameCommand(
        id: 'host.ping',
        label: 'Ping',
        run: () async => ran.add(t.sectionId),
      ),
    ),
  ];
  @override
  Future<void> embedSection(
    BuildContext c,
    WebworkSectionTarget t, {
    String? afterBlockId,
  }) async {}
  @override
  TomProtectedClipboard get protectedClipboard => throw UnimplementedError();
  @override
  void notice(BuildContext c, String message, {required String kind}) {}
  @override
  void sectionCreated(
    BuildContext c,
    WebworkSection s, {
    required String message,
  }) {}
  @override
  CalendarClock get clock => CalendarClock.system;
  @override
  WebworkTodoIndex? todoIndexFor(String l) => null;
  @override
  void runScript(WebworkSectionTarget target) {}
  @override
  WebworkScriptSourceEditor? get scriptSourceEditor => null;
}

Future<void> _mount(
  WidgetTester tester,
  _Host host,
  String sectionId, {
  WebworkViewMode mode = WebworkViewMode.rendered,
  ValueChanged<WebworkViewMode>? onViewMode,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: WebworkSectionEditorScope(
          host: host,
          child: WebworkSectionEditor(
            target: WebworkSectionTarget(_Host.locator, sectionId),
            viewMode: mode,
            onViewMode: onViewMode,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('SH-H1: a text section in its frame with only a host above', (
    tester,
  ) async {
    final host = _Host(doc());
    final modes = <WebworkViewMode>[];
    await _mount(tester, host, idText, onViewMode: modes.add);
    expect(find.text('A note'), findsWidgets, reason: 'the breadcrumb');
    expect(find.byKey(const Key('host-action')), findsOneWidget);
    final frame = tester.element(find.byType(WebworkSectionEditor));
    expect(WebworkAppState.maybeOf(frame), isNull, reason: 'no shell state');

    await tester.tap(find.text('Source'));
    await tester.pumpAndSettle();
    expect(modes, [
      WebworkViewMode.source,
    ], reason: 'the view mode is the host\'s');

    await tester.tap(find.text('Root'));
    expect(
      host.opened.single,
      const WebworkSectionTarget(
        _Host.locator,
        '00000000-0000-4000-8000-000000000001',
      ),
    );

    await tester.tap(find.byKey(const Key('webwork-frame-overflow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-frame-command-host.ping')));
    await tester.pumpAndSettle();
    expect(host.ran, [idText]);
  });

  testWidgets(
    'SH-H2: a spreadsheet body copies through the host\'s clipboard',
    (tester) async {
      final host = _Host(doc());
      host.document.updateContent(idSheet, {
        'columns': [
          {'key': 'A'},
        ],
        'cells': {
          'A1': {'value': 42},
        },
      });
      await _mount(tester, host, idSheet);
      final grid = tester.state<WebworkSheetGridState>(
        find.byType(WebworkSheetGrid),
      );
      await grid.copy(CellRect.parse('A1'));
      expect(host.clipboard.text, '42');
    },
  );
}
