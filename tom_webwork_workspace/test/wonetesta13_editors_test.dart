/// wonetesta13 — D36 §9: the text, `.env` and YAML editors as the shell
/// hosts them. The editors' own behaviour is `tom_file_editors`'s FILE-ED-*;
/// what is held here is Webwork's wiring: a text file opens in the text
/// editor and the shell's Save writes CRLF back, the §6.5 limits and the
/// binary refusal, the `.env` Copy reaching the app's protected clipboard,
/// the shell's Save writing the `.env` edits, a YAML file in Forge's YAML
/// editor with its history reached by the shell's Undo, and the todo
/// editor's Source view being the file's YAML text over the same session.
@Timeout(Duration(seconds: 120))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_file_session/tom_file_session.dart';
import 'package:tom_yaml_editor/tom_yaml_editor.dart';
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
    testWidgets('WONETESTA13-T2: a text file opens in the text editor, names '
        'its format, and Save writes CRLF back with only the typed bytes '
        '[1012]', (tester) async {
      final (state, host) = await _open(tester, 'notes/crlf.txt');
      expect(find.byKey(const Key('tom-text-editor')), findsOneWidget);
      expect(
          tester.widget<Text>(find.byKey(const Key('tom-text-format'))).data,
          'UTF-8 · CRLF');
      expect(find.byKey(const Key('tom-text-gutter')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('tom-text-source')),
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
      expect(find.byKey(const Key('tom-text-editor')), findsOneWidget);
      final field = tester.widget<TextField>(find.byKey(const Key('tom-text-source')));
      expect(field.readOnly, isTrue);
      expect(find.textContaining('read-only'), findsWidgets);

      state.workspace.openFile(root: _root.path, path: 'blob.bin');
      await _real(tester);
      expect(find.text('This is not a text file, and there is no editor for '
          'it.'), findsOneWidget);
      expect(find.byKey(const Key('tom-text-editor')), findsNothing);
    });
  });

  group('WONETESTA13-E .env', () {
    testWidgets('WONETESTA13-E2: Copy goes through the protected clipboard and '
        'the notice names the key only; Show reveals that one value [1012]',
        (tester) async {
      final clipboard = _Clipboard();
      final (state, _) = await _open(tester, 'app.env', clipboard: clipboard);
      await tester.tap(find.byKey(const Key('tom-env-hidden-DB_PASSWORD')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-env-copy-DB_PASSWORD')));
      await _real(tester);
      expect(clipboard.placed, ['s3cret pass']);
      expect(state.protectedClipboard.state.armed, isTrue);
      expect(find.text('Copied the value of DB_PASSWORD.'), findsOneWidget);
      expect(_screenText(tester).join('\n'), isNot(contains('s3cret')));

      await tester.tap(find.byKey(const Key('tom-env-hidden-DB_PASSWORD')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-env-show-DB_PASSWORD')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tom-env-value-DB_PASSWORD')),
          findsOneWidget);
      expect(find.byKey(const Key('tom-env-hidden-DB_HOST')),
          findsOneWidget, reason: 'Show reveals one value only');
      await tester.runAsync(state.protectedClipboard.clearNow);
    });

    testWidgets('WONETESTA13-E4: toggle, add, rename and delete each change '
        'only their line, and Save writes them [1012]', (tester) async {
      final (state, host) = await _open(tester, 'app.env');
      await tester.tap(find.byKey(const Key('tom-env-active-OLD_PASSWORD')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tom-env-delete-DB_HOST')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tom-env-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('tom-env-add-key')), 'NEW_KEY');
      await tester.enterText(
          find.byKey(const Key('tom-env-add-value')), 'with space');
      await tester.tap(find.byKey(const Key('tom-env-add-confirm')));
      await tester.pumpAndSettle();
      final key = find.descendant(
          of: find.byKey(const Key('tom-env-key-MAIL_TOKEN')),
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

  });

  group('WONETESTA13-Y YAML', () {
    testWidgets('WONETESTA13-Y1: a YAML file opens in Forge\'s YAML editor; an '
        'edit there dirties the tab, Save writes it, and the shell\'s Undo '
        'is the editor\'s [1012]', (tester) async {
      final (state, host) = await _open(tester, 'service.yaml');
      expect(find.byKey(const Key('webwork-yaml-editor')), findsOneWidget);
      expect(find.byType(YamlSchemaEditor), findsOneWidget);
      final tab = state.workspace.activeItem! as WebworkFileTab;
      final file = host.yamlFileFor(tab);
      expect(file.text, yamlText);
      expect(host.isDirty(tab), isFalse, reason: 'opening writes nothing');
      final edited = yamlText.replaceFirst('name: garden', 'name: orchard');
      expect(edited, isNot(yamlText));
      file.controller.editSource(
          edited, TextSelection.collapsed(offset: edited.length));
      await tester.pump();
      expect(host.isDirty(tab), isTrue);
      await tester.tap(find.byKey(const Key('webwork-action-save')));
      await _real(tester);
      expect(_file('service.yaml').readAsStringSync(), edited);
      await tester.tap(find.byKey(const Key('webwork-action-undo')));
      await _real(tester);
      expect(file.text, yamlText);
      expect(host.isDirty(tab), isTrue);
    });

    testWidgets('WONETESTA13-Y4: the todo editor\'s Source view is the file\'s '
        'YAML text over the same session [1012]', (tester) async {
      _file('todos.garden.todo.yaml').writeAsStringSync(
          'quest: garden\ntodos:\n  - id: water\n    title: Water\n'
          '    description: Water the beds\n    status: not-started\n');
      await _open(tester, 'todos.garden.todo.yaml');
      expect(find.byKey(const Key('tom-todo-file-editor')), findsOneWidget);
      await tester.tap(find.text('Source'));
      await _real(tester);
      expect(find.byKey(const Key('tom-todo-file-source')), findsOneWidget);
      expect(find.textContaining('id: water', findRichText: true),
          findsWidgets);
    });
  });
}
