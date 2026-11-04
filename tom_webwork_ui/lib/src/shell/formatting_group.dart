import 'package:flutter/material.dart';

import '../content/rich_text_commands.dart';
import 'app_state.dart';

/// D4 §2.4 group 3, and D6 §4's **single** rich-text toolbar.
///
/// It commands the rich-text body of the active tab through the sink that
/// body registered. With none registered every control is **disabled, not
/// absent**: the group is permanent chrome, and a row that appears and
/// disappears as the caret moves is a row the other buttons shift under.
///
/// The controls are the closed command set of `rich_text_commands.dart`. A
/// content type adds nothing here and ships no formatting control of its own.
class WebworkFormattingGroup extends StatelessWidget {
  const WebworkFormattingGroup({super.key, this.wrap = false});

  /// Lays the controls out in rows that wrap rather than one row: the phone's
  /// sheet, where a single row would put most controls off-screen.
  final bool wrap;

  /// The colours offered for text and for its background. A fixed few: D6
  /// §2.3 stores any colour, and what the toolbar offers is a choice a
  /// reader makes in one glance.
  static const Map<String, String> palette = {
    'Red': '#D32F2F',
    'Orange': '#F57C00',
    'Yellow': '#FBC02D',
    'Green': '#388E3C',
    'Blue': '#1976D2',
    'Purple': '#7B1FA2',
    'Grey': '#616161',
  };

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = app.workspace.activeTab;
    final sink = tab == null
        ? null
        : app.richText.sinkFor(tab.documentLocator, tab.sectionId);
    final state = sink?.state ?? WebworkRichTextState.none;

    VoidCallback? send(WebworkRichTextCommand command) =>
        sink == null || !sink.supports(command)
        ? null
        : () => sink.apply(command);

    Widget toggle(
      String id,
      String tooltip,
      IconData icon,
      WebworkRichTextCommand command, {
      bool on = false,
    }) => IconButton(
      key: Key('webwork-format-$id'),
      tooltip: tooltip,
      isSelected: on,
      visualDensity: VisualDensity.compact,
      constraints: _tight,
      padding: EdgeInsets.zero,
      icon: Icon(icon, size: 18),
      onPressed: send(command),
    );

    bool blockIs(WebworkRichTextBlock block) => state.block == block;

    final children = <Widget>[
      for (final mark in WebworkRichTextMark.values)
        toggle(
          mark.name,
          mark.label,
          _markIcons[mark]!,
          WebworkToggleMark(mark),
          on: state.marks.contains(mark),
        ),
      IconButton(
        key: const Key('webwork-format-link'),
        tooltip: 'Link',
        visualDensity: VisualDensity.compact,
        constraints: _tight,
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.link, size: 18),
        // A link is put on text, so it needs some.
        onPressed:
            sink == null ||
                !state.hasRange ||
                !sink.supports(const WebworkSetLink(''))
            ? null
            : () => _editLink(context, sink),
      ),
      _ColorMenu(
        id: 'text-color',
        tooltip: 'Text colour',
        icon: Icons.format_color_text,
        enabled:
            sink != null &&
            state.hasRange &&
            sink.supports(const WebworkSetTextColor(null)),
        onChosen: (color) => sink?.apply(WebworkSetTextColor(color)),
      ),
      _ColorMenu(
        id: 'background-color',
        tooltip: 'Background colour',
        icon: Icons.format_color_fill,
        enabled:
            sink != null &&
            state.hasRange &&
            sink.supports(const WebworkSetBackgroundColor(null)),
        onChosen: (color) => sink?.apply(WebworkSetBackgroundColor(color)),
      ),
      // A divider needs a bounded height; in wrapping rows a gap says the
      // same thing.
      if (wrap)
        const SizedBox(width: 8)
      else
        const VerticalDivider(width: 8, indent: 8, endIndent: 8),
      _BlockMenu(sink: sink, state: state),
      toggle(
        'bulleted-list',
        'Bulleted list',
        Icons.format_list_bulleted,
        WebworkSetBlock(
          blockIs(WebworkRichTextBlock.bulletedList)
              ? WebworkRichTextBlock.paragraph
              : WebworkRichTextBlock.bulletedList,
        ),
        on: blockIs(WebworkRichTextBlock.bulletedList),
      ),
      toggle(
        'numbered-list',
        'Numbered list',
        Icons.format_list_numbered,
        WebworkSetBlock(
          blockIs(WebworkRichTextBlock.numberedList)
              ? WebworkRichTextBlock.paragraph
              : WebworkRichTextBlock.numberedList,
        ),
        on: blockIs(WebworkRichTextBlock.numberedList),
      ),
      toggle(
        'todo-list',
        'Checklist',
        Icons.checklist,
        WebworkSetBlock(
          blockIs(WebworkRichTextBlock.todoList)
              ? WebworkRichTextBlock.paragraph
              : WebworkRichTextBlock.todoList,
        ),
        on: blockIs(WebworkRichTextBlock.todoList),
      ),
      toggle(
        'outdent',
        'Decrease indent',
        Icons.format_indent_decrease,
        const WebworkOutdent(),
      ),
      toggle(
        'indent',
        'Increase indent',
        Icons.format_indent_increase,
        const WebworkIndent(),
      ),
      toggle(
        'code-block',
        'Code block',
        Icons.terminal,
        WebworkSetBlock(
          blockIs(WebworkRichTextBlock.code)
              ? WebworkRichTextBlock.paragraph
              : WebworkRichTextBlock.code,
        ),
        on: blockIs(WebworkRichTextBlock.code),
      ),
      toggle(
        'divider',
        'Divider',
        Icons.horizontal_rule,
        const WebworkInsertDivider(),
      ),
      toggle(
        'page-break',
        'Page break',
        Icons.insert_page_break,
        const WebworkInsertPageBreak(),
      ),
    ];
    return wrap
        ? Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: children,
          )
        : Row(mainAxisSize: MainAxisSize.min, children: children);
  }

  /// Narrower than the bar's other buttons. The group is seventeen controls
  /// long, and at the usual forty pixels each it would push every group
  /// after it off a window of ordinary width.
  static const _tight = BoxConstraints.tightFor(width: 32, height: 36);

  static const _markIcons = {
    WebworkRichTextMark.bold: Icons.format_bold,
    WebworkRichTextMark.italic: Icons.format_italic,
    WebworkRichTextMark.underline: Icons.format_underlined,
    WebworkRichTextMark.strikethrough: Icons.format_strikethrough,
    WebworkRichTextMark.code: Icons.code,
  };

  static Future<void> _editLink(
    BuildContext context,
    WebworkRichTextCommandSink sink,
  ) async {
    final result = await showWebworkLinkDialog(context);
    if (result == null) return;
    await sink.apply(WebworkSetLink(result.$1));
  }
}

