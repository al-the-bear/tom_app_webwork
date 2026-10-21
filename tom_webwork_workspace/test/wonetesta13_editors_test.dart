/// wonetesta13 — D36 §9: the text, `.env` and YAML editors in the real shell.
///
/// Text: the encoding and line endings named and written back, the §6.5
/// limits. `.env`: values hidden on every open, the three-dot link's Copy
/// (through the protected clipboard) and Show (one value), the masked
/// read-only raw view, toggling, adding, deleting, renaming — and no value in
/// a notice. YAML: the tree beside the source, a node selecting its range, a
/// parse error at its line over the greyed last good tree, schema findings at
/// their lines, and the todo editor's Source view.
@Timeout(Duration(seconds: 120))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_forge_files/tom_forge_files.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

late Directory _root;

File _file(String path) => File(p.join(_root.path, path));

/// A clipboard that records what it was given.
class _Clipboard implements TomClipboardPort {
  final List<String> placed = [];

  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async {
    placed.add(text);
    return TomClipboardReceipt(text);
  }

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

const String envText = '''# Database
DB_HOST=db.local
DB_PASSWORD="s3cret pass"  # rotated monthly
# OLD_PASSWORD=hunter2

# Mail
export MAIL_TOKEN=tok-123
''';

const String schemaText = '''{
  "type": "object",
  "required": ["name"],
  "properties": {
    "name": {"type": "string"},
    "port": {"type": "integer"}
  }
}''';

const String yamlText = '''# yaml-language-server: \$schema=service.schema.json
name: garden
port: eighty
paths:
  - /beds
  - /water
''';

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
  String path, {
  TomClipboardPort? clipboard,
}) async {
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
    clipboardPort: clipboard ?? _Clipboard(),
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

TextField _field(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(const Key('webwork-text-source')));

String _source(WidgetTester tester) => _field(tester).controller!.text;

/// Every string any [Text] or [EditableText] on screen draws.
Iterable<String> _screenText(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(find.byType(Text)))
        t.data ?? t.textSpan?.toPlainText() ?? '',
      for (final e in tester.widgetList<EditableText>(find.byType(EditableText)))
        e.controller.text,
    ];

