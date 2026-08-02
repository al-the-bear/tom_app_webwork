/// swd21 — Content-view wiring: the standalone app registers the production
/// document, spreadsheet, and calendar editors into the shell's content-view
/// registry, so opening a section of each type renders its real editor instead
/// of the read-only fallback.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_app/src/content_views.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idText = '00000000-0000-4000-8000-000000000002';
const idSheet = '00000000-0000-4000-8000-000000000003';
const idCalendar = '00000000-0000-4000-8000-000000000004';

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
    ),
    keys: keys,
  );
  registerWebworkContentViews(state);
  return state;
}

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot);
  d
    ..add(WebworkSection(
        id: idRoot, headline: 'Root', type: WebworkSectionType.container))
    ..add(WebworkSection(
      id: idText,
      headline: 'A note',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Hello world'}
              ],
            },
          },
        ],
      },
    ))
    ..add(WebworkSection(
      id: idSheet,
      headline: 'Numbers',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'}
        ],
        'cells': <String, Object?>{},
      },
    ))
    ..add(WebworkSection(
      id: idCalendar,
      headline: 'Schedule',
      type: WebworkSectionType.calendar,
      content: {'appointments': <Object?>[]},
    ));
  return d;
}

/// A save handle for a document that has never been written.
WebworkOpenDocument opened(String locator) =>
    WebworkOpenDocument(locator: locator, document: doc());

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  testWidgets('registers editors for the three content types', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    expect(state.registry.hasBuilderFor(WebworkSectionType.text), isTrue);
    expect(state.registry.hasBuilderFor(WebworkSectionType.spreadsheet), isTrue);
    expect(state.registry.hasBuilderFor(WebworkSectionType.calendar), isTrue);
    // Unwired types keep the fallback.
    expect(state.registry.hasBuilderFor(WebworkSectionType.password), isFalse);
    expect(state.registry.hasBuilderFor(WebworkSectionType.kanban), isFalse);
  });

  testWidgets('a text section renders the document renderer', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    state.workspace.openSection(locator: 'a.webwork', sectionId: idText);
    await tester.pump();

    expect(find.byType(WebworkSectionView), findsOneWidget);
    expect(find.byType(WebworkFallbackSectionBody), findsNothing);
    expect(find.text('Hello world'), findsOneWidget);
  });

  testWidgets('a spreadsheet section renders the grid', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    state.workspace.openSection(locator: 'a.webwork', sectionId: idSheet);
    await tester.pump();

    expect(find.byType(WebworkSheetGrid), findsOneWidget);
    expect(find.byType(WebworkFallbackSectionBody), findsNothing);
  });

  testWidgets('a calendar section renders the calendar', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    state.workspace.openSection(locator: 'a.webwork', sectionId: idCalendar);
    await tester.pump();

    expect(find.byType(WebworkCalendarView), findsOneWidget);
    expect(find.byType(WebworkFallbackSectionBody), findsNothing);
  });

  testWidgets('the source view mode shows a read-only content dump',
      (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    final tab =
        state.workspace.openSection(locator: 'a.webwork', sectionId: idText);
    state.workspace.setViewMode(tab, WebworkViewMode.source);
    await tester.pump();

    // Source mode replaces the rendered document with the content dump.
    expect(find.byType(WebworkSectionView), findsNothing);
    expect(find.byType(SelectableText), findsOneWidget);
  });
}
