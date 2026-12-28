/// The off-web half of [downloadTextFile]'s conditional import.
///
/// Reached only where there is no browser: a `flutter test` of this package on
/// the VM. Null — "this process could not offer the file" — is the accurate
/// answer, and it is the same value the browser half returns if a download is
/// refused, so the caller has one case to handle rather than two.
library;

import 'dart:typed_data';

String? downloadTextFileImpl({
  required String fileName,
  required String content,
  required String mimeType,
}) =>
    null;

String? downloadBytesImpl({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
}) =>
    null;

bool openBytesInTabImpl({required Uint8List bytes, required String mimeType}) =>
    false;

bool openUrlInTabImpl(Uri url) => false;
