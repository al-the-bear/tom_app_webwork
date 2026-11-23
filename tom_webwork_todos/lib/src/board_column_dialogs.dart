/// The two dialogs behind a board column's header menu (D8 §7.3, §7.1): the
/// condition editor of a condition column and the "Pin section…" picker of a
/// manual one.
///
/// Both return a value and write nothing. The board applies the result through
/// its own body write, so each edit is one undo group like every other column
/// edit (§7.3), and neither dialog has to know how a board is stored.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

// ── §7.3 condition editor ─────────────────────────────────────────────────

/// Asks for a new `match` for the condition column [column], starting from
/// [initial]. Null when cancelled.
///
/// The §5.2 grammar as chips: one row per facet, and within a row the chips
/// are the values — a conjunction over the rows, a disjunction within one,
/// which is exactly the grammar and nothing more. There is no control for a
/// nested or negated condition because the grammar has none. [knownCategories]
/// and [knownTags] are offered as chips; any other value can be typed.
///
/// A `due` window (`{from, to}`) authored in the body is shown and kept unless
/// another `due` choice replaces it — the chips do not author windows, and an
/// editor that silently dropped one would change what the column shows.
Future<WebworkMatchCondition?> showWebworkBoardConditionEditor(
  BuildContext context, {
  required String column,
  required WebworkMatchCondition initial,
  Set<String> knownCategories = const {},
  Set<String> knownTags = const {},
}) =>
    showDialog<WebworkMatchCondition>(
      context: context,
      builder: (_) => _ConditionEditor(
        column: column,
        initial: initial,
        knownCategories: knownCategories,
        knownTags: knownTags,
      ),
    );

class _ConditionEditor extends StatefulWidget {
  const _ConditionEditor({
    required this.column,
    required this.initial,
    required this.knownCategories,
    required this.knownTags,
  });

  final String column;
  final WebworkMatchCondition initial;
  final Set<String> knownCategories;
  final Set<String> knownTags;

  @override
  State<_ConditionEditor> createState() => _ConditionEditorState();
}

/// The `due` row's choice: a keyword, the authored window, or nothing.
sealed class _Due {
  const _Due();
}

final class _AnyDue extends _Due {
  const _AnyDue();
}

final class _KeywordDue extends _Due {
  final WebworkDueKeyword keyword;
  const _KeywordDue(this.keyword);
}

final class _WindowDue extends _Due {
  const _WindowDue();
}

class _ConditionEditorState extends State<_ConditionEditor> {
  late final List<WebworkSectionType> _types = List.of(widget.initial.types);
  late final List<String> _categories = List.of(widget.initial.categories);
  late final List<TomTodoStatus> _statuses =
      List.of(widget.initial.statuses);
  late final List<TomTodoPriority> _priorities =
      List.of(widget.initial.priorities);
  late final List<String> _tags = List.of(widget.initial.tags);
  late _Due _due = switch (widget.initial) {
    WebworkMatchCondition(dueKeyword: final keyword?) => _KeywordDue(keyword),
    WebworkMatchCondition(dueFrom: null, dueTo: null) => const _AnyDue(),
    _ => const _WindowDue(),
  };

  final TextEditingController _categoryField = TextEditingController();
  final TextEditingController _tagField = TextEditingController();

  @override
  void dispose() {
    _categoryField.dispose();
    _tagField.dispose();
    super.dispose();
  }

  WebworkMatchCondition get _condition => WebworkMatchCondition(
        types: _types,
        categories: _categories,
        statuses: _statuses,
        priorities: _priorities,
        dueKeyword: switch (_due) {
          _KeywordDue(:final keyword) => keyword,
          _ => null,
        },
        dueFrom: _due is _WindowDue ? widget.initial.dueFrom : null,
        dueTo: _due is _WindowDue ? widget.initial.dueTo : null,
        tags: _tags,
      );

