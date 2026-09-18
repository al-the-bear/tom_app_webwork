import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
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

  // There is deliberately no `saveActiveDocument` here. A save writes to a
  // locator the document already carries, through backends the lifecycle
  // controller already holds, so no part of it needs this host — it is
  // `runWebworkSave` in the shell, invoked by the shell's own save affordances.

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

  @override
  Future<void> importICalendar(BuildContext context) async {
    // The whole flow — review before apply included — lives in the shell,
    // because the only part of it that needs this host is reaching the file.
    //
    // Nothing is returned to push. The import writes through the D2 §2.3
    // mutation API, so the document's recorder — the shell's
    // `WebworkUndoStack` — already holds it as a single entry, and undo
    // reaches it like any other edit.
    await runWebworkICalendarImport(context, pickFile: _pickICalendarFile);
  }

  @override
  Future<void> exportICalendar(BuildContext context) async {
    // Same split as the import: the scope choice and the encode are the
    // shell's, and the only part this host owns is reaching a destination the
    // open document does not name.
    await runWebworkICalendarExport(context, saveFile: _writeICalendarFile);
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  /// The shared P8 key flow (`withWebworkKeyFlow`), named locally because every
  /// lifecycle command needs it and the shell owns it: a key-blocked sync cycle
  /// prompts through the same helper, so the two paths cannot drift.
  Future<T?> _withKeyFlow<T>(
    BuildContext context,
    String locator,
    Future<T> Function() action,
  ) =>
      withWebworkKeyFlow(context, locator, action);

  Future<String?> _pickOpenLocation() async {
    // Try a file first (zip/kdbx); fall back to a directory (folder bundle).
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Webwork', extensions: ['zip', 'kdbx']),
    ]);
    if (file != null) return file.path;
    return getDirectoryPath();
  }

  /// Reads a picked `.ics` as text. `text/calendar` files are UTF-8 by
  /// convention and the codec parses a string, so the host's job ends at
  /// turning a picked file into one.
  Future<String?> _pickICalendarFile() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(
        label: 'iCalendar',
        extensions: ['ics'],
        mimeTypes: ['text/calendar'],
      ),
    ]);
    return file?.readAsString();
  }

  /// Runs the native save panel and writes [ics] there, returning the path.
  ///
  /// UTF-8 without a BOM: RFC 5545 §6 fixes `text/calendar`'s charset
  /// parameter, and a BOM is a byte sequence several readers hand back as part
  /// of the first property name.
  Future<String?> _writeICalendarFile(
      String suggestedFileName, String ics) async {
    final location = await getSaveLocation(
      suggestedName: suggestedFileName,
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'iCalendar',
          extensions: ['ics'],
          mimeTypes: ['text/calendar'],
        ),
      ],
    );
    if (location == null) return null;
    await File(location.path).writeAsString(ics, encoding: utf8, flush: true);
    return location.path;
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
