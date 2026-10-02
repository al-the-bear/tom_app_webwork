import 'dart:io';

import '../model/document.dart';
import '../model/section.dart';
import 'bundle_store.dart';
import 'directory_medium.dart';

/// Directory-backed convenience over [WebworkBundleStore].
///
/// An extension rather than methods on the store, because the store's whole
/// contract is written against `WebworkBundleMedium` — the directory is one binding of
/// that contract, not part of it. Expressed this way the filesystem dependency
/// is opt-in at the import, which is what lets the store link on web.
extension WebworkBundleStoreDirectory on WebworkBundleStore {
  Future<WebworkBundleSaveResult> saveToDirectory(
    WebworkDocument doc,
    Directory dir, {
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
  }) =>
      save(doc, WebworkDirectoryBundleMedium(dir), extraHistory: extraHistory, now: now);

  Future<WebworkDocument> loadFromDirectory(Directory dir) =>
      load(WebworkDirectoryBundleMedium(dir));
}
