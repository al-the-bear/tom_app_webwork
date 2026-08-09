import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../../collaboration/backend_migration_panel.dart';
import '../../collaboration/section_annotation_panel.dart';
import '../app_state.dart';

/// The Collaboration activity area (spec_app_shell §5): the D11 §8 authoring
/// panel for the **active section**, over a read-only index of every annotation
/// the open folders hold.
///
/// Two panels rather than one because they answer two different questions, and
/// only one of them is section-scoped. [WebworkSectionAnnotationPanel] answers
/// "what does *this* section carry, and let me add to it"; the index below
/// answers "what in this folder has annotations at all?" — which no anchored
/// surface can answer, because each of them only ever shows one section. The
/// index therefore stays read-only: every write in this area goes through the
/// section panel, so there is exactly one authoring path.
///
/// The section panel is omitted, not disabled, when no section is active. There
/// is nothing to annotate and nothing to say about it that the empty index does
/// not already say.
class WebworkCollaborationArea extends StatelessWidget {
  const WebworkCollaborationArea({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = app.workspace.activeTab;
    if (tab == null) return const WebworkCollaborationPanel();

    return Column(
      children: [
        Expanded(
          flex: 3,
          child: WebworkSectionAnnotationPanel(
            documentLocator: tab.documentLocator,
            sectionId: tab.sectionId,
          ),
        ),
        const Divider(height: 1),
        const Expanded(flex: 2, child: WebworkCollaborationPanel()),
      ],
    );
  }
}

/// The folder-wide annotation index.
///
/// It lists sections whose annotations sit in a document that is not open, too.
/// The store is folder-scoped (D11 §1.1), so its buckets outlive any one
/// document; a bucket whose section the workspace cannot resolve is shown with
/// its UUID and is not tappable, which is a truthful "this exists, elsewhere"
/// rather than a silent omission.
class WebworkCollaborationPanel extends StatelessWidget {
  const WebworkCollaborationPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final theme = Theme.of(context);
    final controller = app.annotations;
    if (controller == null) {
      return _Notice(
        'Collaboration is not configured in this build.',
        style: theme,
      );
    }
    final stores = controller.stores.toList()
      ..sort((a, b) => a.scope.folder.compareTo(b.scope.folder));
    if (stores.isEmpty) {
      return _Notice('No document is open.', style: theme);
    }

    return ListView(
      key: const Key('webwork-collaboration'),
      children: [
        for (final store in stores) ..._folder(context, app, store),
      ],
    );
  }

  List<Widget> _folder(
    BuildContext context,
    WebworkAppState app,
    WebworkAnnotationStore store,
  ) {
    final theme = Theme.of(context);
    // Sorted by UUID rather than by headline: the headline is not always
    // resolvable (the document may be closed), so ordering by it would put the
    // unresolvable rows in an order that changes as documents open and close.
    final sections = store.allSections().where((e) => e.value.isNotEmpty).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final offline = store.offlineFailures;

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                store.scope.folder,
                style: theme.textTheme.labelSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // The D11 §5 switch hangs off the *folder* row, because the folder
            // is the unit §5 switches. A per-document control would let two
            // documents in one folder disagree about what it did.
            IconButton(
              key: Key('webwork-migrate-open|${store.scope.folder}'),
              icon: const Icon(Icons.swap_horiz, size: 18),
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              tooltip: 'Where these annotations are stored',
              onPressed: () => _openMigration(context, app, store.scope),
            ),
          ],
        ),
      ),
      if (offline.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Text(
            '${offline.length} write(s) journalled — not yet delivered.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.tertiary),
          ),
        ),
      if (sections.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Text(
            'No annotations.',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontStyle: FontStyle.italic),
          ),
        )
      else
        for (final entry in sections)
          _SectionRow(sectionId: entry.key, annotations: entry.value),
    ];
  }

  /// Opens the §5 switch for [scope].
  ///
  /// A dialog rather than an inline expansion, and one that does **not** close
  /// itself when the copy finishes: the report is the thing §5 asks the operator
  /// to read, and a surface that dismissed on success would take it away at the
  /// exact moment it became worth reading. Dismissal stays the operator's act —
  /// which is safe, because the pending migration lives on the controller, so
  /// re-opening this dialog finds the report still waiting for a verdict.
  static void _openMigration(
    BuildContext context,
    WebworkAppState app,
    WebworkAnnotationScope scope,
  ) {
    final controller = app.annotations;
    if (controller == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        contentPadding: EdgeInsets.zero,
        content: SizedBox(
          width: 420,
          child: WebworkBackendMigrationPanel(
            controller: controller,
            scope: scope,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('webwork-migrate-close'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

/// One annotated section: where it lives, and how much of each kind hangs off
/// it. Tapping opens the section when the workspace can resolve it.
class _SectionRow extends StatelessWidget {
  final String sectionId;
  final WebworkSectionAnnotations annotations;

  const _SectionRow({required this.sectionId, required this.annotations});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final location = _locate(app, sectionId);
    final theme = Theme.of(context);

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      title: Text(
        location?.headline ?? sectionId,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: location == null
            ? const TextStyle(fontStyle: FontStyle.italic)
            : null,
      ),
      subtitle: Text(
        _summary(annotations),
        style: theme.textTheme.bodySmall,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: location == null
          ? null
          : () => app.workspace.openSection(
                locator: location.locator,
                sectionId: sectionId,
              ),
    );
  }

  static String _summary(WebworkSectionAnnotations a) => [
        if (a.comments.isNotEmpty) '${a.comments.length} comment(s)',
        if (a.todos.isNotEmpty) '${a.todos.length} todo(s)',
        if (a.appointments.isNotEmpty)
          '${a.appointments.length} appointment(s)',
      ].join(' · ');

  /// The open document holding [sectionId], if any.
  ///
  /// A linear walk of the open set rather than an index: the folder's buckets
  /// are the *annotated* sections, not every section, and the panel is rebuilt
  /// only when the store or the workspace changes. An index here would be a
  /// third derived structure to keep in step for a list that is short by
  /// construction.
  static _SectionLocation? _locate(WebworkAppState app, String sectionId) {
    for (final entry in app.workspace.documents.entries) {
      final section = entry.value.sections[sectionId];
      if (section != null) {
        // A headline is optional in the format, so it is optional here: a
        // section without one falls back to its UUID, which is still a
        // resolvable row — the location is what makes it tappable, not the
        // name.
        return _SectionLocation(
          locator: entry.key,
          headline: section.headline.isEmpty ? sectionId : section.headline,
        );
      }
    }
    return null;
  }
}

class _SectionLocation {
  final String locator;
  final String headline;

  const _SectionLocation({required this.locator, required this.headline});
}

class _Notice extends StatelessWidget {
  final String text;
  final ThemeData style;

  const _Notice(this.text, {required this.style});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: style.textTheme.bodySmall
                ?.copyWith(fontStyle: FontStyle.italic),
          ),
        ),
      );
}
