/// D36 §10: the gestures that move and copy todos between a C3 section, a C4
/// board and a todo file — the clipboard, the drag, the drop and the
/// confirmation — shared by the three editors so they behave alike.
///
/// The model (what travels, the id rules, what a move leaves behind) is
/// core's (`WebworkTodoTransfer`); this file is the user's side of it.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The todo clipboard (D36 §10.1): the system clipboard carries the todos as
/// schema-shaped YAML, and this process keeps the full transfer beside it.
///
/// A paste uses the kept transfer while the system clipboard still holds the
/// text this process put there — the Webwork flavour — and otherwise parses
/// whatever text is there as a todo list, so YAML copied from a text editor
/// pastes as todos. One per process, as the system clipboard is one per
/// session.
class WebworkTodoClipboard {
  WebworkTodoClipboard._();

  /// The process's todo clipboard.
  static final WebworkTodoClipboard instance = WebworkTodoClipboard._();

  WebworkTodoTransfer? _held;
  String? _heldText;

  /// Puts [transfer] on the clipboard: the transfer here, the YAML on the
  /// system clipboard.
  Future<void> put(WebworkTodoTransfer transfer) async {
    final text = webworkTodoTransferText(transfer.todos);
    _held = transfer;
    _heldText = text;
    await Clipboard.setData(ClipboardData(text: text));
  }

  /// What a paste would insert, or null when the clipboard holds no todos.
  Future<WebworkTodoTransfer?> read() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null) return null;
    final held = _held;
    if (held != null && text == _heldText) return held;
    final todos = webworkParseTodoTransferText(text);
    if (todos == null) return null;
    return WebworkTodoTransfer(
      todos: todos,
      source: const WebworkTodoTransferSource(
        kind: WebworkTodoTransferSourceKind.text,
        label: 'the clipboard',
      ),
    );
  }

  /// After a cut's first paste the clipboard holds a copy: a second paste
  /// must not claim the ids the first one kept.
  void pasted() {
    final held = _held;
    if (held != null && held.isMove) _held = held.asCopy();
  }

  /// Forgets the kept transfer — between tests.
  @visibleForTesting
  void reset() {
    _held = null;
    _heldText = null;
  }
}

/// Whether the modifier held at a drop asks for a copy rather than a move:
/// Option on macOS, Control elsewhere (D36 §10.1).
bool webworkTodoDropIsCopy() {
  final keys = HardwareKeyboard.instance;
  return keys.isAltPressed || keys.isControlPressed;
}

/// The handle a todo is dragged out of its list by. Dragging carries
/// [transfer] — the row's todo, or the whole selection when the row is in it.
class WebworkTodoDragHandle extends StatelessWidget {
  const WebworkTodoDragHandle({
    super.key,
    required this.transfer,
    required this.label,
  });

  final WebworkTodoTransfer Function() transfer;

  /// What the drag feedback says: the todo's title, or "3 todos".
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Draggable<WebworkTodoTransfer>(
      data: transfer(),
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(label, style: theme.textTheme.bodyMedium),
        ),
      ),
      child: Tooltip(
        message: 'Drag to another todo list or todo file '
            '(hold Option or Ctrl to copy)',
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Icon(Icons.open_with, size: 16, color: theme.colorScheme.outline),
          ),
        ),
      ),
    );
  }
}

/// A list a todo can be dropped on: it highlights while a drag is over it
/// and hands the transfer, and whether it is a copy, to [onDrop].
class WebworkTodoDropZone extends StatelessWidget {
  const WebworkTodoDropZone({
    super.key,
    required this.child,
    required this.onDrop,
    this.accepts,
  });

  final Widget child;
  final void Function(WebworkTodoTransfer transfer, bool copy) onDrop;

  /// Whether [transfer] may be dropped here; null accepts every transfer
  /// that carries a todo.
  final bool Function(WebworkTodoTransfer transfer)? accepts;

  @override
  Widget build(BuildContext context) => DragTarget<WebworkTodoTransfer>(
        onWillAcceptWithDetails: (details) =>
            details.data.todos.isNotEmpty &&
            (accepts?.call(details.data) ?? true),
        onAcceptWithDetails: (details) =>
            onDrop(details.data, webworkTodoDropIsCopy()),
        builder: (context, candidates, _) => DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(
              width: 2,
              color: candidates.isEmpty
                  ? Colors.transparent
                  : Theme.of(context).colorScheme.primary,
            ),
          ),
          child: child,
        ),
      );
}

/// What the user chose in the confirmation.
class WebworkTodoTransferChoice {
  const WebworkTodoTransferChoice({this.base, this.sectionId});

  /// The base id for a todo file target.
  final String? base;

  /// The C3 section a board target puts the todos in.
  final String? sectionId;
}

/// The drop/paste confirmation (D36 §10.3, §10.4): which todos land with
/// which ids, the links and pins a move leaves pointing across, and that a
/// move is one undo step on each side.
///
/// [ids] answers the ids the todos will get — for a file target from the base
/// id typed here ([base] seeds it), for a board target from the section
/// chosen, for a section target fixed. [sections]
/// offers a board target's choice of the C3 section the todos go into.
Future<WebworkTodoTransferChoice?> showWebworkTodoTransferDialog(
  BuildContext context, {
  required WebworkTodoTransfer transfer,
  required bool move,
  required String target,
  required List<String> Function(String? base, String? sectionId) ids,
  String? base,
  List<(String id, String headline)>? sections,
}) =>
    showDialog<WebworkTodoTransferChoice>(
      context: context,
      builder: (context) => _TransferDialog(
        transfer: transfer,
        move: move,
        target: target,
        ids: ids,
        base: base,
        sections: sections,
      ),
    );

