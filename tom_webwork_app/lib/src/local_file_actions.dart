import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';

/// The standalone app's [WebworkShellActions] over the local filesystem
/// (spec_app_shell §4, spec_technical_design §2 local-FS backend). The direct
/// GitHub backend (D3 §2.3) is the same lifecycle with another
/// `WebworkStorage` registered; the offline journal (D3 §4) and the platform
/// secret-store bootstrap (D3 §1.4) are the rest of the wave-1 storage layer.
///
/// A locator here is a filesystem path whose extension picks the format
/// (`…/doc.webwork/`, `…/doc.webwork.zip`, `…/doc.webwork.kdbx`). This class
/// performs no IO itself: it picks locators, runs the dialogs, and hands the
/// work to the lifecycle controller, so a save is one compare-and-swap commit
/// here exactly as it is on any other backend.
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
    if (locator == null || !context.mounted) return;

    final document = _lifecycle.newDocument(
      title: request.title,
      rootId: _uuid.v4(),
    );

    final open = await _withKeyFlow(
      context,
      locator,
      () => _lifecycle.create(locator, document),
    );
    if (open != null && context.mounted) _ws.openDocument(open);
  }

  @override
  Future<void> openDocument(BuildContext context) async {
    final locator = await _pickOpenLocation();
    if (locator == null || !context.mounted) return;

    final open = await _withKeyFlow(
      context,
      locator,
      () => _lifecycle.open(locator),
    );
    if (open != null && context.mounted) _ws.openDocument(open);
  }

  @override
  Future<void> saveActiveDocument(BuildContext context) async {
    final tab = _ws.activeTab;
    if (tab == null) return;
    final open = _ws.handleFor(tab.documentLocator);
    if (open == null) return;

    // Warn before a plaintext save that would drop password sections
    // (P7/W13). The serializer strips them either way and reports it in the
    // result; asking first is what makes it a choice rather than a surprise.
    if (!open.format.isEncrypted) {
      final strip = stripPasswordSections(open.document);
      if (strip.warnings.isNotEmpty) {
        if (!context.mounted) return;
        final proceed = await showWebworkStripWarning(context, strip.warnings);
        if (!proceed) return;
      }
    }

    if (!context.mounted) return;
    final result = await _withKeyFlow(
      context,
      open.locator,
      () => _lifecycle.save(open),
    );
    if (result == null) return;
    _ws.markClean(open.locator);

    // A save that lost a CAS race converged automatically, and D1 §8.4 records
    // whatever the merge could not settle. Those records go to the same place
    // a sync cycle's do — the engine's flagged set — so the status line shows
    // one conflict count and the D5 §5 view is reached by one route, whichever
    // produced it (D28 §8: "adds no new conflict UI").
    if (result.conflicts.isNotEmpty) {
      app.sync.recordConflicts(open.locator, result.conflicts);
      if (context.mounted) {
        await showWebworkMergeView(context, locator: open.locator);
      }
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

  /// Runs [action], prompting for a key (W11) and retrying whenever the store
  /// reports that none of the configured keys opens [locator] (P8).
  ///
  /// Every KDBX read *and* write can raise it — a new encrypted document has
  /// no key until the user supplies one — so open, create and save share this
  /// one loop rather than each guessing when a prompt is due.
  Future<T?> _withKeyFlow<T>(
    BuildContext context,
    String locator,
    Future<T> Function() action,
  ) async {
    while (true) {
      try {
        return await action();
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
