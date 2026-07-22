import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../content/content_view_registry.dart';
import '../controller/workspace_controller.dart';
import 'app_state.dart';

/// The common section-editor frame (spec_app_shell §1.2, Option C): breadcrumb
/// + view-mode toggle chrome around a pluggable per-type body from the
/// [WebworkContentViewRegistry]. Password sections never expose a source view
/// (§1.3), so the toggle is hidden for them.
class WebworkSectionEditor extends StatelessWidget {
  final WebworkTab tab;

  const WebworkSectionEditor({super.key, required this.tab});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final doc = app.workspace.documentFor(tab);
    final section = app.workspace.sectionFor(tab);
    if (doc == null || section == null) {
      return const Center(child: Text('This section is no longer available.'));
    }
    final isPassword = section.type == WebworkSectionType.password;
    final mode = isPassword ? WebworkViewMode.rendered : tab.viewMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FrameBar(tab: tab, doc: doc, section: section, showToggle: !isPassword),
        const Divider(height: 1),
        Expanded(
          child: app.registry.build(
            context,
            WebworkContentViewContext(
              document: doc,
              section: section,
              mode: mode,
              onChanged: () {
                section.modified = DateTime.now().toUtc();
                app.workspace.markDirty(tab.documentLocator);
                app.reindexDocument(tab.documentLocator);
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _FrameBar extends StatelessWidget {
  final WebworkTab tab;
  final WebworkDocument doc;
  final WebworkSection section;
  final bool showToggle;

  const _FrameBar({
    required this.tab,
    required this.doc,
    required this.section,
    required this.showToggle,
  });

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final trail = app.treeBuilder.pathTo(doc, section.id);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (var i = 0; i < trail.length; i++) ...[
                  if (i > 0) const Icon(Icons.chevron_right, size: 14),
                  InkWell(
                    onTap: () => app.workspace.openSection(
                      locator: tab.documentLocator,
                      sectionId: trail[i].sectionId,
                    ),
                    child: Text(
                      trail[i].headline,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (showToggle)
            SegmentedButton<WebworkViewMode>(
              key: const Key('webwork-view-mode'),
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: const [
                ButtonSegment(
                  value: WebworkViewMode.rendered,
                  label: Text('Rendered'),
                ),
                ButtonSegment(
                  value: WebworkViewMode.source,
                  label: Text('Source'),
                ),
              ],
              selected: {tab.viewMode},
              onSelectionChanged: (s) =>
                  app.workspace.setViewMode(tab, s.first),
            ),
        ],
      ),
    );
  }
}
