import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../app_state.dart';

/// The Search activity area (spec_app_shell §5.4): full-text + type/category
/// search over every open document via the core [WebworkSearch], grouped by
/// document. Selecting a hit opens that section in the active pane.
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
    final query = WebworkSearchQuery(
      text: _controller.text.trim().isEmpty ? null : _controller.text.trim(),
      type: _type,
    );
    final hasQuery = query.text != null || query.type != null;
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
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: DropdownButton<WebworkSectionType?>(
            key: const Key('webwork-search-type'),
            isExpanded: true,
            value: _type,
            hint: const Text('Any type'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Any type')),
              for (final type in WebworkSectionType.values)
                DropdownMenuItem(value: type, child: Text(type.name)),
            ],
            onChanged: (value) => setState(() => _type = value),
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
                    dense: true,
                    title: Text(hit.headline, overflow: TextOverflow.ellipsis),
                    subtitle: Text(hit.type.name),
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
