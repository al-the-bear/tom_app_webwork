import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../controller/workspace_controller.dart';
import '../content/sheet_shift_flow.dart';
import '../shell/app_state.dart';
import 'script_result_presentation.dart';

/// What the D33 §5.1 affordance offers.
enum WebworkScriptAction {
  /// Run the section's program.
  run,

  /// Ask the in-flight run to stop (§5.4's Cancel).
  cancel,
}

/// The D33 §5.1 Run affordance for the section a tab has open.
///
/// §5.1 puts it in the **section frame's overflow menu** and says the shell
/// icon bar is not extended (D4 §2.4 — it stays fixed), so this sits beside the
/// D13 §5 AI menu on the same bar and never on the toolbar.
///
/// Two kinds of "not offered", and keeping them apart is the whole discipline
/// the AI menu established:
///
///  * **Absent** — this build has no script host (D32 §1.2: "every
///    script-triggered affordance is hidden rather than errored"), or the
///    section is not a `script` section at all. Neither can change while the
///    app runs, so a disabled control would advertise a capability that will
///    never arrive. This is the S25 capability seam: scripting is present
///    standalone and may be absent embedded, with no code fork.
///  * **Disabled** — §5.1's `language` gate. The language is a body field, so
///    editing it is exactly the thing that turns this back on, and the tooltip
///    says which value is wanted.
///
/// Run stays **enabled while a run is in flight**, because §5.5 says invoking
/// it then is "refused with an 'already running' notice rather than queued" —
/// a refusal a user can hear, rather than a control that has quietly gone grey.
class WebworkScriptActionButton extends StatelessWidget {
  final WebworkTab tab;

  const WebworkScriptActionButton({super.key, required this.tab});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final section = app.workspace.sectionFor(tab);
    if (section == null || section.type != WebworkSectionType.script) {
      return const SizedBox.shrink();
    }
    final scripts = app.scripts;
    if (!scripts.isAvailable) return const SizedBox.shrink();

    final refusal = scripts.cannotRunReason(section);
    final running = scripts.isRunning(tab.documentLocator, section.id);
    return PopupMenuButton<WebworkScriptAction>(
      key: const Key('webwork-action-script'),
      enabled: refusal == null,
      tooltip: refusal ?? 'Run',
      icon: Icon(
        running ? Icons.hourglass_top_outlined : Icons.play_arrow_outlined,
        size: 18,
      ),
      // Compact for the reason the AI button is: the frame bar's height is the
      // content view's loss, and a default 48 px tap target is taller than the
      // segmented toggle beside it.
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(32, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      itemBuilder: (context) => [
        const PopupMenuItem(
          key: Key('webwork-script-run'),
          value: WebworkScriptAction.run,
          child: Text('Run'),
        ),
        if (running)
          const PopupMenuItem(
            key: Key('webwork-script-cancel'),
            value: WebworkScriptAction.cancel,
            child: Text('Cancel'),
          ),
      ],
      onSelected: (action) => switch (action) {
        WebworkScriptAction.run => runWebworkScriptSection(
            app,
            locator: tab.documentLocator,
            section: section,
          ),
        WebworkScriptAction.cancel =>
          scripts.cancel(tab.documentLocator, section.id),
      },
    );
  }
}

/// Runs [section] through the shell's controller.
///
/// A free function because two surfaces reach it — the §5.1 menu and the
/// editor's §5.1 keyboard shortcut — and neither is the other's owner. It is
/// deliberately **not** a second run path: everything it does is look the
/// document up and call the one controller.
///
/// It opens no document group — the host opens exactly one for the whole run
/// (D32 §3.1, D33 §5.6), and a second would make the outer one reversible on
/// its own and the inner one invisible. It opens a **history** group around
/// the run instead, which is a different thing: a D7 §6 row or column
/// operation the script made has consequences the run could not reach (sheets
/// in other open documents, the folder's annotation anchors), and those are
/// written here, after the run, into the same entry. A run that made none
/// records exactly the one entry it always did.
void runWebworkScriptSection(
  WebworkAppState app, {
  required String locator,
  required WebworkSection section,
}) {
  final document = app.workspace.documents[locator];
  if (document == null) return;
  final history = app.undoFor(locator);
  // Not awaited: a run is bounded by the host's own deadline and reports
  // itself through the controller, which every surface is listening to. An
  // await here would give the caller a second place to handle a failure the
  // §5.4 panel already states.
  if (history == null) {
    unawaited(app.scripts.run(document: document, locator: locator, section: section));
    return;
  }
  final label =
      section.headline.isEmpty ? 'Script run' : 'Run "${section.headline}"';
  unawaited(history.group(label, () async {
    final result = await app.scripts.run(
      document: document,
      locator: locator,
      section: section,
    );
    if (result == null || !result.ok || result.sheetShifts.isEmpty) {
      return const <WebworkAnnotationEdit>[];
    }
    return followWebworkSheetShifts(app, locator, history, result.sheetShifts);
  }).then((edits) => deliverWebworkSheetShiftAnnotations(
      app, locator, history, edits, label)));
}

/// The locator [document] is open under, or null.
///
/// Exposed for the bodies that hold a [WebworkContentViewContext] and therefore
/// a document but no locator — the context carries the render scope, which is
/// about *where a rendering is rooted* and not about which file it came from.
String? webworkLocatorOf(WebworkAppState app, WebworkDocument document) =>
    app.workspace.locatorOf(document);

/// The §5.4 state a section is in, for a surface that wants it without
/// reaching for the controller twice.
WebworkScriptRunState webworkScriptRunState(
  WebworkAppState app, {
  required String locator,
  required String sectionId,
}) =>
    app.scripts.stateFor(locator, sectionId);
