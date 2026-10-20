import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_reusable_ui/desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';

/// The platform's own file dialogs, behind one seam so a test can stand in
/// for them — `file_selector` is a platform channel, which a widget test
/// cannot answer.
class WebworkNativeFilePickers {
  const WebworkNativeFilePickers();

  /// A single-file container (`.webwork.zip`, `.webwork.kdbx`), or null.
  Future<String?> openContainerFile({String? initialDirectory}) async =>
      (await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Webwork', extensions: ['zip', 'kdbx']),
        ],
        initialDirectory: initialDirectory,
      ))?.path;

  /// A directory — a folder bundle to open, or one to create a document in.
  Future<String?> directory({String? initialDirectory}) =>
      getDirectoryPath(initialDirectory: initialDirectory);

  /// Where to write a new single-file container, or null.
  Future<String?> saveLocation({
    required String suggestedName,
    String? initialDirectory,
  }) async => (await getSaveLocation(
    suggestedName: suggestedName,
    initialDirectory: initialDirectory,
  ))?.path;

  /// An executable — the Node.js the AI settings point at (D13 §9
  /// `ai.nodePath`) — or null. Any file: an executable has no extension on
  /// macOS and Linux, and a filter would hide exactly the file wanted.
  Future<String?> executable() async => (await openFile())?.path;

  /// A KDBX key file, read (D4 §4.2) — any file, since KeePass accepts any
  /// file as a key — or null.
  Future<WebworkKeyFile?> keyFile() async {
    final file = await openFile();
    if (file == null) return null;
    return WebworkKeyFile(locator: file.path, bytes: await file.readAsBytes());
  }
}

