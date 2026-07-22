import 'dart:io';
import 'dart:typed_data';

import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import '../keys/key_controller.dart';
import 'document_format.dart';

/// The result of saving a document (spec_app_shell §4.3): the bumped version
/// and any listed warnings (e.g. password sections stripped on a YAML save,
/// P7/W13). For byte-backed formats [bytes] carries the serialized container.
class WebworkSaveOutcome {
  final int version;
  final List<String> warnings;

  /// The serialized container for [WebworkDocumentFormat.zipBundle] /
  /// [WebworkDocumentFormat.kdbx]; `null` for a directory bundle (written in
  /// place).
  final Uint8List? bytes;

  const WebworkSaveOutcome({
    required this.version,
    required this.warnings,
    this.bytes,
  });
}

/// Orchestrates the document lifecycle (spec_app_shell §4) over the core stores
/// and the P8 key flow: create a new document, open an existing one (detecting
/// its format and applying the key flow for KDBX), and save (serializing to the
/// chosen format, stripping password sections for plaintext saves).
///
/// This controller is IO-light: directory operations use the core
/// [WebworkBundleStore] directly, and byte operations return/accept
/// [Uint8List] so the caller (the app's file service, or later the D3
/// storage backends in swe6/swe7) owns the actual read/write.
class WebworkLifecycleController {
  final WebworkBundleStore bundleStore;
  final WebworkKdbxStore kdbxStore;
  final WebworkKeyController keys;

  WebworkLifecycleController({
    required this.keys,
    WebworkBundleStore? bundleStore,
    WebworkKdbxStore? kdbxStore,
  })  : bundleStore = bundleStore ?? const WebworkBundleStore(),
        kdbxStore = kdbxStore ?? WebworkKdbxStore();

  // ── Create ────────────────────────────────────────────────────────────────

  /// Builds a fresh, empty document with a single root container section
  /// titled [title] (spec_app_shell §4.1, create dialog W10).
  WebworkDocument createDocument({
    required String title,
    required String rootId,
  }) {
    final doc = WebworkDocument(rootId: rootId);
    doc.add(WebworkSection(
      id: rootId,
      headline: title,
      type: WebworkSectionType.container,
    ));
    return doc;
  }

  // ── Open ────────────────────────────────────────────────────────────────

  /// Opens a directory-backed bundle (`mydoc.webwork/`).
  WebworkDocument openDirectory(Directory dir) =>
      bundleStore.loadFromDirectory(dir);

  /// Opens a byte-backed document — a ZIP bundle or a KDBX container, detected
  /// from [locator]. For KDBX the P8 key flow runs: the configured per-file /
  /// default key is tried and a [WebworkKeyRequiredException] is thrown when no
  /// key opens the file, so the caller can prompt (W11) and retry.
  Future<WebworkDocument> openBytes(String locator, Uint8List bytes) async {
    switch (WebworkDocumentFormat.fromLocator(locator)) {
      case WebworkDocumentFormat.folderBundle:
        throw ArgumentError(
          'Folder bundles are opened with openDirectory(), not openBytes().',
        );
      case WebworkDocumentFormat.zipBundle:
        return bundleStore.loadFromZip(bytes);
      case WebworkDocumentFormat.kdbx:
        final file = await keys.provider.open(kdbxStore.format, locator, bytes);
        return kdbxStore.read(file);
    }
  }

  // ── Save ────────────────────────────────────────────────────────────────

  /// Saves [doc] to a directory-backed bundle. Password sections are stripped
  /// with listed warnings (P7).
  WebworkSaveOutcome saveDirectory(WebworkDocument doc, Directory dir) {
    final result = bundleStore.saveToDirectory(doc, dir);
    return WebworkSaveOutcome(
      version: result.version,
      warnings: result.warnings,
    );
  }

  /// Serializes [doc] to a byte-backed container chosen by [locator]. For a ZIP
  /// bundle password sections are stripped (P7/W13); [existing] preserves prior
  /// bundle state (history, version). For KDBX the file is written with the
  /// key configured for [locator] (default or per-file override) — a
  /// [WebworkKeyRequiredException] is thrown when none is configured.
  Future<WebworkSaveOutcome> saveBytes(
    WebworkDocument doc,
    String locator, {
    Uint8List? existing,
  }) async {
    switch (WebworkDocumentFormat.fromLocator(locator)) {
      case WebworkDocumentFormat.folderBundle:
        throw ArgumentError(
          'Folder bundles are saved with saveDirectory(), not saveBytes().',
        );
      case WebworkDocumentFormat.zipBundle:
        final strip = stripPasswordSections(doc);
        final bytes = bundleStore.saveToZip(doc, existing: existing);
        return WebworkSaveOutcome(
          version: doc.version,
          warnings: strip.warnings,
          bytes: bytes,
        );
      case WebworkDocumentFormat.kdbx:
        final credentials = keys.provider.keyFor(locator);
        if (credentials == null) {
          throw WebworkKeyRequiredException(
            locator,
            'no key configured for the KDBX save target',
          );
        }
        final KdbxFile file;
        if (existing != null) {
          file = await kdbxStore.load(existing, credentials);
          kdbxStore.writeInto(doc, file);
        } else {
          file = kdbxStore.create(doc, credentials);
        }
        final bytes = await kdbxStore.saveBytes(file);
        return WebworkSaveOutcome(
          version: doc.version,
          warnings: const [],
          bytes: bytes,
        );
    }
  }
}
