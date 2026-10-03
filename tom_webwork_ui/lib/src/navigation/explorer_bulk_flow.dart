/// The Explorer's two bulk operations over a selection (D4 §6.1, W2):
/// categories and delete. Each asks first and then writes **one** undo entry
/// through `explorer_edits.dart`.
library;

import 'package:flutter/material.dart';

import '../shell/app_state.dart';
import 'explorer_edits.dart';

/// Edits the categories of [sectionIds] in the open document at [locator]:
/// asks what to add and remove, then applies it as one undo entry.
///
/// Answers how many sections changed, or null when the dialog was dismissed.
Future<int?> runWebworkBulkCategories(
  BuildContext context, {
  required String locator,
  required Set<String> sectionIds,
}) async {
  final app = WebworkAppState.of(context);
  final document = app.workspace.documents[locator];
  if (document == null || sectionIds.isEmpty) return null;
  // What the sections carry now, effective rather than verbatim: that is what
  // the user sees elsewhere and what "remove" is about.
  final current = <String>{
    for (final entry in app.search.entries)
      if (entry.documentLocator == locator &&
          sectionIds.contains(entry.sectionId))
        ...entry.categoriesEffective,
  }.toList()
    ..sort();
  final edit = await showDialog<({List<String> add, List<String> remove})>(
    context: context,
    builder: (context) => _CategoriesDialog(
      count: sectionIds.length,
      current: current,
    ),
  );
  if (edit == null) return null;
  return webworkEditSectionCategories(
    document,
    sectionIds,
    add: edit.add,
    remove: edit.remove,
  );
}

/// Deletes [sectionIds] from the open document at [locator] once the user
/// confirms, as one undo entry. The root is never among them: it is dropped
/// before asking, so the list the dialog shows is the list that goes.
///
/// Answers whether anything was deleted.
Future<bool> runWebworkBulkDelete(
  BuildContext context, {
  required String locator,
  required Set<String> sectionIds,
}) async {
  final app = WebworkAppState.of(context);
  final document = app.workspace.documents[locator];
  if (document == null) return false;
  final doomed = [
    for (final id in sectionIds)
      if (id != document.rootId && document.sections.containsKey(id)) id,
  ];
  if (doomed.isEmpty) return false;
  final headlines = [
    for (final id in doomed) document.sections[id]!.headline,
  ];
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('webwork-bulk-delete-dialog'),
      title: Text(doomed.length == 1
          ? 'Delete this section?'
          : 'Delete ${doomed.length} sections?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final headline in headlines.take(8))
              Text(
                headline.isEmpty ? '(untitled)' : headline,
                overflow: TextOverflow.ellipsis,
              ),
            if (headlines.length > 8)
              Text('and ${headlines.length - 8} more'),
            const SizedBox(height: 12),
            const Text('Every place that shows them loses them. Undo puts '
                'them all back in one step.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-bulk-delete-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  webworkDeleteSections(document, doomed);
  app.explorer.prune(locator, document.sections.containsKey);
  return true;
}

class _CategoriesDialog extends StatefulWidget {
  final int count;
  final List<String> current;

  const _CategoriesDialog({required this.count, required this.current});

  @override
  State<_CategoriesDialog> createState() => _CategoriesDialogState();
}

class _CategoriesDialogState extends State<_CategoriesDialog> {
  final _add = TextEditingController();
  final _remove = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _add.dispose();
    _remove.dispose();
    super.dispose();
  }

  static List<String> _names(String text) => [
        for (final part in text.split(','))
          if (part.trim().isNotEmpty) part.trim(),
      ];

  void _apply() {
    final add = _names(_add.text);
    final remove = _names(_remove.text);
    for (final name in [...add, ...remove]) {
      final problem = webworkCategoryProblem(name);
      if (problem != null) {
        setState(() => _problem = problem);
        return;
      }
    }
    if (add.isEmpty && remove.isEmpty) {
      setState(() => _problem = 'Name a category to add or remove.');
      return;
    }
    Navigator.pop(context, (add: add, remove: remove));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const Key('webwork-bulk-categories-dialog'),
        title: Text(widget.count == 1
            ? 'Categories of this section'
            : 'Categories of ${widget.count} sections'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.current.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('Now: ${widget.current.join(', ')}'),
                ),
              TextField(
                key: const Key('webwork-bulk-categories-add'),
                controller: _add,
                decoration: const InputDecoration(
                  labelText: 'Add',
                  hintText: 'work, docs/api',
                ),
                onSubmitted: (_) => _apply(),
              ),
              TextField(
                key: const Key('webwork-bulk-categories-remove'),
                controller: _remove,
                decoration: const InputDecoration(labelText: 'Remove'),
                onSubmitted: (_) => _apply(),
              ),
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _problem!,
                    key: const Key('webwork-bulk-categories-problem'),
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-bulk-categories-apply'),
            onPressed: _apply,
            child: const Text('Apply'),
          ),
        ],
      );
}
