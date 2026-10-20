/// woneprpc102 — the hosted editor's undo/redo reach Webwork's history and
/// nothing else.
///
/// D12 §3.1 makes `{forge.edit.undo, forge.edit.redo}` the structural action
/// set of a hosted Webwork editor, and maps them to the D2 §7 model stack. The
/// failure this guards against is silent by construction: **Forge has two undo
/// entry points**, the standard action (routed by `DefaultShellApi` to the
/// active editor) and the application's own `edit.undo` menu item (which calls
/// `shellApi.undoManager.undo()` directly). An adapter that answered neither,
/// or that pushed shadow entries into Forge's manager, would leave a user
/// pressing undo and watching the document not change — or watching a *different*
/// editor change.
///
/// So the assertions come in pairs: the Webwork stack moved, **and** the Forge
/// manager did not.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_editors_shared/tom_editors_shared.dart';
// Prefixed: `tom_editors_shared` declares an `UndoEntry` of its own, and the
// one that matters here is the host manager's.
import 'package:tom_forge_core/tom_forge_undo.dart' as forge;
import 'package:tom_webwork_core/tom_webwork_core.dart';
// A non-default core entry point, which seam S26 permits here because
// `tom_webwork_forge` is a composition root: a Forge-hosted Webwork resolves
// P8 keys exactly as the standalone one does.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idText = '00000000-0000-4000-8000-000000000002';

WebworkAppState _buildApp() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
    id: _idRoot, headline: 'Root', type: WebworkSectionType.container),
    WebworkSection(
    id: _idText, headline: 'start', type: WebworkSectionType.text),
  ]);
  d.markClean();
  return d;
}

/// An app with [locator] open, plus the editor bound to it.
({WebworkAppState app, ForgeWebworkEditor editor, WebworkDocument document})
    _open(String locator) {
  final app = _buildApp();
  final document = _doc();
  app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: document));
  final editor =
      ForgeWebworkEditor(app: app, documentLocator: locator);
  return (app: app, editor: editor, document: document);
}

/// A Forge shell undo manager holding one entry, with a flag that flips if
/// anything ever undoes it.
({forge.DefaultUndoManager manager, List<String> ran}) _forgeManager() {
  final ran = <String>[];
  final manager = forge.DefaultUndoManager();
  manager.push(forge.UndoEntry(
    undo: () async => ran.add('forge-undo'),
    redo: () async => ran.add('forge-redo'),
    label: 'a host edit in some other editor',
  ));
  return (manager: manager, ran: ran);
}

