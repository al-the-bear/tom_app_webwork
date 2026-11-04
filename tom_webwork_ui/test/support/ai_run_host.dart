/// The test host for AI runs: the active tab's editor, with the trail view
/// below it where a run started from the editor is docked (D13 §12.5).
library;

import 'package:flutter/material.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// The active tab's editor above the trail view.
class AiRunHost extends StatelessWidget {
  const AiRunHost({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = app.workspace.activeTab;
    return Column(
      children: [
        Expanded(
          child: tab == null
              ? const SizedBox.shrink()
              : WebworkSectionEditor(
                  target: tab.target,
                  viewMode: tab.viewMode,
                  onViewMode: (mode) => app.workspace.setViewMode(tab, mode),
                ),
        ),
        // Half the window: a tall test window shows a docked run whole.
        Expanded(child: TomAiTrailView(controller: app.aiTrail)),
      ],
    );
  }
}