  /// [values] in a fixed order, so a toggle does not reorder what is stored.
  static List<T> _toggled<T>(List<T> values, T value, List<T> order) {
    final next = values.contains(value)
        ? [for (final v in values) if (v != value) v]
        : [...values, value];
    final rank = {for (var i = 0; i < order.length; i++) order[i]: i};
    return next..sort((a, b) => (rank[a] ?? order.length)
        .compareTo(rank[b] ?? order.length));
  }

  void _addTyped(TextEditingController field, List<String> into) {
    final value = field.text.trim();
    field.clear();
    if (value.isEmpty || into.contains(value)) return;
    setState(() => into.add(value));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final condition = _condition;

    Widget row(String label, List<Widget> chips, {Widget? trailing}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 4, children: chips),
              ?trailing,
            ],
          ),
        );

    Widget field(String key, String hint, TextEditingController controller,
            List<String> into) =>
        SizedBox(
          width: 260,
          child: TextField(
            key: Key(key),
            controller: controller,
            decoration: InputDecoration(isDense: true, hintText: hint),
            onSubmitted: (_) => _addTyped(controller, into),
          ),
        );

    final categoryChoices = {...widget.knownCategories, ..._categories}.toList()
      ..sort();
    final tagChoices = {...widget.knownTags, ..._tags}.toList()..sort();

    return AlertDialog(
      key: const Key('webwork-condition-editor'),
      title: Text('Condition of “${widget.column}”'),
      scrollable: true,
      content: SizedBox(
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'A card is shown when it matches every row that has a choice, '
              'and any one choice within a row. Choosing a status, priority, '
              'due or tag shows todo items rather than sections.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            row('Section type', [
              for (final type in WebworkSectionType.authorable)
                FilterChip(
                  key: Key('webwork-condition-type-${type.name}'),
                  label: Text(type.name),
                  selected: _types.contains(type),
                  onSelected: (_) => setState(() {
                    final next = _toggled(
                        _types, type, WebworkSectionType.authorable);
                    _types
                      ..clear()
                      ..addAll(next);
                  }),
                ),
            ]),
            row(
              'Category',
              [
                for (final category in categoryChoices)
                  FilterChip(
                    key: Key('webwork-condition-category-$category'),
                    label: Text(category),
                    selected: _categories.contains(category),
                    onSelected: (_) => setState(() => _categories.contains(
                            category)
                        ? _categories.remove(category)
                        : _categories.add(category)),
                  ),
              ],
              trailing: field('webwork-condition-category-field',
                  'Add a category', _categoryField, _categories),
            ),
            row('Status', [
              for (final status in TomTodoStatus.values)
                FilterChip(
                  key: Key('webwork-condition-status-${status.wire}'),
                  label: Text(status.wire),
                  selected: _statuses.contains(status),
                  onSelected: (_) => setState(() {
                    final next =
                        _toggled(_statuses, status, TomTodoStatus.values);
                    _statuses
                      ..clear()
                      ..addAll(next);
                  }),
                ),
            ]),
            row('Priority', [
              for (final priority in TomTodoPriority.values)
                FilterChip(
                  key: Key('webwork-condition-priority-${priority.wire}'),
                  label: Text(priority.wire),
                  selected: _priorities.contains(priority),
                  onSelected: (_) => setState(() {
                    final next = _toggled(
                        _priorities, priority, TomTodoPriority.values);
                    _priorities
                      ..clear()
                      ..addAll(next);
                  }),
                ),
            ]),
            row('Due', [
              ChoiceChip(
                key: const Key('webwork-condition-due-any'),
                label: const Text('any'),
                selected: _due is _AnyDue,
                onSelected: (_) => setState(() => _due = const _AnyDue()),
              ),
              for (final keyword in WebworkDueKeyword.values)
                ChoiceChip(
                  key: Key('webwork-condition-due-${keyword.wire}'),
                  label: Text(keyword.wire),
                  selected:
                      _due is _KeywordDue && (_due as _KeywordDue).keyword == keyword,
                  onSelected: (_) =>
                      setState(() => _due = _KeywordDue(keyword)),
                ),
              if (widget.initial.dueFrom != null || widget.initial.dueTo != null)
                ChoiceChip(
                  key: const Key('webwork-condition-due-window'),
                  label: Text(_windowLabel(widget.initial)),
                  selected: _due is _WindowDue,
                  onSelected: (_) => setState(() => _due = const _WindowDue()),
                ),
            ]),
            row(
              'Tag',
              [
                for (final tag in tagChoices)
                  FilterChip(
                    key: Key('webwork-condition-tag-$tag'),
                    label: Text('#$tag'),
                    selected: _tags.contains(tag),
                    onSelected: (_) => setState(() => _tags.contains(tag)
                        ? _tags.remove(tag)
                        : _tags.add(tag)),
                  ),
              ],
              trailing: field(
                  'webwork-condition-tag-field', 'Add a tag', _tagField, _tags),
            ),
            if (condition.isEmpty)
              Text(
                key: const Key('webwork-condition-empty'),
                'With no choice made the column shows no cards.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.error),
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
          key: const Key('webwork-condition-save'),
          onPressed: () => Navigator.pop(context, _condition),
          child: const Text('Save'),
        ),
      ],
    );
  }

  static String _windowLabel(WebworkMatchCondition condition) {
    final from = condition.dueFrom;
    final to = condition.dueTo;
    return [
      if (from != null) 'from ${TomItem.encodeDate(from)}',
      if (to != null) 'to ${TomItem.encodeDate(to)}',
    ].join(' ');
  }
}