/// Paragraph, the six heading levels and quote: what a block is, as one menu,
/// because they exclude one another.
class _BlockMenu extends StatelessWidget {
  const _BlockMenu({required this.sink, required this.state});

  final WebworkRichTextCommandSink? sink;
  final WebworkRichTextState state;

  @override
  Widget build(BuildContext context) {
    final sink = this.sink;
    final choices = <(String, String, WebworkSetBlock)>[
      (
        'paragraph',
        'Paragraph',
        const WebworkSetBlock(WebworkRichTextBlock.paragraph),
      ),
      for (var level = 1; level <= 6; level++)
        (
          'heading-$level',
          'Heading $level',
          WebworkSetBlock(WebworkRichTextBlock.heading, level: level),
        ),
      ('quote', 'Quote', const WebworkSetBlock(WebworkRichTextBlock.quote)),
    ];
    bool current(WebworkSetBlock choice) =>
        state.block == choice.block &&
        (choice.block != WebworkRichTextBlock.heading ||
            state.headingLevel == choice.level);

    return PopupMenuButton<WebworkSetBlock>(
      key: const Key('webwork-format-block'),
      tooltip: 'Paragraph style',
      enabled: sink != null,
      padding: EdgeInsets.zero,
      icon: const Icon(Icons.title, size: 18),
      onSelected: (choice) => sink?.apply(choice),
      itemBuilder: (context) => [
        for (final (id, label, choice) in choices)
          CheckedPopupMenuItem(
            key: Key('webwork-format-block-$id'),
            value: choice,
            checked: current(choice),
            enabled: sink != null && sink.supports(choice),
            child: Text(label),
          ),
      ],
    );
  }
}

class _ColorMenu extends StatelessWidget {
  const _ColorMenu({
    required this.id,
    required this.tooltip,
    required this.icon,
    required this.enabled,
    required this.onChosen,
  });

  final String id;
  final String tooltip;
  final IconData icon;
  final bool enabled;
  final ValueChanged<String?> onChosen;

  /// A value a menu can hold for "no colour"; null is a dismissed menu.
  static const _none = '';

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    key: Key('webwork-format-$id'),
    tooltip: tooltip,
    enabled: enabled,
    padding: EdgeInsets.zero,
    icon: Icon(icon, size: 18),
    onSelected: (value) => onChosen(value == _none ? null : value),
    itemBuilder: (context) => [
      PopupMenuItem(
        key: Key('webwork-format-$id-none'),
        value: _none,
        child: const Text('None'),
      ),
      for (final entry in WebworkFormattingGroup.palette.entries)
        PopupMenuItem(
          key: Key('webwork-format-$id-${entry.key.toLowerCase()}'),
          value: entry.value,
          child: Row(
            children: [
              Container(
                width: 14,
                height: 14,
                color: Color(
                  0xFF000000 | int.parse(entry.value.substring(1), radix: 16),
                ),
              ),
              const SizedBox(width: 8),
              Text(entry.key),
            ],
          ),
        ),
    ],
  );
}

/// Asks for a link address: a record holding the address, or null to remove
/// the link; null when dismissed.
Future<(String?,)?> showWebworkLinkDialog(BuildContext context) =>
    showDialog<(String?,)>(
      context: context,
      builder: (context) => const _LinkDialog(),
    );

class _LinkDialog extends StatefulWidget {
  const _LinkDialog();

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  final _address = TextEditingController();

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('webwork-format-link-dialog'),
    title: const Text('Link'),
    content: TextField(
      key: const Key('webwork-format-link-address'),
      controller: _address,
      autofocus: true,
      decoration: const InputDecoration(labelText: 'Address'),
      onSubmitted: (_) => _confirm(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        key: const Key('webwork-format-link-remove'),
        onPressed: () => Navigator.pop(context, (null,)),
        child: const Text('Remove link'),
      ),
      FilledButton(
        key: const Key('webwork-format-link-confirm'),
        onPressed: _confirm,
        child: const Text('Link'),
      ),
    ],
  );

  void _confirm() {
    final address = _address.text.trim();
    if (address.isEmpty) return;
    Navigator.pop(context, (address,));
  }
}

/// The formatting group as a bottom sheet, for the §3.1 reduced phone row,
/// which has room for one button and not for seventeen.
Future<void> showWebworkFormattingSheet(BuildContext context) {
  final app = WebworkAppState.of(context);
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => WebworkAppScope(
      state: app,
      child: const SafeArea(
        child: Padding(
          key: Key('webwork-format-sheet'),
          padding: EdgeInsets.all(8),
          child: WebworkFormattingGroup(wrap: true),
        ),
      ),
    ),
  );
}
