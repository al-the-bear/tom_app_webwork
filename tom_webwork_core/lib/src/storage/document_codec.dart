import '../model/document.dart';
import '../model/section.dart';
import '../store/bundle_medium.dart';
import '../store/bundle_store.dart';
import 'document_format.dart';
import 'recording_medium.dart';
import 'storage.dart';

/// A document serialized against the container's **current** state.
///
/// The version counter and the `.history/` snapshots both depend on what is
/// in the container right now, which is why serialization takes a
/// [WebworkStorage] rather than working from the in-memory document alone —
/// and why a CAS retry re-serializes instead of resending the same bytes.
class WebworkSerializedChange {
  final WebworkChangeset changeset;

  /// The bumped save counter this changeset writes.
  final int version;

  /// Listed warnings, e.g. password sections stripped on a plaintext save (P7).
  final List<String> warnings;

  const WebworkSerializedChange({
    required this.changeset,
    required this.version,
    this.warnings = const [],
  });
}

/// Reads and serializes one on-disk serialization of a [WebworkDocument].
///
/// This is the seam between the *format* (bundle / zip / KDBX) and the
/// *transport* ([WebworkStorage]). Every combination of the two works, because
/// neither knows about the other: a codec asks storage for bytes or a medium
/// and hands back a changeset, and storage commits changesets without caring
/// what produced them.
abstract class WebworkDocumentCodec {
  const WebworkDocumentCodec();

  bool handles(WebworkDocumentFormat format);

  /// Loads the document as the container currently holds it.
  Future<WebworkDocument> read(WebworkStorage storage, String locator);

  /// Serializes [document] over the container's current state.
  ///
  /// [document]'s version counter is bumped as a side effect — that is the
  /// existing store contract, and it is what makes the counter track the
  /// container rather than the session.
  Future<WebworkSerializedChange> serialize(
    WebworkStorage storage,
    String locator,
    WebworkDocument document, {
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
  });
}

/// Plaintext codec for both YAML bundle shapes (directory and ZIP).
///
/// The directory shape records what [WebworkBundleStore.save] does to a
/// detached medium and turns it into a changeset; the ZIP shape lets the same
/// save run over an in-memory bundle and then replaces the whole archive. Both
/// call the **unmodified** bundle store, so there is no second save
/// implementation to keep in step.
class WebworkBundleDocumentCodec extends WebworkDocumentCodec {
  final WebworkBundleStore store;

  const WebworkBundleDocumentCodec({this.store = const WebworkBundleStore()});

  @override
  bool handles(WebworkDocumentFormat format) =>
      format == WebworkDocumentFormat.folderBundle ||
      format == WebworkDocumentFormat.zipBundle;

  @override
  Future<WebworkDocument> read(WebworkStorage storage, String locator) async {
    final isZip = WebworkDocumentFormat.fromLocator(locator) ==
        WebworkDocumentFormat.zipBundle;
    return store.load(
      isZip
          ? WebworkMemoryBundleMedium.fromZip(await storage.readBytes(locator))
          : await storage.readBundle(locator),
      locator: locator,
    );
  }

  @override
  Future<WebworkSerializedChange> serialize(
    WebworkStorage storage,
    String locator,
    WebworkDocument document, {
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
  }) async {
    final format = WebworkDocumentFormat.fromLocator(locator);
    if (format == WebworkDocumentFormat.zipBundle) {
      final medium = await _zipMedium(storage, locator);
      final result = await store.save(
        document,
        medium,
        extraHistory: extraHistory,
        now: now,
        locator: locator,
      );
      return WebworkSerializedChange(
        changeset: WebworkChangeset.singleFile(medium.toZip()),
        version: result.version,
        warnings: result.warnings,
      );
    }

    final recorder = WebworkRecordingBundleMedium(await _bundleMedium(storage, locator));
    final result = await store.save(
      document,
      recorder,
      extraHistory: extraHistory,
      now: now,
      locator: locator,
    );
    return WebworkSerializedChange(
      changeset: recorder.changeset,
      version: result.version,
      warnings: result.warnings,
    );
  }

  /// The container's current contents, or an empty bundle when it does not
  /// exist yet — saving into nothing is how a document is created.
  Future<WebworkBundleMedium> _bundleMedium(
    WebworkStorage storage,
    String locator,
  ) async {
    try {
      return await storage.readBundle(locator);
    } on WebworkContainerNotFoundException {
      return WebworkMemoryBundleMedium();
    }
  }

  Future<WebworkMemoryBundleMedium> _zipMedium(
    WebworkStorage storage,
    String locator,
  ) async {
    try {
      return WebworkMemoryBundleMedium.fromZip(await storage.readBytes(locator));
    } on WebworkContainerNotFoundException {
      return WebworkMemoryBundleMedium();
    }
  }
}
