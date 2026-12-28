/// The kit modules of the browser application (webwork 07_woneb16; OR-13
/// (c), FQ-4 (b)): a document's PDF file sections open in Forge's pdf.js
/// editor, on pdf.js from the application's own assets; office file sections
/// in Forge's ZetaOffice editor, ZetaOffice in an iframe of the page, with
/// the file's download as the fallback when it fails in use.
///
/// ZetaOffice is loaded from allotropia's CDN, whose use by a third-party
/// application is to be agreed with allotropia before a release offers it
/// (legal L-2; tom_forge `zetacdn1_allo-agree-cdn-use-with-allotropia`).
/// Until then a build offers it only with
/// `--dart-define=WEBWORK_ZETAOFFICE=true`; a release keeps *Save as* (the
/// download) for an office file.
library;

import 'package:tom_file_session/tom_file_session.dart' show TomDocumentStorage;
import 'package:tom_file_system/tom_file_system.dart' show TomFileSystem;
import 'package:tom_forge_kit/tom_forge_kit.dart' show ForgeKitModule;
import 'package:tom_forge_office_zetaoffice/tom_forge_office_zetaoffice.dart'
    show ForgeZetaOfficeModule;
import 'package:tom_forge_pdf_pdfjs/tom_forge_pdf_pdfjs.dart'
    show ForgePdfJsModule;
import 'package:tom_webwork_ui/tom_webwork_ui.dart'
    show WebworkJoinedFileSystem, webworkInPackageScope;

import 'download.dart';

/// Whether this build offers ZetaOffice for office files: only with
/// `--dart-define=WEBWORK_ZETAOFFICE=true` until allotropia agreed to the
/// CDN use (legal L-2).
const webworkWebOffersZetaOffice = bool.fromEnvironment('WEBWORK_ZETAOFFICE');

/// The kit modules of the browser application: Forge's pdf.js adapter, and
/// its ZetaOffice adapter when [zetaOffice] (default
/// [webworkWebOffersZetaOffice]), each constructed under its package's name,
/// with Webwork's storage hook.
List<ForgeKitModule> webworkWebKitModules({
  bool zetaOffice = webworkWebOffersZetaOffice,
}) => [
  webworkInPackageScope(
    'tom_forge_pdf_pdfjs',
    () => ForgePdfJsModule(
      openExternal: webworkWebOpenUri,
      storageOf: webworkWebKitStorageOf,
    ),
  ),
  if (zetaOffice)
    webworkInPackageScope(
      'tom_forge_office_zetaoffice',
      // The one office editor of this application: it opens an office file
      // without asking which editor.
      () => ForgeZetaOfficeModule(
        openExternal: webworkWebOpenUri,
        storageOf: webworkWebKitStorageOf,
        opensByDefault: true,
      ),
    ),
];

/// Where a file of the kit's file system is stored, for the PDF and office
/// editors: in the mount of Webwork's joined file system that holds it (a
/// file section's own file system), read and written through it — a browser
/// has no local paths.
TomDocumentStorage? webworkWebKitStorageOf(TomFileSystem fileSystem, Uri uri) =>
    TomDocumentStorage.inFileSystem(
      fileSystem is WebworkJoinedFileSystem
          ? fileSystem.mountOf(uri) ?? fileSystem
          : fileSystem,
      uri,
    );

/// Opens a link of a document in a new tab of the browser.
Future<void> webworkWebOpenUri(Uri uri) async {
  if (!openUrlInTab(uri)) {
    throw StateError('the browser did not open a tab for $uri');
  }
}
