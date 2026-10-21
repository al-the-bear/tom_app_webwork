/// wonetesta12 — golden shots of the D36 §8 Markdown editor in the real
/// desktop root: a quest document in its editable rendered view (front
/// matter and the docspec comment kept as written, wonetestb17), in source
/// and in split, a plain note edited in place, the rendered view in the dark
/// theme, and a file the round trip still refuses — Windows line endings —
/// in the read-only reader with its reason.
///
/// The root folder is a fixture written at a fixed path under `testlog/` and
/// removed when each case ends. Every case asserts what it shows before it
/// compares pixels. Run with the other goldens: `flutter test --tags golden
/// test/goldens`.
@Tags(['golden'])
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_reusable_ui/testing.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';

import '../ui_flows/support/ui_flow.dart' show FakeAiTransport, settle;
import 'support/golden_harness.dart';

/// Relative to the package, so no shot names this machine (wonetestb20/b21).
final String _testlog = 'testlog';
final Directory _data = Directory('$_testlog/markdown_goldens_data');
final Directory _root = Directory('$_testlog/markdown_goldens_root/notes');

final GlobalKey _boundary = GlobalKey();

const String _overviewText = '''---
title: Garden overview
---
<!-- docspec: quest-overview/1.0 -->

# Garden Quest

The beds, the **watering** and the compost. See [the notes](notes.md) and
[watering](#watering).

## Beds

| Bed | Size | Sun |
| :-- | --: | :-: |
| South | 4 m | full |
| North | 3 m | half |

## Watering

```dart
void water(Bed bed) => bed.soak(minutes: 20);
```

- [x] Plant the beans
- [ ] Water twice a week

> Mornings, before nine.
''';

/// The quest document with Windows line endings — what the D36 §8.2 gate
/// still refuses, so it opens in the reader.
final String _windowsText = _overviewText.replaceAll('\n', '\r\n');

final Map<String, String> _files = {
  'garden/overview.garden.md': _overviewText,
  'garden/windows.md': _windowsText,
  'garden/notes.md': '''# Notes

A plain note that survives the round trip, so it is edited where it is read.

## This week

- Turn the compost
- Order seeds
- Mend the fence

1. Measure
2. Decide
''',
};

void _writeTree() {
  final parent = _root.parent;
  if (parent.existsSync()) parent.deleteSync(recursive: true);
  addTearDown(() {
    if (parent.existsSync()) parent.deleteSync(recursive: true);
  });
  for (final e in _files.entries) {
    File('${_root.path}/${e.key}')
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
}

Future<void> _real(WidgetTester tester, [Future<void> Function()? work]) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() async {
      if (i == 0) await work?.call();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await settle(tester);
  }
}

Future<WebworkAppState> _boot(
  WidgetTester tester, {
  required String path,
  WebworkViewMode mode = WebworkViewMode.rendered,
  Brightness brightness = Brightness.light,
}) async {
  _writeTree();
  if (_data.existsSync()) _data.deleteSync(recursive: true);
  _data.createSync(recursive: true);
  tester.view.physicalSize = goldenDesktopSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: WebworkApp(
        dataDirectory: _data.path,
        auditLog: AgentMemoryAuditLog(),
        secrets: TomInMemorySecretStore(),
        // The stand-in transport's state is the test's, so its sessions run here.
        aiSessions: AgentSdkSessionManager(
          hosting: AgentSdkSessionHosting.inProcess,
        ),
        aiTransports: (_) => [FakeAiTransport()],
      ),
    ),
  );
  await _real(tester);
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  final browser = (app.workspaceHost! as WebworkLocalWorkspaceHost).browser;
  // The root's path is shown from the package root, the same everywhere.
  browser.home = tomGoldenHome;
  await _real(tester, () => browser.addRoot(_root.path));
  browser.toggle('garden');
  await tester.tap(find.byKey(const Key('webwork-activity-workspace')));
  app.workspace.openFile(root: _root.path, path: path);
  final tab = app.workspace.activeItem! as WebworkFileTab;
  app.workspace.setViewMode(tab, mode);
  await _real(tester);
  return app;
}

Future<void> _shot(WidgetTester tester, String name) async {
  await settle(tester);
  expect(tester.takeException(), isNull);
  await expectTomGolden(tester, find.byKey(_boundary), 'macos/markdown_$name.png');
}

void _case(
  String id,
  String description,
  Future<void> Function(WidgetTester) body,
) => testWidgets(
  '$id: $description [1011]',
  (tester) async {
    if (tomGoldenSkipReason case final reason?) {
      markTestSkipped(reason);
      return;
    }
    await body(tester);
  },
  variant: TargetPlatformVariant.only(TargetPlatform.macOS),
);

const _overview = 'garden/overview.garden.md';

void main() {
  setUpAll(() async {
    await loadTomGoldenFonts();
    useTomTestlogComparator('test/goldens/wonetesta12_markdown_goldens_test.dart');
  });

  _case(
    'WONETESTA12-G1',
    'a quest document in its editable rendered view: '
        'front matter and the docspec comment kept as written, the table, the '
        'code [1019]',
    (tester) async {
      await _boot(tester, path: _overview);
      expect(find.byType(WebworkMarkdownWysiwyg), findsOneWidget);
      expect(find.byKey(const Key('tom-markdown-readonly')), findsNothing);
      expect(
        find.byKey(const Key('webwork-markdown-verbatim')),
        findsNWidgets(2),
      );
      await _shot(tester, 'rendered');
    },
  );

  _case(
    'WONETESTA12-G2',
    'the same document in source, with line numbers '
        'and highlighting',
    (tester) async {
      await _boot(tester, path: _overview, mode: WebworkViewMode.source);
      expect(find.byKey(const Key('tom-text-gutter')), findsOneWidget);
      expect(find.byKey(const Key('tom-text-source')), findsOneWidget);
      await _shot(tester, 'source');
    },
  );

  _case('WONETESTA12-G3', 'the same document in split', (tester) async {
    await _boot(tester, path: _overview, mode: WebworkViewMode.split);
    expect(find.byKey(const Key('tom-text-source')), findsOneWidget);
    expect(find.byKey(const Key('tom-markdown-rendered')), findsOneWidget);
    await _shot(tester, 'split');
  });

  _case('WONETESTA12-G4', 'a plain note edited in its rendered view', (
    tester,
  ) async {
    await _boot(tester, path: 'garden/notes.md');
    expect(find.byType(WebworkMarkdownWysiwyg), findsOneWidget);
    expect(find.byKey(const Key('tom-markdown-readonly')), findsNothing);
    await _shot(tester, 'wysiwyg');
  });

  _case('WONETESTA12-G5', 'the quest document rendered in the dark theme', (
    tester,
  ) async {
    await _boot(tester, path: _overview, brightness: Brightness.dark);
    expect(find.byType(WebworkMarkdownWysiwyg), findsOneWidget);
    expect(
      find.byKey(const Key('webwork-markdown-verbatim')),
      findsNWidgets(2),
    );
    await _shot(tester, 'rendered_dark');
  });

  _case(
    'WONETESTA12-G6',
    'a file the round trip refuses — Windows line '
        'endings — in the read-only reader with its reason [1019]',
    (tester) async {
      await _boot(tester, path: 'garden/windows.md');
      expect(
        find.byKey(const Key('tom-markdown-front-matter')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('tom-markdown-table-0')), findsOneWidget);
      expect(
        find.byKey(const Key('tom-markdown-readonly')),
        findsOneWidget,
      );
      expect(find.textContaining('Windows line endings'), findsOneWidget);
      await _shot(tester, 'rendered_readonly');
    },
  );
}
