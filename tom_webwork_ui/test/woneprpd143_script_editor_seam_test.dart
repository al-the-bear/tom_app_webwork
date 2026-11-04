/// woneprpd143 — the seam that mounts D33 §3's analyzer-backed editor.
///
/// The shell never names `tom_dart_editor`; a root supplies a
/// [WebworkScriptSourceEditor] and the section body mounts its session. What
/// these tests hold is that the body stays the owner of everything woneprpc108
/// established — every edit written through the mutation API, the body taken
/// back when it changes underneath, the §5.4 jump — whichever surface shows,
/// that diagnostics are advisory and gate nothing, and that an editor that
/// declines or fails leaves the §3.7 field.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;
import 'woneprpc108_script_surface_test.dart'
    show buildState, host, idScript, pumpRunning;

/// A session that records what the body asked of it.
class _Session implements WebworkScriptEditorSession {
  _Session(this.request);

  final _Open request;
  final List<String> replaced = [];
  final List<(int, int)> revealed = [];
  bool disposed = false;

  @override
  Widget build(BuildContext context) =>
      const SizedBox(key: Key('fake-analyzed-editor'), height: 200);

  @override
  void replaceSource(String source) => replaced.add(source);

  @override
  void revealLine(int line, int column) => revealed.add((line, column));

  @override
  void dispose() => disposed = true;
}

typedef _Open = ({
  String initialSource,
  bool readOnly,
  WebworkHistoryCommandSink? history,
  ValueChanged<String> onChanged,
  ValueChanged<List<WebworkScriptDiagnostic>> onDiagnostics,
  VoidCallback onUnavailable,
});

class _Editor implements WebworkScriptSourceEditor {
  _Editor({this.decline = false, this.fail = false});

  final bool decline;
  final bool fail;
  final List<_Session> sessions = [];

  @override
  WebworkScriptEditorSession? open({
    required String initialSource,
    required bool readOnly,
    required WebworkHistoryCommandSink? history,
    required ValueChanged<String> onChanged,
    required ValueChanged<List<WebworkScriptDiagnostic>> onDiagnostics,
    required VoidCallback onUnavailable,
  }) {
    if (fail) throw StateError('no summaries on this platform');
    if (decline) return null;
    final session = _Session((
      initialSource: initialSource,
      readOnly: readOnly,
      history: history,
      onChanged: onChanged,
      onDiagnostics: onDiagnostics,
      onUnavailable: onUnavailable,
    ));
    sessions.add(session);
    return session;
  }
}

