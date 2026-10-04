/// [id] in the canonical form of format spec §2.3: lower case, when it is a
/// UUID.
///
/// Readers treat UUIDs case-insensitively and normalize them on load (§2.3),
/// so case is never an identity difference — a manifest key `7F3C…` binds the
/// file whose `id:` reads `7f3c…`. Only a value of UUID shape is touched: an id
/// that is not a UUID is returned as written, because lower-casing it would
/// make two ids the document keeps apart into one.
String webworkCanonicalSectionId(String id) =>
    _uuidShape.hasMatch(id) ? id.toLowerCase() : id;

/// Whether [value] has the UUID shape of format spec §2.3 (any case).
///
/// A shape check, not a version check: Webwork mints v4 UUIDs and derives v5
/// ones (a GitHub comment written outside Webwork, D11 §6.3), and both are
/// identities. What it refuses is an id that is not a UUID at all.
bool webworkIsUuid(String value) => _uuidShape.hasMatch(value);

final _uuidShape = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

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

  /// A reference to [sectionId] **in the same document** — the form nine
  /// callers in ten want.
  ///
  /// Seam S2 asks for one factory per package rather than ad-hoc literal
  /// construction, so that D26's widening of a reference to three fields is a
  /// small diff instead of a survey. A named constructor is that factory: a
  /// caller outside `tom_webwork_core` never names the field list, and a field
  /// added here reaches every one of them without touching a line.
  const WebworkRef.section(this.sectionId) : documentLocator = null;

  /// Whether this reference points into the same document.
  bool get isInternal => documentLocator == null;

  /// Encodes to the canonical `[locator]#uuid` string.
  String encode() => '${documentLocator ?? ''}#$sectionId';

  /// Parses a `[locator]#uuid` reference string (format spec §4.1).
  ///
  /// The string splits at the **last** `#`, so a locator may itself hold one.
  /// A missing `#` or an empty UUID part is a [FormatException]. The UUID part
  /// is normalized to canonical lower case ([webworkCanonicalSectionId], §2.3).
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
      sectionId: webworkCanonicalSectionId(id),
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
