/// D36 §4: the filter editor and the preset manager.
library;

import 'package:flutter/material.dart';

import '../filter.dart';
import '../workspace_browser.dart';

/// The kinds of rule the editor offers, in its menu's order.
enum _RuleKind {
  include('Include paths (glob)'),
  exclude('Exclude paths (glob)'),
  includeExtensions('Include extensions'),
  excludeExtensions('Exclude extensions'),
  hidden('Hidden entries (.name)'),
  gitignored('Gitignored entries'),
  todoSiblings('Archived / deleted todo files');

  final String label;
  const _RuleKind(this.label);
}

/// An editable rule: its kind, its text (glob or extension list) and, for the
/// three switch rules, whether it shows.
class _Draft {
  _RuleKind kind;
  final TextEditingController text;
  bool show;

  _Draft(this.kind, String text, {this.show = false})
      : text = TextEditingController(text: text);

  factory _Draft.of(WebworkFilterRule rule) => switch (rule) {
        WebworkGlobRule() => _Draft(
            rule.include ? _RuleKind.include : _RuleKind.exclude,
            rule.glob.pattern,
          ),
        WebworkExtensionRule() => _Draft(
            rule.include
                ? _RuleKind.includeExtensions
                : _RuleKind.excludeExtensions,
            rule.extensions.join(', '),
          ),
        WebworkHiddenRule() => _Draft(_RuleKind.hidden, '', show: rule.show),
        WebworkGitignoredRule() =>
          _Draft(_RuleKind.gitignored, '', show: rule.show),
        WebworkTodoSiblingsRule() =>
          _Draft(_RuleKind.todoSiblings, '', show: rule.show),
      };

  bool get hasText => switch (kind) {
        _RuleKind.include ||
        _RuleKind.exclude ||
        _RuleKind.includeExtensions ||
        _RuleKind.excludeExtensions =>
          true,
        _ => false,
      };

  /// The rule, or null while its text is empty.
  WebworkFilterRule? toRule() {
    final value = text.text.trim();
    List<String> list() => [
          for (final e in value.split(RegExp(r'[,\s]+')))
            if (e.isNotEmpty) e,
        ];
    return switch (kind) {
      _RuleKind.include =>
        value.isEmpty ? null : WebworkGlobRule(value, include: true),
      _RuleKind.exclude =>
        value.isEmpty ? null : WebworkGlobRule(value, include: false),
      _RuleKind.includeExtensions =>
        list().isEmpty ? null : WebworkExtensionRule(list(), include: true),
      _RuleKind.excludeExtensions =>
        list().isEmpty ? null : WebworkExtensionRule(list(), include: false),
      _RuleKind.hidden => WebworkHiddenRule(show: show),
      _RuleKind.gitignored => WebworkGitignoredRule(show: show),
      _RuleKind.todoSiblings => WebworkTodoSiblingsRule(show: show),
    };
  }
}

/// Opens the filter editor over [browser]'s filter in force. Applying puts
/// the edited rules in force as an unsaved edit of the preset (D36 §4.5).
Future<void> showWebworkFilterEditor(
  BuildContext context,
  WebworkWorkspaceBrowser browser,
) =>
    showDialog<void>(
      context: context,
      builder: (context) => _FilterEditor(browser: browser),
    );

class _FilterEditor extends StatefulWidget {
  final WebworkWorkspaceBrowser browser;

  const _FilterEditor({required this.browser});

  @override
  State<_FilterEditor> createState() => _FilterEditorState();
}

class _FilterEditorState extends State<_FilterEditor> {
  late final List<_Draft> _drafts = [
    for (final rule in widget.browser.filter.rules) _Draft.of(rule),
  ];

  @override
  void dispose() {
    for (final d in _drafts) {
      d.text.dispose();
    }
    super.dispose();
  }

  WebworkFilter get _filter => WebworkFilter([
        for (final d in _drafts)
          ?d.toRule(),
      ]);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('webwork-workspace-filter-editor'),
      title: const Text('Filter'),
      content: SizedBox(
        width: 560,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Rules apply in order and the last one that matches an entry '
              'decides. An entry no rule matches is shown. A folder shows when '
              'anything inside it does.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: _drafts.length,
                onReorderItem: (from, to) => setState(
                  () => _drafts.insert(to, _drafts.removeAt(from)),
                ),
                itemBuilder: (context, i) => _ruleRow(i),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('webwork-workspace-filter-add'),
                onPressed: () => setState(
                  () => _drafts.add(_Draft(_RuleKind.include, '')),
                ),
                icon: const Icon(Icons.add),
                label: const Text('Add rule'),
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
          key: const Key('webwork-workspace-filter-apply'),
          onPressed: () async {
            final filter = _filter;
            Navigator.pop(context);
            await widget.browser.editFilter(filter);
          },
          child: const Text('Apply'),
        ),
      ],
    );
  }

  Widget _ruleRow(int i) {
    final d = _drafts[i];
    return Row(
      key: ObjectKey(d),
      children: [
        ReorderableDragStartListener(
          index: i,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Icon(Icons.drag_indicator, size: 18),
          ),
        ),
        SizedBox(
          width: 210,
          child: DropdownButton<_RuleKind>(
            isExpanded: true,
            value: d.kind,
            items: [
              for (final k in _RuleKind.values)
                DropdownMenuItem(value: k, child: Text(k.label)),
            ],
            onChanged: (k) => setState(() => d.kind = k ?? d.kind),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: d.hasText
              ? TextField(
                  controller: d.text,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: d.kind == _RuleKind.include ||
                            d.kind == _RuleKind.exclude
                        ? '**/*.md'
                        : 'md, yaml',
                  ),
                )
              : SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('Show')),
                    ButtonSegment(value: false, label: Text('Hide')),
                  ],
                  selected: {d.show},
                  onSelectionChanged: (v) => setState(() => d.show = v.first),
                ),
        ),
        IconButton(
          tooltip: 'Remove rule',
          onPressed: () => setState(() => _drafts.removeAt(i).text.dispose()),
          icon: const Icon(Icons.close, size: 18),
        ),
      ],
    );
  }
}

/// D36 §4.3: rename and delete the user's presets; the built-ins are listed
/// and cannot be changed.
Future<void> showWebworkPresetManager(
  BuildContext context,
  WebworkWorkspaceBrowser browser,
) =>
    showDialog<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: browser,
        builder: (context, _) => AlertDialog(
          key: const Key('webwork-workspace-preset-manager'),
          title: const Text('Presets'),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final preset in browser.presets)
                  ListTile(
                    dense: true,
                    title: Text(preset.name),
                    subtitle: Text(
                      preset.builtIn
                          ? 'Built in · ${preset.filter.rules.length} rules'
                          : '${preset.filter.rules.length} rules',
                    ),
                    trailing: preset.builtIn
                        ? null
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Rename',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () async {
                                  final name = await _rename(context, preset);
                                  if (name != null) {
                                    await browser.renamePreset(
                                        preset.name, name);
                                  }
                                },
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () =>
                                    browser.deletePreset(preset.name),
                              ),
                            ],
                          ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );

Future<String?> _rename(BuildContext context, WebworkFilterPreset preset) async {
  final controller = TextEditingController(text: preset.name);
  try {
    final answer = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename preset'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    final trimmed = answer?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  } finally {
    controller.dispose();
  }
}
