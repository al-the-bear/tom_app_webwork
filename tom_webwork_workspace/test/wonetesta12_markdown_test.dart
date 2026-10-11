/// wonetesta12 — D36 §8: a Markdown file in a tab. The outline, the
/// session's grouping of typing, and the editor in the real shell: rendered
/// with front matter and comments kept, read-only with its reason when the
/// file would not round-trip, source editing that saves only the typed bytes,
/// split, the outline, find, links, and WYSIWYG where the file round-trips.
@Timeout(Duration(seconds: 120))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

/// A quest document: front matter, a docspec comment, a table with
/// alignment, fenced code, a task list, relative links.
const String questDoc = '''---
title: Garden overview
---
<!-- docspec: quest-overview/1.0 -->

# Garden Quest

The beds and the **watering**. See [the notes](notes.md), the
[plans folder](plans/) and [watering](#watering).

## Beds

| Bed | Size | Sun |
| :-- | --: | :-: |
| South | 4 m | full |
| North | 3 m | half |

## Watering

```dart
void water() => print('twice a week');
```

- [x] Plant
- [ ] Water
''';

const String simpleDoc = '# Notes\n\nA plain note.\n\n- one\n- two\n';

late Directory _root;

File _file(String path) => File(p.join(_root.path, path));

Future<void> _real(WidgetTester tester, [Future<void> Function()? work]) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
    await tester.runAsync(() async {
      if (i == 0) await work?.call();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
  }
  await tester.pump();
}

Future<(WebworkAppState, WebworkLocalWorkspaceHost)> _open(
  WidgetTester tester,
  String path,
) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [WebworkLocalFileSystemStorage()],
    ),
    keys: keys,
  );
  final browser = WebworkWorkspaceBrowser();
  final host = registerWebworkWorkspace(state, browser: browser);
  addTearDown(() {
    host.dispose();
    browser.dispose();
    state.dispose();
  });
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: WebworkShell()),
    ),
  ));
  await _real(tester, () => browser.addRoot(_root.path));
  state.workspace.openFile(root: _root.path, path: path);
  await _real(tester);
  return (state, host);
}

WebworkFileTab _tab(WebworkAppState state) =>
    state.workspace.activeItem! as WebworkFileTab;

