/// 07_woneb16 — a document's PDF and office file sections in the browser
/// (OR-13 (c), FQ-4 (b)), through the browser root's kit modules
/// (`webworkWebKitModules`): pdf.js from the application's own assets and
/// ZetaOffice from allotropia's CDN, each in an iframe of the page.
///
/// - WEB-PDF: a PDF file section opens in Forge's pdf.js editor, takes a
///   highlight, and its save writes the section (one undo step);
/// - WEB-OFFICE: an office file section opens in Forge's ZetaOffice editor,
///   which asks before ZetaOffice is loaded; agreed, ZetaOffice shows the
///   document in its iframe and a save writes the section — or, where it
///   fails (no cross-origin isolation, no network), the tab offers the file's
///   download.
///
/// Run in Chrome, with a chromedriver of the installed Chrome's version
/// listening on port 4444 (`tom_pdf_pdfjs`'s `_agent_guidelines/build.md`
/// says how to get one):
///
/// ```sh
/// flutter drive --driver=test_driver/integration_test.dart \
///   --target=integration_test/woneb16_file_sections_web_test.dart \
///   -d web-server --browser-name=chrome --headless \
///   --web-header=Cross-Origin-Opener-Policy=same-origin \
///   --web-header=Cross-Origin-Embedder-Policy=credentialless
/// ```
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_forge_kit/editor_state.dart' show StandardEditingActions;
import 'package:tom_forge_kit/tom_forge_kit.dart' show ForgeEditor;
import 'package:tom_forge_office_zetaoffice/tom_forge_office_zetaoffice.dart';
import 'package:tom_forge_pdf_pdfjs/tom_forge_pdf_pdfjs.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_office_zetaoffice/web.dart';
import 'package:tom_pdf_editor/testing.dart' show buildSamplePdf;
import 'package:tom_pdf_pdfjs/tom_pdf_pdfjs.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/src/kit_modules.dart';
import 'package:web/web.dart' as web;

const _locator = 'mem:/office/notes/files.webwork.zip';
const _root = '16000000-0000-4000-9000-0000000000a1';
const _scan = '16000000-0000-4000-9000-0000000000a2';
const _letter = '16000000-0000-4000-9000-0000000000a3';
const _sampleText = 'Webwork browser sample';

/// A small, valid DOCX made here: one paragraph saying [_sampleText].
Uint8List _sampleDocx() {
  const types =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '</Types>';
  const rels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';
  const document =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body><w:p><w:r><w:t>$_sampleText</w:t></w:r></w:p></w:body>'
      '</w:document>';
  final archive = Archive()
    ..addFile(ArchiveFile.string('[Content_Types].xml', types))
    ..addFile(ArchiveFile.string('_rels/.rels', rels))
    ..addFile(ArchiveFile.string('word/document.xml', document));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// A session with a document holding a PDF and a DOCX file section, its kit
/// with the browser root's modules (ZetaOffice offered).
WebworkAppState _session() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [TomMemoryStorage(TomMemoryRemote())],
    ),
    keys: keys,
  );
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
    bytes: buildSamplePdf(pages: 2),
    parentId: _root,
  );
  webworkAddFileSection(
    document,
    id: _letter,
    fileName: 'letter.docx',
    bytes: _sampleDocx(),
    parentId: _root,
  );
  document.markClean();
  app.workspace.openDocument(
    WebworkOpenDocument(locator: _locator, document: document),
  );
  final kit = webworkKitApi(app);
  for (final module in webworkWebKitModules(zetaOffice: true)) {
    kit.registerModule(module);
  }
  app.kitApi = kit;
  return app;
}

/// The bytes of the file section [id].
Future<Uint8List> _bytesOf(WebworkAppState app, String id) async {
  final section = app.workspace.documents[_locator]!.sections[id]!;
  final body = webworkFileBody(section)!;
  return body.bytes ??
      (await app.workspace.documents[_locator]!.assets.assets[body.assetId]!
          .bytes());
}

/// Opens the file section [id] in its default editor and shows the editor.
Future<ForgeEditor> _open(
  WidgetTester tester,
  WebworkAppState app,
  String id,
) async {
  final editors = await app.fileEditorsFor(WebworkSectionTarget(_locator, id));
  expect(editors.first.isDefault, isTrue);
  editors.first.open();
  final uri = app.sectionFiles.uriOfSection(_locator, id);
  final editor = app.kitApi.state.openEditors.lastWhere((e) => e.uri == uri);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: Scaffold(body: Builder(builder: editor.buildMain)),
      ),
    ),
  );
  return editor;
}

