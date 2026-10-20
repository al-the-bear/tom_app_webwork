/// woneqrc6 — D4 §2.4's sixth group, "per-type file actions", is exactly the
/// set the spec lists.
///
/// §2.4 forbids the bar from growing contextual per-type toolbars, and the
/// bar carries two actions that exist for one section type: the iCalendar
/// import and export. The decision (qr20, option a) is that they are not a
/// toolbar but a bounded, NAMED group of content-type-specific actions that
/// reach a file through the host — listed in the spec, with these two as its
/// only wave-1 members. What this test pins is the *boundedness*: the keys the
/// bar shows with a calendar tab and not with a text tab are exactly the two
/// the spec names, so a third per-type button cannot arrive unlisted.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idCalendar = '00000000-0000-4000-8000-000000000002';
const _idText = '00000000-0000-4000-8000-000000000003';
const _idTodo = '00000000-0000-4000-8000-000000000004';
const _locator = '/docs/a.webwork';

/// D4 §2.4 group 6: the only members wave 1 admits.
const _perTypeFileActions = {
  'webwork-action-import-ical',
  'webwork-action-export-ical',
};

class _NoActions implements WebworkShellActions {
  @override
  Future<void> exportICalendar(BuildContext context) async {}
  @override
  Future<void> importICalendar(BuildContext context) async {}
  @override
  Future<void> newDocument(BuildContext context) async {}
  @override
  Future<void> openDocument(BuildContext context) async {}
  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}
  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}
  @override
  Future<void> copyWithFormatting(BuildContext context, {String? sectionId}) async {}
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idCalendar)),
        WebworkChild(ref: WebworkRef(sectionId: _idText)),
        WebworkChild(ref: WebworkRef(sectionId: _idTodo)),
      ],
    ),
  ]);
  d.attachSection(WebworkSection(
    id: _idCalendar,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
  ));
  d.attachSection(WebworkSection(
    id: _idText,
    headline: 'Chapter 1',
    type: WebworkSectionType.text,
  ));
  d.attachSection(WebworkSection(
    id: _idTodo,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
  ));
  return d;
}

Future<WebworkAppState> _open(WidgetTester t, String sectionId) async {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    actions: _NoActions(),
  );
  addTearDown(app.dispose);
  await t.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  app.workspace
      .openDocument(WebworkOpenDocument(locator: _locator, document: _doc()));
  app.workspace.openSection(locator: _locator, sectionId: sectionId);
  await t.pumpAndSettle();
  return app;
}

/// Every `webwork-action-*` key the icon bar currently shows.
Set<String> _barActions(WidgetTester t) {
  final bar = find.byType(WebworkIconBar);
  expect(bar, findsOneWidget);
  return {
    for (final w in t.widgetList(find.descendant(
      of: bar,
      matching: find.byWidgetPredicate((w) => w.key is ValueKey<String>),
    )))
      if ((w.key as ValueKey<String>).value.startsWith('webwork-action-'))
        (w.key as ValueKey<String>).value,
  };
}

void main() {
  testWidgets(
      'WONEQRC6-1: the actions the bar shows with a calendar tab and not with '
      'a text tab are exactly D4 §2.4 group 6', (t) async {
    final app = await _open(t, _idCalendar);
    final onCalendar = _barActions(t);
    app.workspace.openSection(locator: _locator, sectionId: _idText);
    await t.pumpAndSettle();
    final onText = _barActions(t);

    expect(onCalendar.difference(onText), _perTypeFileActions,
        reason: 'a per-type file action not listed in §2.4 has arrived, or a '
            'listed one has gone');
    expect(onText.difference(onCalendar), isEmpty,
        reason: 'a text tab offers nothing the calendar tab does not');
  });

  testWidgets(
      'WONEQRC6-2: a task list offers the export member alone — the group is '
      'per type, not per calendar', (t) async {
    final app = await _open(t, _idTodo);
    final onTodo = _barActions(t);
    app.workspace.openSection(locator: _locator, sectionId: _idText);
    await t.pumpAndSettle();
    final onText = _barActions(t);

    expect(onTodo.difference(onText), {'webwork-action-export-ical'});
  });

  testWidgets(
      'WONEQRC6-3: a member is absent, not disabled, where its type cannot '
      'mean it — the group\'s own rule, unlike the shared groups', (t) async {
    await _open(t, _idText);
    for (final key in _perTypeFileActions) {
      expect(find.byKey(Key(key)), findsNothing);
    }
    // The shared groups keep their present-but-disabled rule beside it.
    expect(find.byKey(const Key('webwork-action-undo')), findsOneWidget);
  });
}
