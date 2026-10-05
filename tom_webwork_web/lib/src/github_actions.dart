/// The web root's [WebworkShellActions]: every locator is a GitHub locator.
///
/// The desktop host picks filesystem paths with a native picker; a browser has
/// neither. D3 §5 gives web **GitHub only**, so "pick a document" here means
/// naming `owner/repo[@branch]/path` — which is why this is a separate
/// composition root rather than a flag on the desktop one. Everything
/// distinctive about `WebworkLocalFileActions` is the filesystem.
///
/// Like its desktop counterpart this class performs no IO of its own: it picks
/// locators, runs the dialogs, and hands the work to the lifecycle controller,
/// so a save is one compare-and-swap commit here exactly as it is anywhere
/// else.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'browser_output.dart';
import 'download.dart';

/// The formats a browser build can actually read and write.
///
/// KDBX is absent, and not as a policy choice: `package:kdbx` **links** under
/// dart2js but throws `Unsupported operation: Uint64 accessor not supported by
/// dart2js` the moment it touches a container, in both directions — the KDBX4
/// header's variant dictionary is written with `ByteData.setUint64` and read
/// with `getUint64`, and JavaScript has no 64-bit integer for either to use.
/// See this package's README and the D3 §5 amendment.
const webSupportedFormats = <WebworkDocumentFormat>{
  WebworkDocumentFormat.folderBundle,
  WebworkDocumentFormat.zipBundle,
};

