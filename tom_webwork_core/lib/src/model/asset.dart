import 'package:tom_basics/utilities.dart';
import 'dart:collection';
import 'dart:typed_data';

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

/// The MIME types an asset may carry, with the file extension and the kind
/// each implies (format spec §5.6: `png/jpg/gif/bmp/webp/svg`).
///
/// Closed on purpose. The extension is part of the bundle file name and the
/// kind selects a render path, so an unknown MIME type has no answer for
/// either — it is refused at the door rather than stored under a guess.
const webworkAssetMimeTypes = <String, (String, WebworkAssetKind)>{
  'image/png': ('png', WebworkAssetKind.bitmap),
  'image/jpeg': ('jpg', WebworkAssetKind.bitmap),
  'image/gif': ('gif', WebworkAssetKind.bitmap),
  'image/bmp': ('bmp', WebworkAssetKind.bitmap),
  'image/webp': ('webp', WebworkAssetKind.bitmap),
  'image/svg+xml': ('svg', WebworkAssetKind.vector),
};

/// A stored asset's bytes disagree with the id they are filed under — format
/// spec §5.6 / §6.6, a hard error in both modes.
///
/// Distinct from an asset that is simply **absent**, which resolves to the
/// D21 §2.2 placeholder: absence is a partial store, a mismatch is a
/// corrupted one, and reporting the second as the first would hide it.
class WebworkAssetCorruptException implements Exception {
  final String assetId;
  final String _actualHash;
  final String where;

  const WebworkAssetCorruptException(this.assetId, this._actualHash, this.where);

  @override
  String toString() =>
      'Asset $assetId in $where does not match its id: its bytes hash to '
      '$_actualHash. The container is corrupted; the asset was not used.';
}

/// One embedded graphics asset (D21 §3.1): content-addressed bytes plus the
/// metadata derived on ingest.
///
/// The bytes are **loaded on demand**. A document opened from a lazily-read
/// container (D3 §2: a GitHub bundle reads a member only when asked) must not
/// download every image to open, and must not download any to save into the
/// same container — an asset's file name *is* its hash, so an existing file
/// already holds exactly these bytes. Bytes are needed only to render, to
/// export, or to write into a container that lacks them (a conversion, a
/// fresh save).
///
/// The hash is checked the first time the bytes are read, and a mismatch is
/// [WebworkAssetCorruptException]: a hard error raised by the operation that
/// needed the bytes, and never a silent wrong image.
class WebworkAsset {
  /// Lowercase hex SHA-256 of the exact stored bytes (§3.1).
  final String id;
  final String mime;
  final WebworkAssetKind kind;

  /// The stored size, from the metadata map.
  final int byteCount;

  Uint8List? _bytes;
  final Future<Uint8List> Function()? _load;
  final String _where;

  WebworkAsset._(
    this.id,
    this.mime,
    this.kind,
    this.byteCount,
    this._bytes,
    this._load,
    this._where,
  );

  /// An asset whose bytes are in hand and already hashed — an ingest.
  factory WebworkAsset.fromBytes(Uint8List bytes, {required String mime}) {
    final spec =
        webworkAssetMimeTypes[mime] ??
        (throw ArgumentError.value(
          mime,
          'mime',
          'is not an asset type (allowed: '
              '${webworkAssetMimeTypes.keys.join(', ')})',
        ));
    return WebworkAsset._(
      tomSha256Hex(bytes),
      mime,
      spec.$2,
      bytes.length,
      Uint8List.fromList(bytes),
      null,
      'memory',
    );
  }

  /// An asset described by a container's metadata map whose bytes are read
  /// when first needed; [where] names the container for the corruption error.
  factory WebworkAsset.stored({
    required String id,
    required String mime,
    required WebworkAssetKind kind,
    required int byteCount,
    required Future<Uint8List> Function() load,
    required String where,
  }) => WebworkAsset._(id, mime, kind, byteCount, null, load, where);

  /// An asset read from a container that holds its bytes in memory already
  /// (a decrypted KDBX file) — verified **now**, since verifying costs nothing
  /// more than the read that has already happened.
  factory WebworkAsset.verified({
    required String id,
    required String mime,
    required WebworkAssetKind kind,
    required Uint8List bytes,
    required String where,
  }) {
    final actual = tomSha256Hex(bytes);
    if (actual != id) throw WebworkAssetCorruptException(id, actual, where);
    return WebworkAsset._(id, mime, kind, bytes.length, bytes, null, where);
  }

  /// The bundle file extension (§5.6).
  String get extension => webworkAssetMimeTypes[mime]?.$1 ?? 'bin';

  /// Whether the bytes are already in memory.
  bool get isLoaded => _bytes != null;

  /// The bytes, read and verified on first use.
  Future<Uint8List> bytes() async {
    final cached = _bytes;
    if (cached != null) return cached;
    final read = await _load!();
    final actual = tomSha256Hex(read);
    if (actual != id) throw WebworkAssetCorruptException(id, actual, _where);
    return _bytes = read;
  }

  /// The bytes when they are already in memory; throws otherwise. For the
  /// synchronous KDBX writer, after [WebworkAssetStore.materialize].
  Uint8List get loadedBytes =>
      _bytes ??
      (throw StateError('Asset $id is not loaded; materialize it first'));

