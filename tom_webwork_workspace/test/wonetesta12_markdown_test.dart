/// wonetesta12 — D36 §8: a Markdown file in a tab, as the shell hosts
/// `tom_reusable_ui`'s Markdown editor (whose own behaviour is FILE-ED-M*):
/// rendered and editable through the D6 block model where the file
/// round-trips, read-only with its reason where it does not, Edit source
/// through the tab's view mode with the shell's Save writing only the typed
/// bytes, links opening files and revealing folders in the workspace, and
/// the rich editor's edits going through the file's history.
@Timeout(Duration(seconds: 120))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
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

/// The quest document with Windows line endings: the one thing the D36 §8.2
/// gate still refuses (wonetestb17), so the file opens in the reader.
final String crlfDoc = questDoc.replaceAll('\n', '\r\n');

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
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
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
    _file('garden/windows.md').writeAsStringSync(crlfDoc);
    Directory(p.join(_root.path, 'garden', 'plans')).createSync();
    _file('garden/plans/a.txt').writeAsStringSync('plan');
  });
  tearDown(() => _root.deleteSync(recursive: true));

  group('WONETESTA12-E the editor', () {
    testWidgets('WONETESTA12-E1: a quest document — front matter, the '
        'docspec comment, a table, code — opens editable in its rendered '
        'view, the front matter and the comment kept as written [1019]',
        (tester) async {
      final (state, host) = await _open(tester, 'garden/overview.md');
      expect(find.byKey(const Key('tom-markdown-editor')), findsOneWidget);
      expect(host.isDirty(_tab(state)), isFalse,
          reason: 'opening the editable view writes nothing');
      expect(find.byType(WebworkMarkdownWysiwyg), findsOneWidget,
          reason: 'wonetestb17: the file round-trips, so it is editable');
      expect(find.byKey(const Key('tom-markdown-readonly')), findsNothing);
      expect(find.byKey(const Key('webwork-markdown-verbatim')), findsNWidgets(2),
          reason: 'the front matter and the docspec comment');
      expect(find.textContaining('title: Garden overview', findRichText: true),
          findsWidgets);
      expect(find.textContaining('void water()', findRichText: true),
          findsWidgets);
      // The editor's timers (the caret blink, appflowy's deferred work) run
      // out before the tree is torn down.
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('WONETESTA12-E1b: a file the gate refuses — Windows line '
        'endings — keeps front matter, the comment, the table and the code '
        'in the reader, read-only with its reason [1019]', (tester) async {
      await _open(tester, 'garden/windows.md');
      expect(find.byKey(const Key('tom-markdown-front-matter')),
          findsOneWidget);
      expect(find.byKey(const Key('tom-markdown-comment-0')), findsOneWidget);
      expect(find.byKey(const Key('tom-markdown-table-0')), findsOneWidget);
      expect(find.byKey(const Key('tom-markdown-code-0')), findsOneWidget);
      expect(find.byType(WebworkMarkdownWysiwyg), findsNothing);
      expect(
        tester
            .widget<Text>(
                find.byKey(const Key('tom-markdown-readonly-reason')))
            .data,
        'Read-only here: editing in this view would rewrite Windows line '
        'endings (CRLF) on line 1.',
      );
    });

    testWidgets('WONETESTA12-E2: Edit source opens the source; typing is one '
        'entry; Save writes only the typed bytes [1011]', (tester) async {
      final (state, host) = await _open(tester, 'garden/windows.md');
      await tester.tap(find.byKey(const Key('tom-markdown-edit-source')));
      await _real(tester);
      expect(_tab(state).viewMode, WebworkViewMode.source);
      final field = find.byKey(const Key('tom-text-source'));
      final edited = crlfDoc.replaceFirst(
          'The beds and the', 'The raised beds and the');
      await tester.enterText(field, edited);
      await tester.pump();
      expect(host.isDirty(_tab(state)), isTrue);
      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await _real(tester);
      expect(_file('garden/windows.md').readAsStringSync(), edited,
          reason: 'the file keeps its line endings (D36 §6)');
      expect(host.isDirty(_tab(state)), isFalse);
    });

    testWidgets('WONETESTA12-E4: in the reader a relative link opens its '
        'file and a folder link reveals it [1011]', (tester) async {
      final (state, host) = await _open(tester, 'garden/windows.md');
      await tester.tapOnText(find.textRange.ofSubstring('the notes'));
      await _real(tester);
      expect(_tab(state).path, 'garden/notes.md');
      state.workspace.openFile(root: _root.path, path: 'garden/windows.md');
      await _real(tester);
      await tester.tapOnText(find.textRange.ofSubstring('plans folder'));
      await _real(tester);
      expect(host.browser.expanded, containsAll(['garden', 'garden/plans']));
    });

    testWidgets('WONETESTA12-E4b: the editable view follows a link the '
        'reader\'s way — Cmd/Ctrl-click, wired to the same navigation (the '
        'click itself is held in WONETESTB17-LINK1) [1019]', (tester) async {
      final (state, _) = await _open(tester, 'garden/overview.md');
      final wysiwyg = tester
          .widget<WebworkMarkdownWysiwyg>(find.byType(WebworkMarkdownWysiwyg));
      expect(wysiwyg.onOpenLink, isNotNull);
      wysiwyg.onOpenLink!('notes.md');
      await _real(tester);
      expect(_tab(state).path, 'garden/notes.md');
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('WONETESTA12-E5: a file that round-trips is edited in its '
        'rendered view, through the file\'s history [1011]', (tester) async {
      final (state, host) = await _open(tester, 'garden/notes.md');
      final wysiwyg = find.byType(WebworkMarkdownWysiwyg);
      expect(wysiwyg, findsOneWidget);
      expect(find.byKey(const Key('tom-markdown-readonly')), findsNothing);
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
