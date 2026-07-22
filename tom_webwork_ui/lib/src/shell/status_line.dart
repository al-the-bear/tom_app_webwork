import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'app_state.dart';

/// The bottom status line (spec_app_shell §2.3): active document/section, view
/// mode, dirty state, and pane/tab counts.
class WebworkStatusLine extends StatelessWidget {
  const WebworkStatusLine({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final ws = app.workspace;
    final tab = ws.activeTab;
    final section = tab == null ? null : ws.sectionFor(tab);
    final style = Theme.of(context).textTheme.labelSmall;

    return Container(
      height: 24,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          if (tab != null) ...[
            Icon(
              ws.isDirty(tab.documentLocator)
                  ? Icons.circle
                  : Icons.circle_outlined,
              size: 8,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                '${tab.documentLocator}  ›  ${section?.headline ?? tab.sectionId}',
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              section?.type == WebworkSectionType.password
                  ? 'rendered'
                  : tab.viewMode.name,
              style: style,
            ),
          ] else
            Text('No active section', style: style),
          const Spacer(),
          Text(
            '${ws.documents.length} docs · ${ws.panes.length} pane(s)',
            style: style,
          ),
        ],
      ),
    );
  }
}