// ── §7.1 "Pin section…" ───────────────────────────────────────────────────

/// Asks for a section of the board's scope to pin into the manual column
/// [column] — the non-drag equivalent of dragging an Explorer section onto it
/// (§7.1). Returns the section's id, or null when cancelled.
///
/// [sections] is the board's §6.1 scope, in tree order. It is the board's own
/// picker rather than the shell's section picker: that one lists every open
/// document and returns a `$ref`, while a pin is a fragment-only anchor into
/// exactly this scope (§5.4), so a list of the scope is the whole of the
/// question. [pinnedIn] names the manual column a section is already pinned
/// in, so a pick that will move it says so before it is made.
Future<String?> showWebworkBoardPinPicker(
  BuildContext context, {
  required String column,
  required List<WebworkSection> sections,
  required String? Function(String sectionId) pinnedIn,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _PinPicker(
        column: column,
        sections: sections,
        pinnedIn: pinnedIn,
      ),
    );

class _PinPicker extends StatefulWidget {
  const _PinPicker({
    required this.column,
    required this.sections,
    required this.pinnedIn,
  });

  final String column;
  final List<WebworkSection> sections;
  final String? Function(String sectionId) pinnedIn;

  @override
  State<_PinPicker> createState() => _PinPickerState();
}

class _PinPickerState extends State<_PinPicker> {
  final TextEditingController _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final needle = _filter.text.trim().toLowerCase();
    final matching = [
      for (final section in widget.sections)
        if (needle.isEmpty || section.headline.toLowerCase().contains(needle))
          section,
    ];
    return AlertDialog(
      key: const Key('webwork-board-pin-picker'),
      title: Text('Pin a section into “${widget.column}”'),
      content: SizedBox(
        width: 480,
        height: 420,
        child: Column(
          children: [
            TextField(
              key: const Key('webwork-board-pin-filter'),
              controller: _filter,
              autofocus: true,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Filter by headline',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: matching.isEmpty
                  ? const Center(child: Text('No section of this board matches.'))
                  : ListView(
                      children: [
                        for (final section in matching)
                          ListTile(
                            key: Key('webwork-board-pin-${section.id}'),
                            dense: true,
                            title: Text(section.headline.isEmpty
                                ? section.id
                                : section.headline),
                            subtitle: Text(switch (widget.pinnedIn(section.id)) {
                              null => section.typeName,
                              final where when where == widget.column =>
                                '${section.typeName} · already here — moves '
                                    'to the end',
                              final where =>
                                '${section.typeName} · pinned in “$where” — '
                                    'moves here',
                            }),
                            onTap: () => Navigator.pop(context, section.id),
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
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