void main() {
  setUp(() {
    _root = Directory.systemTemp.createTempSync('wonetesta13_');
    _file('notes/crlf.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('first\r\nsecond\r\n');
    _file('app.env').writeAsStringSync(envText);
    _file('service.yaml').writeAsStringSync(yamlText);
    _file('service.schema.json').writeAsStringSync(schemaText);
  });
  tearDown(() => _root.deleteSync(recursive: true));

  group('WONETESTA13-T text', () {
    test('WONETESTA13-T1: the line endings are named as the file has them '
        '[1012]', () {
      expect(webworkLineEndingsOf('a\nb\n'), 'LF');
      expect(webworkLineEndingsOf('a\r\nb\r\n'), 'CRLF');
      expect(webworkLineEndingsOf('a\r\nb\n'), 'Mixed LF and CRLF');
      expect(webworkLineEndingsOf('a'), 'No line breaks');
      expect(webworkEncodingLabel(TomTextEncoding.utf8Bom),
          'UTF-8 with BOM');
    });

    testWidgets('WONETESTA13-T2: a text file opens in the text editor, names '
        'its format, and Save writes CRLF back with only the typed bytes '
        '[1012]', (tester) async {
      final (state, host) = await _open(tester, 'notes/crlf.txt');
      expect(find.byKey(const Key('webwork-text-editor')), findsOneWidget);
      expect(
          tester.widget<Text>(find.byKey(const Key('webwork-text-format'))).data,
          'UTF-8 · CRLF');
      expect(find.byKey(const Key('webwork-text-gutter')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('webwork-text-source')),
          'first\r\nsecond, edited\r\n');
      await tester.pump();
      expect(host.isDirty(_tab(state)), isTrue);
      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await _real(tester);
      expect(_file('notes/crlf.txt').readAsBytesSync(),
          utf8.encode('first\r\nsecond, edited\r\n'));
    });

    testWidgets('WONETESTA13-T3: a file over the read-only limit opens '
        'read-only with the reason; a binary file is refused [1012]',
        (tester) async {
      _file('big.log').writeAsStringSync('x' * (forgeReadOnlyAbove + 1));
      _file('blob.bin').writeAsBytesSync([0, 1, 2, 0, 255]);
      final (state, _) = await _open(tester, 'big.log');
      expect(find.byKey(const Key('webwork-text-editor')), findsOneWidget);
      final field = tester.widget<TextField>(find.byKey(const Key('webwork-text-source')));
      expect(field.readOnly, isTrue);
      expect(find.textContaining('read-only'), findsWidgets);

      state.workspace.openFile(root: _root.path, path: 'blob.bin');
      await _real(tester);
      expect(find.text('This is not a text file, and there is no editor for '
          'it.'), findsOneWidget);
      expect(find.byKey(const Key('webwork-text-editor')), findsNothing);
    });
  });

  group('WONETESTA13-E .env', () {
    testWidgets('WONETESTA13-E1: the table opens with values hidden: sections '
        'as headings, active and commented-out entries told apart, no value '
        'on screen [1012]', (tester) async {
      await _open(tester, 'app.env');
      expect(find.byKey(const Key('webwork-env-editor')), findsOneWidget);
      final toggle = tester.widget<Switch>(
          find.byKey(const Key('webwork-env-show-values')));
      expect(toggle.value, isFalse);
      expect(find.text('Database'), findsOneWidget);
      expect(find.text('Mail'), findsOneWidget);
      expect(
          tester
              .widget<Checkbox>(
                  find.byKey(const Key('webwork-env-active-DB_HOST')))
              .value,
          isTrue);
      expect(
          tester
              .widget<Checkbox>(
                  find.byKey(const Key('webwork-env-active-OLD_PASSWORD')))
              .value,
          isFalse);
      expect(find.byKey(const Key('webwork-env-hidden-MAIL_TOKEN')),
          findsOneWidget);
      expect(
          tester
              .widget<Text>(
                  find.byKey(const Key('webwork-env-comment-DB_PASSWORD')))
              .data,
          '# rotated monthly');
      final shown = _screenText(tester).join('\n');
      for (final secret in ['db.local', 's3cret', 'hunter2', 'tok-123']) {
        expect(shown, isNot(contains(secret)), reason: secret);
      }
    });

    testWidgets('WONETESTA13-E2: Copy goes through the protected clipboard and '
        'the notice names the key only; Show reveals that one value [1012]',
        (tester) async {
      final clipboard = _Clipboard();
      final (state, _) = await _open(tester, 'app.env', clipboard: clipboard);
      await tester.tap(find.byKey(const Key('webwork-env-hidden-DB_PASSWORD')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-env-copy-DB_PASSWORD')));
      await _real(tester);
      expect(clipboard.placed, ['s3cret pass']);
      expect(state.protectedClipboard.state.armed, isTrue);
      expect(find.text('Copied the value of DB_PASSWORD.'), findsOneWidget);
      expect(_screenText(tester).join('\n'), isNot(contains('s3cret')));

      await tester.tap(find.byKey(const Key('webwork-env-hidden-DB_PASSWORD')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-env-show-DB_PASSWORD')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-env-value-DB_PASSWORD')),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-env-hidden-DB_HOST')),
          findsOneWidget, reason: 'Show reveals one value only');
      await tester.runAsync(state.protectedClipboard.clearNow);
    });

    testWidgets('WONETESTA13-E3: the raw view is masked and read-only while '
        'the switch is off, and the file itself while it is on [1012]',
        (tester) async {
      await _open(tester, 'app.env');
      await tester.tap(find.text('Raw'));
      await tester.pumpAndSettle();
      final masked = _source(tester);
      expect(masked, contains('DB_PASSWORD=•••  # rotated monthly'));
      expect(masked, contains('# OLD_PASSWORD=•••'));
      expect(masked, isNot(contains('s3cret')));
      expect(
          tester
              .widget<TextField>(find.byKey(const Key('webwork-text-source')))
              .readOnly,
          isTrue);
      await tester.tap(find.byKey(const Key('webwork-env-show-values')));
      await tester.pumpAndSettle();
      expect(_source(tester), envText);
    });

    testWidgets('WONETESTA13-E4: toggle, add, rename and delete each change '
        'only their line, and Save writes them [1012]', (tester) async {
      final (state, host) = await _open(tester, 'app.env');
      await tester.tap(find.byKey(const Key('webwork-env-active-OLD_PASSWORD')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('webwork-env-delete-DB_HOST')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('webwork-env-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('webwork-env-add-key')), 'NEW_KEY');
      await tester.enterText(
          find.byKey(const Key('webwork-env-add-value')), 'with space');
      await tester.tap(find.byKey(const Key('webwork-env-add-confirm')));
      await tester.pumpAndSettle();
      final key = find.descendant(
          of: find.byKey(const Key('webwork-env-key-MAIL_TOKEN')),
          matching: find.byType(EditableText));
      await tester.enterText(key, 'MAIL_SECRET');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      final labels = host.openSessionFor(_tab(state))!
          .history
          .map((e) => e.label)
          .join('\n');
      expect(labels, isNot(contains('hunter2')));
      expect(labels, isNot(contains('with space')));
      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await _real(tester);
      expect(
          _file('app.env').readAsStringSync(),
          '# Database\n'
          'DB_PASSWORD="s3cret pass"  # rotated monthly\n'
          'OLD_PASSWORD=hunter2\n'
          '\n'
          '# Mail\n'
          'export MAIL_SECRET=tok-123\n'
          'NEW_KEY="with space"\n');
    });

    testWidgets('WONETESTA13-E5: an unreadable line is reported by its number, '
        'never its text [1012]', (tester) async {
      _file('bad.env').writeAsStringSync('GOOD=1\nnot an entry secretword\n');
      await _open(tester, 'bad.env');
      expect(
          tester
              .widget<Text>(find.byKey(const Key('webwork-env-unreadable')))
              .data,
          'Not readable as an entry: line 2.');
      expect(_screenText(tester).join('\n'), isNot(contains('secretword')));
    });
  });

  group('WONETESTA13-R .env rename', () {
    testWidgets('WONETESTA13-R1: a key that cannot be one is refused without '
        'echoing what was typed, and the file is unchanged [1012]',
        (tester) async {
      final (state, host) = await _open(tester, 'app.env');
      final key = find.descendant(
          of: find.byKey(const Key('webwork-env-key-DB_HOST')),
          matching: find.byType(EditableText));
      await tester.enterText(key, 'pasted secret value');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.textContaining('DB_HOST was kept'), findsOneWidget);
      expect(find.textContaining('pasted secret value', findRichText: true),
          findsNothing,
          reason: 'only the reverted field may hold it, and it does not');
      expect(host.openSessionFor(_tab(state))!.text, envText);
    });
  });

  group('WONETESTA13-Y YAML', () {
    testWidgets('WONETESTA13-Y1: the tree beside the source; a node selects '
        'its range; a branch collapses [1012]', (tester) async {
      await _open(tester, 'service.yaml');
      expect(find.byKey(const Key('webwork-yaml-editor')), findsOneWidget);
      expect(find.byKey(const Key('webwork-yaml-tree')), findsOneWidget);
      expect(find.byKey(const Key('webwork-yaml-node-/paths/1')),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-yaml-node-/name')));
      await tester.pump();
      final field = tester.widget<TextField>(find.byKey(const Key('webwork-text-source')));
      final sel = field.controller!.selection;
      expect(yamlText.substring(sel.start, sel.end), 'garden');
      expect(field.focusNode!.hasFocus, isTrue,
          reason: 'the selection is drawn only in a focused field');
      await tester.tap(find.descendant(
          of: find.byKey(const Key('webwork-yaml-node-/paths')),
          matching: find.byIcon(Icons.expand_more)));
      await tester.pump();
      expect(find.byKey(const Key('webwork-yaml-node-/paths/1')),
          findsNothing);
    });

    testWidgets('WONETESTA13-Y2: the schema the file names finds the wrong '
        'type at its line; a fix in the source makes it valid [1012]',
        (tester) async {
      await _open(tester, 'service.yaml');
      expect(find.text('1 problem'), findsOneWidget);
      expect(find.byKey(const Key('webwork-yaml-issues')), findsOneWidget);
      expect(find.text('Line 3'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('webwork-text-source')),
          yamlText.replaceFirst('eighty', '80'));
      await _real(tester);
      expect(find.text('Valid'), findsOneWidget);
    });

    testWidgets('WONETESTA13-Y3: a parse error is shown at its line over the '
        'greyed tree of the last good parse [1012]', (tester) async {
      await _open(tester, 'service.yaml');
      await tester.enterText(find.byKey(const Key('webwork-text-source')),
          '$yamlText  bad: [unclosed\n');
      await _real(tester);
      expect(find.byKey(const Key('webwork-yaml-error')), findsOneWidget);
      expect(find.textContaining('Line '), findsWidgets);
      expect(find.text('Does not parse'), findsOneWidget);
      expect(find.byKey(const Key('webwork-yaml-node-/paths/1')),
          findsOneWidget, reason: 'the last good tree stays, greyed');
    });

    testWidgets('WONETESTA13-Y4: the todo editor\'s Source view is the YAML '
        'editor over the same file [1012]', (tester) async {
      _file('todos.garden.todo.yaml').writeAsStringSync(
          'quest: garden\ntodos:\n  - id: water\n    title: Water\n'
          '    description: Water the beds\n    status: not-started\n');
      await _open(tester, 'todos.garden.todo.yaml');
      expect(find.byKey(const Key('webwork-todo-file-editor')), findsOneWidget);
      await tester.tap(find.text('Source'));
      await _real(tester);
      expect(find.byKey(const Key('webwork-yaml-editor')), findsOneWidget);
      expect(find.byKey(const Key('webwork-yaml-node-/todos/0/id')),
          findsOneWidget);
    });
  });
}