void main() {
  group('WONEPRPC102 the hosted editor routes undo to the Webwork history', () {
    test('WONEPRPC102-1: undo reverses a Webwork mutation [0922]', () async {
      final h = _open('mem:one.webwork');
      addTearDown(h.editor.dispose);

      h.document.updateHeadline(_idText, 'edited');
      expect(h.editor.stateSnapshot.canUndo, isTrue,
          reason: 'the snapshot is what the shell reads for enablement, so a '
              'history the editor cannot see is a disabled button');

      expect(h.editor.executeAction(StandardEditingActions.undoActionId),
          isTrue);
      await Future<void>.delayed(Duration.zero);

      expect(h.document.sections[_idText]!.headline, 'start');
    });

    test('WONEPRPC102-2: and Forge\'s own manager is untouched [0922]',
        () async {
      // The failure the item names: undoing the host's last action while the
      // document sits unchanged. Both halves are asserted, because either one
      // alone is satisfiable by an adapter that does nothing at all.
      final h = _open('mem:one.webwork');
      addTearDown(h.editor.dispose);
      final forge = _forgeManager();
      addTearDown(forge.manager.dispose);

      h.document.updateHeadline(_idText, 'edited');
      h.editor.executeAction(StandardEditingActions.undoActionId);
      await Future<void>.delayed(Duration.zero);

      expect(h.document.sections[_idText]!.headline, 'start',
          reason: 'the document moved — so the undo was not merely swallowed');
      expect(forge.ran, isEmpty,
          reason: "the host's entry was not undone");
      expect(forge.manager.undoCount, 1,
          reason: "nor popped: the host's history is where it was");
      expect(forge.manager.redoCount, 0,
          reason: 'and nothing of ours was pushed into it either — a shadow '
              'entry would be a second record of one fact, and the two would '
              'diverge the first time Webwork\'s own undo button was used');
    });

    test('WONEPRPC102-3: redo re-applies it, through the same route [0922]',
        () async {
      final h = _open('mem:one.webwork');
      addTearDown(h.editor.dispose);
      final forge = _forgeManager();
      addTearDown(forge.manager.dispose);

      h.document.updateHeadline(_idText, 'edited');
      h.editor.executeAction(StandardEditingActions.undoActionId);
      await Future<void>.delayed(Duration.zero);
      expect(h.editor.stateSnapshot.canRedo, isTrue);

      expect(h.editor.executeAction(StandardEditingActions.redoActionId),
          isTrue);
      await Future<void>.delayed(Duration.zero);

      expect(h.document.sections[_idText]!.headline, 'edited');
      expect(forge.ran, isEmpty);
      expect(forge.manager.undoCount, 1);
    });

    test('WONEPRPC102-4: at the ends of the stack it declines [0922]',
        () async {
      final h = _open('mem:one.webwork');
      addTearDown(h.editor.dispose);

      // Nothing to undo: declined rather than reported as done, so the shell's
      // action bar and the return value agree.
      expect(h.editor.stateSnapshot.canUndo, isFalse);
      expect(h.editor.isActionEnabled(StandardEditingActions.undoActionId),
          isFalse);
      expect(h.editor.executeAction(StandardEditingActions.undoActionId),
          isFalse);

      h.document.updateHeadline(_idText, 'edited');
      expect(h.editor.isActionEnabled(StandardEditingActions.undoActionId),
          isTrue);
      expect(h.editor.isActionEnabled(StandardEditingActions.redoActionId),
          isFalse,
          reason: 'a fresh edit clears the redo stack');
    });

    test('WONEPRPC102-5: it advertises the structural set and only that [0922]',
        () {
      final h = _open('mem:one.webwork');
      addTearDown(h.editor.dispose);

      // Plus save since woneprpd126: the container is written by Webwork's
      // own store, so the host hands the save over instead of writing it.
      expect(h.editor.supportedActionIds, {
        StandardEditingActions.undoActionId,
        StandardEditingActions.redoActionId,
        StandardEditingActions.saveActionId,
      });
      expect(h.editor.capabilities.supportsUndoRedo, isTrue);
      expect(h.editor.capabilities.hasTextBuffer, isFalse);
      expect(h.editor.capabilities.supportsClipboard, isFalse);

      // An action outside the set is refused by both gates. `isActionEnabled`
      // is the one the shell reads; `executeAction` is what a direct caller
      // reaches, and an adapter that returned true there would report having
      // pasted.
      expect(h.editor.isActionEnabled(StandardEditingActions.pasteActionId),
          isFalse);
      h.document.updateHeadline(_idText, 'edited');
      expect(h.editor.executeAction(StandardEditingActions.pasteActionId),
          isFalse);
      expect(h.document.sections[_idText]!.headline, 'edited',
          reason: 'and refusing it changed nothing');
    });

    test('WONEPRPC102-6: the history is the *document\'s*, not the host\'s '
        '[0922]', () async {
      // Two documents open in one workspace, one editor each. §7 scopes a
      // history to a document, so an editor bound to one must not reach the
      // other — the same property the standalone shell has, and the one a
      // single host-level manager would destroy.
      final app = _buildApp();
      final a = _doc();
      final b = _doc();
      app.workspace
          .openDocument(WebworkOpenDocument(locator: 'mem:a.webwork', document: a));
      app.workspace
          .openDocument(WebworkOpenDocument(locator: 'mem:b.webwork', document: b));
      final editorA = ForgeWebworkEditor(app: app, documentLocator: 'mem:a.webwork');
      final editorB = ForgeWebworkEditor(app: app, documentLocator: 'mem:b.webwork');
      addTearDown(editorA.dispose);
      addTearDown(editorB.dispose);

      a.updateHeadline(_idText, 'a-edited');
      b.updateHeadline(_idText, 'b-edited');

      editorA.executeAction(StandardEditingActions.undoActionId);
      await Future<void>.delayed(Duration.zero);

      expect(a.sections[_idText]!.headline, 'start');
      expect(b.sections[_idText]!.headline, 'b-edited',
          reason: 'B kept its edit — the editors do not share a stack');
      expect(editorB.stateSnapshot.canUndo, isTrue,
          reason: "and B's history still holds it");
    });

    test('WONEPRPC102-7: the snapshot follows a replaced model [0922]',
        () async {
      // A §8.3 merge replaces the model without closing the document, and the
      // shell drops the stack with it. A cached handle would answer from a
      // history whose inverses name a model nobody is editing.
      final h = _open('mem:one.webwork');
      addTearDown(h.editor.dispose);
      h.document.updateHeadline(_idText, 'edited');
      expect(h.editor.stateSnapshot.canUndo, isTrue);

      final replacement = _doc();
      h.app.workspace.openDocument(WebworkOpenDocument(
          locator: 'mem:one.webwork', document: replacement));

      expect(h.editor.stateSnapshot.canUndo, isFalse,
          reason: 'an empty history after a model swap is the truthful one');
      expect(h.editor.executeAction(StandardEditingActions.undoActionId),
          isFalse);
    });

    test('WONEPRPC102-8: a host markClean clears nothing — only a store '
        'save does (woneprpd126) [0930]', () {
      // Forge calls markClean after IT has written an editor's content, and it
      // never writes Webwork's. Clearing the model here would report unsaved
      // work as saved, and be a second way to clear what the store clears.
      final h = _open('mem:one.webwork');
      addTearDown(h.editor.dispose);

      h.document.updateHeadline(_idText, 'edited');
      expect(h.document.dirty, isTrue);
      expect(h.editor.isDirty.value, isTrue,
          reason: "Forge's tab indicator reads this listenable");

      h.editor.markClean();
      expect(h.document.dirty, isTrue, reason: 'nothing was written');
      expect(h.editor.isDirty.value, isTrue,
          reason: 'the indicator tells the truth rather than what was asked');
    });
  });

  test('WONEPRPC102-10: the adapter reaches no host undo manager at all '
      '[0922]', () {
    // The "Forge's manager is untouched" claim above is an assertion about an
    // ABSENCE, and an absence has no behavioural mutant: nothing in this
    // package refers to a host manager, so there is no line to break. What is
    // checkable is the structural fact underneath it — the adapter does not
    // name the bridge, so it cannot use it, and adding the name is the change
    // that would have to happen first.
    //
    // Comments are stripped before matching, deliberately: the class doc
    // comment *explains* the decision and names every one of these, and a
    // guard that forbade the explanation would be a guard that deleted the
    // reason for itself.
    final lib = Directory('lib');
    final files = lib
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(files, isNotEmpty,
        reason: 'the walk found no source, so the check below guards nothing');

    final offending = <String>[];
    for (final file in files) {
      for (final (index, line) in _stripComments(file.readAsStringSync())) {
        for (final banned in const [
          'notifyTextEdit',
          'ShellEditorIntegration',
          'UndoManager',
          'undoManager',
        ]) {
          if (line.contains(banned)) {
            offending.add('${file.path}:${index + 1} names $banned');
          }
        }
      }
    }
    expect(offending, isEmpty,
        reason: 'the adapter drives the D2 §7 stack and nothing else. A '
            'reference to the host manager — or to the integration that '
            'bridges into it — is the first step of the shadow history this '
            'design rejects: ${offending.join("; ")}');
  });

  testWidgets('WONEPRPC102-9: buildMain renders the standalone pane [0922]',
      (tester) async {
    // §2.2: the same widget tree the standalone app renders. A Forge-specific
    // fork of the UI is the thing this assertion exists to notice.
    final h = _open('mem:one.webwork');
    addTearDown(h.editor.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: h.editor.buildMain)),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(WebworkEditorPane), findsOneWidget);
  });
}

/// [source] as `(lineIndex, line)` pairs with `//` comments removed.
///
/// Crude on purpose — it does not understand strings — because the question is
/// "does any *code* line mention this name", and a name inside a string literal
/// in this package would be as much of a finding as one outside it.
Iterable<(int, String)> _stripComments(String source) sync* {
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final slash = lines[i].indexOf('//');
    yield (i, slash < 0 ? lines[i] : lines[i].substring(0, slash));
  }
}
