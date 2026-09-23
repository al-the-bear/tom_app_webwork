import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';

import 'rich_clipboard.dart';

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

  /// The D3 §1.2 `locations` group, once the settings container is open.
  ///
  /// **Mutable and null until then.** The actions are built in `initState` and
  /// the container is read after the first frame, so a constructor argument
  /// would always be null; a build that has not hydrated yet offers no
  /// registered locations and registers none, which is the truthful state
  /// rather than a queue nobody drains.
  ///
  /// It lives here rather than on the shell because registering a location is
  /// part of a **lifecycle command** — `WebworkShellActions`' membership rule
  /// is "everything here reaches a file the shell cannot reach on its own",
  /// and the settings container is exactly that.
  WebworkLocationRegistry? locations;

  WebworkLocalFileActions(this.app, {Uuid? uuid, this.locations})
      : _uuid = uuid ?? const Uuid();

  WebworkWorkspaceController get _ws => app.workspace;
  WebworkLifecycleController get _lifecycle => app.lifecycle;

  @override
  Future<void> newDocument(BuildContext context) async {
    final request = await showWebworkCreateDialog(context);
    if (request == null || !context.mounted) return;

    final locator = await _pickSaveLocation(
      context,
      request.format,
      request.title,
    );
    if (locator == null || !context.mounted) return;

    final document = _lifecycle.newDocument(
      title: request.title,
      rootId: _uuid.v4(),
      // D1 §5.1 — the roaming `preferences` group's default categories. The
      // canonical form, because that group treats them as a set.
      categories: app.preferences.preferences.canonicalCategories,
    );

    final open = await _withKeyFlow(
      context,
      locator,
      () => _lifecycle.create(locator, document),
    );
    if (open == null) return;
    // Registered only once the document actually landed. A locator the user
    // picked and the write then refused is not a place they keep documents.
    await _remember(locator);
    if (context.mounted) _ws.openDocument(open);
  }

  @override
  Future<void> openDocument(BuildContext context) async {
    final locator = await _pickOpenLocation(context);
    if (locator == null || !context.mounted) return;

    final open = await _withKeyFlow(
      context,
      locator,
      () => _lifecycle.open(locator),
    );
    if (open == null) return;
    await _remember(locator);
    if (context.mounted) _ws.openDocument(open);
  }

  /// Registers the folder [locator] sits in as a D3 §1.2 location.
  ///
  /// The **containing folder**, not the document: the group is a list of
  /// places to look, and a list of every document ever opened is the recent-
  /// files list the platform already keeps. The display name is the folder's
  /// own, because that is what the user calls it.
  Future<void> _remember(String locator) async {
    final registry = locations;
    if (registry == null) return;
    final folder = File(locator).parent.path;
    final name = folder.split(Platform.pathSeparator).last;
    await registry.register(WebworkStorageLocation(
      displayName: name.isEmpty ? folder : name,
      locator: folder,
    ));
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

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {
    // Both targets are reachable here, so both are offered: a printer through
    // the platform pipeline (which is also where a PDF comes from — every
    // desktop print dialog can save one), and a file through the same save
    // panel every other export uses.
    await runWebworkPrint(
      context,
      sectionId: sectionId,
      printHtml: _printHtml,
      saveFile: _writeHtmlFile,
    );
  }

  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) async {
    await runWebworkCopyWithFormatting(
      context,
      sectionId: sectionId,
      placeOnClipboard: placeWebworkClipboard,
    );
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

  /// Picks a document to open, starting from a registered location when the
  /// user chooses one.
  ///
  /// With nothing registered this is the native picker and nothing else — an
  /// intermediate dialog offering an empty list teaches the user that the step
  /// is noise, which is the lesson they then apply to the useful one.
  Future<String?> _pickOpenLocation(BuildContext context) async {
    final registered = locations?.locations ?? const [];
    String? start;
    if (registered.isNotEmpty) {
      final choice = await showWebworkLocationPicker(
        context,
        locations: registered,
        onForget: (locator) async {
          await locations?.forget(locator);
        },
      );
      // Distinguishes "dismissed" from "browse from anywhere": the picker
      // answers null for the first and an empty locator for the second.
      if (choice == null) return null;
      if (choice.isNotEmpty) start = choice;
    }
    // Try a file first (zip/kdbx); fall back to a directory (folder bundle).
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Webwork', extensions: ['zip', 'kdbx']),
      ],
      initialDirectory: start,
    );
    if (file != null) return file.path;
    return getDirectoryPath(initialDirectory: start);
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

  /// Runs the native save panel and writes one self-contained `.html` there.
  Future<String?> _writeHtmlFile(
      String suggestedFileName, String html) async {
    final location = await getSaveLocation(
      suggestedName: suggestedFileName,
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'HTML',
          extensions: ['html', 'htm'],
          mimeTypes: ['text/html'],
        ),
      ],
    );
    if (location == null) return null;
    await File(location.path).writeAsString(html, encoding: utf8, flush: true);
    return location.path;
  }

  /// Hands the §8 rendering to the platform's own print pipeline.
  ///
  /// The mechanism is deliberately the boring one: write the self-contained
  /// document to a scratch file and open it with the OS opener, which lands in
  /// the default browser, whose print dialog both prints and saves a PDF. That
  /// is what §8 means by "render the same HTML-equivalent layout via the
  /// platform/print backend" — one rendering, laid out by the platform. A
  /// second Dart-side PDF writer would be a second layout engine for a format
  /// the platform already renders from the first.
  ///
  /// The file is *not* deleted afterwards: the opener returns as soon as the
  /// handoff succeeds, long before the browser has read the file, and deleting
  /// it here is a race whose loser is a blank print preview. It lands in the
  /// OS scratch directory, which is the OS's to reclaim.
  Future<String?> _printHtml(String jobTitle, String html) async {
    final opener = switch (Platform.operatingSystem) {
      'macos' => ('open', <String>[]),
      'windows' => ('cmd', <String>['/c', 'start', '']),
      _ => ('xdg-open', <String>[]),
    };
    try {
      final scratch = await Directory.systemTemp.createTemp('webwork_print_');
      final file = File('${scratch.path}/print.html');
      await file.writeAsString(html, encoding: utf8, flush: true);
      final result = await Process.run(
        opener.$1,
        [...opener.$2, file.path],
      );
      if (result.exitCode != 0) return null;
      return 'your browser — print or save as PDF from there';
    } on ProcessException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<String?> _pickSaveLocation(
    BuildContext context,
    WebworkDocumentFormat format,
    String title,
  ) async {
    final registered = locations?.locations ?? const [];
    String? start;
    if (registered.isNotEmpty) {
      final choice = await showWebworkLocationPicker(
        context,
        locations: registered,
        onForget: (locator) async {
          await locations?.forget(locator);
        },
      );
      if (choice == null) return null;
      if (choice.isNotEmpty) start = choice;
    }
    final slug = title.trim().isEmpty ? 'untitled' : title.trim();
    if (format == WebworkDocumentFormat.folderBundle) {
      final dir = await getDirectoryPath(initialDirectory: start);
      if (dir == null) return null;
      return '$dir/$slug${format.extension}';
    }
    final location = await getSaveLocation(
      suggestedName: '$slug${format.extension}',
      initialDirectory: start,
    );
    return location?.path;
  }
}
