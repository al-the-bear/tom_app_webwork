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

import 'package:material_ui/material_ui.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart'
    show TomAlertDialog, TomFilledButton, TomTextButton;
import 'package:tom_host_ui/web.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'download.dart';
import 'texts.dart';

/// This application's own texts.
TomTexts get _texts => webworkWebTexts();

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
    return _texts.text('git.githubEndpointsMessage.text');
  }
  if (repository.isScheme('file')) {
    return _texts.text('git.localRepositoryMessage.text');
  }
  return null;
}

class WebworkRepositoryActions
    implements
        WebworkShellActions,
        WebworkLocationBrowser,
        WebworkLocationPicker,
        WebworkAttachmentActions {
  final WebworkAppState app;

  /// Mints root section ids for new documents. A parameter so a test can make
  /// a created document reproducible.
  final String Function() newId;

  /// The D3 §1.2 `locations` group.
  ///
  /// The root passes one that holds what the tab registers until the
  /// settings passphrase is typed and keeps it in the settings container
  /// after (D3 §1.4); without one, the places last for the session.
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
  }) : newId = newId ?? _timeOrderedId,
       locations = locations ?? TomInMemoryLocationRegistry();

  /// The two tiers a browser reaches (D3 §5): a GitHub repository through
  /// GitHub's API, and a git repository on a server.
  late final TomLocationSteps steps = TomLocationSteps(
    tiers: const [TomStorageTier.gitHub, TomStorageTier.git],
    kinds: webworkStorageKinds,
    remoteProblem: webworkBrowserGitProblem,
  );

  @override
  Future<void> newDocument(BuildContext context) => runWebworkCreate(
    context,
    pickLocator: (context, request) => _pickNewLocator(
      context,
      request,
      title: _texts.text('files.newDocumentTitleText.label'),
    ),
    newId: newId,
    onCreated: _remember,
  );

  /// D4 §4.4 Save as, with the same repository picker a new document uses.
  /// W14 offers every format this root's store writes, KDBX included.
  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {
    await runWebworkSaveAs(
      context,
      locator: locator,
      pickLocator: (context, request) => _pickNewLocator(
        context,
        request,
        title: _texts.text('files.saveAsTitleText.label'),
      ),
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
    final pick = await _pick(context);
    if (pick == null || !context.mounted) return null;
    return steps.newWithin(
      context,
      pick,
      kind: webworkStorageKindOf(request.format),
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

  /// D4 §6.1 — the Explorer's LOCATIONS rows: the registered repositories.
  @override
  List<TomStorageLocation> get registeredLocations => locations.locations;

  /// D4 §6.1 — a LOCATIONS row: the locator dialog, already inside the
  /// repository the row names.
  @override
  Future<void> openFrom(BuildContext context, String locator) => runWebworkOpen(
    context,
    pickLocator: (context) =>
        _pickOpenWithin(context, TomPickedLocation(locator)),
    onOpened: _remember,
  );

  /// D3 §6 "Forget this repo", for the picker and both Settings tabs alike:
  /// asks, then scrubs what this tab kept for [locator] — the session cache,
  /// remembered keys, queued changes — and the `locations` entry.
  @override
  Future<bool> forgetLocation(BuildContext context, String locator) =>
      runWebworkForgetLocation(
        context,
        forgetting:
            forgetting?.call(locations) ??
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
    TomLocationPick pick,
  ) async {
    return steps.openWithin(context, pick);
  }

  /// The location picker: the registered places and one row per tier — the
  /// question "GitHub or another git server?" has to be asked somewhere, so
  /// it is shown even with nothing registered.
  Future<TomLocationPick?> _pick(BuildContext context) => steps.pick(
    context,
    locations: locations.locations,
    onForget: forgetLocation,
    onChanged: WebworkAppState.maybeOf(context)?.locationsChanged,
  );

  /// D4 §5 — the Settings area's Add: which tier, then its place dialog.
  @override
  Future<TomStorageLocation?> pickLocation(BuildContext context) =>
      steps.place(context, onForget: forgetLocation);

  /// D4 §5 — a location the Settings area added or renamed, kept in
  /// [locations].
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
    await runWebworkICalendarImport(
      context,
      pickFile: () => _pasteIcs(context),
    );
  }

  /// D2 §2.5 in a browser: the file in a new tab, where the browser's own
  /// handler for the type shows it.
  @override
  Future<void> openExternally(WebworkAttachmentFile file) async {
    if (!openBytesInTab(bytes: file.bytes, mimeType: file.mimeType)) {
      throw StateError('the browser did not open a tab for ${file.name}');
    }
  }

  /// D2 §2.5 in a browser: *Save as* is a download.
  @override
  Future<String?> saveAs(WebworkAttachmentFile file) async => downloadBytes(
    fileName: file.name,
    bytes: file.bytes,
    mimeType: file.mimeType,
  );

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
    final micros = DateTime.now().microsecondsSinceEpoch
        .toRadixString(16)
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
  // The root's own dialog, constructed under the root's scope: its texts
  // and grades are `tom_webwork_web.icsPaste.*`.
  Widget build(BuildContext context) => webworkInPackageScope(
    webworkWebPackage,
    () => TomAlertDialog(
      tomId: 'icsPaste.pasteDialog',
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
        TomTextButton(
          tomId: 'icsPaste.cancelButton',
          onPressed: () => Navigator.pop(context),
        ),
        TomFilledButton(
          key: const Key('webwork-web-ics-confirm'),
          tomId: 'icsPaste.importButton',
          onPressed: () {
            final text = _controller.text.trim();
            Navigator.pop(context, text.isEmpty ? null : text);
          },
        ),
      ],
    ),
  );
}
