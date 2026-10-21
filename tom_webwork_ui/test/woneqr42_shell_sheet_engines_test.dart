/// woneqr42 — the shell owns one D7 §2.3 engine registry and feeds it its
/// open documents: opening a document follows it, the render scope hands the
/// registry to every body, an edit in one open document recalculates the
/// sheets of another that read it, and closing a document unfollows it.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idHomeRoot = '00000000-0000-4000-8000-000000004200';
const _idHost = '00000000-0000-4000-8000-000000004201';
const _idOtherRoot = '00000000-0000-4000-8000-000000004210';
const _idReader = '00000000-0000-4000-8000-000000004211';
const _home = 'home.webwork';
const _other = 'other.webwork';

WebworkDocument _document(String rootId, WebworkSection sheet) =>
    WebworkDocument.of(rootId: rootId, sections: [
      WebworkSection(
        id: rootId,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: [WebworkChild(ref: WebworkRef(sectionId: sheet.id))],
      ),
      sheet,
    ]);

WebworkSection _sheet(String id, Map<String, Object?> cells) => WebworkSection(
      id: id,
      headline: 'Sheet',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'},
        ],
        'cells': cells,
      },
    );

void main() {
  testWidgets(
    'WONEQR42-U1: the shell follows its open documents in one registry, and an '
    'edit in one recalculates a sheet of another [1003]',
    (tester) async {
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
      addTearDown(state.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: state,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );

      final home = _document(_idHomeRoot, _sheet(_idHost, {
        'A1': {'value': 2},
      }));
      final other = _document(_idOtherRoot, _sheet(_idReader, {
        'A1': {'formula': "='$_home#$_idHost'!A1*2"},
      }));
      state.workspace
        ..openDocument(WebworkOpenDocument(locator: _home, document: home))
        ..openDocument(WebworkOpenDocument(locator: _other, document: other));
      await tester.pumpAndSettle();

      expect(state.renderScopeFor(home).sheetEngines, same(state.sheetEngines));
      final reader =
          state.sheetEngines.engineFor(other.sections[_idReader]!)!;
      expect(reader.valueOf(CellAddress.parse('A1')), const FormulaNumber(4));

      webworkWriteContent(home.sections[_idHost]!, {
        'columns': [
          {'key': 'A'},
        ],
        'cells': {
          'A1': {'value': 5},
        },
      });
      expect(reader.valueOf(CellAddress.parse('A1')), const FormulaNumber(10));

      state.workspace.closeDocument(_home);
      await tester.pumpAndSettle();
      expect(reader.valueOf(CellAddress.parse('A1')), FormulaError.ref,
          reason: 'a closed document is no longer read');
      expect(state.sheetEngines.engineFor(home.sections[_idHost]!), isNull);
    },
  );
}
