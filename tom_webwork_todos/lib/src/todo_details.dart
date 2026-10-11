/// The todo details editor (D8 §4): every field of a todo in one place.
///
/// The row stays a line — checkbox, title, badges — and this dialog is where a
/// todo's facets are edited: status, priority, due date, estimate, tags, the
/// description and the dependencies. It is one surface for every host: the C3
/// checklist, the D11 annotation panel's anchored todo and the §7.2 board
/// card all open it and write what it returns through their own one write
/// path, so a todo is edited the same way wherever it is shown.
///
/// The dialog edits a **copy** and returns it; it never writes. Cancel returns
/// null and changes nothing.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// A todo the dependency picker can offer: its id, its title, and where it
/// lives, so two todos with the same title can be told apart.
class WebworkTodoCandidate {
  const WebworkTodoCandidate({
    required this.id,
    required this.title,
    required this.where,
  });

  final String id;
  final String title;
  final String where;
}

/// Copies every editable field of [from] onto [to] — the one place that knows
/// what "the details" are, so the three hosts cannot apply a different subset.
void webworkCopyTodoDetails(WebworkTodo from, WebworkTodo to) {
  to
    ..title = from.title
    ..description = from.description
    ..status = from.status
    ..priority = from.priority
    ..due = from.due
    ..estimate = from.estimate
    ..tags = List.of(from.tags)
    ..dependencies = List.of(from.dependencies);
}

/// Opens the details editor for [todo] and returns the edited copy, or null
/// when the user cancelled.
///
/// [candidates] are the todos a dependency may name; [todo] itself is never
/// offered. A dependency naming a todo that is not among them is kept and
/// shown as missing rather than dropped.
Future<WebworkTodo?> showWebworkTodoDetails(
  BuildContext context, {
  required WebworkTodo todo,
  required List<WebworkTodoCandidate> candidates,
}) =>
    showDialog<WebworkTodo>(
      context: context,
      builder: (context) {
        final editor = _TodoDetailsEditor(todo: todo, candidates: candidates);
        // A phone gets the whole screen: a form this long in a centred dialog
        // leaves a strip of fields between two margins.
        return MediaQuery.sizeOf(context).width < 600
            ? Dialog.fullscreen(child: editor)
            : Dialog(
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: 640, maxHeight: 720),
                  child: editor,
                ),
              );
      },
    );

class _TodoDetailsEditor extends StatefulWidget {
  const _TodoDetailsEditor({required this.todo, required this.candidates});

  final WebworkTodo todo;
  final List<WebworkTodoCandidate> candidates;

  @override
  State<_TodoDetailsEditor> createState() => _TodoDetailsEditorState();
}

