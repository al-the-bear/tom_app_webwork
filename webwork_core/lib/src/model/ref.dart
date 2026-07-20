/// Unified section-reference format: `[<document-locator>]#<section-uuid>`.
///
/// The reference string is byte-identical across the three container formats
/// (folder bundle, ZIP bundle, KDBX). An empty locator means "same document".
class WebworkRef {
  /// Locator of the referenced document, or `null` for the same document.
  ///
  /// Only the container extension of the locator differs between formats
  /// (`.webwork` / `.webwork.zip` / `.webwork.kdbx`); the fragment never does.
  final String? documentLocator;

  /// The stable UUID of the referenced section.
  final String sectionId;

  const WebworkRef({this.documentLocator, required this.sectionId});

  /// Whether this reference points into the same document.
  bool get isInternal => documentLocator == null;

  /// Encodes to the canonical `[locator]#uuid` string.
  String encode() => '${documentLocator ?? ''}#$sectionId';

  /// Parses a canonical `[locator]#uuid` reference string.
  static WebworkRef parse(String ref) {
    final hash = ref.lastIndexOf('#');
    if (hash < 0) {
      throw FormatException('Webwork reference has no "#" fragment: "$ref"');
    }
    final locator = ref.substring(0, hash);
    final id = ref.substring(hash + 1);
    if (id.isEmpty) {
      throw FormatException('Webwork reference has an empty section id: "$ref"');
    }
    return WebworkRef(
      documentLocator: locator.isEmpty ? null : locator,
      sectionId: id,
    );
  }

  /// Returns an internal (`#uuid`) variant of this reference.
  WebworkRef toInternal() => WebworkRef(sectionId: sectionId);

  /// Returns an external variant pointing into [locator].
  WebworkRef toExternal(String locator) =>
      WebworkRef(documentLocator: locator, sectionId: sectionId);

  @override
  bool operator ==(Object other) =>
      other is WebworkRef &&
      other.documentLocator == documentLocator &&
      other.sectionId == sectionId;

  @override
  int get hashCode => Object.hash(documentLocator, sectionId);

  @override
  String toString() => encode();
}
