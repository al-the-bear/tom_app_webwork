/// The shell's save flow (spec_app_shell §4.3): integrate → warn → key →
/// commit → report.
///
/// Saving the active document needs nothing from the host. It writes to a
/// locator the document already has, so there is no picker; the P7/W13 strip
/// warning, the P8 key prompt, the dirty flag and the D1 §8.4 conflict routing
/// are all shell policy. That is why saving is *not* a `WebworkShellActions`
/// command: while it was one, a host could implement the whole interface
/// correctly by every visible measure and still never tell the user that a save
/// had overwritten a colleague's section, and the D12 Forge host would have had
/// to re-derive the sequence to avoid it.
///
/// The shell's own save affordances (the §2.4 icon bar, the §3.2 overlay
/// cluster) therefore call this directly and are enabled on an active tab
/// alone. "Every save reports its conflicts" is then a property of the shell,
/// not a promise each host has to remember to keep.
library;

import 'package:flutter/widgets.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../controller/workspace_controller.dart';
import 'integrate_dialog.dart';
import 'open_flow.dart';
import '../merge/merge_view.dart';
import '../shell/app_state.dart';
import '../shell/dialogs.dart';

/// The serializer's warnings that the pre-save dialog did **not** already make.
///
/// `WebworkSaveResult.warnings` is what the serializer actually did;
/// [webworkStripPasswordSections] run on the in-memory document is what the shell
/// could *predict*. The two agree today only because one implementation feeds
/// both — and “today” is the whole point: a format-specific drop, or a field a
/// container will not take, is produced by the writer and cannot be foreseen by
/// a pre-flight that does not know the format's rules.
///
/// Subtracted rather than simply shown, because the overlap is the common case:
/// an ordinary plaintext save of a document with password sections warns twice
/// about the same sections, once before ("will be stripped", with a choice) and
/// once after ("were stripped", with none). Showing the second is how a dialog
/// becomes one that is dismissed unread — which would cost exactly the
/// unforeseeable warning this exists to deliver.
///
/// Order is the serializer's. A warning is matched by its whole text, which is
/// what the two producers share; matching on a section id would need both sides
/// to carry one, and today neither does.
///
/// Shared by the save and the Save as (D4 §4.4), which ask the same W13
/// question before their write and report the same way after it.
List<String> webworkUnreportedSaveWarnings({
  required List<String> reported,
  required List<String> produced,
}) {
  if (reported.isEmpty) return List.unmodifiable(produced);
  final seen = reported.toSet();
  return List.unmodifiable([
    for (final warning in produced)
      if (!seen.contains(warning)) warning,
  ]);
}

/// Saves the active tab's document to its current locator and format.
///
/// Returns the result, or `null` when there was nothing to save or the user
/// declined at the strip warning or the key prompt. The result is returned
/// rather than swallowed so a host that wants to say more about a save can,
/// without having to reproduce any of the steps to get at it.
///
/// A file tab is saved by its host (D36 §6.2), which reports nothing a
/// document save would; the result is then null.
Future<WebworkSaveResult?> runWebworkSave(BuildContext context) async {
  final app = WebworkAppState.of(context);
  final item = app.workspace.activeItem;
  if (item is WebworkFileTab) {
    await app.workspaceHost?.save(context, item);
    return null;
  }
  final tab = app.workspace.activeTab;
  if (tab == null) return null;
  return runWebworkSaveDocument(context, tab.documentLocator);
}