class _TransferDialog extends StatefulWidget {
  const _TransferDialog({
    required this.transfer,
    required this.move,
    required this.target,
    required this.ids,
    this.base,
    this.sections,
  });

  final WebworkTodoTransfer transfer;
  final bool move;
  final String target;
  final List<String> Function(String? base, String? sectionId) ids;
  final String? base;
  final List<(String id, String headline)>? sections;

  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  late final TextEditingController _base =
      TextEditingController(text: widget.base ?? '');
  String? _section;

  @override
  void initState() {
    super.initState();
    _section = widget.sections?.firstOrNull?.$1;
  }

  @override
  void dispose() {
    _base.dispose();
    super.dispose();
  }

  String? get _baseError {
    if (widget.base == null) return null;
    return RegExp(r'^[a-z][a-z0-9]*$').hasMatch(_base.text.trim())
        ? null
        : 'A base id is a lower-case letter, then letters and digits, '
            'such as todo1';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = widget.transfer;
    final count = t.todos.length;
    final noun = count == 1 ? 'todo' : '$count todos';
    final ids = _baseError == null
        ? widget.ids(widget.base == null ? null : _base.text.trim(), _section)
        : const <String>[];
    return AlertDialog(
      key: const Key('webwork-todo-transfer-dialog'),
      title: Text('${widget.move ? 'Move' : 'Copy'} $noun to ${widget.target}?'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('From ${t.source.label}.', style: theme.textTheme.bodySmall),
              if (widget.base != null) ...[
                const SizedBox(height: 12),
                TextField(
                  key: const Key('webwork-todo-transfer-base'),
                  controller: _base,
                  decoration: InputDecoration(
                    labelText: 'Base id',
                    helperText: 'Each todo gets a new id in this file, by the '
                        'date-code convention.',
                    errorText: _baseError,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
              if (widget.sections case final sections?) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const Key('webwork-todo-transfer-section'),
                  initialValue: _section,
                  decoration: const InputDecoration(labelText: 'Into the list'),
                  items: [
                    for (final (id, headline) in sections)
                      DropdownMenuItem(value: id, child: Text(headline)),
                  ],
                  onChanged: (v) => setState(() => _section = v),
                ),
              ],
              const SizedBox(height: 12),
              for (var i = 0; i < count; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    i < ids.length && ids[i] != t.todos[i].id
                        ? '${t.todos[i].headline} — ${t.todos[i].id} → ${ids[i]}'
                        : '${t.todos[i].headline} — ${t.todos[i].id}',
                    key: Key('webwork-todo-transfer-id-$i'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (widget.move && (t.links.isNotEmpty || t.pins.isNotEmpty)) ...[
                const SizedBox(height: 12),
                Text(
                  'Links that now point across, kept as they are:',
                  key: const Key('webwork-todo-transfer-links'),
                  style: theme.textTheme.labelMedium
                      ?.copyWith(color: theme.colorScheme.tertiary),
                ),
                for (final link in t.links)
                  Text('• $link', style: theme.textTheme.bodySmall),
                for (final pin in t.pins)
                  Text('• $pin', style: theme.textTheme.bodySmall),
              ],
              if (widget.move) ...[
                const SizedBox(height: 12),
                Text(
                  'A move is one undo step in each place: undoing the source '
                  'alone brings the todos back there and leaves these as '
                  'copies.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-todo-transfer-ok'),
          onPressed: _baseError != null
              ? null
              : () => Navigator.pop(
                    context,
                    WebworkTodoTransferChoice(
                      base: widget.base == null ? null : _base.text.trim(),
                      sectionId: _section,
                    ),
                  ),
          child: Text(widget.move ? 'Move' : 'Copy'),
        ),
      ],
    );
  }
}

/// The selection actions above a todo list: select, cut, copy, paste.
class WebworkTodoTransferBar extends StatelessWidget {
  const WebworkTodoTransferBar({
    super.key,
    required this.selecting,
    required this.selectedCount,
    required this.onToggleSelecting,
    required this.onCut,
    required this.onCopy,
    required this.onPaste,
  });

  final bool selecting;
  final int selectedCount;
  final VoidCallback onToggleSelecting;
  final VoidCallback? onCut;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;

  /// Small buttons: the bar sits in a list's header beside its own
  /// controls, and has to fit a phone's width.
  static const _dense = BoxConstraints.tightFor(width: 30, height: 30);

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            constraints: _dense,
            padding: EdgeInsets.zero,
            key: const Key('webwork-todo-select-mode'),
            tooltip: selecting ? 'Stop selecting' : 'Select todos',
            isSelected: selecting,
            icon: const Icon(Icons.checklist, size: 18),
            onPressed: onToggleSelecting,
          ),
          if (selecting)
            Text('$selectedCount selected',
                style: Theme.of(context).textTheme.labelSmall),
          IconButton(
            constraints: _dense,
            padding: EdgeInsets.zero,
            key: const Key('webwork-todo-cut'),
            tooltip: 'Cut the selected todos',
            icon: const Icon(Icons.content_cut, size: 18),
            onPressed: onCut,
          ),
          IconButton(
            constraints: _dense,
            padding: EdgeInsets.zero,
            key: const Key('webwork-todo-copy'),
            tooltip: 'Copy the selected todos',
            icon: const Icon(Icons.content_copy, size: 18),
            onPressed: onCopy,
          ),
          IconButton(
            constraints: _dense,
            padding: EdgeInsets.zero,
            key: const Key('webwork-todo-paste'),
            tooltip: 'Paste todos',
            icon: const Icon(Icons.content_paste, size: 18),
            onPressed: onPaste,
          ),
        ],
      );
}
