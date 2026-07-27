import 'dart:convert';
import 'dart:typed_data';

import '../store/bundle_medium.dart';
import 'storage.dart';

/// A [BundleMedium] that remembers what was changed.
///
/// This is what lets `WebworkBundleStore.save` stay exactly as it is and still
/// produce a [WebworkChangeset]: the store writes and deletes as it always has,
/// against an in-memory copy, and the recorder turns that into the unit of work
/// a [WebworkStorage] commits. There is no second save implementation for
/// remote backends, and therefore no way for the two to drift apart.
class RecordingBundleMedium extends BundleMedium {
  final BundleMedium base;

  final Set<String> _written = {};
  final Set<String> _deleted = {};

  RecordingBundleMedium(this.base);

  /// Everything written and deleted since construction.
  WebworkChangeset get changeset => WebworkChangeset(
        writes: {
          for (final path in _written)
            path: Uint8List.fromList(utf8.encode(base.readString(path))),
        },
        deletes: {..._deleted},
      );

  @override
  bool exists(String path) => base.exists(path);

  @override
  String readString(String path) => base.readString(path);

  @override
  void writeString(String path, String content) {
    base.writeString(path, content);
    _deleted.remove(path);
    _written.add(path);
  }

  @override
  void delete(String path) {
    base.delete(path);
    _written.remove(path);
    _deleted.add(path);
  }

  @override
  List<String> listFiles() => base.listFiles();
}
