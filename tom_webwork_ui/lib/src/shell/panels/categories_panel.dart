import 'package:flutter/material.dart';
import 'package:tom_core_query/tom_core_query.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../app_state.dart';
import 'search_panel.dart';

/// The Categories activity area (D4 §2.1): the category hierarchy of the open
/// documents, each category with the sections it holds and a filter toggle.
///
/// **Effective, not verbatim.** The tree is built from the D2 §5 index's
/// effective sets — what a section carries after inheritance and the document
/// defaults (D2 §3.3) — because that is what every other surface shows: a
/// section under a `docs` container is in `docs` whether or not its own list
/// says so. A category is listed with every ancestor of its path (`docs/api`
/// gives `docs` too), the same set the Search area's filter offers.
///
/// **A category holds its descendants** (D2 §3.2): the count beside `docs` and
/// the sections listed under it include those in `docs/api`, and so does the
/// filter. The filter is the app's one category filter, so turning it on here
/// narrows the Explorer and the Search area alike; turning it on for another
/// category moves it, and turning it off again shows everything.
class WebworkCategoriesPanel extends StatefulWidget {
  const WebworkCategoriesPanel({super.key});

  @override
  State<WebworkCategoriesPanel> createState() => _WebworkCategoriesPanelState();
}

class _WebworkCategoriesPanelState extends State<WebworkCategoriesPanel> {
  /// The categories whose section listing is open.
  final Set<String> _listed = {};

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final theme = Theme.of(context);
    final entries = app.search.entries.toList();
    final names = webworkSearchCategories(entries)
      ..sort(webworkCompareCategoryPaths);
    final filter = app.effectiveCategoryFilter;

    return Column(
      key: const Key('webwork-categories-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Text('CATEGORIES', style: theme.textTheme.titleSmall),
              ),
              if (filter != null)
                TextButton(
                  key: const Key('webwork-categories-clear-filter'),
                  onPressed: () => app.setCategoryFilter(null),
                  child: const Text('Show all'),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: names.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'No section of the open documents has a category.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(fontStyle: FontStyle.italic),
                    ),
                  ),
                )
              : ListView(
                  key: const Key('webwork-categories'),
                  children: [
                    for (final name in names) ...[
                      _CategoryRow(
                        name: name,
                        count: _holding(entries, name).length,
                        listed: _listed.contains(name),
                        filtering: filter == name,
                        onToggleListing: () => setState(() {
                          if (!_listed.remove(name)) _listed.add(name);
                        }),
                        onToggleFilter: () => app
                            .setCategoryFilter(filter == name ? null : name),
                      ),
                      if (_listed.contains(name))
                        for (final entry in _holding(entries, name))
                          _SectionRow(category: name, entry: entry),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  /// The indexed sections [category] holds, its descendants' included.
  static List<WebworkSearchEntry> _holding(
    List<WebworkSearchEntry> entries,
    String category,
  ) =>
      [
        for (final entry in entries)
          if (entry.categoriesEffective
              .any((c) => tomCoversPath(category, c)))
            entry,
      ];
}

/// Orders category paths as a tree: segment by segment, so `docs/api` comes
/// right after `docs` and before `docs-old`, which a plain string sort would
/// put first (`-` sorts before `/`).
int webworkCompareCategoryPaths(String a, String b) {
  final left = a.split('/');
  final right = b.split('/');
  for (var i = 0; i < left.length && i < right.length; i++) {
    final order = left[i].compareTo(right[i]);
    if (order != 0) return order;
  }
  return left.length.compareTo(right.length);
}

class _CategoryRow extends StatelessWidget {
  final String name;
  final int count;
  final bool listed;
  final bool filtering;
  final VoidCallback onToggleListing;
  final VoidCallback onToggleFilter;

  const _CategoryRow({
    required this.name,
    required this.count,
    required this.listed,
    required this.filtering,
    required this.onToggleListing,
    required this.onToggleFilter,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final segments = name.split('/');
    return InkWell(
      key: Key('webwork-category-row-$name'),
      onTap: onToggleListing,
      child: Container(
        color: filtering ? theme.colorScheme.secondaryContainer : null,
        padding:
            EdgeInsets.fromLTRB(4.0 + (segments.length - 1) * 14, 0, 0, 0),
        child: Row(
          children: [
            Icon(listed ? Icons.expand_more : Icons.chevron_right, size: 16),
            const SizedBox(width: 2),
            const Icon(Icons.sell_outlined, size: 14),
            const SizedBox(width: 6),
            Expanded(
              child: Tooltip(
                message: name,
                child: Text(segments.last, overflow: TextOverflow.ellipsis),
              ),
            ),
            Text(
              '$count',
              key: Key('webwork-category-count-$name'),
              style: theme.textTheme.labelSmall,
            ),
            IconButton(
              key: Key('webwork-category-filter-$name'),
              visualDensity: VisualDensity.compact,
              isSelected: filtering,
              tooltip: filtering
                  ? 'Stop filtering by $name'
                  : 'Show only sections in $name',
              icon: const Icon(Icons.filter_alt_outlined, size: 16),
              selectedIcon: const Icon(Icons.filter_alt, size: 16),
              onPressed: onToggleFilter,
            ),
          ],
        ),
      ),
    );
  }
}

/// A section a category holds: its headline and type, opening it on a tap.
class _SectionRow extends StatelessWidget {
  final String category;
  final WebworkSearchEntry entry;

  const _SectionRow({required this.category, required this.entry});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final depth = category.split('/').length;
    return ListTile(
      key: Key('webwork-category-section-$category-${entry.sectionId}'),
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.only(left: 24.0 + depth * 14, right: 8),
      title: Text(
        entry.headline.isEmpty ? '(untitled)' : entry.headline,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${entry.type.name} · ${entry.documentLocator}',
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => app.workspace.openSection(
        locator: entry.documentLocator,
        sectionId: entry.sectionId,
      ),
    );
  }
}
