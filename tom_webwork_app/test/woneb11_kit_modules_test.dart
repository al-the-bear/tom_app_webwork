/// 07_woneb11 — the desktop root's office and PDF editors (WF-1, WF-2):
/// Forge's LibreOfficeKit, PDFium and pdf.js modules, and the storage hook
/// that hands each editor the mount holding its file — a local file its
/// path, a document's file section a working copy.
@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_file_system/io.dart' show TomLocalFileSystem;
import 'package:tom_file_system/tom_file_system.dart' show TomMemoryFileSystem;
import 'package:tom_forge_office_lok/tom_forge_office_lok.dart'
    show
        ForgeOfficeLokModule,
        ForgeOfficePasswordHosts,
        TomOfficePasswordKeeper;
import 'package:tom_forge_pdf_pdfium/tom_forge_pdf_pdfium.dart'
    show ForgePdfiumModule;
import 'package:tom_forge_pdf_pdfjs/tom_forge_pdf_pdfjs.dart'
    show ForgePdfJsModule;
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart'
    show WebworkOfficePasswordHost;
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAppState _app() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [TomMemoryStorage(TomMemoryRemote())],
    ),
    keys: keys,
  );
}

void main() {
  test('WONEB11-R1: the desktop root adds LibreOfficeKit, PDFium and pdf.js '
      '[1227]', () {
    final app = _app();
    addTearDown(app.dispose);
    final modules = webworkDesktopKitModules(app);
    expect(modules[0], isA<ForgeOfficeLokModule>());
    expect(modules[1], isA<ForgePdfiumModule>());
    expect(modules[2], isA<ForgePdfJsModule>());
    final office = modules[0] as ForgeOfficeLokModule;
    expect(office.handles(Uri.parse('webwork-file:/d/s/letter.docx')), isTrue);
    expect(office.storageOf, same(webworkKitStorageOf));
    // 07_woneb17: the office editor asks the application's KDBX documents
    // for the passwords of their protected files and remembers them there;
    // wwtsm3: first, before the Tom Secrets Manager.
    final passwords = office.passwords! as ForgeOfficePasswordHosts;
    expect(passwords, isA<TomOfficePasswordKeeper>());
    final webwork = passwords.hosts.first as WebworkOfficePasswordHost;
    expect(webwork.app(), same(app));
  });

  test('WONEB11-R2: the storage hook answers from the mount holding the file '
      '[1227]', () {
    final folder = Directory.systemTemp.createTempSync('woneb11-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final local = TomLocalFileSystem(folder.path);
    final memory = TomMemoryFileSystem(root: Uri.parse('memory:/'));
    final joined = WebworkJoinedFileSystem([memory, local]);
    final onDisk = local.uriOf('letter.docx');
    final storage = webworkKitStorageOf(joined, onDisk)!;
    expect(storage.fileSystem, same(local));
    expect(storage.localPath, '${folder.path}/letter.docx');
    final inMemory = webworkKitStorageOf(joined, memory.uriOf('a.pdf'))!;
    expect(inMemory.fileSystem, same(memory));
    expect(inMemory.localPath, isNull);
    expect(webworkKitStorageOf(joined, Uri.parse('other:/x.pdf')), isNull);
  });
}