void main() {
  setUp(() {
    _root = Directory.systemTemp.createTempSync('wonetesta12_');
    _file('garden/overview.md')
      ..createSync(recursive: true)
      ..writeAsStringSync(questDoc);
    _file('garden/notes.md').writeAsStringSync(simpleDoc);
    Directory(p.join(_root.path, 'garden', 'plans')).createSync();
    _file('garden/plans/a.txt').writeAsStringSync('plan');
  });
  tearDown(() => _root.deleteSync(recursive: true));

  group('WONETESTA12-O outline', () {
    test('WONETESTA12-O1: headings by line and anchor, none from front '
        'matter or code [1011]', () {
      final outline = webworkMarkdownOutline(
          '$questDoc\n```\n# not a heading\n```\nSetext\n===\n## Beds\n');
      expect(outline.map((h) => (h.level, h.text, h.slug)), [
        (1, 'Garden Quest', 'garden-quest'),
        (2, 'Beds', 'beds'),
        (2, 'Watering', 'watering'),
        (1, 'Setext', 'setext'),
        (2, 'Beds', 'beds-1'),
      ]);
      expect(outline.first.line, 5);
    });
  });

  group('WONETESTA12-G grouped typing', () {
    test('WONETESTA12-G1: a burst of typing is one history entry; a pause or '
        'another group starts the next [1011]', () async {
      _file('t.md').writeAsStringSync('ab\n');
      final session = WebworkFileSession(
          tree: WebworkLocalFileTree(_root.path), path: 't.md');
      await session.load();
      session
        ..edit('abc\n', 'Edit', group: 'typing')
        ..edit('abcd\n', 'Edit', group: 'typing')
        ..edit('abcde\n', 'Edit', group: 'typing');
      expect(session.history, hasLength(1));
      session.edit('Xabcde\n', 'Other', group: 'other');
      expect(session.history, hasLength(2));
      await session.undo();
      await session.undo();
      expect(session.text, 'ab\n');
    });
  });

  group('WONETESTA12-E the editor', () {
    testWidgets('WONETESTA12-E1: rendered keeps front matter and the docspec '
        'comment, draws the table and the code, and is read-only with its '
        'reason [1011]', (tester) async {
      await _open(tester, 'garden/overview.md');
      expect(find.byKey(const Key('webwork-markdown-editor')), findsOneWidget);
      expect(find.byKey(const Key('webwork-markdown-front-matter')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-markdown-comment')), findsOneWidget);
      expect(find.byKey(const Key('webwork-markdown-table')), findsOneWidget);
      expect(find.byKey(const Key('webwork-markdown-code')), findsOneWidget);
      expect(find.byType(WebworkMarkdownWysiwyg), findsNothing);
      expect(
        tester
            .widget<Text>(
                find.byKey(const Key('webwork-markdown-readonly-reason')))
            .data,
        'Read-only here: editing in this view would rewrite front matter on '
        'line 1.',
      );
    });

    testWidgets('WONETESTA12-E2: Edit source opens the source; typing is one '
        'entry; Save writes only the typed bytes [1011]', (tester) async {
      final (state, host) = await _open(tester, 'garden/overview.md');
      await tester.tap(find.byKey(const Key('webwork-markdown-edit-source')));
      await _real(tester);
      expect(_tab(state).viewMode, WebworkViewMode.source);
      final field = find.byKey(const Key('webwork-markdown-source'));
      final edited = questDoc.replaceFirst(
          'The beds and the', 'The raised beds and the');
      await tester.enterText(field, edited);
      await tester.pump();
      expect(host.isDirty(_tab(state)), isTrue);
      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await _real(tester);
      expect(_file('garden/overview.md').readAsStringSync(), edited);
      expect(host.isDirty(_tab(state)), isFalse);
    });

    testWidgets('WONETESTA12-E3: split shows both; the outline jumps; find '
        'counts matches [1011]', (tester) async {
      final (state, _) = await _open(tester, 'garden/overview.md');
      state.workspace.setViewMode(_tab(state), WebworkViewMode.split);
      await _real(tester);
      expect(find.byKey(const Key('webwork-markdown-source')), findsOneWidget);
      expect(find.byKey(const Key('webwork-markdown-rendered')), findsOneWidget);

      await tester.tap(find.byKey(const Key('webwork-markdown-outline')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-markdown-outline-2')));
      await tester.pumpAndSettle();
      final source = tester.widget<TextField>(
          find.byKey(const Key('webwork-markdown-source')));
      final caret = source.controller!.selection.baseOffset;
      expect(questDoc.substring(caret).startsWith('## Watering'), isTrue);

      await tester.tap(find.byKey(const Key('webwork-markdown-find')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('webwork-markdown-search')), 'bed');
      await tester.pump();
      await tester.tap(find.byKey(const Key('webwork-markdown-search-next')));
      await tester.pump();
      expect(
        tester
            .widget<Text>(
                find.byKey(const Key('webwork-markdown-search-count')))
            .data,
        '1 of 3',
      );
    });

    testWidgets('WONETESTA12-E4: a relative link opens its file; a folder '
        'link reveals it [1011]', (tester) async {
      final (state, host) = await _open(tester, 'garden/overview.md');
      await tester.tapOnText(find.textRange.ofSubstring('the notes'));
      await _real(tester);
      expect(_tab(state).path, 'garden/notes.md');
      state.workspace.openFile(root: _root.path, path: 'garden/overview.md');
      await _real(tester);
      await tester.tapOnText(find.textRange.ofSubstring('plans folder'));
      await _real(tester);
      expect(host.browser.expanded, containsAll(['garden', 'garden/plans']));
    });

    testWidgets('WONETESTA12-E5: a file that round-trips is edited in its '
        'rendered view, through the file\'s history [1011]', (tester) async {
      final (state, host) = await _open(tester, 'garden/notes.md');
      final wysiwyg = find.byType(WebworkMarkdownWysiwyg);
      expect(wysiwyg, findsOneWidget);
      expect(find.byKey(const Key('webwork-markdown-readonly')), findsNothing);
      tester
          .widget<WebworkMarkdownWysiwyg>(wysiwyg)
          .onChanged('# Notes\n\nA plain note.\n\n- one\n- two\n- three\n');
      await tester.pump();
      expect(host.isDirty(_tab(state)), isTrue);
      await tester.tap(find.byKey(const Key('webwork-action-undo')));
      await _real(tester);
      expect(host.isDirty(_tab(state)), isFalse);
    });
  });
}
