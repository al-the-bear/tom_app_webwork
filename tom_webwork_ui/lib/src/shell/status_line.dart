import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../sync/sync_indicator.dart';
import 'app_state.dart';

/// The bottom status line (spec_app_shell §2.3): active document/section, view
/// mode, dirty state, pane/tab counts, and the D28 §8 sync state.
///
/// The storage-state and merge-state fields of §2.3 are **one** widget here,
/// not two. They report the same fact from the same status — a conflicted
/// document is neither converged nor converging — and rendering it twice would
/// make the user check two places to learn one thing, then wonder which to
/// believe when they disagree. The single indicator becomes clickable when the
/// state is `conflicted`, which is what the §2.3 merge field was for.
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
      // Two halves, each with its own budget, rather than one flat row.
      //
      // The bar is a single fixed-height line whose fields are all
      // variable-width — a locator, a headline, a sync label that can read
      // "Offline — 12 pending changes". A flat row makes every field's natural
      // width load-bearing, so the bar overflows as soon as the *combination*
      // is wide, which is a bug the widest single field never shows. Splitting
      // it gives each side a share it must live within and lets each ellipsize
      // inside its own share.
      //
      // Trailing gets the larger share because it is the denser side: the path
      // is the field a reader can most afford to see truncated (the tab title
      // carries it too), whereas "3 conflicts" truncated to "3 con…" is a
      // sentence with its verb missing.
      child: Row(
        children: [
          Expanded(
            flex: 2,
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
                      '${tab.documentLocator}  ›  '
                      '${section?.headline ?? tab.sectionId}',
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
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                // The active document's own state, then the workspace rollup —
                // a conflicted document that is not the active one still has to
                // be visible from here, which is the whole point of the
                // aggregate.
                if (tab != null)
                  Flexible(
                    child: WebworkSyncIndicator(
                      locator: tab.documentLocator,
                    ),
                  ),
                const Flexible(child: WebworkSyncIndicator()),
                const SizedBox(width: 8),
                Text(
                  '${ws.documents.length} docs · ${ws.panes.length} pane(s)',
                  style: style,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
