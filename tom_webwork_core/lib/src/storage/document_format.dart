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
}
