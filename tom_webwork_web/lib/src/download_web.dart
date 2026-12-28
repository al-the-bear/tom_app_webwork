/// The browser half of [downloadTextFile]'s conditional import: an anchor with
/// a `download` attribute over a blob URL.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

String? downloadTextFileImpl({
  required String fileName,
  required String content,
  required String mimeType,
}) {
  final blob = web.Blob(
    [content.toJS].toJS,
    web.BlobPropertyBag(type: mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = fileName;
  // Not appended to the document: a synthetic click on a detached anchor
  // starts the download in every engine this build targets, and an element
  // added to the tree is one that has to be removed again on every path,
  // including the one where `click()` throws.
  anchor.click();
  // Revoked immediately: the download has already taken its own reference to
  // the blob, and a URL left alive pins the whole string in memory for the
  // life of the document.
  web.URL.revokeObjectURL(url);
  return fileName;
}

String? downloadBytesImpl({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
}) {
  final url = web.URL.createObjectURL(
    web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType)),
  );
  (web.document.createElement('a') as web.HTMLAnchorElement
        ..href = url
        ..download = fileName)
      .click();
  web.URL.revokeObjectURL(url);
  return fileName;
}

bool openBytesInTabImpl({required Uint8List bytes, required String mimeType}) {
  final url = web.URL.createObjectURL(
    web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType)),
  );
  final opened = web.window.open(url, '_blank');
  // Kept alive for a minute: the new tab reads the blob after this returns,
  // and revoking at once would show it an empty page.
  Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
  return opened != null;
}

bool openUrlInTabImpl(Uri url) =>
    web.window.open(url.toString(), '_blank') != null;
