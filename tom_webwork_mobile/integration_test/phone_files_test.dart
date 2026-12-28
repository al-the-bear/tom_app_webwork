/// 07_woneb18 — file sections on a device (an iPhone, an iPad, an Android
/// phone; OR-12, OR-13 (c)): run with
/// `flutter test integration_test/phone_files_test.dart -d <device>`.
///
/// - PF-1: a PDF file section opens in PDFium — the library the build hook
///   bundled loads, the editor is offered first and opens the file;
/// - PF-2: the native *Open in another app* takes a copy of the hand-over
///   folder (the FileProvider shares it on Android): either an app takes it
///   (the chooser or the *Open in* menu is shown) or the device has none and
///   says so — never an error of the hand-over itself;
/// - PF-3: an office file's copy changed by another app comes back into its
///   section when the app returns to the foreground, as one edit.
/// - PF-4: a file a device app takes (an image: Photos on Android, the
///   *Open in* menu on iOS) is offered to it through the chooser — the
///   hand-over's path out, run last because the chooser covers the app.
///
/// Every run works in folders of its own and removes them at the end.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_pdf_pdfium/tom_forge_pdf_pdfium.dart'
    show ForgePdfEditor;
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_mobile/main.dart';
import 'package:tom_webwork_mobile/src/another_app.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

final _run = DateTime.now().toUtc().millisecondsSinceEpoch.toString();

late Directory _data;
late Directory _documents;
late String _handover;

/// A one-page PDF, its cross-reference table computed.
Uint8List _pdf() {
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R '
        '/Resources << /Font << /F1 5 0 R >> >> >>',
    '<< /Length 44 >>\nstream\nBT /F1 18 Tf 20 100 Td (Webwork) Tj ET\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(utf8.encode(out.toString()).length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = utf8.encode(out.toString()).length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return Uint8List.fromList(utf8.encode(out.toString()));
}

/// Pumps until [done] or the time is up.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

Future<WebworkAppState> _boot(
  WidgetTester tester, {
  WebworkOpenFileInAnotherApp open = webworkOpenFileInAnotherApp,
}) async {
  await tester.pumpWidget(
    WebworkMobileApp(
      key: UniqueKey(),
      dataDirectory: _data.path,
      documentsDirectory: _documents.path,
      auditLog: AgentMemoryAuditLog(),
      secrets: TomInMemorySecretStore(),
      handoverDirectory: _handover,
      openFileInAnotherApp: open,
      kitModules: webworkMobileKitModules,
    ),
  );
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  await _until(
    tester,
    () => app.settingsStorage?.state != WebworkSettingsStorageState.keyPending,
  );
  return app;
}

/// Opens a new bundle holding one file section [fileName] of [bytes];
/// answers the document's locator and the section's id.
Future<({String locator, String id})> _withFile(
  WidgetTester tester,
  WebworkAppState app,
  String fileName,
  Uint8List bytes,
) async {
  final locator = '${_documents.path}/files-$_run-$fileName.webwork.zip';
  final root = 'r-$_run-${fileName.hashCode.abs()}';
  final id = 'f-$_run-${fileName.hashCode.abs()}';
  final document = WebworkDocument.of(
    rootId: root,
    sections: [
      WebworkSection(
        id: root,
        headline: 'Files',
        type: WebworkBodyKind.container,
      ),
    ],
  );
  webworkAddFileSection(
    document,
    id: id,
    fileName: fileName,
    bytes: bytes,
    parentId: root,
  );
  await tester.runAsync(() => app.lifecycle.create(locator, document));
  final opened = (await tester.runAsync(() => app.lifecycle.open(locator)))!;
  app.workspace.openDocument(opened);
  await tester.pump();
  return (locator: locator, id: id);
}

