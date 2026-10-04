import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../app_state.dart';

/// The Search activity area (D4 §6.4, W16): full-text search with a category
/// filter (`/`-descendant matching, core's [WebworkSearchQuery.category]) and a
/// type filter over every open document via the core [WebworkSearch], grouped
/// by document. Each hit shows its headline, type and a snippet of the text
/// around the match; a password section shows its Title alone. Selecting a hit
/// opens that section in the active pane.
class WebworkSearchPanel extends StatefulWidget {
  const WebworkSearchPanel({super.key});

  @override
  State<WebworkSearchPanel> createState() => _WebworkSearchPanelState();
}

class _WebworkSearchPanelState extends State<WebworkSearchPanel> {
  final _controller = TextEditingController();
  WebworkSectionType? _type;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final categories = webworkSearchCategories(app.search.entries);
    // The one category filter the Categories area sets too (D4 §2.1), so the
    // two areas never disagree about what is being looked at. A category that
    // left the open set — its last section re-categorized, its document
    // closed — filters nothing the user can see, so it lapses.
    final category = categories.contains(app.categoryFilter)
        ? app.categoryFilter
        : null;
    final query = WebworkSearchQuery(
      text: _controller.text.trim().isEmpty ? null : _controller.text.trim(),
      type: _type,
      category: category,
    );
    final hasQuery =
        query.text != null || query.type != null || query.category != null;
    final results = hasQuery ? app.search.query(query) : const [];
    final byDocument = <String, List<WebworkSearchEntry>>{};
    for (final entry in results) {
      byDocument.putIfAbsent(entry.documentLocator, () => []).add(entry);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            key: const Key('webwork-search-field'),
            controller: _controller,
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              hintText: 'Search open documents',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        // W16 puts both filters on one line beside each other; a line each
        // would take a phone's landscape height from the results.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Expanded(
                child: DropdownButton<String?>(
                  key: const Key('webwork-search-category'),
                  isExpanded: true,
                  value: category,
                  hint: const Text('Any category',
                      overflow: TextOverflow.ellipsis),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('Any category',
                          overflow: TextOverflow.ellipsis),
                    ),
                    for (final name in categories)
                      DropdownMenuItem(
                        value: name,
                        child: Text(name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: app.setCategoryFilter,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButton<WebworkSectionType?>(
                  key: const Key('webwork-search-type'),
                  isExpanded: true,
                  value: _type,
                  hint:
                      const Text('Any type', overflow: TextOverflow.ellipsis),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('Any type', overflow: TextOverflow.ellipsis),
                    ),
                    for (final type in WebworkSectionType.authorable)
                      DropdownMenuItem(
                        value: type,
                        child:
                            Text(type.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => setState(() => _type = value),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            children: [
              for (final group in byDocument.entries) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                  child: Text(
                    group.key,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final hit in group.value)
                  ListTile(
                    key: Key('webwork-search-hit-${hit.sectionId}'),
                    dense: true,
                    title: Text(hit.headline, overflow: TextOverflow.ellipsis),
                    subtitle: _HitDetail(hit: hit, text: query.text),
                    onTap: () => app.workspace.openSection(
                      locator: hit.documentLocator,
                      sectionId: hit.sectionId,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A hit's second line: its type, and under it the text around the match.
class _HitDetail extends StatelessWidget {
  final WebworkSearchEntry hit;
  final String? text;

  const _HitDetail({required this.hit, required this.text});

  @override
  Widget build(BuildContext context) {
    // D10 §7: a password section is indexed by its Title and nothing else, and
    // W16 says so rather than showing a blank where a snippet would be.
    final password = hit.type == WebworkSectionType.password;
    final snippet = password ? null : webworkSearchSnippet(hit.text, text);
    final note = password && text != null ? '(Title match only)' : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(hit.type.name),
        if (snippet != null || note != null)
          Text(
            snippet == null ? note! : '"$snippet"',
            key: Key('webwork-search-snippet-${hit.sectionId}'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
      ],
    );
  }
}

/// The category filter's choices: every effective category of the indexed
/// sections and every ancestor of one (`docs/api` offers `docs` too, which
/// matches both through §3.2's descendant rule), sorted.
List<String> webworkSearchCategories(Iterable<WebworkSearchEntry> entries) {
  final names = <String>{};
  for (final entry in entries) {
    for (final category in entry.categoriesEffective) {
      final parts = category.split('/');
      for (var i = 1; i <= parts.length; i++) {
        names.add(parts.take(i).join('/'));
      }
    }
  }
  return names.toList()..sort();
}

/// The text around the first match of [query] in [text], with an ellipsis
/// where it was cut and whitespace collapsed — W16's snippet. Null when no
/// query term occurs in [text]: a headline-only hit has nothing to quote, and
/// the headline is already the hit's title.
///
/// Matched as the index matches — case-insensitive, per whitespace-separated
/// term — so a snippet never quotes text the search did not find.
String? webworkSearchSnippet(String text, String? query, {int radius = 40}) {
  if (query == null || text.isEmpty) return null;
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final lower = flat.toLowerCase();
  var at = -1;
  var length = 0;
  for (final term in query.toLowerCase().split(RegExp(r'\s+'))) {
    if (term.isEmpty) continue;
    final found = lower.indexOf(term);
    if (found != -1 && (at == -1 || found < at)) {
      at = found;
      length = term.length;
    }
  }
  if (at == -1) return null;
  final start = (at - radius).clamp(0, flat.length);
  final end = (at + length + radius).clamp(0, flat.length);
  return '${start > 0 ? '…' : ''}'
      '${flat.substring(start, end).trim()}'
      '${end < flat.length ? '…' : ''}';
}