/// Saves the open document at [locator] — the per-document steps every save
/// takes, whoever asked: the Save button (through [runWebworkSave]), save-all,
/// and the D4 §4.5 close and exit prompts. One sequence, so a save reached
/// from a close prompt warns, asks for a key and reports its conflicts exactly
/// as the Save button does.
///
/// Returns null when [locator] is not open, or the user declined at the strip
/// warning or the key prompt, or the backend refused — in every case the
/// document is still unsaved, which is what a caller deciding whether to close
/// it needs to know.
Future<WebworkSaveResult?> runWebworkSaveDocument(
  BuildContext context,
  String locator,
) async {
  // Read before the first `await`, for the reason [showWebworkMergeView]
  // documents: a dialog's own context sits above the shell's scope.
  final app = WebworkAppState.of(context);

  final open = app.workspace.handleFor(locator);
  if (open == null) return null;

  // Step 1 (W12, D5 §4): integrate external references — before the strip,
  // so what the strip and the write see is the document as integrated.
  final integration = await _integrate(context, app, open);
  if (integration == null) return null;
  final integrated = !integration.isEmpty;
  // A save that does not complete after an integration keeps it (D5 §4.2)
  // and has to say so: the document now holds sections the user has not
  // seen saved.
  Future<WebworkSaveResult?> notSaved() async {
    if (integrated && context.mounted) {
      await showWebworkIntegratedNotSaved(context);
    }
    return null;
  }

  // Warn before a plaintext save that would drop password sections (P7/W13).
  // The serializer strips them either way and reports it in the result; asking
  // first is what makes it a choice rather than a surprise.
  //
  // Held, not discarded: what was said HERE is what the post-save report has to
  // subtract, or it repeats the list the user has just agreed to.
  var reported = const <String>[];
  if (!open.format.isEncrypted) {
    final strip = webworkStripPasswordSections(open.document);
    if (strip.warnings.isNotEmpty) {
      if (!context.mounted) return null;
      // No KDBX original here: the document is plaintext, and its password
      // sections exist only in memory.
      final proceed = await showWebworkStripWarning(
        context,
        webworkStrippedSections(open.document),
        target: open.locator,
      );
      if (!proceed) return notSaved();
      reported = strip.warnings;
    }
  }

  if (!context.mounted) return null;
  // The other producer of D28 §8 progress. The sync engine publishes its own
  // through the status stream; a save the user asked for has no engine running
  // it, so it reports here. Cleared in a `finally` — a save that threw is a
  // save no longer in flight, and a bar left over a stopped document is a
  // worse report than none.
  // Through the shared step, so a save the backend refuses is reported as an
  // open is: the storage layer's own sentence, and "Try again" only where
  // trying again can end differently.
  final result = await runWebworkStorageStep<WebworkSaveResult>(
    context,
    step: WebworkStorageStep.save,
    locator: open.locator,
    action: () async {
      try {
        return await app.lifecycle.save(
          open,
          onProgress: (progress) =>
              app.sync.reportCommitProgress(open.locator, progress),
        );
      } finally {
        app.sync.reportCommitProgress(open.locator, null);
      }
    },
  );
  if (result == null) return notSaved();
  app.workspace.documentSaved(open.locator);

  // What the serializer reported and the pre-flight could not. Before the
  // merge view rather than after: this one is an acknowledgement of the write
  // that just happened, and the merge view is WORK — putting an extra dialog
  // after a user has finished resolving reads as an interruption of something
  // already completed, while putting it first costs one tap on the way in.
  final unreported = webworkUnreportedSaveWarnings(
    reported: reported,
    produced: result.warnings,
  );
  if (unreported.isNotEmpty && context.mounted) {
    await showWebworkSaveWarnings(context, unreported);
  }

  // A save that lost a CAS race converged automatically, and D1 §8.4 records
  // whatever the merge could not settle. Those records go to the same place a
  // sync cycle's do — the engine's flagged set — so the status line shows one
  // conflict count and the D5 §5 view is reached by one route, whichever
  // produced it (D28 §8: "adds no new conflict UI").
  //
  // The view is opened rather than merely flagged because this conflict has a
  // reader in front of it right now: they pressed Save. A flag alone would put
  // the one notice they get behind a click they have no reason to make.
  if (result.conflicts.isNotEmpty) {
    app.sync.recordConflicts(open.locator, result.conflicts);
    if (context.mounted) {
      await showWebworkMergeView(context, locator: open.locator);
    }
  }
  return result;
}

/// Runs W12 for [open]: lists the external documents it references, asks,
/// and integrates what was chosen.
///
/// Returns the result — empty when the document has no external references
/// or the user kept them — or null when the save is not to go on: the dialog
/// was dismissed, or the core refused the integration (nothing was written,
/// and the refusal has been reported).
///
/// **Nothing is read before the dialog.** A source that is open, or already
/// in the hidden referenced-documents set, is listed with its sections; any
/// other is listed by locator and read only when the user ticks or expands it
/// — through the hidden set, which goes through the lifecycle and raises the
/// P8 key prompt for a locked one. So a locked source nobody ticks never asks
/// for a key. One that cannot be read is listed as unavailable and its
/// references are kept.
Future<WebworkIntegrationResult?> _integrate(
  BuildContext context,
  WebworkAppState app,
  WebworkOpenDocument open,
) async {
  const none = WebworkIntegrationResult(integratedIds: []);
  final sources =
      webworkIntegrationSources(open.document, resolver: app.resolver);
  if (sources.isEmpty) return none;
  if (!context.mounted) return null;
  final chosen = await showWebworkIntegrateDialog(
    context,
    host: open.document,
    sources: sources,
    resolver: app.resolver,
    hostEncrypted: open.format.isEncrypted,
    // This context, not the dialog's: the key prompt reads the app scope,
    // which a dialog route sits above.
    load: (locator) => context.mounted
        ? app.referenced.load(context, locator)
        : Future.value(null),
    failureFor: app.referenced.failureFor,
  );
  if (chosen == null) return null;
  if (chosen.isEmpty) return none;
  try {
    return webworkIntegrateReferences(
      host: open.document,
      integrations: chosen,
      resolver: app.resolver,
      hostEncrypted: open.format.isEncrypted,
    );
  } on WebworkIntegrationRefused catch (refused) {
    if (context.mounted) {
      await showWebworkIntegrationRefused(context, refused.reason);
    }
    return null;
  } on WebworkReferenceRefused catch (refused) {
    if (context.mounted) {
      await showWebworkIntegrationRefused(context, refused.reason);
    }
    return null;
  }
}
