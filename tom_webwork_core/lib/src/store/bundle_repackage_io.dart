import 'dart:io';
import 'dart:typed_data';

import 'bundle_medium.dart';
import 'directory_medium.dart';

/// The bundle in [dir] (`mydoc.webwork/`) as `mydoc.webwork.zip` bytes —
/// every file, `.history/` and the manifest included, byte for byte, entries
/// in sorted path order (format spec §5.4, §9.2). Not a save: `version` is
/// not bumped. See [webworkRepackageBundle] for the refusals.
Future<Uint8List> webworkZipFromDirectory(Directory dir) async {
  final zip = WebworkMemoryBundleMedium();
  await webworkRepackageBundle(WebworkDirectoryBundleMedium(dir), zip);
  return zip.toZip();
}

/// Unpacks `mydoc.webwork.zip` [bytes] into [dir], every file byte for byte
/// (format spec §9.2). [dir] must be absent or empty; it is created when
/// absent. Not a save: `version` is not bumped.
Future<void> webworkDirectoryFromZip(Uint8List bytes, Directory dir) =>
    webworkRepackageBundle(WebworkMemoryBundleMedium.fromZip(bytes), WebworkDirectoryBundleMedium(dir));
