import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_reusable_ui/desktop.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_file_system/tom_file_system.dart';

/// The hosted D3 §1.2 `locations` capability — the Explorer's LOCATIONS rows
/// and the Settings area's Add, over the module's container (D4 §6.1, §5).
///
/// The two shell ports in one, because the one object that holds the
/// registry — the module, whose container the group lives in — answers both,
/// and the actions bound to every hosted state delegate to it. A module that
/// keeps no container lists nothing and registers nothing, which is the
/// truthful state.
abstract interface class WebworkForgeLocations
    implements WebworkLocationBrowser, WebworkLocationPicker {}

/// The Forge host's [WebworkShellActions] — the D5 §7/§8 and D9 §6.2 flows,
/// reachable from a hosted document.
///
/// The flows themselves are the shell's (`runWebworkPrint`,
/// `runWebworkCopyWithFormatting`, `runWebworkICalendarExport`,
/// `runWebworkICalendarImport`), exactly as the standalone root runs them. What
/// a host supplies is the part that reaches outside the document, and this
/// class supplies it from what a Forge host has:
///
/// - **a file a flow writes** — the shell's save dialog
///   ([ForgeDialogManager.showSaveDialog]) picks it, and the shell's
///   [TomFileSystem] writes it, so an export lands wherever the host's file
///   system says (a real disk in the Forge app, the memory file system in a
///   test);
/// - **a file a flow reads** — the shell's open dialog and the same file
///   system;
/// - **a printer** — the desktop print path ([tomPrintHtmlWithPlatform]);
/// - **the clipboard** — the desktop two-flavor channel
///   ([webworkRichClipboard.place]). Forge's own `ForgeClipboard` carries text
///   only, and §7 forbids the shortcut of placing just the plain flavor.
///
/// Opening, creating and converting documents are the shell's own flows
/// (`runWebworkOpen`, `runWebworkCreate`, `runWebworkSaveAs`) into the
/// module's session state, with the module's location picker over every
/// desktop tier (D3 §5): [openDocumentCommand], [newDocumentCommand] and
/// [saveAsCommand]. A document that lands in the session gets its Forge tab
/// from the module, which keeps one tab per open document. The `locations`
/// group is [locations]' — the module's — and the browser and picker ports
/// delegate to it.
///
/// Nothing here writes to Forge's configuration, module storage or secret
/// store (D12 §5): a written file is a file the user chose.
class WebworkForgeShellActions
    implements WebworkShellActions, WebworkLocationBrowser, WebworkLocationPicker {
  WebworkForgeShellActions({
    required this.dialogs,
    required this.files,
    this.openDocumentCommand,
    this.newDocumentCommand,
    this.saveAsCommand,
    this.locations,
    TomPrintHtml? printHtml,
    TomPlaceOnClipboard? placeOnClipboard,
  })  : printHtml = printHtml ?? tomPrintHtmlWithPlatform,
        placeOnClipboard = placeOnClipboard ?? webworkRichClipboard.place;

  /// The shell's dialog surface — where a save or open location is chosen.
  final ForgeDialogManager dialogs;

  /// The shell's file system — what writes an exported file and reads an
  /// imported one.
  final TomFileSystem files;

  /// The module's open command, or null when the host offers none.
  final Future<void> Function(BuildContext context)? openDocumentCommand;

  /// D4 §4.1 New, into the session; null for a host that creates nothing.
  final Future<void> Function(BuildContext context)? newDocumentCommand;

  /// D4 §4.4 Save as, of [locator] or the active document; null for a host
  /// that converts nothing.
  final Future<void> Function(BuildContext context, {String? locator})?
  saveAsCommand;

  /// The module's `locations` group and place picker, or null when the host
  /// keeps none — then nothing is listed and nothing is registered.
  final WebworkForgeLocations? locations;

  /// The print capability; the desktop print path unless a test says
  /// otherwise.
  final TomPrintHtml printHtml;

  /// The clipboard capability; the desktop two-flavor channel unless a test
  /// says otherwise.
  final TomPlaceOnClipboard placeOnClipboard;

  @override
  Future<void> newDocument(BuildContext context) async =>
      newDocumentCommand?.call(context);

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async =>
      saveAsCommand?.call(context, locator: locator);

  @override
  Future<void> openDocument(BuildContext context) async =>
      openDocumentCommand?.call(context);

  @override
  List<TomStorageLocation> get registeredLocations =>
      locations?.registeredLocations ?? const [];

  @override
  Future<void> openFrom(BuildContext context, String locator) async =>
      locations?.openFrom(context, locator);

  @override
  Future<bool> forgetLocation(BuildContext context, String locator) async =>
      await locations?.forgetLocation(context, locator) ?? false;

  @override
  Future<bool> registerLocation(TomStorageLocation location) async =>
      await locations?.registerLocation(location) ?? false;

  @override
  Future<TomStorageLocation?> pickLocation(BuildContext context) async =>
      locations?.pickLocation(context);

  @override
  Future<void> importICalendar(BuildContext context) =>
      runWebworkICalendarImport(context, pickFile: _readICalendarFile);

  @override
  Future<void> exportICalendar(BuildContext context) =>
      runWebworkICalendarExport(
        context,
        saveFile: (name, ics) => _write(
          name,
          ics,
          title: 'Export iCalendar',
          filter: const FileFilter(name: 'iCalendar', extensions: ['ics']),
        ),
      );

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) =>
      runWebworkPrint(
        context,
        sectionId: sectionId,
        printHtml: printHtml,
        saveFile: (name, html) => _write(
          name,
          html,
          title: 'Export HTML',
          filter: const FileFilter(name: 'HTML', extensions: ['html', 'htm']),
        ),
      );

  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) =>
      runWebworkCopyWithFormatting(
        context,
        sectionId: sectionId,
        placeOnClipboard: placeOnClipboard,
      );

  /// Asks the shell where [suggestedName] goes, writes [content] there, and
  /// answers the path — null when the user cancelled.
  ///
  /// The suggestion is a bare file name; the dialog resolves it against
  /// whatever directory it opens in.
  Future<String?> _write(
    String suggestedName,
    String content, {
    required String title,
    required FileFilter filter,
  }) async {
    final target = await dialogs.showSaveDialog(
      title: title,
      defaultUri: Uri.file(suggestedName),
      filters: [filter],
    );
    if (target == null) return null;
    await files.writeText(target, content);
    return target.toFilePath();
  }

  /// Reads a picked `.ics` as text, through the shell's dialog and file system.
  Future<String?> _readICalendarFile() async {
    final picked = await dialogs.showOpenDialog(
      title: 'Import iCalendar',
      filters: const [FileFilter(name: 'iCalendar', extensions: ['ics'])],
    );
    if (picked == null || picked.isEmpty) return null;
    return files.readText(picked.first);
  }
}
