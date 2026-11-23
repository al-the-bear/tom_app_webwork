import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import '../app_state.dart';

/// The Boards activity area (D8 §9): every kanban section and every todo in the
/// **open set**, independent of which section is showing.
///
/// A board is otherwise reachable only by navigating to the section that
/// defines it, which makes the cross-document half of the D8 §3 aggregation
/// invisible — the index has spanned documents since `woneprpb6` and had no
/// surface. Selecting any row opens its section in the active pane, through the
/// same `openSection` every other panel uses.
///
/// **Read-only.** Editing stays in the editors that own it: a checklist row is
/// the D8 §4 editor's, a card is the §7 board's, and a panel that offered a
/// third way to change a todo would be a third place for the rules about
/// changing one to live. The aggregation itself is
/// [WebworkBoardsOverview] — in `tom_webwork_core`, so what this file contains is
/// the rendering and nothing else.
class WebworkBoardsPanel extends StatefulWidget {
  const WebworkBoardsPanel({super.key});

  @override
  State<WebworkBoardsPanel> createState() => _WebworkBoardsPanelState();
}

class _WebworkBoardsPanelState extends State<WebworkBoardsPanel> {
  /// Hide the done group. Default **off**: D8 §2.2's done group is part of what
  /// a board shows, and a panel that opened already filtered would under-report
  /// its own subject.
  bool _openOnly = false;

  TomTodoStatus? _status;
  TomTodoPriority? _priority;
  WebworkDueKeyword? _due;
  String? _category;

  /// The §5.2 condition the controls describe.
  ///
  /// Assembled rather than evaluated here: D8 seam S6 makes the `match:`
  /// grammar a standalone evaluator, so the panel's job is to *say* what it
  /// wants in that vocabulary and the index's is to answer.
  WebworkMatchCondition get _condition => WebworkMatchCondition(
        categories: [?_category],
        statuses: [?_status],
        priorities: [?_priority],
        dueKeyword: _due,
      );

  /// The categories the category filter offers: every effective category of
  /// a listed todo's section, with its ancestors — the facet expands
  /// hierarchically (D2 §3.2), so `docs` is a useful filter where only
  /// `docs/api` is assigned. Sorted, so the menu does not reorder as todos
  /// change.
  static List<String> _categoriesOf(Iterable<WebworkWorkspaceTodo> todos) {
    final found = <String>{};
    for (final todo in todos) {
      for (final path in todo.categories) {
        final parts = path.split('/');
        for (var i = 1; i <= parts.length; i++) {
          found.add(parts.take(i).join('/'));
        }
      }
    }
    return found.toList()..sort();
  }