/// Pumps until [done], at most [timeout].
Future<void> _waitFor(
  WidgetTester tester,
  bool Function() done,
  String what, {
  Duration timeout = const Duration(seconds: 60),
  String Function()? state,
}) async {
  final end = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(end)) {
      fail(
        'timed out waiting for $what${state == null ? '' : ' (${state()})'}',
      );
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The pdf.js page's test hooks (`forgeBridge.test`): the iframe is of the
/// application's own origin, so its window is reachable from here (running a
/// script in it is refused by its Content-Security-Policy).
JSObject? _pdfTestHooks() {
  final frames = web.document.querySelectorAll('iframe');
  for (var i = 0; i < frames.length; i++) {
    final frame = frames.item(i) as web.HTMLIFrameElement;
    final window = frame.contentWindow;
    if (window == null) continue;
    final bridge = (window as JSObject)['forgeBridge'];
    if (bridge == null) continue;
    final hooks = (bridge as JSObject)['test'];
    if (hooks != null) return hooks as JSObject;
  }
  return null;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await webworkInstallTextResources(
      'assets/resources/tom_webwork_web_en.json',
    );
    await webworkInstallAuthorization(
      'assets/resources/tom_webwork_web_auth.json',
    );
  });

  testWidgets('WEB-PDF: a PDF file section opens in pdf.js, takes a highlight '
      'and is saved into its section', (tester) async {
    final app = _session();
    final editor = await _open(tester, app, _scan) as ForgePdfJsEditor;
    final c = editor.controller;
    String state() => '${c.state.name}, ${c.failure}';
    expect(c.mode, TomPdfJsMode.components, reason: 'the browser route');
    await _waitFor(
      tester,
      () => c.state == TomPdfJsState.open || c.state == TomPdfJsState.failed,
      'the PDF to open',
      state: state,
    );
    expect(c.state, TomPdfJsState.open, reason: '${c.failure}');
    expect(c.documentUri!.scheme, 'blob');

    // A highlight: the tool chosen, text selected, pdf.js's own "highlight
    // selection" (what a mouse-up over text does).
    await _waitFor(tester, () => _pdfTestHooks() != null, 'the test hooks');
    await c.setTool(TomPdfJsTool.highlight);
    await tester.pump(const Duration(milliseconds: 300));
    await _waitFor(
      tester,
      () =>
          (_pdfTestHooks()!.callMethod<JSBoolean?>(
            'selectText'.toJS,
            1.toJS,
            20.toJS,
          ))?.toDart ??
          false,
      'text selected on page 1',
    );
    _pdfTestHooks()!.callMethod<JSAny?>('highlightSelection'.toJS);
    await _waitFor(tester, () => c.isDirty, 'the highlight', state: state);

    final before = await _bytesOf(app, _scan);
    expect(editor.executeAction(StandardEditingActions.saveActionId), isTrue);
    await _waitFor(
      tester,
      () => c.generation >= 1 && !c.isDirty,
      'the save and reopen',
      state: state,
    );
    expect(c.conflict, isNull);
    final after = await _bytesOf(app, _scan);
    expect(String.fromCharCodes(after.take(5)), '%PDF-');
    expect(after.length, greaterThan(before.length), reason: 'annotated');
    expect(app.workspace.isDirty(_locator), isTrue);
    expect(app.historyFor(_locator)?.canUndo, isTrue);
    await tester.pumpWidget(const SizedBox());
    await c.close();
  });

  testWidgets('WEB-OFFICE: an office file section opens in ZetaOffice in an '
      'iframe, or offers the file\'s download when ZetaOffice fails', (
    tester,
  ) async {
    final app = _session();
    TomZetaOfficeWebFiles.resetAgreement();
    final editor = await _open(tester, app, _letter) as ForgeZetaOfficeEditor;
    final c = editor.controller;
    String state() => '${c.state.name}, ${c.error}, "${c.statusText}"';
    await _waitFor(
      tester,
      () => c.state != TomZetaOfficeState.checking,
      'the prompt',
      state: state,
    );
    // Nothing is loaded before the user agrees; the download is offered.
    expect(c.state, TomZetaOfficeState.needsDownload, reason: state());
    expect(c.offersDownload, isTrue);
    expect(c.pageUri, isNull);

    await c.download(); // the user agrees
    await _waitFor(
      tester,
      () =>
          c.state == TomZetaOfficeState.open ||
          c.state == TomZetaOfficeState.failed,
      'ZetaOffice to show the document, or to fail',
      timeout: const Duration(minutes: 4),
      state: state,
    );
    if (c.state == TomZetaOfficeState.failed) {
      // Where ZetaOffice cannot run, the tab offers the file instead.
      expect(c.offersDownload, isTrue, reason: state());
      expect(await c.downloadFile(), isTrue);
    } else {
      expect(c.pageUri!.queryParameters['doc'], startsWith('blob:'));
      expect(await c.readForTest(), contains(_sampleText));
      await c.editForTest('Edited in Webwork. ');
      await _waitFor(tester, () => c.isDirty, 'the edit', state: state);
      final before = await _bytesOf(app, _letter);
      expect(editor.executeAction(StandardEditingActions.saveActionId), isTrue);
      // The save runs until the bytes are written (the dirty flag clears
      // earlier, when the page reports its store()).
      expect(c.state, TomZetaOfficeState.saving);
      await _waitFor(
        tester,
        () => c.state == TomZetaOfficeState.open,
        'the save to be written',
        state: state,
      );
      expect(c.isDirty, isFalse);
      final after = await _bytesOf(app, _letter);
      final text = utf8.decode(
        ZipDecoder().decodeBytes(after).findFile('word/document.xml')!.content
            as List<int>,
      );
      expect(text, contains('Edited in Webwork.'));
      expect(after, isNot(equals(before)));
      expect(app.historyFor(_locator)?.canUndo, isTrue);
    }
    await tester.pumpWidget(const SizedBox());
    await c.close();
  });
}
