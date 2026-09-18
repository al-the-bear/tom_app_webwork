/// The browser half of [downloadTextFile]'s conditional import: an anchor with
/// a `download` attribute over a blob URL.
library;

import 'dart:js_interop';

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
