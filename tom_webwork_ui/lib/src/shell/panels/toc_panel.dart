import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../app_state.dart';

/// The TOC panel (spec_app_shell §5.3): the auto-generated headline
/// table-of-contents of the *active* document, over [WebworkTocVisitor].
/// Selecting an entry opens that section in the active pane.
class WebworkTocPanel extends StatelessWidget {
  const WebworkTocPanel({super.key});

  static const _visitor = WebworkTocVisitor();

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = app.workspace.activeTab;
    final doc = tab == null ? null : app.workspace.documentFor(tab);
    if (tab == null || doc == null) {
      return Center(
        child: Text(
          'No active document.',
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(fontStyle: FontStyle.italic),
        ),
      );
    }
    // Resolved against the open documents: a §6 TOC of a document with
    // cross-document children is as incomplete as a print of one, and for
    // the same reason — nobody was telling the walk where to look.
    final entries =
        _visitor.headlines(doc, resolver: app.workspace.resolver);
    return ListView(
      key: const Key('webwork-toc'),
      children: [
        for (final entry in entries)
          ListTile(
            dense: true,
            contentPadding:
                EdgeInsets.only(left: 8.0 + entry.depth * 14, right: 8),
            title: Text(
              entry.headline,
              overflow: TextOverflow.ellipsis,
              style: entry.unresolved
                  ? const TextStyle(fontStyle: FontStyle.italic)
                  : null,
            ),
            onTap: entry.unresolved
                ? null
                : () => app.workspace.openSection(
                      locator: tab.documentLocator,
                      sectionId: entry.sectionId,
                    ),
          ),
      ],
    );
  }
}
