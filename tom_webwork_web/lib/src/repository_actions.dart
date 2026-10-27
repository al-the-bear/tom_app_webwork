/// The web root's [WebworkShellActions]: every locator names a repository —
/// a GitHub one (`github:`), or a git repository on a server (`git:`).
///
/// The desktop host picks filesystem paths with a native picker; a browser has
/// neither. D3 §5 gives web the **remote tiers only**, so "pick a document"
/// here means naming a repository and a path in it — which is why this is a
/// separate composition root rather than a flag on the desktop one.
/// Everything distinctive about `WebworkLocalFileActions` is the filesystem.
///
/// Like its desktop counterpart this class performs no IO of its own: it picks
/// locators, runs the dialogs, and hands the work to the lifecycle controller,
/// so a save is one compare-and-swap commit here exactly as it is anywhere
/// else.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_reusable_ui/web.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'download.dart';

/// Why a browser cannot reach the git repository at [repository], or null.
///
/// A page may call a server only if the server allows it (CORS), and
/// GitHub's git endpoints send no such headers, so a `github.com`
/// repository is reached through GitHub's API instead — the "A GitHub
/// repository…" row. Another server is tried; one that does not allow it is
/// reported as unreachable when it is first asked.
String? webworkBrowserGitProblem(Uri repository) {
  final host = repository.host.toLowerCase();
  if (host == 'github.com' || host.endsWith('.github.com')) {
    return 'A browser cannot reach GitHub\'s git endpoints. Use "A GitHub '
        'repository…", which reaches the same repository through GitHub\'s '
        'API.';
  }
  if (repository.isScheme('file')) {
    return 'A browser cannot open a repository on this computer.';
  }
  return null;
}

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

class WebworkRepositoryActions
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
  final TomLocationRegistry locations;

  /// Builds D3 §6's "Forget this repo/location" over [locations] and the
  /// traces this root keeps — the session's key registry, the session cache,
  /// the journal. Null forgets the `locations` entry and nothing else.
  final TomLocationForgetting Function(TomLocationRegistry locations)?
      forgetting;

  WebworkRepositoryActions(
    this.app, {
    String Function()? newId,
    TomLocationRegistry? locations,
    this.forgetting,
  })  : newId = newId ?? _timeOrderedId,
        locations = locations ?? TomInMemoryLocationRegistry();

  /// The two tiers a browser reaches (D3 §5): a GitHub repository through
  /// GitHub's API, and a git repository on a server.
  late final WebworkLocationSteps steps = WebworkLocationSteps(
    tiers: const [WebworkStorageTier.gitHub, WebworkStorageTier.git],
    remoteProblem: webworkBrowserGitProblem,
    note: _formatNote,
  );

  @override
  Future<void> newDocument(BuildContext context) => runWebworkCreate(
        context,
        pickLocator: (context, request) =>
            _pickNewLocator(context, request, title: 'New document'),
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

  /// Where a new container goes: the location picker, then the tier's dialog
  /// with the name and the format's extension filled in.
  Future<String?> _pickNewLocator(
    BuildContext context,
    WebworkCreateRequest request, {
    required String title,
  }) async {
    if (!await _formatIsUsable(context, request.format)) return null;
    if (!context.mounted) return null;
    final pick = await _pick(context);
    if (pick == null || !context.mounted) return null;
    return steps.newWithin(
      context,
      pick,
      format: request.format,
      title: request.title,
      dialogTitle: title,
    );
  }

  @override
  Future<void> openDocument(BuildContext context) => runWebworkOpen(
        context,
        pickLocator: (context) async {
          final pick = await _pick(context);
          if (pick == null || !context.mounted) return null;
          return _pickOpenWithin(context, pick);
        },
        onOpened: _remember,
      );

  /// D4 §6.1 — the Explorer's LOCATIONS rows: this session's repositories.
  @override
  List<TomStorageLocation> get registeredLocations => locations.locations;

  /// D4 §6.1 — a LOCATIONS row: the locator dialog, already inside the
  /// repository the row names.
  @override
  Future<void> openFrom(BuildContext context, String locator) =>
      runWebworkOpen(
        context,
        pickLocator: (context) =>
            _pickOpenWithin(context, WebworkPickedLocation(locator)),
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
            TomLocationForgetting(locations: locations),
        location: locator,
        displayName: [
          for (final location in locations.locations)
            if (location.locator == locator) location.displayName,
        ].firstOrNull,
      );

  /// The document inside [pick], through the tier's dialog, refusing a
  /// format this build cannot read.
  Future<String?> _pickOpenWithin(
    BuildContext context,
    WebworkLocationPick pick,
  ) async {
    final locator = await steps.openWithin(context, pick);
    if (locator == null || !context.mounted) return null;
    final usable = await _formatIsUsable(
      context,
      WebworkDocumentFormat.fromLocator(locator),
    );
    return usable ? locator : null;
  }

  static const _formatNote = 'The browser build reads and writes plaintext '
      'bundles (.webwork, .webwork.zip).';

  /// The location picker: this session's places and one row per tier — the
  /// question "GitHub or another git server?" has to be asked somewhere, so
  /// it is shown even with nothing registered.
  Future<WebworkLocationPick?> _pick(BuildContext context) => steps.pick(
        context,
        locations: locations.locations,
        onForget: forgetLocation,
      );

  /// D4 §5 — the Settings area's Add: which tier, then its place dialog.
  @override
  Future<TomStorageLocation?> pickLocation(BuildContext context) =>
      steps.place(context, onForget: forgetLocation);

  /// D4 §5 — a location the Settings area added or renamed, kept for the
  /// session like every other entry here.
  @override
  Future<bool> registerLocation(TomStorageLocation location) =>
      locations.register(location);

  /// Registers the repository folder [locator] sits in.
  ///
  /// The **containing folder inside the repository**, not the document: the
  /// group is a list of places to look, and the repository address is the
  /// least memorable part of a locator to retype.
  Future<void> _remember(String locator) async {
    final location = steps.folderOf(locator);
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
      printHtml: tomPrintHtmlInBrowser,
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
      placeOnClipboard: tomPlaceOnBrowserClipboard,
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
