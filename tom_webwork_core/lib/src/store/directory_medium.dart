import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'bundle_medium.dart';

/// Bundle backed by a real directory on disk (`mydoc.webwork/`).
///
/// Separated from the [BundleMedium] contract and the in-memory
/// implementation so that the one `dart:io` import stays on the io side of the
/// entry-point seam: the bundle store itself is written against [BundleMedium]
/// and therefore links on web, where D3 §5 gives the platform a GitHub backend
/// and no local filesystem at all.
class DirectoryBundleMedium extends BundleMedium {
  final Directory root;

  DirectoryBundleMedium(this.root);

  File _file(String path) => File(p.join(root.path, path));

  @override
  bool exists(String path) => _file(path).existsSync();

  @override
  Uint8List readBytes(String path) => _file(path).readAsBytesSync();

  @override
  void writeBytes(String path, Uint8List bytes) {
    final file = _file(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
  }

  @override
  void delete(String path) {
    final file = _file(path);
    if (file.existsSync()) file.deleteSync();
  }

  @override
  List<String> listFiles() {
    if (!root.existsSync()) return [];
    return root
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => p.relative(f.path, from: root.path))
        .map((rel) => rel.replaceAll(r'\', '/'))
        .toList()
      ..sort();
  }
}