class WebworkGitHubActions
    implements
        WebworkShellActions,
        WebworkLocationBrowser,
        WebworkLocationPicker {
  final WebworkAppState app;

  /// Mints root section ids for new documents. A parameter so a test can make
  /// a created document reproducible.
  final String Function() newId;

  /// The D3 §1.2 `locations` group.
  ///
  /// **In-session on this root**, and that is the honest answer rather than a
  /// shortfall: D3 §5 leaves a browser build no settings container, so a
  /// registry that claimed to persist would be claiming something the platform
  /// cannot do. Opening a second document from the same repository in one
  /// sitting is the case it serves, and it is the same decision already made
  /// for P8 keys here.
  final WebworkLocationRegistry locations;

  /// Builds D3 §6's "Forget this repo/location" over [locations] and the
  /// traces this root keeps — the session's key registry, the session cache,
  /// the journal. Null forgets the `locations` entry and nothing else.
  final WebworkLocationForgetting Function(WebworkLocationRegistry locations)?
      forgetting;

  WebworkGitHubActions(
    this.app, {
    String Function()? newId,
    WebworkLocationRegistry? locations,
    this.forgetting,
  })  : newId = newId ?? _timeOrderedId,
        locations = locations ?? WebworkInMemoryLocationRegistry();

  @override
  Future<void> newDocument(BuildContext context) => runWebworkCreate(
        context,
        pickLocator: (context, request) =>
            _pickNewLocator(context, request, title: 'New document on GitHub'),
        newId: newId,
        onCreated: _remember,
      );

  /// D4 §4.4 Save as, with the same repository picker a new document uses.
  /// W14 offers no KDBX here: this root registers no KDBX codec.
  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {
    await runWebworkSaveAs(
      context,
      locator: locator,
      pickLocator: (context, request) =>
          _pickNewLocator(context, request, title: 'Save as on GitHub'),
      onSaved: _remember,
    );
  }

  /// Where a new container goes: a registered repository, then the locator
  /// dialog with the name and the format's extension filled in.
  Future<String?> _pickNewLocator(
    BuildContext context,
    WebworkCreateRequest request, {
    required String title,
  }) async {
    if (!await _formatIsUsable(context, request.format)) return null;
    if (!context.mounted) return null;
    // A registered repository if the user picks one, so the only part they
    // type is the document's own name. `github:owner/repo` is the least
    // memorable and most typo-prone address in wave 1, and a typo'd locator
    // is indistinguishable from an unrecognised one.
    final prefix = await _pickPrefix(context);
    if (prefix == null || !context.mounted) return null;
    return showWebworkGitHubLocatorDialog(
      context,
      title: title,
      // The suffix the chosen format requires, pre-filled so the one part the
      // user cannot get wrong is the one the format layer cares about.
      initial: '${prefix.isEmpty ? 'github:owner/repo' : prefix}'
          '/${webworkDocumentSlug(request.title)}'
          '${request.format.extension}',
      note: _formatNote,
    );
  }

  @override
  Future<void> openDocument(BuildContext context) => runWebworkOpen(
        context,
        pickLocator: (context) async {
          final prefix = await _pickPrefix(context);
          if (prefix == null || !context.mounted) return null;
          return _pickOpenWithin(context, prefix);
        },
        onOpened: _remember,
      );

  /// D4 §6.1 — the Explorer's LOCATIONS rows: this session's repositories.
  @override
  List<WebworkStorageLocation> get registeredLocations => locations.locations;

  /// D4 §6.1 — a LOCATIONS row: the locator dialog, already inside the
  /// repository the row names.
  @override
  Future<void> openFrom(BuildContext context, String locator) =>
      runWebworkOpen(
        context,
        pickLocator: (context) => _pickOpenWithin(context, locator),
        onOpened: _remember,
      );

  /// D3 §6 "Forget this repo", for the picker and both Settings tabs alike:
  /// asks, then scrubs what this tab kept for [locator] — the session cache,
  /// remembered keys, queued changes — and the `locations` entry.
  @override
  Future<bool> forgetLocation(BuildContext context, String locator) =>
      runWebworkForgetLocation(
        context,
        forgetting: forgetting?.call(locations) ??
            WebworkLocationForgetting(locations: locations),
        location: locator,
        displayName: [
          for (final location in locations.locations)
            if (location.locator == locator) location.displayName,
        ].firstOrNull,
      );

  /// The document inside [prefix] — a registered repository, or the empty
  /// string for anywhere — through the locator dialog, refusing a format this
  /// build cannot read.
  Future<String?> _pickOpenWithin(BuildContext context, String prefix) async {
    final locator = await showWebworkGitHubLocatorDialog(
      context,
      title: 'Open a document from GitHub',
      initial: prefix.isEmpty ? 'github:' : '$prefix/',
      note: _formatNote,
    );
    if (locator == null || !context.mounted) return null;
    final usable = await _formatIsUsable(
      context,
      WebworkDocumentFormat.fromLocator(locator),
    );
    return usable ? locator : null;
  }

  static const _formatNote = 'The browser build reads and writes plaintext '
      'bundles (.webwork, .webwork.zip) on GitHub.';

  /// Offers the registered repositories, or goes straight through when none is.
  ///
  /// Null is the dismissal and the empty string is "somewhere else"; see
  /// `showWebworkLocationPicker`. With nothing registered there is no sheet at
  /// all — a dialog offering an empty list teaches the user that the step is
  /// noise, which is the lesson they then apply to the useful one.
  Future<String?> _pickPrefix(BuildContext context) async {
    final registered = locations.locations;
    if (registered.isEmpty) return '';
    final pick = await showWebworkLocationPicker(
      context,
      locations: registered,
      onForget: forgetLocation,
      tiers: const [WebworkStorageTier.gitHub],
    );
    return switch (pick) {
      null => null,
      WebworkPickedLocation(:final locator) => locator,
      WebworkPickElsewhere() => '',
    };
  }

  /// D4 §5 — the Settings area's Add: a repository, or a folder in one,
  /// through the GitHub place dialog. One tier here, so there is no sheet in
  /// front of it (D3 §5).
  @override
  Future<WebworkStorageLocation?> pickLocation(BuildContext context) =>
      showWebworkGitHubPlaceDialog(
        context,
        title: 'Add a GitHub repository',
        note: _formatNote,
      );

  /// D4 §5 — a location the Settings area added or renamed, kept for the
  /// session like every other entry here.
  @override
  Future<bool> registerLocation(WebworkStorageLocation location) =>
      locations.register(location);

  /// Registers the repository folder [locator] sits in.
  ///
  /// The **containing folder inside the repository**, not the document: the
  /// group is a list of places to look. A document at the repository root
  /// registers `github:owner/repo`, which is the address a user would
  /// otherwise retype.
  Future<void> _remember(String locator) async {
    final location = webworkGitHubFolderLocation(locator);
    if (location != null) await locations.register(location);
  }

  @override
  Future<void> importICalendar(BuildContext context) async {
    // The review-before-apply flow lives in the shell; the only part that needs
    // a host is reaching the source. A browser cannot hand us a file path, so
    // the host's contribution is a paste box — which the shell's own flow
    // already accommodates, since it asks for the `.ics` *text*.
    await runWebworkICalendarImport(context, pickFile: () => _pasteIcs(context));
  }

  @override
  Future<void> exportICalendar(BuildContext context) async {
    // The browser's answer to "pick a destination" is a download: the user
    // chooses where it lands afterwards, in their own chrome. So unlike the
    // import — where the missing file API cost us a paste box — the export
    // needs no substitute affordance at all.
    await runWebworkICalendarExport(
      context,
      saveFile: (fileName, ics) async => downloadTextFile(
        fileName: fileName,
        content: ics,
        mimeType: 'text/calendar;charset=utf-8',
      ),
    );
  }

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {
    // Both targets exist in a browser and neither is the desktop's: printing
    // is the engine's own dialog, and "write a file" is a download.
    await runWebworkPrint(
      context,
      sectionId: sectionId,
      printHtml: printHtmlInBrowser,
      saveFile: (fileName, html) async => downloadTextFile(
        fileName: fileName,
        content: html,
        mimeType: 'text/html;charset=utf-8',
      ),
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
      placeOnClipboard: ({required String html, required String text}) async =>
          await placeBothFlavorsInBrowser(html: html, text: text)
              ? WebworkClipboardPlacement.both
              : WebworkClipboardPlacement.failed,
    );
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  /// Whether this build can actually carry [format], reporting why when not.
  ///
  /// Refused here, in front of the dialog, rather than left to fail at the
  /// codec: an unregistered codec reports that the locator names no known
  /// format, which reads as a typo. The real reason is worth a sentence.
  Future<bool> _formatIsUsable(
    BuildContext context,
    WebworkDocumentFormat format,
  ) async {
    if (webSupportedFormats.contains(format)) return true;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('webwork-web-format-unsupported'),
        title: const Text('Not available in the browser'),
        content: Text(
          'Encrypted ${format.extension} documents cannot be opened in the '
          'browser build: the KDBX container format uses 64-bit integer fields '
          'that JavaScript cannot represent.\n\n'
          'Open this document in the desktop app, or use a plaintext '
          '.webwork or .webwork.zip bundle here.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return false;
  }

  Future<String?> _pasteIcs(BuildContext context) => showDialog<String>(
        context: context,
        builder: (context) => const _PasteDialog(),
      );

  /// A root section id with no `uuid` dependency.
  ///
  /// Format-valid (§3.1 wants a canonical UUID) and unique per document within
  /// a session, which is all a root id has to be: it names a section inside one
  /// container, never a row in a shared table.
  static String _timeOrderedId() {
    final micros = DateTime.now().microsecondsSinceEpoch.toRadixString(16)
        .padLeft(12, '0');
    final tail = micros.substring(micros.length - 12);
    return '${tail.substring(0, 8)}-${tail.substring(8, 12)}-4000-8000-'
        '${DateTime.now().millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0').substring(0, 12)}';
  }
}

/// The browser's stand-in for a file picker: paste the `.ics` text.
class _PasteDialog extends StatefulWidget {
  const _PasteDialog();

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Paste an iCalendar (.ics)'),
        content: SizedBox(
          width: 520,
          child: TextField(
            key: const Key('webwork-web-ics'),
            controller: _controller,
            autofocus: true,
            maxLines: 12,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'BEGIN:VCALENDAR…',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-web-ics-confirm'),
            onPressed: () {
              final text = _controller.text.trim();
              Navigator.pop(context, text.isEmpty ? null : text);
            },
            child: const Text('Import'),
          ),
        ],
      );
}
