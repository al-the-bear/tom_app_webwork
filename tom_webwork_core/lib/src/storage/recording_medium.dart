import 'dart:typed_data';

import '../store/bundle_medium.dart';
import 'storage.dart';

/// A [WebworkBundleMedium] that remembers what was changed.
///
/// This is what lets `WebworkBundleStore.save` stay exactly as it is and still
/// produce a [WebworkChangeset]: the store writes and deletes as it always
/// has, and the recorder turns that into the unit of work a [WebworkStorage]
/// commits. There is no second save implementation for remote backends, and
/// therefore no way for the two to drift apart.
///
/// It is also where **detachment** lives now. `readBundle` used to return a
/// pre-fetched copy of the whole container, which made it detached by being a
/// copy — and made every save cost the document's entire history. A lazy
/// medium cannot be a copy, so the guarantee moved to the one place a save
/// passes through: writes are buffered here and `base` is never mutated.
class WebworkRecordingBundleMedium extends WebworkBundleMedium {
  final WebworkBundleMedium base;

  /// Writes, buffered rather than passed through.
  ///
  /// This is what makes the medium **detached**: `readBundle` now hands back a
  /// live, read-through view of the container — it has to, or it could not be
  /// lazy — so the promise that nothing reaches storage until `commit` moved
  /// here, to the one place a save goes through. A write lands in this map,
  /// later reads see it, and `base` is never touched.
  ///
  /// Buffering also removes a read that used to be pure waste: [changeset] got
  /// its bytes by reading every written path back out of `base`, which on a
  /// remote was a fetch per file the save had just composed in memory.
  final Map<String, Uint8List> _writes = {};
  final Set<String> _deleted = {};

  WebworkRecordingBundleMedium(this.base);

  /// Everything written and deleted since construction.
  ///
  /// Synchronous, because the bytes are already here.
  WebworkChangeset get changeset => WebworkChangeset(
        writes: {..._writes},
        deletes: {..._deleted},
      );

  @override
  Future<bool> exists(String path) async {
    if (_writes.containsKey(path)) return true;
    if (_deleted.contains(path)) return false;
    return base.exists(path);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    final written = _writes[path];
    if (written != null) return written;
    if (_deleted.contains(path)) {
      throw StateError('No such bundle file: $path');
    }
    return base.readBytes(path);
  }

  @override
  Future<void> writeBytes(String path, Uint8List bytes) async {
    _writes[path] = bytes;
    _deleted.remove(path);
  }

  @override
  Future<void> delete(String path) async {
    _writes.remove(path);
    _deleted.add(path);
  }

  @override
  Future<List<String>> listFiles() async => <String>{
        ...await base.listFiles(),
        ..._writes.keys,
      }.difference(_deleted).toList()
    ..sort();
}
