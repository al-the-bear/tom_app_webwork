/// D4 §4.5 close & dirty handling, and §2.4's save-all.
///
/// Three different moments, and two of them are the same question:
///
///  * **closing** — a document leaving the open set, whether by its last tab
///    or by the Explorer's "Close document". Unsaved work there is *lost*, so
///    the prompt is save / discard / cancel, and cancel leaves everything as
///    it was.
///  * **exiting** — the same question for every dirty document, and then a
///    **different** one: work that is saved but not yet *delivered* — the
///    D3 §4 commit journal and the D11 §7.3 annotation queue. That work
///    survives the restart, so the warning MAY be overridden. Two dialogs,
///    not one, because "you will lose this" and "this will finish later" must
///    not read alike.
///
/// Every save reached from here is [runWebworkSaveDocument], the Save
/// button's own sequence — there is no second save path.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../controller/workspace_controller.dart';
import '../shell/app_state.dart';
import '../shell/dialogs.dart';
import 'save_flow.dart';

/// The names D4 §4.5's prompt lists for [document]'s unsaved sections, in
/// document order.
///
/// A section that has since been removed cannot be named — it is not in the
/// document any more — so removals are counted in one closing line rather
/// than listed as ids nobody can read.
List<String> webworkUnsavedSectionNames(WebworkDocument document) {
  final ids = document.unsavedSectionIds;
  final names = <String>[
    for (final section in document.sections.values)
      if (ids.contains(section.id))
        section.headline.trim().isEmpty
            ? 'Untitled ${section.type.name} section'
            : section.headline,
  ];
  final removed = ids.where((id) => !document.sections.containsKey(id)).length;
  if (removed > 0) {
    names.add(removed == 1 ? 'A removed section' : '$removed removed sections');
  }
  return names;
}

/// Asks what to do with [locator]'s unsaved changes — the dialog with the
/// history and the section list, which is what makes the conflict sentence
/// and the list reachable at all.
Future<WebworkDirtyChoice> _ask(
  BuildContext context,
  WebworkAppState app,
  String locator,
  WebworkDocument document,
) => showWebworkDirtyDialog(
  context,
  locator,
  history: app.undoFor(locator),
  unsavedSections: webworkUnsavedSectionNames(document),
);

/// Settles [locator]'s unsaved changes before it leaves the open set.
///
/// True when the caller may go ahead: the document was clean, was saved, or
/// the user chose to discard. False on cancel, and also when a save did not
/// happen — declined at the strip warning or the key prompt, or refused by the
/// backend — because a close that went ahead then would discard exactly what
/// the user just asked to keep.
Future<bool> _settle(BuildContext context, String locator) async {
  final app = WebworkAppState.of(context);
  final document = app.workspace.documents[locator];
  if (document == null || !document.dirty) return true;
  final choice = await _ask(context, app, locator, document);
  if (!context.mounted) return false;
  return switch (choice) {
    WebworkDirtyChoice.cancel => false,
    WebworkDirtyChoice.discard => true,
    WebworkDirtyChoice.save =>
      await runWebworkSaveDocument(context, locator) != null,
  };
}

/// Closes the tab at [tabIndex] of [paneIndex], guarding the document it
/// shows (D4 §4.5).
///
/// A tab is a view, and a document stays open in the Explorer while it has
/// none, so closing one of several tabs on a document loses nothing and asks
/// nothing. Closing the **last** tab of a dirty document does ask: save
/// closes the tab over a now-clean document, discard closes the document
/// (the only way to drop an unsaved model is to stop holding it), and cancel
/// leaves the tab and the document exactly as they were.
///
/// Returns whether the tab was closed.
Future<bool> runWebworkCloseTab(
  BuildContext context,
  int paneIndex,
  int tabIndex,
) async {
  final app = WebworkAppState.of(context);
  final workspace = app.workspace;
  if (paneIndex < 0 || paneIndex >= workspace.panes.length) return false;
  final tabs = workspace.panes[paneIndex].tabs;
  if (tabIndex < 0 || tabIndex >= tabs.length) return false;
  final item = tabs[tabIndex];
  final WebworkTab tab;
  switch (item) {
    case WebworkTab():
      tab = item;
    case WebworkFileTab():
      return _closeFileTab(context, app, item);
    case WebworkViewTab() || WebworkSettingsTab():
      workspace.closeTab(paneIndex, tabIndex);
      return true;
  }
  final locator = tab.documentLocator;

  final views = workspace.panes
      .expand((pane) => pane.sectionTabs)
      .where((t) => t.documentLocator == locator)
      .length;
  if (views > 1 || !workspace.isDirty(locator)) {
    workspace.closeTab(paneIndex, tabIndex);
    return true;
  }

  final document = workspace.documents[locator]!;
  final choice = await _ask(context, app, locator, document);
  if (!context.mounted) return false;
  switch (choice) {
    case WebworkDirtyChoice.cancel:
      return false;
    case WebworkDirtyChoice.discard:
      workspace.closeDocument(locator);
      return true;
    case WebworkDirtyChoice.save:
      if (await runWebworkSaveDocument(context, locator) == null) return false;
      // Found again rather than by the indices: the save's dialogs are awaits,
      // and the panes may have been rearranged under them.
      final at = _find(workspace, tab);
      if (at != null) workspace.closeTab(at.$1, at.$2);
      return true;
  }
}