  /// A filter's choice: one line, ellipsized only when it cannot fit.
  static Text _line(String text) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);

  /// One facet filter: "any" plus every value, each choice on one line.
  Widget _filter<T extends Object>({
    required Key key,
    required T? value,
    required String any,
    required List<T> values,
    required String Function(T) label,
    required ValueChanged<T?> onChanged,
  }) {
    // As wide as its widest choice, and never wider than the panel: at a
    // large text scale a choice may not fit even on a line of its own, and
    // is then ellipsized rather than overflowing.
    return LayoutBuilder(
      builder: (context, constraints) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: constraints.maxWidth),
        child: IntrinsicWidth(
          child: DropdownButton<T?>(
            key: key,
            isExpanded: true,
            value: value,
            hint: _line(any),
            items: [
              DropdownMenuItem(value: null, child: _line(any)),
              for (final v in values)
                DropdownMenuItem(value: v, child: _line(label(v))),
            ],
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final index = WebworkBoardsOverview.build(
      documents: app.workspace.documents,
      annotationsFor: app.annotationsFor,
      // The converged indexes, not freshly built ones. This panel rebuilds on
      // every change event, and building one re-parses every C3 body in every
      // open document — per keystroke, on the frame the user is typing into.
      todoIndexFor: app.todoIndexFor,
      eventIndexFor: app.eventIndexFor,
      documentDefaults: app.categoryDefaults,
    );
    final categories = _categoriesOf(index.todos);
    // A category that has left every todo (its section was recategorised or
    // closed) stops filtering rather than leaving an unselectable value.
    if (_category != null && !categories.contains(_category)) _category = null;
    final matched = index.todosMatching(_condition);
    final todos =
        _openOnly ? matched.where((t) => !t.entry.payload.isDone) : matched;
    final grouped = index.groupTodos(todos);
    final theme = Theme.of(context);

    if (index.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          'No boards or todos in the open documents.',
          key: Key('webwork-boards-empty'),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text('Boards', style: theme.textTheme.titleSmall),
              ),
              Tooltip(
                message: 'Hide completed and cancelled',
                child: Switch(
                  key: const Key('webwork-boards-open-only'),
                  value: _openOnly,
                  onChanged: (value) => setState(() => _openOnly = value),
                ),
              ),
            ],
          ),
        ),
        // The §5.2 facet vocabulary (§9.2: status / priority / due window /
        // category), as four controls. The category control picks a value;
        // matching it — effective categories, hierarchy expansion — stays the
        // grammar's, through `todosMatching`, so the panel holds no second
        // copy of the D2 §3 rules.
        //
        // The three facets wrap: each control is as wide as its longest
        // choice, so a label is never broken across two lines, and a control
        // that does not fit beside the others moves to the next line. The
        // category gets the full width below, since a category path can be
        // long.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Wrap(
            key: const Key('webwork-boards-filters'),
            spacing: 12,
            children: [
              _filter<TomTodoStatus>(
                key: const Key('webwork-boards-status'),
                value: _status,
                any: 'Any status',
                values: TomTodoStatus.values,
                label: (status) => status.wire,
                onChanged: (value) => setState(() => _status = value),
              ),
              _filter<TomTodoPriority>(
                key: const Key('webwork-boards-priority'),
                value: _priority,
                any: 'Any priority',
                values: TomTodoPriority.values,
                label: (priority) => priority.wire,
                onChanged: (value) => setState(() => _priority = value),
              ),
              _filter<WebworkDueKeyword>(
                key: const Key('webwork-boards-due'),
                value: _due,
                any: 'Any due',
                values: WebworkDueKeyword.values,
                label: (keyword) => keyword.wire,
                onChanged: (value) => setState(() => _due = value),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: DropdownButton<String?>(
            key: const Key('webwork-boards-category'),
            isExpanded: true,
            value: _category,
            hint: _line('Any category'),
            items: [
              DropdownMenuItem(value: null, child: _line('Any category')),
              // A category path is the user's and may be longer than the
              // panel: it is ellipsized on its one line, never broken.
              for (final category in categories)
                DropdownMenuItem(value: category, child: _line(category)),
            ],
            onChanged: (value) => setState(() => _category = value),
          ),
        ),
        Expanded(
          child: ListView(
            key: const Key('webwork-boards-list'),
            children: [
              for (final board in index.boards)
                ListTile(
                  key: Key('webwork-boards-board-${board.sectionId}'),
                  dense: true,
                  leading: const Icon(Icons.view_kanban_outlined, size: 18),
                  title: Text(board.headline, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${board.documentLocator} · ${board.columnCount} column'
                    '${board.columnCount == 1 ? '' : 's'}',
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => app.workspace.openSection(
                    locator: board.documentLocator,
                    sectionId: board.sectionId,
                  ),
                ),
              if (index.boards.isNotEmpty && grouped.isNotEmpty)
                const Divider(height: 1),
              // Grouped by document (§9.2), with the locator as the group
              // heading — so the row beneath it names its *section* rather than
              // repeating the document on every line.
              for (final group in grouped.entries) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    group.key,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                for (final todo in group.value)
                  ListTile(
                    key: Key('webwork-boards-todo-${todo.entry.payload.id}'),
                    dense: true,
                    leading: Icon(
                      todo.entry.payload.isDone
                          ? Icons.check_box_outlined
                          : Icons.check_box_outline_blank,
                      size: 18,
                    ),
                    title: Text(todo.entry.payload.headline,
                        overflow: TextOverflow.ellipsis),
                    // The origin is named rather than implied: an anchored todo
                    // opens the section it is *about*, which is not a todo
                    // section, and a user who taps one should know that before
                    // rather than after.
                    subtitle: Text(
                      '${todo.section.headline.trim().isEmpty ? todo.sectionId : todo.section.headline} · ${todo.source.name}',
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => app.workspace.openSection(
                      locator: todo.documentLocator,
                      sectionId: todo.sectionId,
                    ),
                  ),
              ],
              // D9 §5's workspace-level calendar view: "the calendar editor of
              // a calendar *section* shows that section's own appointments; the
              // workspace-level calendar view shows the full index." D8 §9.3
              // puts that view here, `WebworkActivityArea` being closed.
              if (index.events.isNotEmpty) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text('Events', style: theme.textTheme.titleSmall),
                ),
                for (final event in index.events)
                  ListTile(
                    key: Key('webwork-boards-event-${event.event.payload.id}'),
                    dense: true,
                    leading: Icon(
                      event.source == WebworkIndexSource.collaboration
                          ? Icons.people_outline
                          : Icons.event,
                      size: 18,
                    ),
                    title: Text(event.event.payload.title,
                        overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '${event.documentLocator} · ${event.source.name}',
                      overflow: TextOverflow.ellipsis,
                    ),
                    // A sidecar event opens the section it is *anchored on*,
                    // which is the §5 "open-section pattern" and not a calendar
                    // section at all — the same rule the day list follows.
                    onTap: () => app.workspace.openSection(
                      locator: event.documentLocator,
                      sectionId: event.sectionId,
                    ),
                  ),
              ],
              if (index.unreachableAnchoredTodos > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Text(
                    key: const Key('webwork-boards-unreachable'),
                    '${index.unreachableAnchoredTodos} shared todo'
                    '${index.unreachableAnchoredTodos == 1 ? '' : 's'} in this '
                    'folder are on sections that are not open. Open their '
                    'document to see them.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
