import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../ai/ai_indicator.dart';
import '../collaboration/annotation_indicator.dart';
import '../sync/sync_controller.dart';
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
      //
      // Within each half the rule is absolute: **no text field is load-bearing
      // on its natural width.** Every one is `Flexible` and ellipsizes, because
      // a single non-flex `Text` re-creates the flat-row bug inside the half —
      // it consumes its natural width first and leaves the flexible siblings
      // whatever is left, which can be nothing. The text metrics that decide
      // "natural" are not ours to predict either: font, locale and the user's
      // text-scale setting all move them, so a bar that fits only under the
      // narrowest metrics is one accessibility setting away from overflowing.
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
                    flex: 3,
                    child: _Field(
                      '${tab.documentLocator}  ›  '
                      '${section?.headline ?? tab.sectionId}',
                      style: style,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    flex: 2,
                    child: _Field(
                      section?.type == WebworkSectionType.password
                          ? 'rendered'
                          : tab.viewMode.name,
                      style: style,
                    ),
                  ),
                ] else
                  Flexible(child: _Field('No active section', style: style)),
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
                // D3 §4: the active document's storage location, when it says
                // something the other two do not — more than one document is
                // stored there, and the workspace spans more than it.
                if (tab != null)
                  if (_locationWorthShowing(app, tab.documentLocator)
                      case final location?)
                    Flexible(
                      child: WebworkSyncIndicator(location: location),
                    ),
                const Flexible(child: WebworkSyncIndicator()),
                // D11 §7.3: annotation writes that reached the offline journal
                // instead of the backend. Beside the sync indicator rather than
                // inside it — a folder whose annotations are undelivered may
                // hold a document that is perfectly in sync, and one indicator
                // cannot state both without picking a winner.
                if (app.annotations case final annotations?)
                  Flexible(
                    child: WebworkAnnotationIndicator(controller: annotations),
                  ),
                // D13 §8: why AI is unavailable, on screen rather than behind a
                // hover over a greyed-out button; absent while it is available.
                Flexible(child: WebworkAiIndicator(controller: app.ai)),
                const SizedBox(width: 8),
                Flexible(
                  child: _Field(
                    '${ws.documents.length} docs · ${ws.panes.length} pane(s)',
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The storage location of [locator] when its indicator adds information:
  /// it holds more than one tracked document (else it says what the document
  /// indicator says) and the workspace spans another location too (else it
  /// says what the workspace indicator says).
  static String? _locationWorthShowing(WebworkAppState app, String locator) {
    final locations = app.sync.locations;
    if (locations.length < 2) return null;
    final location = webworkSyncLocationOf(locator);
    for (final candidate in locations) {
      if (candidate.location == location) {
        return candidate.locators.length > 1 ? location : null;
      }
    }
    return null;
  }
}

/// One status-line text field: single line, ellipsized, never wrapping.
///
/// The bar is a fixed 24 px high, so a field that wraps to a second line
/// overflows vertically just as surely as a wide one overflows horizontally —
/// and `overflow: ellipsis` alone does not prevent wrapping. Both are pinned
/// here so no call site can forget one of them.
class _Field extends StatelessWidget {
  final String text;
  final TextStyle? style;

  const _Field(this.text, {this.style});

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: style,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      );
}
