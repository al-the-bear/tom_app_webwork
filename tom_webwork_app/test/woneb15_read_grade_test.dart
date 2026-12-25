// webwork 05d_woneb15 — the standalone shell holds a document read-only while
// its section editor is graded `read` through the installed adapter
// (app_webwork/_agent_guidelines/ui_authorization.md § The grades of a
// Webwork editor).
//
// The policy grades `tom_webwork_ui.editors.richtextEditor` read; the root's
// own registrations draw the production rich-text body. Typing and the
// structure actions leave the document as it is, searching and copying go
// on, and editing comes back when the policy grades the editor full again.
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show TomAuthState, TomAuthorization;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_rich_text_editor/appflowy.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_export/tom_webwork_export.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const _authAsset = 'assets/resources/tom_webwork_app_auth.json';
const _editor = 'tom_webwork_ui.editors.richtextEditor';
const _locator = 'woneb15.webwork';
const _idRoot = 'b1510000-0000-4000-8000-000000000001';
const _idText = 'b1510000-0000-4000-8000-000000000002';

/// An asset bundle answering one asset from memory.
class _OneAsset extends CachingAssetBundle {
  _OneAsset(this.path, this.text);

  final String path;
  final String text;

  @override
  Future<ByteData> load(String key) async {
    if (key != path) throw StateError('no asset $key');
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
  }
}

/// Installs the root's catalogue with a policy grading [_editor] [grade]
/// for every role, as a root's `auth_policy.yaml` would.
Future<void> _install(WidgetTester tester, String grade) async {
  final catalogue =
      jsonDecode(File(_authAsset).readAsStringSync()) as Map<String, dynamic>;
  await tester.runAsync(
    () => webworkInstallAuthorization(
      _authAsset,
      bundle: _OneAsset(
        _authAsset,
        jsonEncode({
          ...catalogue,
          'policy': {
            'roles': {
              '*': {
                'fallback': 'default',
                'paths': {_editor: grade},
              },
            },
          },
        }),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

WebworkDocument _doc() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkBodyKind.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _idText))],
    ),
    WebworkSection(
      id: _idText,
      headline: 'Notes',
      type: WebworkBodyKind.richtext,
      categories: const ['draft'],
      content: const {
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Hello world'},
              ],
            },
          },
        ],
      },
    ),
  ],
);

Future<WebworkAppState> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );
  addTearDown(state.dispose);
  registerWebworkContentViews(state);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(
          body: WebworkResourcesScope(child: WebworkShell()),
        ),
      ),
    ),
  );
  state.workspace.openDocument(
    WebworkOpenDocument(locator: _locator, document: _doc()),
  );
  state.workspace.openSection(locator: _locator, sectionId: _idText);
  await tester.pumpAndSettle();
  return state;
}

AppFlowyEditor _body(WidgetTester tester) =>
    tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor));

/// Types [text] at the end of the first paragraph, as the editor package
/// types: one transaction on the body's editor state.
Future<void> _type(WidgetTester tester, String text) async {
  final editor = _body(tester).editorState;
  final node = editor.document.root.children.first;
  final offset = node.delta?.length ?? 0;
  await editor.apply(editor.transaction..insertText(node, offset, text));
  await tester.pumpAndSettle();
}

String _stored(WebworkAppState state) {
  final blocks =
      state.workspace.documents[_locator]!.sections[_idText]!.content['blocks']
          as List;
  final data = (blocks.first as Map)['data'] as Map;
  return ((data['delta'] as List).first as Map)['insert'] as String;
}

/// Records what reaches the platform clipboard.
List<String> _captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      if (call.method == 'Clipboard.getData') return {'text': ''};
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

WebworkActionFocus _focus(WebworkAppState state) => WebworkActionFocus.at(
  state,
  const WebworkSectionTarget(_locator, _idText),
);

void main() {
  tearDown(TomAuthorization.reset);

  testWidgets('WONEB15-R1: the rich-text editor graded read through the '
      'installed adapter holds its document read-only; search and copy go '
      'on; editing comes back at full', (tester) async {
    final copied = _captureClipboard(tester);
    final state = await _open(tester);
    expect(state.isReadOnly(_locator), isFalse);
    expect(_body(tester).editable, isTrue);

    await _install(tester, 'read');
    expect(TomAuthorization.resolveAuth(_editor), TomAuthState.read);
    expect(state.isReadOnly(_locator), isTrue);

    // Typing: the body is drawn without editing, and an edit made in its
    // editor state is not written to the section.
    expect(_body(tester).editable, isFalse);
    await _type(tester, ' and more');
    expect(_stored(state), 'Hello world');
    expect(state.workspace.isDirty(_locator), isFalse);

    // The structure actions and every other action that changes the
    // document are unavailable with the read grade's reason.
    final focus = _focus(state);
    final changing = [
      for (final action in webworkActions)
        if (action.changesDocument && action.appliesTo(focus)) action,
    ];
    expect(
      changing.map((a) => a.id),
      containsAll([
        webworkExtractId,
        webworkInlineId,
        webworkInsertReferenceId,
        webworkNewSectionId,
      ]),
    );
    for (final action in changing) {
      expect(action.offeredAt(state, focus), isFalse, reason: action.id);
      expect(
        action.unavailable(state, focus),
        webworkReadOnlyReason(),
        reason: action.id,
      );
    }
    // The frame offers no category change.
    expect(find.byKey(const Key('webwork-frame-category-add')), findsNothing);
    final document = state.workspace.documents[_locator]!;
    expect(document.sections.length, 2);
    expect(document.sections[_idText]!.categories, ['draft']);

    // Searching the open set.
    final hits = state.search.query(const WebworkSearchQuery(text: 'Hello'));
    expect(hits.map((e) => e.sectionId), contains(_idText));

    // Selecting and copying the body.
    await tester.tap(
      find.textContaining('Hello world', findRichText: true).first,
    );
    await tester.pumpAndSettle();
    final meta = Platform.isMacOS ? LogicalKeyboardKey.meta : null;
    for (final key in [LogicalKeyboardKey.keyA, LogicalKeyboardKey.keyC]) {
      await tester.sendKeyDownEvent(meta ?? LogicalKeyboardKey.control);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(meta ?? LogicalKeyboardKey.control);
      await tester.pumpAndSettle();
    }
    expect(copied.join(), contains('Hello world'));
    expect(_stored(state), 'Hello world');

    // Full again: editing comes back.
    await _install(tester, 'full');
    expect(state.isReadOnly(_locator), isFalse);
    expect(_body(tester).editable, isTrue);
    await _type(tester, ' again');
    expect(_stored(state), 'Hello world again');
    expect(
      webworkActions
          .firstWhere((a) => a.id == webworkNewSectionId)
          .unavailable(state, _focus(state)),
      isNot(webworkReadOnlyReason()),
    );
  });
}
