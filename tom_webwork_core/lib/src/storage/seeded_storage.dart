import 'dart:typed_data';

import '../store/bundle_medium.dart';
import 'commit_progress.dart';
import 'storage.dart';

/// A read-only view for `WebworkDocumentStore.convert` (D1 §9.2): it never
/// commits, so it carries no `webworkGuardChangeset` — the conversion commits
/// through the real backend, which guards its own.
///
/// [inner], except that [locator]'s container is [seed] — the stored copy a
/// directory ↔ ZIP conversion serializes over. Reads only: the conversion
/// commits through [inner] itself.
class WebworkSeededStorage extends WebworkStorage {
  final WebworkStorage inner;
  final String locator;
  final WebworkMemoryBundleMedium seed;

  WebworkSeededStorage(this.inner, this.locator, this.seed);

  @override
  bool handles(String locator) => inner.handles(locator);

  @override
  int? get maxObjectBytes => inner.maxObjectBytes;

  @override
  Future<List<WebworkStorageEntry>> list(String locator) => inner.list(locator);

  @override
  Future<Uint8List> readBytes(String locator) async =>
      locator == this.locator ? seed.toZip() : inner.readBytes(locator);

  @override
  Future<WebworkBundleMedium> readBundle(String locator) async =>
      locator == this.locator ? seed : inner.readBundle(locator);

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
    WebworkCommitProgressSink? onProgress,
  }) =>
      throw UnsupportedError('A seeded view is read-only');

  @override
  Future<void> delete(String locator) =>
      throw UnsupportedError('A seeded view is read-only');

  @override
  Future<String?> headOf(String locator) => inner.headOf(locator);
}
