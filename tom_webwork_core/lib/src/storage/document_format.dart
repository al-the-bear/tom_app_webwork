import 'package:archive/archive.dart';

import '../store/bundle_store.dart';

/// The three on-disk Webwork serializations a document can take
/// (strategy §2.1, spec_app_shell §4). One in-memory [WebworkDocument] model
/// serializes to any of them; the user picks per document.
enum WebworkDocumentFormat {
  /// `mydoc.webwork/` — a directory of per-section YAML files. Plaintext.
  folderBundle('.webwork'),

  /// `mydoc.webwork.zip` — the same bundle layout as a ZIP archive. Plaintext.
  zipBundle('.webwork.zip'),

  /// `mydoc.webwork.kdbx` — encrypted KDBX container. Holds password sections.
  kdbx('.webwork.kdbx');

  /// The canonical locator suffix for this format.
  final String extension;

  const WebworkDocumentFormat(this.extension);

  /// Whether this format encrypts at rest and can hold password sections
  /// (KDBX only, P7).
  bool get isEncrypted => this == WebworkDocumentFormat.kdbx;

  /// Whether the container is a directory of parts rather than a single file.
  ///
  /// This is the distinction storage backends care about: a directory bundle
  /// commits many paths at once, a single-file artifact commits its whole self.
  bool get isDirectory => this == WebworkDocumentFormat.folderBundle;

  /// Detects the format from a locator's suffix. The longer `.webwork.zip` /
  /// `.webwork.kdbx` suffixes are tested before the bare `.webwork` directory
  /// suffix so they are not misread as folder bundles.
  static WebworkDocumentFormat fromLocator(String locator) {
    final lower = locator.toLowerCase();
    if (lower.endsWith(WebworkDocumentFormat.kdbx.extension)) {
      return WebworkDocumentFormat.kdbx;
    }
    if (lower.endsWith(WebworkDocumentFormat.zipBundle.extension)) {
      return WebworkDocumentFormat.zipBundle;
    }
    if (lower.endsWith(WebworkDocumentFormat.folderBundle.extension)) {
      return WebworkDocumentFormat.folderBundle;
    }
    throw FormatException(
      'Locator "$locator" has no recognized Webwork extension '
      '(${WebworkDocumentFormat.values.map((f) => f.extension).join(', ')}).',
    );
  }

  /// The single-file form [bytes] are, when [locator] names one and the bytes
  /// agree — D12 §2.1's content probe. Null otherwise.
  ///
  /// **The extension selects, the bytes confirm.** Every store resolves its
  /// form from the locator ([fromLocator]), so a Webwork container without its
  /// extension cannot be opened however its bytes read, and claiming it would
  /// open a tab that fails. A file whose extension says one form and whose
  /// bytes say another is refused rather than guessed at.
  ///
  /// * `.webwork.zip` — a ZIP (`PK\x03\x04`) that holds the bundle manifest,
  ///   so an ordinary archive with the wrong name is not claimed.
  /// * `.webwork.kdbx` — the KDBX signature (`0x9AA2D903`, `0xB54BFB67`). The
  ///   `webwork.*` meta custom data that tells a Webwork container from a
  ///   KeePass database is inside the **encrypted** body, so no probe can read
  ///   it; it is checked when the store opens the file, which refuses a
  ///   container without it. What keeps a plain KeePass database out of Webwork
  ///   here is the extension: one named `*.kdbx` is never claimed.
  ///
  /// A directory bundle has no bytes and is never answered here.
  static WebworkDocumentFormat? probe(String locator, List<int> bytes) {
    final WebworkDocumentFormat format;
    try {
      format = fromLocator(locator);
    } on FormatException {
      return null;
    }
    switch (format) {
      case WebworkDocumentFormat.folderBundle:
        return null;
      case WebworkDocumentFormat.zipBundle:
        if (!_startsWith(bytes, _zipSignature)) return null;
        try {
          final archive = ZipDecoder().decodeBytes(bytes);
          return archive.findFile(WebworkBundleStore.manifestFileName) == null ? null : format;
        } on Object {
          return null;
        }
      case WebworkDocumentFormat.kdbx:
        return _startsWith(bytes, _kdbxSignature) ? format : null;
    }
  }

  static const _zipSignature = [0x50, 0x4B, 0x03, 0x04];

  /// `0x9AA2D903` then `0xB54BFB67`, little-endian, as a KDBX file begins.
  static const _kdbxSignature = [0x03, 0xD9, 0xA2, 0x9A, 0x67, 0xFB, 0x4B, 0xB5];

  static bool _startsWith(List<int> bytes, List<int> prefix) {
    if (bytes.length < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (bytes[i] != prefix[i]) return false;
    }
    return true;
  }
}
