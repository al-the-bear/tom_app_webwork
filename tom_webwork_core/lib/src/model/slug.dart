/// Human-readable part/entry naming: `<headline-slug>--<short-id>`.
///
/// File and entry names embed the section headline so humans can identify
/// sections by name, while references stay UUID-stable — the filename is
/// never the identity.
library;

/// Lowercase, ascii-safe slug of [headline]; empty headlines become "section".
String webworkSlugify(String headline) {
  final slug = headline
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  return slug.isEmpty ? 'section' : slug;
}

/// First 8 hex chars of the canonical UUID (`7f3c9e21-…` → `7f3c9e21`).
String webworkShortId(String uuid) => uuid.replaceAll('-', '').substring(0, 8);

/// Canonical section file name inside a bundle:
/// `<headline-slug>--<short-id>.webwork.yaml`.
String webworkSectionFileName(String uuid, String headline) =>
    '${webworkSlugify(headline)}--${webworkShortId(uuid)}.webwork.yaml';