  /// The metadata map entry, without the bundle-only `file` key (§5.6, §6.6).
  Map<String, Object?> metadata() => {
    'mime': mime,
    'kind': kind.name,
    'bytes': byteCount,
  };
}

/// How an asset reference resolves (D21 §3.3): live, from the history area,
/// or not at all — which renders the §2.2 placeholder.
sealed class WebworkAssetResolution {
  const WebworkAssetResolution();
}

class WebworkAssetLive extends WebworkAssetResolution {
  final WebworkAsset asset;
  const WebworkAssetLive(this.asset);
}

class WebworkAssetHistorical extends WebworkAssetResolution {
  final WebworkAsset asset;
  const WebworkAssetHistorical(this.asset);
}

class WebworkAssetMissing extends WebworkAssetResolution {
  final String assetId;
  const WebworkAssetMissing(this.assetId);
}

/// Where a container keeps assets it has removed from the live store — the
/// bundle's `.history/.assets/`, the KDBX asset entry's history.
typedef WebworkAssetHistory = Future<WebworkAsset?> Function(String assetId);

/// A document's content-addressed asset store (D21 §3).
///
/// **Not on the mutation stream, and deliberately so.** An asset is never the
/// thing a user changes: a `webwork_image` block is, and the block is section
/// content, written through the D2 §2.3 API like every other. The store only
/// holds bytes those blocks may name. Its population follows from the blocks
/// by the §3.3 rule — live while any live section references it — applied at
/// **save**, never inline. That is what makes undo safe without the store
/// taking part in it: deleting a block and undoing the delete before the next
/// save finds the asset still here.
class WebworkAssetStore {
  final Map<String, WebworkAsset> _assets = {};

  /// The container's history area, set by the store that loaded the document.
  WebworkAssetHistory? history;

  /// Every asset currently held, keyed by id — read-only.
  late final Map<String, WebworkAsset> assets = UnmodifiableMapView(_assets);

  /// Stores [bytes] and returns the asset, deduplicating by content (§3.1):
  /// identical bytes yield the one existing asset.
  ///
  /// [ceiling] is required because D21 §3.4 makes the per-asset ceiling a
  /// MUST **at ingest** — a limit learned at save time costs the user the
  /// editing done in between. Pass the document's own ceiling
  /// ([WebworkDocumentStore.objectCeilingFor] resolves it per backend); the
  /// refusal is [TomObjectTooLargeException] and nothing is stored.
  WebworkAsset ingest(
    Uint8List bytes, {
    required String mime,
    required TomObjectCeiling ceiling,
    String locator = 'this document',
  }) {
    ceiling.enforce(bytes.length, locator: locator, what: 'This image');
    final asset = WebworkAsset.fromBytes(bytes, mime: mime);
    return _assets.putIfAbsent(asset.id, () => asset);
  }

  /// Adds an asset a container described. Used by the stores on load, and by
  /// [copyReferenced] when a section arrives from another document.
  void adopt(WebworkAsset asset) => _assets.putIfAbsent(asset.id, () => asset);

  /// Removes [assetId] from the live store. Called by a store **after** the
  /// asset's bytes are safe in the history area (§3.3).
  void retire(String assetId) => _assets.remove(assetId);

  /// Live, then the history area, then missing (D21 §3.3).
  Future<WebworkAssetResolution> resolve(String assetId) async {
    final live = _assets[assetId];
    if (live != null) return WebworkAssetLive(live);
    final old = await history?.call(assetId);
    if (old != null) return WebworkAssetHistorical(old);
    return WebworkAssetMissing(assetId);
  }

  /// Brings back from the history area every asset [sections] reference that
  /// this store no longer holds, and returns the ids now live.
  ///
  /// The case is an undo across a save: the save retired an asset whose block
  /// was gone, the undo put the block back, and the next save must find the
  /// bytes. Both serializations call this before writing.
  Future<Set<String>> reviveReferenced(
    Iterable<WebworkSection> sections,
  ) async {
    final live = webworkReferencedAssetIds(sections);
    for (final id in live) {
      if (_assets.containsKey(id)) continue;
      final resolved = await resolve(id);
      if (resolved is WebworkAssetHistorical) adopt(resolved.asset);
    }
    return live;
  }

  /// Loads the bytes of every asset in [ids] (all when null) — what a
  /// synchronous writer needs before it runs.
  Future<void> materialize([Iterable<String>? ids]) async {
    for (final id in ids ?? _assets.keys.toList()) {
      await _assets[id]?.bytes();
    }
  }

  /// Copies the assets [sections] reference from [source] into this store —
  /// the D21 §8 rule that a section arriving from another document brings its
  /// bytes. Same-store calls are a no-op: within one document, assets are
  /// shared.
  ///
  /// An asset [source] does not hold is skipped, not an error: it would
  /// resolve to the placeholder in [source] too, and moving a section must
  /// not fail on a gap that was already there.
  void copyReferenced(
    WebworkAssetStore source,
    Iterable<WebworkSection> sections,
  ) {
    if (identical(source, this)) return;
    for (final id in webworkReferencedAssetIds(sections)) {
      final asset = source._assets[id];
      if (asset != null) adopt(asset);
    }
  }

  /// Shares every asset of [other] — a clone, a merge (§3.1: identical ids are
  /// identical bytes, so a union never conflicts).
  void adoptAll(WebworkAssetStore other) {
    for (final asset in other._assets.values) {
      adopt(asset);
    }
    history ??= other.history;
  }
}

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
