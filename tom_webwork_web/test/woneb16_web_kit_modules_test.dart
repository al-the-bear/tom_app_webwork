/// 07_woneb16 — the browser root's PDF and office editors (OR-13 (c), FQ-4
/// (b)): the wiring, on the VM. The browser halves (pdf.js and ZetaOffice in
/// their iframes, a save written back into the section) run in Chrome:
/// `integration_test/woneb16_file_sections_web_test.dart`.
///
/// - W1: the modules: Forge's pdf.js adapter always; its ZetaOffice adapter
///   only when the build offers it (`WEBWORK_ZETAOFFICE`, legal L-2), and
///   then it opens an office file without asking;
/// - W2: the root registers them on its kit: a PDF file section's editor is
///   pdf.js and an office file section's ZetaOffice, each the default, on
///   the section's own file system without a local path;
/// - W3: without ZetaOffice (a release before L-2 is agreed) an office file
///   section offers no editor — *Save as*, the download, stays.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_forge_office_zetaoffice/tom_forge_office_zetaoffice.dart';
import 'package:tom_forge_pdf_pdfjs/tom_forge_pdf_pdfjs.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/main.dart';
import 'package:tom_webwork_web/src/kit_modules.dart';

const _locator = 'github:acme/office/notes/files.webwork.zip';
const _root = '16000000-0000-4000-9000-000000000001';
const _scan = '16000000-0000-4000-9000-000000000002';
const _letter = '16000000-0000-4000-9000-000000000003';

/// A document with a PDF and a DOCX file section, opened in [app].
void _openDocument(WebworkAppState app) {
  final document = WebworkDocument(rootId: _root)
    ..attachSection(
      WebworkSection(
        id: _root,
        headline: 'Files',
        type: WebworkBodyKind.container,
      ),
    );
  webworkAddFileSection(
    document,
    id: _scan,
    fileName: 'scan.pdf',
    bytes: Uint8List.fromList('%PDF-1.4'.codeUnits),
    parentId: _root,
  );
  webworkAddFileSection(
    document,
    id: _letter,
    fileName: 'letter.docx',
    bytes: Uint8List.fromList([0x50, 0x4b, 3, 4]),
    parentId: _root,
  );
  document.markClean();
  app.workspace.openDocument(
    WebworkOpenDocument(locator: _locator, document: document),
  );
}

Future<WebworkAppState> _pump(
  WidgetTester tester, {
  required bool zetaOffice,
}) async {
  await tester.pumpWidget(
    WebworkWebApp(
      auditLog: AgentMemoryAuditLog(),
      kitModules: () => webworkWebKitModules(zetaOffice: zetaOffice),
    ),
  );
  await tester.pump();
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  _openDocument(app);
  return app;
}

void main() {
  test('W1: pdf.js always, ZetaOffice only where the build offers it '
      '[1228]', () {
    expect(webworkWebOffersZetaOffice, isFalse, reason: 'no define here');
    final release = webworkWebKitModules();
    expect(release.map((m) => m.runtimeType), [ForgePdfJsModule]);
    final offered = webworkWebKitModules(zetaOffice: true);
    expect(offered.map((m) => m.runtimeType), [
      ForgePdfJsModule,
      ForgeZetaOfficeModule,
    ]);
    expect((offered.last as ForgeZetaOfficeModule).opensByDefault, isTrue);
  });

  testWidgets('W2: a PDF file section opens in pdf.js and an office one in '
      'ZetaOffice, on the section\'s file system [1228]', (tester) async {
    final app = await _pump(tester, zetaOffice: true);
    final pdf = (await tester.runAsync(
      () => app.fileEditorsFor(const WebworkSectionTarget(_locator, _scan)),
    ))!;
    expect(pdf.map((e) => e.id), [ForgePdfJsModule.pdfJsChoiceId]);
    expect(pdf.single.isDefault, isTrue);
    final office = (await tester.runAsync(
      () => app.fileEditorsFor(const WebworkSectionTarget(_locator, _letter)),
    ))!;
    expect(office.map((e) => e.id), [ForgeZetaOfficeModule.choiceId]);
    expect(office.single.isDefault, isTrue);

    final uri = app.sectionFiles.uriOfSection(_locator, _scan);
    final storage = webworkWebKitStorageOf(app.kitApi.fileSystem, uri)!;
    expect(storage.fileSystem, same(app.sectionFiles));
    expect(storage.localPath, isNull, reason: 'a browser has no local path');
    expect(storage.needsWorkingCopy, isTrue);
  });

  testWidgets('W3: without ZetaOffice an office file section offers no '
      'editor [1228]', (tester) async {
    final app = await _pump(tester, zetaOffice: false);
    final office = (await tester.runAsync(
      () => app.fileEditorsFor(const WebworkSectionTarget(_locator, _letter)),
    ))!;
    expect(office, isEmpty);
    final pdf = (await tester.runAsync(
      () => app.fileEditorsFor(const WebworkSectionTarget(_locator, _scan)),
    ))!;
    expect(pdf.map((e) => e.id), [ForgePdfJsModule.pdfJsChoiceId]);
  });
}
