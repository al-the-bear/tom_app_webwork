/// The shell's save flow (spec_app_shell §4.3): warn → key → commit → report.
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

import '../keys/key_prompt.dart';
import '../merge/merge_view.dart';
import '../shell/app_state.dart';
import '../shell/dialogs.dart';

/// Saves the active document to its current locator and format.
///
/// Returns the result, or `null` when there was nothing to save or the user
/// declined at the strip warning or the key prompt. The result is returned
/// rather than swallowed so a host that wants to say more about a save can,
/// without having to reproduce any of the steps to get at it.
Future<WebworkSaveResult?> runWebworkSave(BuildContext context) async {
  // Read before the first `await`, for the reason [showWebworkMergeView]
  // documents: a dialog's own context sits above the shell's scope.
  final app = WebworkAppState.of(context);

  final tab = app.workspace.activeTab;
  if (tab == null) return null;
  final open = app.workspace.handleFor(tab.documentLocator);
  if (open == null) return null;

  // Warn before a plaintext save that would drop password sections (P7/W13).
  // The serializer strips them either way and reports it in the result; asking
  // first is what makes it a choice rather than a surprise.
  if (!open.format.isEncrypted) {
    final strip = stripPasswordSections(open.document);
    if (strip.warnings.isNotEmpty) {
      if (!context.mounted) return null;
      final proceed = await showWebworkStripWarning(context, strip.warnings);
      if (!proceed) return null;
    }
  }

  if (!context.mounted) return null;
  final result = await withWebworkKeyFlow(
    context,
    open.locator,
    () => app.lifecycle.save(open),
  );
  if (result == null) return null;
  app.workspace.markClean(open.locator);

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