Future<WebworkAppState> _mount(
  WidgetTester tester, {
  WebworkScriptSourceEditor? editor,
  WebworkScriptHost? scriptHost,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = buildState(host: scriptHost);
  state.scriptSourceEditor = editor;
  addTearDown(state.dispose);
  await tester.pumpWidget(host(state));
  await tester.pumpAndSettle();
  return state;
}

WebworkSection _section(WebworkAppState state) =>
    state.workspace.documents['a.webwork']!.sections[idScript]!;

String _source(WebworkAppState state) => const WebworkScriptCodec()
    .scriptFromContent(_section(state).content)
    .source;

void main() {
  testWidgets(
    'WONEPRPD143-U1: the root\'s editor is mounted, and every edit is '
    'written at once',
    (tester) async {
      final editor = _Editor();
      final state = await _mount(tester, editor: editor);

      expect(find.byKey(const Key('fake-analyzed-editor')), findsOneWidget);
      expect(find.byKey(const Key('webwork-script-source')), findsNothing);
      final session = editor.sessions.single;
      expect(session.request.initialSource, 'int main() => 1;');

      session.request.onChanged('int main() => 2;');
      expect(
        _source(state),
        'int main() => 2;',
        reason: 'no debounce: a save now carries the edit',
      );
      session.request.onChanged('int main() => 3;');
      expect(_source(state), 'int main() => 3;');
      expect(
        session.replaced,
        isEmpty,
        reason: 'its own edit is not reflected back at it',
      );

      // D6 §4: the editor's undo is the document's history, the only one.
      final history = session.request.history!;
      expect(history.canUndo, isTrue);
      await history.undo();
      await tester.pump();
      expect(_source(state), 'int main() => 2;');
      expect(session.replaced.last, 'int main() => 2;',
          reason: 'what the undo wrote comes back to the editor');
    },
  );

  testWidgets('WONEPRPD143-U2: a change underneath is handed to the editor', (
    tester,
  ) async {
    final editor = _Editor();
    final state = await _mount(tester, editor: editor);
    const WebworkScriptCodec().storeScriptInSection(
      _section(state),
      const WebworkScript(source: 'void main() {}'),
    );
    await tester.pumpAndSettle();
    expect(editor.sessions.single.replaced, ['void main() {}']);
  });

  testWidgets('WONEPRPD143-U3: diagnostics are shown as advisory, and Run is '
      'unaffected by them', (tester) async {
    final editor = _Editor();
    final scriptHost = FakeScriptHost();
    final state = await _mount(tester, editor: editor, scriptHost: scriptHost);
    editor.sessions.single.request.onDiagnostics(const [
      WebworkScriptDiagnostic(
        line: 1,
        column: 5,
        message: "Undefined name 'fromSplicedSection'.",
        severity: 'ERROR',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-script-diagnostics')), findsOneWidget);
    expect(find.textContaining('advisory'), findsOneWidget);

    // Run, through the frame bar, as a user would.
    await tester.tap(find.byKey(const Key('webwork-action-script')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-script-run')));
    await pumpRunning(tester);
    expect(
      scriptHost.runs,
      hasLength(1),
      reason: 'a red squiggle neither disables nor delays Run (§5.3)',
    );
    scriptHost.finish();
    await tester.pumpAndSettle();
    expect(state.scripts.resultFor('a.webwork', idScript), isNotNull);
  });

  testWidgets('WONEPRPD143-U4: a diagnostic or a frame jump moves the editor', (
    tester,
  ) async {
    final editor = _Editor();
    await _mount(tester, editor: editor);
    final session = editor.sessions.single;
    session.request.onDiagnostics(const [
      WebworkScriptDiagnostic(
        line: 1,
        column: 7,
        message: 'Bad.',
        severity: 'ERROR',
      ),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('webwork-script-diagnostics-toggle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('1:7 Bad.'));
    expect(session.revealed, [(1, 7)]);
  });

  testWidgets('WONEPRPD143-U5: an editor that declines leaves the §3.7 field', (
    tester,
  ) async {
    await _mount(tester, editor: _Editor(decline: true));
    expect(find.byKey(const Key('webwork-script-source')), findsOneWidget);
  });

  testWidgets('WONEPRPD143-U6: an editor that throws while opening does too', (
    tester,
  ) async {
    await _mount(tester, editor: _Editor(fail: true));
    expect(find.byKey(const Key('webwork-script-source')), findsOneWidget);
  });

  testWidgets(
    'WONEPRPD143-U7: a session that fails after it opened hands over to the '
    '§3.7 field, over the source as it stands',
    (tester) async {
      final editor = _Editor();
      final state = await _mount(tester, editor: editor);
      final session = editor.sessions.single;
      session.request.onChanged('int main() => 9;');
      session.request.onUnavailable();
      await tester.pumpAndSettle();

      expect(session.disposed, isTrue);
      expect(find.byKey(const Key('fake-analyzed-editor')), findsNothing);
      final field = tester.widget<TextField>(
        find.byKey(const Key('webwork-script-source')),
      );
      expect(field.controller!.text, 'int main() => 9;');
      expect(_source(state), 'int main() => 9;');
      expect(editor.sessions, hasLength(1), reason: 'and it is not retried');
    },
  );

  test(
    'WONEPRPD143-U8: STATIC — the shell names no editor and no interpreter',
    () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final sources = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      for (final banned in [
        'tom_dart_editor',
        'tom_d4rt',
        'tom_editors_shared',
      ]) {
        expect(pubspec, isNot(contains(banned)), reason: 'pubspec: $banned');
        expect(
          sources,
          isNot(contains('package:$banned/')),
          reason: 'lib/: $banned',
        );
      }
    },
  );
}
