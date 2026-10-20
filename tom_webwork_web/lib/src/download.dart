/// Handing a generated file to the browser, selected at compile time.
///
/// A browser build has no save panel and no path to write to; what it has is a
/// download, which is the same act seen from the other side — the user picks
/// where it lands, afterwards, in their own chrome. So the D9 §6.2 export's
/// host hook is satisfied here by triggering one.
///
/// The conditional import is the pattern `tom_core_storage`'s `web.dart` uses: a
/// library that imports `package:web` does not compile on the VM, so a
/// `flutter test` of this composition root would fail to load before asserting
/// anything.
library;

import 'download_stub.dart'
    if (dart.library.js_interop) 'download_web.dart';

/// Offers [content] to the user as a download named [fileName], returning the
/// name when the download was started and null when this process cannot.
String? downloadTextFile({
  required String fileName,
  required String content,
  required String mimeType,
}) =>
    downloadTextFileImpl(
      fileName: fileName,
      content: content,
      mimeType: mimeType,
    );
