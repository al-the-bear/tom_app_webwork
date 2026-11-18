/// wonecmpc31 — Forge's undo conformance harness run on a Webwork section
/// editor (`ForgeWebworkSectionEditor`) over a `script` section, whose body
/// is text: one history per document, dirty against the saved state, undo
/// and redo through Forge's `forge.edit.*`, a split copy showing the same
/// history.
///
/// The section is the one the subject types into; the document's D2 §7
/// history is the one the harness undoes. A save is what Webwork's store does
/// when its write lands — it brings the document level with what is stored
/// (`WebworkDocument.markClean`) — so the subject saves that way: the harness
/// runs in a widget test's fake clock, where no file is written.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_forge_ui_testing/tom_forge_ui_testing.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locator = 'mem:/vault/conformance.webwork.zip';
const _root = 'c3100000-0000-4000-8000-000000000101';
const _script = 'c3100000-0000-4000-8000-000000000102';

class _Subject extends ForgeUndoSubject {
  _Subject(String savedText) {
    app = webworkForgeDefaultApp(WebworkForgeHosting.fresh());
    final document = WebworkDocument.of(
      rootId: _root,
      sections: [
        WebworkSection(
          id: _root,
          headline: 'Root',
          type: WebworkSectionType.container,
          children: const [WebworkChild(ref: WebworkRef(sectionId: _script))],
        ),
        WebworkSection(
          id: _script,
          headline: 'Report',
          type: WebworkSectionType.script,
          content: {'language': 'dart', 'source': savedText},
        ),
      ],
    );
    app.workspace.openDocument(
      WebworkOpenDocument(locator: _locator, document: document),
    );
    editor = ForgeWebworkSectionEditor(
      app: app,
      documentLocator: _locator,
      sectionId: _script,
    );
  }

  late final WebworkAppState app;

  @override
  late final ForgeWebworkSectionEditor editor;

  WebworkDocument get _document => app.workspace.documentAt(_locator)!;

  @override
  String textOf(WidgetTester tester) =>
      _document.sections[_script]!.content['source'] as String;

  /// What the save flow does once the store's write landed: the store
  /// brings the document level, and the flow tells the workspace.
  @override
  Future<void> saved() async {
    _document.markClean();
    app.workspace.documentSaved(_locator);
  }

  @override
  void dispose() {
    editor.dispose();
    app.dispose();
  }
}

void main() {
  runForgeUndoConformance(
    'ForgeWebworkSectionEditor (script section)',
    _Subject.new,
    skip: const {
      ForgeUndoCheck.replaceContentClearsHistory:
          'A Webwork document is not replaced by text: content that changed '
          'on disk arrives as a D28 merge, an entry of this history (D2 §7).',
    },
  );
}
