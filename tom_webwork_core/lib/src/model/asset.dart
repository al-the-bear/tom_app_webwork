/// Webwork's images as assets: the D21 §2.3 image kinds and MIME types, the
/// asset ids a document's sections reference, and the `webwork_image` block's
/// rules.
///
/// The content-addressed store itself — identity by SHA-256, deduplication,
/// verification on first read, live / historical / missing resolution, the
/// ceiling at ingest — is `tom_core_storage`'s [TomAssetStore], and its two
/// layouts are `tom_core_storage`'s [TomAssetBundleLayout] (format spec §5.6)
/// and `tom_kdbx_store`'s `TomKdbxAssetEntry` (§6.6). A document's store is
/// [WebworkDocument.assets], built over [webworkAssetTypes].
library;

import 'package:tom_core_storage/tom_core_storage.dart';

import 'rich_text_sets.dart';
import 'section.dart';

/// How a D21 asset is rendered (§2.3): a raster, or an SVG.
enum WebworkAssetKind {
  bitmap,
  vector;

  static WebworkAssetKind? tryParse(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// The asset types a Webwork document accepts (format spec §5.6:
/// `png/jpg/gif/bmp/webp/svg`), with the file extension and the
/// [WebworkAssetKind] each implies.
const webworkAssetTypes = TomAssetTypes({
  'image/png': (extension: 'png', kind: 'bitmap'),
  'image/jpeg': (extension: 'jpg', kind: 'bitmap'),
  'image/gif': (extension: 'gif', kind: 'bitmap'),
  'image/bmp': (extension: 'bmp', kind: 'bitmap'),
  'image/webp': (extension: 'webp', kind: 'bitmap'),
  'image/svg+xml': (extension: 'svg', kind: 'vector'),
});

/// The asset ids [sections] reference through `webwork_image` blocks — the
/// §3.3 live set when given the live sections.
///
/// A walk over the whole content tree rather than a rich-text projection, so
/// a block is counted wherever a body nests one: the rule is "referenced by a
/// live section", and a reference the walk missed is an asset the next save
/// would retire while a block still names it.
Set<String> webworkReferencedAssetIds(Iterable<WebworkSection> sections) {
  final ids = <String>{};
  void walk(Object? node) {
    if (node is Map) {
      if (node['type'] == WebworkBlockType.image.wire) {
        final data = node['data'] ?? node['attributes'];
        final asset = data is Map ? data['asset'] : null;
        if (asset is String && asset.isNotEmpty) ids.add(asset);
      }
      for (final value in node.values) {
        walk(value);
      }
    } else if (node is List) {
      for (final value in node) {
        walk(value);
      }
    }
  }

  for (final section in sections) {
    walk(section.content);
  }
  return ids;
}

/// What is wrong with a `webwork_image` block's attributes, or null when they
/// satisfy D21 §2.2.
///
/// Exactly one of `asset` / `url`; `kind` is `bitmap` or `vector`; a `url` is
/// absolute http(s); a vector image is an embedded asset (§2.3 — an external
/// URL is always a bitmap in 1.0). `width`, `height` and `align` are not
/// checked: §2.2 clamps them and never invalidates the node for them.
///
/// The answer decides only how the block is **shown** — the §2.2 placeholder
/// with its raw attributes. Nothing removes the node or rewrites its data, so
/// a block a later build understands differently survives this one.
String? webworkImageBlockProblem(Map<Object?, Object?> attributes) {
  final asset = attributes['asset'];
  final url = attributes['url'];
  final hasAsset = asset is String && asset.isNotEmpty;
  final hasUrl = url is String && url.isNotEmpty;
  if (hasAsset && hasUrl) return 'it names both an asset and a URL';
  if (!hasAsset && !hasUrl) return 'it names neither an asset nor a URL';
  final kind = WebworkAssetKind.tryParse(attributes['kind']);
  if (kind == null) {
    return 'its kind "${attributes['kind']}" is neither bitmap nor vector';
  }
  if (hasAsset && !_assetIdPattern.hasMatch(asset)) {
    return 'its asset id is not a 64-character SHA-256';
  }
  if (hasUrl && !_urlPattern.hasMatch(url)) {
    return 'its URL is not an absolute http(s) address';
  }
  if (hasUrl && kind == WebworkAssetKind.vector) {
    return 'a vector image must be an embedded asset, not a URL';
  }
  return null;
}

final _assetIdPattern = RegExp(r'^[0-9a-f]{64}$');
final _urlPattern = RegExp(r'^https?://');