/// D36 §6.2: a file tab's unsaved work is its host's to guard.
Future<bool> _closeFileTab(
  BuildContext context,
  WebworkAppState app,
  WebworkFileTab tab,
) async {
  final host = app.workspaceHost;
  if (host != null && !await host.mayClose(context, tab)) return false;
  // Found again rather than by index: the host's question is an await.
  final at = _findItem(app.workspace, tab);
  if (at != null) app.workspace.closeTab(at.$1, at.$2);
  return true;
}

(int, int)? _find(WebworkWorkspaceController workspace, WebworkTab tab) =>
    _findItem(workspace, tab);

(int, int)? _findItem(
  WebworkWorkspaceController workspace,
  WebworkPaneTab tab,
) {
  final panes = workspace.panes;
  for (var p = 0; p < panes.length; p++) {
    final i = panes[p].tabs.indexOf(tab);
    if (i != -1) return (p, i);
  }
  return null;
}

/// Closes the open document at [locator], guarding its unsaved changes
/// (D4 §4.5). Returns whether it was closed.
Future<bool> runWebworkCloseDocument(
  BuildContext context,
  String locator,
) async {
  final workspace = WebworkAppState.of(context).workspace;
  if (!await _settle(context, locator)) return false;
  workspace.closeDocument(locator);
  return true;
}

/// Saves every open dirty document with the Save button's own steps
/// (D4 §2.4 save-all). Returns how many were saved.
///
/// The set is taken once, before the first save: a document dirtied while the
/// run is waiting on a dialog is the user's next change, not this command's.
/// A document the user declines to save (strip warning, key prompt) is left
/// dirty and the run goes on to the next — declining one is not declining all.
///
/// Dirty file tabs are covered too (D36 §6.2), each saved by its host.
Future<int> runWebworkSaveAll(BuildContext context) async {
  final app = WebworkAppState.of(context);
  final workspace = app.workspace;
  var saved = 0;
  for (final locator in workspace.dirtyDocuments.toList()) {
    if (!context.mounted) break;
    if (await runWebworkSaveDocument(context, locator) != null) saved++;
  }
  final host = app.workspaceHost;
  for (final file in host?.dirtyFiles.toList() ?? const <WebworkFileTab>[]) {
    if (!context.mounted) break;
    if (await host!.save(context, file)) saved++;
  }
  return saved;
}

/// Whether leaving now would put work at risk: an unsaved document, a commit
/// the D3 §4 journal has not delivered, or an annotation the D11 §7.3 queue
/// has not. The one question a host with no dialogs of its own can ask — a
/// browser tab's `beforeunload` — where [runWebworkExitGuard] asks the two
/// halves separately.
bool webworkWorkAtRisk(WebworkAppState app) =>
    webworkWorkAtRiskReason(app) != null;

/// What [webworkWorkAtRisk] finds, one sentence per kind of work, or null
/// when nothing is at risk: the reason a host that asks once for every
/// application (Tom Forge's quit, through the Webwork application's
/// `closing`) shows for Webwork.
String? webworkWorkAtRiskReason(WebworkAppState app) {
  String count(int n, String one, String many) => n == 1 ? one : '$n $many';
  final documents = app.workspace.dirtyDocuments.length;
  final files = app.workspaceHost?.dirtyFiles.length ?? 0;
  final commits = app.sync.aggregate.pendingCount;
  final annotations = app.annotations?.offlineFailureCount ?? 0;
  final lines = [
    if (documents > 0)
      '${count(documents, 'One document has', 'documents have')} unsaved '
          'changes.',
    if (files > 0)
      '${count(files, 'One file has', 'files have')} unsaved changes.',
    if (commits > 0)
      '${count(commits, 'One saved change is', 'saved changes are')} not yet '
          'sent to the remote.',
    if (annotations > 0)
      '${count(annotations, 'One section has', 'sections have')} comments or '
          'tasks not yet delivered.',
  ];
  return lines.isEmpty ? null : lines.join(' ');
}

/// Whether the app may exit (D4 §4.5).
///
/// First every dirty document is settled as a close would settle it; a cancel,
/// or a save that did not happen, keeps the app running. Then, separately,
/// work that is saved but not yet delivered is named — the D3 §4 commit
/// journal and the D11 §7.3 annotation queue — and the user may leave anyway,
/// because both survive the restart.
Future<bool> runWebworkExitGuard(BuildContext context) async {
  final app = WebworkAppState.of(context);
  for (final locator in app.workspace.dirtyDocuments.toList()) {
    if (!context.mounted) return false;
    if (!await _settle(context, locator)) return false;
  }
  // D36 §6.2: quitting lists dirty file tabs with the dirty documents.
  final host = app.workspaceHost;
  for (final file in host?.dirtyFiles.toList() ?? const <WebworkFileTab>[]) {
    if (!context.mounted) return false;
    if (!await host!.settle(context, file)) return false;
  }
  final commits = app.sync.aggregate.pendingCount;
  final annotations = app.annotations?.offlineFailureCount ?? 0;
  if (commits == 0 && annotations == 0) return true;
  if (!context.mounted) return false;
  return showWebworkPendingOnExitDialog(
    context,
    pendingCommits: commits,
    undeliveredAnnotations: annotations,
  );
}
