/// woneprpd130 — the D2 §7 history is not handed to Forge in either direction.
///
/// Forge's `getUndoHistoryMetadata` is a persistence hook: on shutdown it
/// writes what the editor returns to `.forge/undo/` as plain JSON, and hands it
/// back through `restoreUndoHistoryMetadata` on the next open. D2 §7 keeps the
/// history in-session only, and a label can carry a headline out of an
/// encrypted container, so the adapter refuses both — while the labels stay
/// where D2 §7 keeps them, on the document's own stack.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locator = 'mem:/vault/doc.webwork.kdbx';
const _idRoot = 'd1300000-0000-4000-8000-000000000001';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ({WebworkAppState app, ForgeWebworkEditor editor}) hosted() {
    final keys = WebworkKeyController(
      provider: WebworkKeyProvider(),
      store: TomInMemoryKeyStore(),
    );
    final app = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
      keys: keys,
    );
    final document = WebworkDocument.of(rootId: _idRoot, sections: [
      WebworkSection(
        id: _idRoot,
        headline: 'Salaries 2027',
        type: WebworkSectionType.container,
      ),
    ]);
    app.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: document),
    );
    return (
      app: app,
      editor: ForgeWebworkEditor(app: app, documentLocator: _locator),
    );
  }

  test('WONEPRPD130-1: a history with entries hands Forge nothing to persist '
      '[0930]', () {
    final h = hosted();
    addTearDown(h.editor.dispose);
    final document = h.app.workspace.documents[_locator]!;
    document.updateHeadline(_idRoot, 'Salaries 2027 (draft)');
    final stack = h.app.undoFor(_locator)!;
    expect(stack.undoCount, 1);

    expect(
      h.editor.getUndoHistoryMetadata(),
      isNull,
      reason:
          'Forge would write it to .forge/undo/ in plain text; D2 §7 '
          'keeps the history in-session only',
    );

    // The labels are retained — on Webwork's stack, for Webwork to show.
    expect(stack.manager.nextUndoLabel, 'Rename section');
  });

  test('WONEPRPD130-2: a restore puts nothing back [0930]', () {
    final h = hosted();
    addTearDown(h.editor.dispose);
    final stack = h.app.undoFor(_locator)!;
    h.editor.restoreUndoHistoryMetadata([
      {'label': 'Rename section'},
      {'label': 'Run "Salaries 2027"'},
    ]);
    expect(stack.undoCount, 0);
    expect(
      stack.canUndo,
      isFalse,
      reason: 'a previous session\'s history is not this session\'s',
    );
  });
}