Future<void> _shutDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await webworkInstallTextResources(
      'assets/resources/tom_webwork_mobile_en.json',
    );
    await webworkInstallAuthorization(
      'assets/resources/tom_webwork_mobile_auth.json',
    );
    final support = await getApplicationSupportDirectory();
    final documents = await getApplicationDocumentsDirectory();
    _data = Directory('${support.path}/pf-$_run')..createSync(recursive: true);
    _documents = Directory('${documents.path}/pf-$_run')
      ..createSync(recursive: true);
    // Where main() puts it: the app's cache, which the FileProvider shares.
    _handover = '${(await getTemporaryDirectory()).path}/handover';
  });

  tearDownAll(() async {
    if (_data.existsSync()) _data.deleteSync(recursive: true);
    if (_documents.existsSync()) _documents.deleteSync(recursive: true);
    await WebworkHandover.clear(_handover);
  });

  testWidgets('PF-1: a PDF file section opens in PDFium '
      '(${Platform.operatingSystem}) [1228]', (tester) async {
    final app = await _boot(tester);
    final file = await _withFile(tester, app, 'report.pdf', _pdf());
    final editors = (await tester.runAsync(
      () => app.fileEditorsFor(WebworkSectionTarget(file.locator, file.id)),
    ))!;
    expect(editors.first.id, 'pdf.pdfium');
    editors.first.open();
    // The editor shown, read through Forge's adapter (the kit's active
    // editor): the library the build hook bundled, and the file it opened.
    ForgePdfEditor? shown() => switch (app.areaLayout.activeEditor.value) {
      final ForgePdfEditor editor => editor,
      _ => null,
    };
    await _until(tester, () => shown() != null);
    final editor = shown()!;
    final library = editor.host.engineStatus;
    expect(library.isUsable, isTrue, reason: library.message);
    final controller = editor.controller;
    await _until(tester, () => controller.state.name != 'opening');
    expect(controller.state.name, 'open', reason: '${controller.failure}');
    expect(controller.info!.pageCount, 1);
    await _shutDown(tester);
  });

  testWidgets('PF-2: the native Open in another app takes the hand-over '
      'copy (${Platform.operatingSystem}) [1228]', (tester) async {
    final handover = WebworkHandover(folder: _handover);
    addTearDown(handover.dispose);
    final letter = WebworkAttachmentFile(
      name: 'letter.docx',
      mimeType: webworkMimeTypeOf('letter.docx'),
      bytes: Uint8List.fromList(utf8.encode('PK not a real docx')),
    );
    String? outcome;
    try {
      await handover.handOver(letter);
      outcome = 'an app was offered';
    } on StateError catch (error) {
      expect(error.message, startsWith('No app on this device opens'));
      outcome = 'no app on this device';
    } on PlatformException catch (error) {
      fail('the hand-over itself failed: ${error.code} ${error.message}');
    }
    // ignore: avoid_print — the outcome is the device's, recorded in the log
    print('PF-2 on ${Platform.operatingSystem}: $outcome');
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('PF-3: an office file changed by another app comes back into '
      'its section (${Platform.operatingSystem}) [1228]', (tester) async {
    final handed = <String>[];
    final app = await _boot(
      tester,
      open: (path, mimeType, title) async => handed.add(path),
    );
    final original = Uint8List.fromList(utf8.encode('PK original'));
    final file = await _withFile(tester, app, 'letter.docx', original);
    final document = app.workspace.documentAt(file.locator)!;
    final section = document.sections[file.id]!;
    final actions = app.attachmentActions! as WebworkAnotherAppActions;

    final messages = <String?>[];
    await tester.runAsync(
      () => actions.openInAnotherApp(
        (WebworkAttachmentFile(
          name: 'letter.docx',
          mimeType: webworkFileBody(section)!.mimeType,
          bytes: original,
        )),
        changed: (bytes) => messages.add(
          webworkTakeBackFileBytes(
            document: document,
            sectionId: file.id,
            bytes: bytes,
            host: app,
          ),
        ),
      ),
    );
    expect(handed.single, startsWith(_handover));

    // The other app saves into the copy; Webwork comes back.
    final changed = utf8.encode('PK changed by another app');
    File(handed.single).writeAsBytesSync(changed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _until(tester, () => messages.isNotEmpty);
    expect(webworkFileBody(document.sections[file.id]!)!.bytes, changed);
    expect(messages.single, contains('was saved into its section'));
    expect(document.dirty, isTrue);
    await _shutDown(tester);
  });

  testWidgets('PF-4: an image is offered to an app of the device '
      '(${Platform.operatingSystem}) [1228]', (tester) async {
    final handover = WebworkHandover(folder: _handover);
    // A 1×1 PNG.
    final png = base64.decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAF'
      'BQIAX8jx0gAAAABJRU5ErkJggg==',
    );
    await handover.handOver(
      WebworkAttachmentFile(
        name: 'picture.png',
        mimeType: 'image/png',
        bytes: Uint8List.fromList(png),
      ),
    );
  });
}
