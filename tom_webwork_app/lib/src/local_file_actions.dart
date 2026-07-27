import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';

/// The standalone app's [WebworkShellActions] over the local filesystem
/// (spec_app_shell §4, spec_technical_design §2 local-FS backend). The direct
/// GitHub backend (D3 §2.3), the offline journal (D3 §4), and the platform
/// secret-store bootstrap (D3 §1.4) are the rest of the wave-1 storage layer;
/// this class is the local-FS instance of it.
///
/// A locator here is a filesystem path whose extension picks the format
/// (`…/doc.webwork/`, `…/doc.webwork.zip`, `…/doc.webwork.kdbx`).
class WebworkLocalFileActions implements WebworkShellActions {
  final WebworkAppState app;
  final Uuid _uuid;

  WebworkLocalFileActions(this.app, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  WebworkWorkspaceController get _ws => app.workspace;
  WebworkLifecycleController get _lifecycle => app.lifecycle;

  @override
  Future<void> newDocument(BuildContext context) async {
    final request = await showWebworkCreateDialog(context);
    if (request == null || !context.mounted) return;

    final locator = await _pickSaveLocation(request.format, request.title);
    if (locator == null) return;

    final doc = _lifecycle.createDocument(
      title: request.title,
      rootId: _uuid.v4(),
    );

    // A brand-new KDBX document needs a key before it can be written.
    if (request.format.isEncrypted &&
        _lifecycle.keys.provider.keyFor(locator) == null) {
      if (!context.mounted) return;
      final granted = await _promptKey(context, locator, 'new encrypted document');
      if (!granted) return;
    }

    if (!context.mounted) return;
    await _persist(context, doc, locator, request.format, existing: null);
    _ws.openDocument(locator, doc);
  }

  @override
  Future<void> openDocument(BuildContext context) async {
    final locator = await _pickOpenLocation();
    if (locator == null) return;
    final format = WebworkDocumentFormat.fromLocator(locator);

    WebworkDocument? doc;
    if (format == WebworkDocumentFormat.folderBundle) {
      doc = _lifecycle.openDirectory(Directory(locator));
    } else {
      final bytes = await File(locator).readAsBytes();
      if (!context.mounted) return;
      doc = await _openBytesWithKeyFlow(context, locator, bytes);
    }
    if (doc != null && context.mounted) _ws.openDocument(locator, doc);
  }

  @override
  Future<void> saveActiveDocument(BuildContext context) async {
    final tab = _ws.activeTab;
    if (tab == null) return;
    final locator = tab.documentLocator;
    final doc = _ws.documentFor(tab);
    if (doc == null) return;
    final format = WebworkDocumentFormat.fromLocator(locator);

    final existing = (format != WebworkDocumentFormat.folderBundle &&
            File(locator).existsSync())
        ? await File(locator).readAsBytes()
        : null;
    if (!context.mounted) return;
    if (await _persist(context, doc, locator, format, existing: existing)) {
      _ws.markClean(locator);
    }
  }

  @override
  Future<void> switchDocument(BuildContext context) async {
    final locators = _ws.documents.keys.toList();
    if (locators.isEmpty) return;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final locator in locators)
              ListTile(
                title: Text(locator, overflow: TextOverflow.ellipsis),
                trailing: _ws.isDirty(locator)
                    ? const Icon(Icons.circle, size: 8)
                    : null,
                onTap: () => Navigator.pop(context, locator),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    final doc = _ws.documents[chosen];
    if (doc != null) _ws.openSection(locator: chosen, sectionId: doc.rootId);
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  /// Writes [doc] to [locator], showing the password-strip warning (W13) when a
  /// plaintext save would drop password sections. Returns whether the save went
  /// through.
  Future<bool> _persist(
    BuildContext context,
    WebworkDocument doc,
    String locator,
    WebworkDocumentFormat format, {
    required Uint8List? existing,
  }) async {
    // Warn before a plaintext save that strips passwords (P7/W13).
    if (!format.isEncrypted) {
      final strip = stripPasswordSections(doc);
      if (strip.warnings.isNotEmpty) {
        if (!context.mounted) return false;
        final proceed = await showWebworkStripWarning(context, strip.warnings);
        if (!proceed) return false;
      }
    }

    if (format == WebworkDocumentFormat.folderBundle) {
      final dir = Directory(locator)..createSync(recursive: true);
      _lifecycle.saveDirectory(doc, dir);
      return true;
    }
    final outcome =
        await _lifecycle.saveBytes(doc, locator, existing: existing);
    if (outcome.bytes != null) {
      await File(locator).writeAsBytes(outcome.bytes!);
    }
    return true;
  }

  /// Opens byte-backed content, running the key prompt on a
  /// [WebworkKeyRequiredException] and retrying once a key is supplied.
  Future<WebworkDocument?> _openBytesWithKeyFlow(
    BuildContext context,
    String locator,
    Uint8List bytes,
  ) async {
    while (true) {
      try {
        return await _lifecycle.openBytes(locator, bytes);
      } on WebworkKeyRequiredException catch (e) {
        if (!context.mounted) return null;
        final granted = await _promptKey(context, locator, e.reason);
        if (!granted) return null;
      }
    }
  }

  /// Shows the key prompt (W11) and registers the supplied key. Returns whether
  /// a key was provided.
  Future<bool> _promptKey(
    BuildContext context,
    String locator,
    String reason,
  ) async {
    final request = await showWebworkKeyDialog(
      context,
      locator: locator,
      reason: reason,
    );
    if (request == null) return false;
    await _lifecycle.keys
        .registerOverride(locator, request.material, remember: request.remember);
    return true;
  }

  Future<String?> _pickOpenLocation() async {
    // Try a file first (zip/kdbx); fall back to a directory (folder bundle).
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Webwork', extensions: ['zip', 'kdbx']),
    ]);
    if (file != null) return file.path;
    return getDirectoryPath();
  }

  Future<String?> _pickSaveLocation(
    WebworkDocumentFormat format,
    String title,
  ) async {
    final slug = title.trim().isEmpty ? 'untitled' : title.trim();
    if (format == WebworkDocumentFormat.folderBundle) {
      final dir = await getDirectoryPath();
      if (dir == null) return null;
      return '$dir/$slug${format.extension}';
    }
    final location = await getSaveLocation(
      suggestedName: '$slug${format.extension}',
    );
    return location?.path;
  }
}
