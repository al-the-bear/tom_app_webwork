import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../keys/key_controller.dart';

/// Orchestrates the document lifecycle (spec_app_shell §4) over the core
/// storage layer and the P8 key flow: create a new document, open an existing
/// one, and save it.
///
/// It owns no IO of its own. Every read and every write goes through a
/// [WebworkDocumentStore], which means format (bundle / ZIP / KDBX) and
/// transport (local filesystem / GitHub) are chosen independently by the
/// locator, and every save is one changeset committed under compare-and-swap.
/// The shell therefore gets the same conflict semantics on a local folder as
/// on a shared repository, rather than "last writer wins" on one and a merge on
/// the other.
///
/// It also owns no *choice* of backend. [backends] is required rather than
/// defaulted, because D3 §5 gives desktop a local filesystem and web GitHub
/// alone: a default here would be a platform decision taken in the shell, which
/// is the one place that must not fork per platform. The composition root
/// decides and the shell is told.
///
/// The same holds for **codecs**. The shell registers none of its own: the
/// encrypted codec lives behind `tom_webwork_kdbx.dart`, which a build that
/// cannot run `package:kdbx` must be able to leave unlinked, so a root that
/// wants `.webwork.kdbx` documents passes the KDBX codec in [codecs]. Left
/// empty, the store serves plaintext bundles only and **refuses an encrypted
/// locator by name** ("No document codec handles … containers") — a root that
/// forgot the codec finds out at the first open, not by silence.
class WebworkLifecycleController {
  final WebworkDocumentStore store;
  final WebworkKeyController keys;

  WebworkLifecycleController({
    required this.keys,
    required List<TomStorage> backends,
    List<WebworkDocumentCodec> codecs = const [],
    WebworkDocumentStore? store,
    TomDiagnostics diagnostics = const TomNullDiagnostics(),
  }) : store = store ??
            WebworkDocumentStore(
              backends: backends,
              codecs: codecs,
              diagnostics: diagnostics,
            );

  // ── Create ────────────────────────────────────────────────────────────────

  /// Builds a fresh, empty document with a single root container section
  /// titled [title] (spec_app_shell §4.1, create dialog W10).
  ///
  /// Nothing is written — [create] does that, once the user has chosen where.
  /// [categories] are the D3 §1.2 roaming `preferences` group's default
  /// categories, stamped on the root (D1 §5.1).
  ///
  /// **Required rather than defaulted**, although an empty list is the
  /// ordinary case. A default would let a composition root forget to pass them
  /// and leave the setting editable, saved, and silently doing nothing — which
  /// is the state the group was in before anything read it, dressed up as a
  /// working feature. There are two roots; a compile error in each is cheaper
  /// than one of them being wrong.
  WebworkDocument newDocument({
    required String title,
    required String rootId,
    required List<String> categories,
  }) {
    // Constructed, not created: the root of a brand-new document is the
    // document's initial *state*, not a mutation of it. Creating it as a user
    // edit would leave the document dirty and push an inverse whose undo would
    // remove the root — an undo step for a document the user has not edited
    // yet, ending in a document with no root at all.
    return WebworkDocument.of(rootId: rootId, sections: [
      WebworkSection(
        id: rootId,
        headline: title,
        type: WebworkSectionType.container,
        categories: categories,
      ),
    ]);
  }

  /// Writes [document] to [locator] for the first time, failing if a container
  /// is already there.
  Future<WebworkOpenDocument> create(
    String locator,
    WebworkDocument document,
  ) async {
    final open = WebworkOpenDocument(locator: locator, document: document);
    await store.save(open, step: WebworkStorageStep.create);
    return open;
  }

  // ── Open ────────────────────────────────────────────────────────────────

  /// Opens the document at [locator], pinning the revision the next save
  /// compares against.
  ///
  /// For KDBX the P8 key flow applies: a [TomKeyRequiredException] means no
  /// configured key opened the file, so the caller prompts (W11) and retries.
  Future<WebworkOpenDocument> open(String locator) => store.open(locator);

  // ── Save ────────────────────────────────────────────────────────────────

  /// Saves [open] as one atomic commit, converging with any concurrent save.
  ///
  /// The handle is advanced to the new revision, and — if the save had to
  /// merge — the concurrent changes were folded into its `document` in place,
  /// as one undoable entry (D2 §7), so the shell is already showing what
  /// landed.
  Future<WebworkSaveResult> save(
    WebworkOpenDocument open, {
    TomCommitProgressSink? onProgress,
  }) =>
      store.save(open, onProgress: onProgress);

  // ── Save as ─────────────────────────────────────────────────────────────

  /// Writes [open]'s document, as it is in memory, to a new container at
  /// [target] in [target]'s format (D4 §4.4, D1 §9). [open] and its container
  /// are not touched; the result carries the handle the document goes on
  /// under. See [WebworkDocumentStore.convert].
  Future<WebworkConversionResult> convert(
    WebworkOpenDocument open,
    String target, {
    TomCommitProgressSink? onProgress,
  }) =>
      store.convert(open, target, onProgress: onProgress);

  void close() => store.close();
}