/// The desktop root's [WebworkShellActions], over both wave-1 storage tiers
/// (D3 §2): a folder on this computer, through the platform's file dialogs,
/// and a GitHub repository, through a `github:` locator (§2.3).
///
/// The choice between the two is made **once**, in the `locations` picker:
/// it lists every registered location of either tier as one list, then
/// "A folder on this computer…" and "A GitHub repository…". The browser root
/// offers only the second; this root is the one that offers both.
///
/// A filesystem locator is a path whose extension picks the format
/// (`…/doc.webwork/`, `…/doc.webwork.zip`, `…/doc.webwork.kdbx`); a GitHub one
/// is `github:owner/repo[@branch]/path` with the same extensions. This class
/// performs no IO itself: it picks locators, runs the dialogs, and hands the
/// work to the lifecycle controller, so a save is one compare-and-swap commit
/// here exactly as it is on any other backend.
class WebworkLocalFileActions
    implements
        WebworkShellActions,
        WebworkLocationBrowser,
        WebworkLocationPicker,
        WebworkKeyFilePicker,
        WebworkExecutablePicker {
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
  TomLocationRegistry? locations;

  /// Builds D3 §6's "Forget this repo/location" over [locations] and whatever
  /// else the root holds at that moment — the `keys` group, the session's key
  /// registries, the cache, the journal, the backends.
  ///
  /// A factory rather than a value because the key store is late-bound: it
  /// lives inside the settings container. Null forgets the `locations` entry
  /// and nothing else, which is everything a build holding no other trace has.
  final TomLocationForgetting Function(TomLocationRegistry locations)?
      forgetting;

  /// The platform file dialogs; a test passes its own.
  final WebworkNativeFilePickers pickers;

  WebworkLocalFileActions(
    this.app, {
    Uuid? uuid,
    this.locations,
    this.forgetting,
    this.pickers = const WebworkNativeFilePickers(),
  }) : _uuid = uuid ?? const Uuid();

  @override
  Future<void> newDocument(BuildContext context) => runWebworkCreate(
    context,
    pickLocator: (context, request) =>
        _pickSaveLocation(context, request.format, request.title),
    newId: _uuid.v4,
    onCreated: remember,
  );

  /// D4 §4.4 Save as. The conversion, its dialogs and what happens to the
  /// open document are the shell's; this host says where the copy goes, with
  /// the same picker a new document uses, and registers the place.
  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {
    await runWebworkSaveAs(
      context,
      locator: locator,
      pickLocator: (context, request) => _pickSaveLocation(
        context,
        request.format,
        request.title,
        gitHubTitle: 'Save as on GitHub',
      ),
      onSaved: remember,
    );
  }

  /// D4 §4.1, §4.2 — the key file a KDBX key dialog offers beside the
  /// passphrase, through the platform's file dialog.
  @override
  Future<WebworkKeyFile?> pickKeyFile(BuildContext context) =>
      pickers.keyFile();

  /// D13 §9 `ai.nodePath` — the node executable, through the platform's
  /// file dialog.
  @override
  Future<String?> pickExecutable(BuildContext context) => pickers.executable();

  @override
  Future<void> openDocument(BuildContext context) => runWebworkOpen(
    context,
    // The flow — the P8 key prompt, and the report when the backend
    // refuses — is the shell's. This host supplies the picker.
    pickLocator: _pickOpenLocation,
    onOpened: remember,
  );

  /// D4 §6.1 — the Explorer's LOCATIONS rows: the `locations` group, empty
  /// until the settings container has been read.
  @override
  List<TomStorageLocation> get registeredLocations =>
      locations?.locations ?? const [];

  /// D4 §6.1 — a LOCATIONS row: the open flow with the place already chosen,
  /// so the picker sheet is skipped and the tier's own step starts there.
  @override
  Future<void> openFrom(BuildContext context, String locator) =>
      runWebworkOpen(
        context,
        pickLocator: (context) =>
            _pickOpenWithin(context, WebworkPickedLocation(locator)),
        onOpened: remember,
      );

  /// Registers the folder [locator] sits in as a D3 §1.2 location — the
  /// repository folder for a GitHub document, the directory for a local one.
  /// Every command that lands a document calls it, and so does the root for
  /// a document opened by `--open` at launch (woneqrb8), which is why it is
  /// public.
  ///
  /// The **containing folder**, not the document: the group is a list of
  /// places to look, and a list of every document ever opened is the recent-
  /// files list the platform already keeps. The display name is the folder's
  /// own, because that is what the user calls it.
  Future<void> remember(String locator) async {
    final registry = locations;
    if (registry == null) return;
    if (WebworkStorageTier.of(locator) == WebworkStorageTier.gitHub) {
      final location = webworkGitHubFolderLocation(locator);
      if (location != null) await registry.register(location);
      return;
    }
    await registry.register(_folderLocation(File(locator).parent.path));
  }

  /// D4 §5 — the Settings area's Add: the same sheet New and Open start
  /// from, asking only "a folder or a repository?" — the registered rows are
  /// left off it, since a place already registered is not one to add — then
  /// the tier's own way of naming a place: the platform's directory dialog,
  /// or the GitHub place dialog.
  @override
  Future<TomStorageLocation?> pickLocation(BuildContext context) async {
    final pick = await showWebworkLocationPicker(
      context,
      locations: const [],
      onForget: forgetLocation,
      tiers: const [
        WebworkStorageTier.localFolder,
        WebworkStorageTier.gitHub,
      ],
    );
    if (pick is! WebworkPickElsewhere || !context.mounted) return null;
    switch (pick.tier) {
      case WebworkStorageTier.gitHub:
        return showWebworkGitHubPlaceDialog(
          context,
          title: 'Add a GitHub repository',
        );
      case WebworkStorageTier.localFolder:
        final folder = await pickers.directory();
        return folder == null ? null : _folderLocation(folder);
    }
  }

  /// D4 §5 — a location the Settings area added or renamed. Before the
  /// settings container has been read there is nothing to write to, and
  /// "not saved" is the truthful answer.
  @override
  Future<bool> registerLocation(TomStorageLocation location) async {
    final registry = locations;
    if (registry == null) return false;
    return registry.register(location);
  }

  /// A folder as a location, named by its own name — what the user calls it.
  static TomStorageLocation _folderLocation(String folder) {
    final name = folder.split(Platform.pathSeparator).last;
    return TomStorageLocation(
      displayName: name.isEmpty ? folder : name,
      locator: folder,
    );
  }

  // There is deliberately no `saveActiveDocument` here. A save writes to a
  // locator the document already carries, through backends the lifecycle
  // controller already holds, so no part of it needs this host — it is
  // `runWebworkSave` in the shell, invoked by the shell's own save affordances.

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
      printHtml: tomPrintHtmlWithPlatform,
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
      placeOnClipboard: webworkRichClipboard.place,
    );
  }

  /// D3 §6 "Forget this repo/location", for the picker and both Settings
  /// tabs alike: asks, then scrubs every trace this root keeps for [locator].
  /// Nothing to forget before the settings container has been read.
  @override
  Future<bool> forgetLocation(BuildContext context, String locator) async {
    final registry = locations;
    if (registry == null) return false;
    return runWebworkForgetLocation(
      context,
      forgetting: forgetting?.call(registry) ??
          TomLocationForgetting(locations: registry),
      location: locator,
      displayName: _displayNameOf(registry, locator),
    );
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  /// Where a document is, in either tier: one location picker, then the
  /// tier's own way of naming the place.
  ///
  /// The picker is shown even with nothing registered — unlike the browser
  /// root, which has one tier and skips it — because here it is also the
  /// question "a folder or a repository?", which has to be asked somewhere.
  Future<WebworkLocationPick?> _pickLocation(BuildContext context) =>
      showWebworkLocationPicker(
        context,
        locations: locations?.locations ?? const [],
        onForget: forgetLocation,
        tiers: const [
          WebworkStorageTier.localFolder,
          WebworkStorageTier.gitHub,
        ],
      );

  static String? _displayNameOf(
    TomLocationRegistry registry,
    String locator,
  ) {
    for (final location in registry.locations) {
      if (location.locator == locator) return location.displayName;
    }
    return null;
  }

  Future<String?> _pickOpenLocation(BuildContext context) async {
    final pick = await _pickLocation(context);
    if (pick == null || !context.mounted) return null;
    return _pickOpenWithin(context, pick);
  }

  /// The document inside [pick]: the GitHub locator dialog or the native
  /// file dialogs, starting at the picked location.
  Future<String?> _pickOpenWithin(
    BuildContext context,
    WebworkLocationPick pick,
  ) async {
    final (tier, start) = switch (pick) {
      WebworkPickedLocation(:final locator) => (
        WebworkStorageTier.of(locator),
        locator,
      ),
      WebworkPickElsewhere(:final tier) => (tier, null),
    };
    if (tier == WebworkStorageTier.gitHub) {
      return showWebworkGitHubLocatorDialog(
        context,
        title: 'Open a document from GitHub',
        initial: start == null ? 'github:' : '$start/',
      );
    }
    // Try a file first (zip/kdbx); fall back to a directory (folder bundle).
    final file = await pickers.openContainerFile(initialDirectory: start);
    if (file != null) return file;
    return pickers.directory(initialDirectory: start);
  }

  /// Reads a picked `.ics` as text. `text/calendar` files are UTF-8 by
  /// convention and the codec parses a string, so the host's job ends at
  /// turning a picked file into one.
  Future<String?> _pickICalendarFile() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'iCalendar',
          extensions: ['ics'],
          mimeTypes: ['text/calendar'],
        ),
      ],
    );
    return file?.readAsString();
  }

  /// Runs the native save panel and writes [ics] there, returning the path.
  ///
  /// UTF-8 without a BOM: RFC 5545 §6 fixes `text/calendar`'s charset
  /// parameter, and a BOM is a byte sequence several readers hand back as part
  /// of the first property name.
  Future<String?> _writeICalendarFile(
    String suggestedFileName,
    String ics,
  ) async {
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
  Future<String?> _writeHtmlFile(String suggestedFileName, String html) async {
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

  Future<String?> _pickSaveLocation(
    BuildContext context,
    WebworkDocumentFormat format,
    String title, {
    String gitHubTitle = 'New document on GitHub',
  }) async {
    final pick = await _pickLocation(context);
    if (pick == null || !context.mounted) return null;
    final (tier, start) = switch (pick) {
      WebworkPickedLocation(:final locator) => (
        WebworkStorageTier.of(locator),
        locator,
      ),
      WebworkPickElsewhere(:final tier) => (tier, null),
    };
    final name = '${webworkDocumentSlug(title)}${format.extension}';
    if (tier == WebworkStorageTier.gitHub) {
      return showWebworkGitHubLocatorDialog(
        context,
        title: gitHubTitle,
        // The name and the format's extension filled in, so the one part left
        // to type is where in which repository.
        initial: '${start ?? 'github:owner/repo'}/$name',
      );
    }
    if (format == WebworkDocumentFormat.folderBundle) {
      final dir = await pickers.directory(initialDirectory: start);
      if (dir == null) return null;
      return '$dir/$name';
    }
    return pickers.saveLocation(suggestedName: name, initialDirectory: start);
  }
}