class _TodoDetailsEditorState extends State<_TodoDetailsEditor> {
  late final WebworkTodo _draft = widget.todo.copy();
  late final TextEditingController _title =
      TextEditingController(text: _draft.title);
  late final TextEditingController _description =
      TextEditingController(text: _draft.description ?? '');
  late final TextEditingController _estimate =
      TextEditingController(text: _draft.estimate ?? '');
  final TextEditingController _tag = TextEditingController();
  String? _estimateError;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _estimate.dispose();
    _tag.dispose();
    super.dispose();
  }

  /// The estimate as the model would store it, or the reason it would not.
  ///
  /// Validated by the model's own constructor rather than a pattern of this
  /// dialog's, so the dialog cannot accept a value the codec would refuse.
  String? _checkEstimate(String text) {
    if (text.trim().isEmpty) return null;
    try {
      WebworkTodo(id: 'check', title: 'check', estimate: text.trim());
      return null;
    } on Object {
      return 'An ISO-8601 duration, such as PT2H, PT30M or P1D';
    }
  }

  bool get _canSave =>
      _title.text.trim().isNotEmpty && _estimateError == null;

  void _addTag() {
    final tag = _tag.text.trim().replaceFirst(RegExp('^#'), '');
    if (tag.isEmpty) return;
    setState(() {
      if (!_draft.tags.contains(tag)) _draft.tags.add(tag);
      _tag.clear();
    });
  }

  void _save() {
    _draft
      ..title = _title.text.trim()
      ..description =
          _description.text.trim().isEmpty ? null : _description.text
      ..estimate = _estimate.text.trim().isEmpty ? null : _estimate.text.trim();
    Navigator.of(context).pop(_draft);
  }

  WebworkTodoCandidate? _candidate(String id) {
    for (final c in widget.candidates) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> _pickDue() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _draft.due ?? DateTime.now(),
      firstDate: DateTime.utc(2000),
      lastDate: DateTime.utc(2100),
    );
    if (picked != null && mounted) setState(() => _draft.due = picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final offered = [
      for (final c in widget.candidates)
        if (c.id != _draft.id && !_draft.dependencies.contains(c.id)) c,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
          child: Text('Todo details', style: theme.textTheme.titleLarge),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('webwork-todo-details-title'),
                  controller: _title,
                  decoration: const InputDecoration(labelText: 'Title'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DropdownMenu<WebworkTodoStatus>(
                      key: const Key('webwork-todo-details-status'),
                      label: const Text('Status'),
                      initialSelection: _draft.status,
                      onSelected: (s) {
                        if (s != null) setState(() => _draft.status = s);
                      },
                      dropdownMenuEntries: [
                        for (final s in WebworkTodoStatus.values)
                          DropdownMenuEntry(value: s, label: s.wire),
                      ],
                    ),
                    DropdownMenu<WebworkTodoPriority?>(
                      key: const Key('webwork-todo-details-priority'),
                      label: const Text('Priority'),
                      initialSelection: _draft.priority,
                      onSelected: (p) => setState(() => _draft.priority = p),
                      dropdownMenuEntries: [
                        const DropdownMenuEntry(value: null, label: 'none'),
                        for (final p in WebworkTodoPriority.values)
                          DropdownMenuEntry(value: p, label: p.wire),
                      ],
                    ),
                    InputChip(
                      key: const Key('webwork-todo-details-due'),
                      avatar: const Icon(Icons.event, size: 18),
                      label: Text(_draft.due == null
                          ? 'No due date'
                          : 'Due ${WebworkTodo.encodeDate(_draft.due!)}'),
                      onPressed: _pickDue,
                      onDeleted: _draft.due == null
                          ? null
                          : () => setState(() => _draft.due = null),
                      deleteButtonTooltipMessage: 'Clear due date',
                    ),
                    SizedBox(
                      width: 200,
                      child: TextField(
                        key: const Key('webwork-todo-details-estimate'),
                        controller: _estimate,
                        decoration: InputDecoration(
                          labelText: 'Estimate',
                          hintText: 'PT2H',
                          errorText: _estimateError,
                          errorMaxLines: 2,
                        ),
                        onChanged: (text) => setState(
                          () => _estimateError = _checkEstimate(text),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text('Tags', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final tag in _draft.tags)
                      InputChip(
                        key: Key('webwork-todo-details-tag-$tag'),
                        label: Text('#$tag'),
                        onDeleted: () =>
                            setState(() => _draft.tags.remove(tag)),
                      ),
                    SizedBox(
                      width: 160,
                      child: TextField(
                        key: const Key('webwork-todo-details-tag-input'),
                        controller: _tag,
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: 'Add tag',
                        ),
                        onSubmitted: (_) => _addTag(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const Key('webwork-todo-details-description'),
                  controller: _description,
                  minLines: 4,
                  maxLines: 12,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: 'Description',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                Text('Depends on', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final id in _draft.dependencies)
                      InputChip(
                        key: Key('webwork-todo-details-dependency-$id'),
                        avatar: Icon(
                          _candidate(id) == null
                              ? Icons.link_off
                              : Icons.link,
                          size: 18,
                        ),
                        // A target that cannot be found is named, not dropped:
                        // it may be in a document that is not open, or come
                        // back with an undo.
                        label: Text(_candidate(id)?.title ?? 'Missing: $id'),
                        tooltip: _candidate(id)?.where,
                        onDeleted: () =>
                            setState(() => _draft.dependencies.remove(id)),
                      ),
                    if (offered.isNotEmpty)
                      PopupMenuButton<String>(
                        key: const Key('webwork-todo-details-add-dependency'),
                        tooltip: 'Add a dependency',
                        onSelected: (id) =>
                            setState(() => _draft.dependencies.add(id)),
                        itemBuilder: (context) => [
                          for (final c in offered)
                            PopupMenuItem(
                              value: c.id,
                              child: Text('${c.title} — ${c.where}'),
                            ),
                        ],
                        child: const Chip(
                          avatar: Icon(Icons.add, size: 18),
                          label: Text('Add dependency'),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('webwork-todo-details-save'),
                onPressed: _canSave ? _save : null,
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
