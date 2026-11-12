import 'dart:typed_data';

import 'package:tom_core_storage/tom_core_storage.dart';

import '../model/asset.dart';
import '../model/document.dart';
import '../model/section.dart';
import '../storage/document_codec.dart';
import '../storage/document_format.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'kdbx_store.dart';

/// KDBX codec: the encrypted single-file serialization over any
/// [TomStorage].
///
/// The container is re-opened and re-decrypted on **every** read and every
/// serialization rather than kept as a cached [KdbxFile]. That costs a KDF
/// pass per save, and buys the thing a compare-and-swap retry needs above all:
/// the bytes we write are always derived from the bytes that are there now, so
/// a retry after a lost race cannot resurrect state from before the race.
///
/// This file is reachable only through `tom_webwork_kdbx.dart` — the plaintext
/// path never imports the KDBX layer (`tom_kdbx_store`).
class WebworkKdbxDocumentCodec extends WebworkDocumentCodec {
  final WebworkKdbxStore store;
  final TomKdbxKeyProvider keys;

  WebworkKdbxDocumentCodec({required this.keys, WebworkKdbxStore? store})
      : store = store ?? WebworkKdbxStore();

  @override
  bool handles(WebworkDocumentFormat format) =>
      format == WebworkDocumentFormat.kdbx;

  @override
  Future<WebworkDocument> read(TomStorage storage, String locator) async {
    final file = await _open(storage, locator);
    if (file == null) throw TomContainerNotFoundException(locator);
    return store.read(file, locator: locator);
  }

  /// Serializes **unconditionally**, and must never consult `KdbxFile.isDirty`
  /// to skip the write.
  ///
  /// That flag is `dirtyObjects.isNotEmpty`, and `dirtyObjects` holds groups
  /// and entries only — meta is a `KdbxNode`, which nothing registers. Every
  /// document-scoped key this format keeps (`webwork.rootEntry`,
  /// `webwork.formatVersion`, `webwork.version`, the §8.4 `webwork.conflicts`
  /// list) lives in meta custom-data, so a save whose only change is a version
  /// bump or a conflict record is one the flag calls clean. The fork is left as
  /// upstream shipped it (wonecodeprpd2): whether the write was needed is the
  /// storage CAS's question, not this codec's. Pinned by
  /// `wonecodeprpd2_kdbx_dirty_flag_test.dart`.
  @override
  Future<WebworkSerializedChange> serialize(
    TomStorage storage,
    String locator,
    WebworkDocument document, {
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
  }) async {
    final existing = await _open(storage, locator);
    // The KDBX writer is synchronous, so every asset it may have to write is
    // brought into memory first — revived from history if an undo named it
    // again (D21 §3.3), read from wherever it was loaded from otherwise.
    final live = await document.assets.reviveReferenced(
      webworkReferencedAssetIds(document.sections.values),
    );
    await document.assets.materialize(live);
    final warnings = <String>[];
    final KdbxFile file;
    if (existing == null) {
      final credentials = keys.keyFor(locator);
      if (credentials == null) {
        throw TomKeyRequiredException(
          locator,
          'no key configured for a new container',
        );
      }
      file = store.create(
        document,
        credentials,
        name: _containerName(document),
        warnings: warnings,
      );
    } else {
      store.writeInto(
        document,
        existing,
        extraHistory: extraHistory,
        warnings: warnings,
        locator: locator,
      );
      file = existing;
    }
    return WebworkSerializedChange(
      changeset: TomChangeset.singleFile(await store.saveBytes(file)),
      // Passwords are not stripped here — this is the one serialization that
      // may hold them (P7) — so the P7 half of the warning list is always
      // empty. The other half is not: a §8.4 record whose superseded state was
      // already unreachable cannot be written, and D1 §9.6 asks both
      // serializations to say so in the same words.
      version: document.version,
      warnings: warnings,
    );
  }

  /// The container as it currently stands, or null when it does not exist yet.
  Future<KdbxFile?> _open(TomStorage storage, String locator) async {
    final Uint8List bytes;
    try {
      bytes = await storage.readBytes(locator);
    } on TomContainerNotFoundException {
      return null;
    }
    return keys.open(store.format, locator, bytes);
  }

  static String _containerName(WebworkDocument document) {
    final headline = document.sections[document.rootId]?.headline ?? '';
    return headline.isEmpty ? 'webwork' : headline;
  }
}
