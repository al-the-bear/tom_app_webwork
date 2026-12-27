/// 07_woneb11 — the desktop root's office and PDF editors (WF-1, WF-2):
/// Forge's LibreOfficeKit, PDFium and pdf.js modules, and the storage hook
/// that hands each editor the mount holding its file — a local file its
/// path, a document's file section a working copy.
@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_file_system/io.dart' show TomLocalFileSystem;
import 'package:tom_file_system/tom_file_system.dart' show TomMemoryFileSystem;
import 'package:tom_forge_office_lok/tom_forge_office_lok.dart'
    show ForgeOfficeLokModule;
import 'package:tom_forge_pdf_pdfium/tom_forge_pdf_pdfium.dart'
    show ForgePdfiumModule;
import 'package:tom_forge_pdf_pdfjs/tom_forge_pdf_pdfjs.dart'
    show ForgePdfJsModule;
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart'
    show WebworkJoinedFileSystem;

void main() {
  test('WONEB11-R1: the desktop root adds LibreOfficeKit, PDFium and pdf.js '
      '[1227]', () {
    final modules = webworkDesktopKitModules();
    expect(modules[0], isA<ForgeOfficeLokModule>());
    expect(modules[1], isA<ForgePdfiumModule>());
    expect(modules[2], isA<ForgePdfJsModule>());
    final office = modules[0] as ForgeOfficeLokModule;
    expect(office.handles(Uri.parse('webwork-file:/d/s/letter.docx')), isTrue);
    expect(office.storageOf, same(webworkKitStorageOf));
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
