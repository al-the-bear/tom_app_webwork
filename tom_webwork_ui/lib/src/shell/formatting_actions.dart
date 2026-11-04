/// The D6 §4 formatting group as a table of commands, for a host that offers
/// formatting through its own menus and shortcuts rather than the shell's
/// toolbar — Forge, which turns each entry into a `ForgeAction`.
///
/// Each entry commands the body registered with `WebworkAppState.richText`,
/// through the same [WebworkRichTextCommand]s [WebworkFormattingGroup] sends,
/// so a command means the same thing whichever host sends it.
library;

import 'package:flutter/material.dart';

import '../content/rich_text_commands.dart';
import 'formatting_group.dart';

/// One formatting command a host can offer.
@immutable
class WebworkFormattingAction {
  const WebworkFormattingAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.command,
    this.needsRange = false,
  });

  /// A stable id, `webwork.format.<name>`.
  final String id;
  final String label;
  final IconData icon;

  /// The command for [sink]'s state, or null when the user declined (a
  /// dialog asked for a link address or a colour). Asked on the context of
  /// the host's rendering, which dialogs are raised from.
  final Future<WebworkRichTextCommand?> Function(
    BuildContext context,
    WebworkRichTextState state,
  )
  command;

  /// Whether the command acts on selected text, so is offered only with a
  /// range — a link and the two colours, as on the toolbar.
  final bool needsRange;

  /// Whether [sink] can take this command now.
  bool offeredBy(WebworkRichTextCommandSink sink) {
    if (needsRange && !sink.state.hasRange) return false;
    return sink.supports(_probe);
  }

  /// The command [offeredBy] asks about, without a dialog.
  WebworkRichTextCommand get _probe => switch (id) {
    _linkId => const WebworkSetLink(''),
    _textColorId => const WebworkSetTextColor(null),
    _backgroundColorId => const WebworkSetBackgroundColor(null),
    _ => _fixed[id]!,
  };

  /// Runs the command on [sink].
  Future<void> run(
    BuildContext context,
    WebworkRichTextCommandSink sink,
  ) async {
    if (!offeredBy(sink)) return;
    final command = await this.command(context, sink.state);
    if (command != null) await sink.apply(command);
  }
}

const _linkId = 'webwork.format.link';
const _textColorId = 'webwork.format.textColor';
const _backgroundColorId = 'webwork.format.backgroundColor';

/// The commands that need no dialog, by id: what [_probe] asks about.
final Map<String, WebworkRichTextCommand> _fixed = {
  for (final mark in WebworkRichTextMark.values)
    'webwork.format.${mark.name}': WebworkToggleMark(mark),
  'webwork.format.paragraph': const WebworkSetBlock(
    WebworkRichTextBlock.paragraph,
  ),
  for (final level in [1, 2, 3])
    'webwork.format.heading$level': WebworkSetBlock(
      WebworkRichTextBlock.heading,
      level: level,
    ),
  'webwork.format.quote': const WebworkSetBlock(WebworkRichTextBlock.quote),
  'webwork.format.bulletedList': const WebworkSetBlock(
    WebworkRichTextBlock.bulletedList,
  ),
  'webwork.format.numberedList': const WebworkSetBlock(
    WebworkRichTextBlock.numberedList,
  ),
  'webwork.format.todoList': const WebworkSetBlock(
    WebworkRichTextBlock.todoList,
  ),
  'webwork.format.codeBlock': const WebworkSetBlock(WebworkRichTextBlock.code),
  'webwork.format.indent': const WebworkIndent(),
  'webwork.format.outdent': const WebworkOutdent(),
  'webwork.format.divider': const WebworkInsertDivider(),
  'webwork.format.pageBreak': const WebworkInsertPageBreak(),
};

/// A block command that toggles back to a paragraph when the block already
/// is [block] — what the toolbar's list and code buttons do.
Future<WebworkRichTextCommand?> Function(BuildContext, WebworkRichTextState)
_toggleBlock(WebworkRichTextBlock block) =>
    (_, state) async => WebworkSetBlock(
      state.block == block ? WebworkRichTextBlock.paragraph : block,
    );

/// Every formatting command, in the toolbar's order.
final List<WebworkFormattingAction> webworkFormattingActions = [
  for (final mark in WebworkRichTextMark.values)
    WebworkFormattingAction(
      id: 'webwork.format.${mark.name}',
      label: mark.label,
      icon: switch (mark) {
        WebworkRichTextMark.bold => Icons.format_bold,
        WebworkRichTextMark.italic => Icons.format_italic,
        WebworkRichTextMark.underline => Icons.format_underlined,
        WebworkRichTextMark.strikethrough => Icons.format_strikethrough,
        WebworkRichTextMark.code => Icons.code,
      },
      command: (_, _) async => WebworkToggleMark(mark),
    ),
  WebworkFormattingAction(
    id: _linkId,
    label: 'Link',
    icon: Icons.link,
    needsRange: true,
    command: (context, _) async =>
        switch (await showWebworkLinkDialog(context)) {
          null => null,
          (final String? href,) => WebworkSetLink(href),
        },
  ),
  WebworkFormattingAction(
    id: _textColorId,
    label: 'Text colour',
    icon: Icons.format_color_text,
    needsRange: true,
    command: (context, _) async =>
        switch (await showWebworkColorDialog(context, title: 'Text colour')) {
          null => null,
          (final String? color,) => WebworkSetTextColor(color),
        },
  ),
  WebworkFormattingAction(
    id: _backgroundColorId,
    label: 'Background colour',
    icon: Icons.format_color_fill,
    needsRange: true,
    command: (context, _) async => switch (await showWebworkColorDialog(
      context,
      title: 'Background colour',
    )) {
      null => null,
      (final String? color,) => WebworkSetBackgroundColor(color),
    },
  ),
  WebworkFormattingAction(
    id: 'webwork.format.paragraph',
    label: 'Paragraph',
    icon: Icons.notes,
    command: (_, _) async =>
        const WebworkSetBlock(WebworkRichTextBlock.paragraph),
  ),
  for (final level in [1, 2, 3])
    WebworkFormattingAction(
      id: 'webwork.format.heading$level',
      label: 'Heading $level',
      icon: Icons.title,
      command: (_, _) async =>
          WebworkSetBlock(WebworkRichTextBlock.heading, level: level),
    ),
  WebworkFormattingAction(
    id: 'webwork.format.quote',
    label: 'Quote',
    icon: Icons.format_quote,
    command: _toggleBlock(WebworkRichTextBlock.quote),
  ),
  WebworkFormattingAction(
    id: 'webwork.format.bulletedList',
    label: 'Bulleted list',
    icon: Icons.format_list_bulleted,
    command: _toggleBlock(WebworkRichTextBlock.bulletedList),
  ),
  WebworkFormattingAction(
    id: 'webwork.format.numberedList',
    label: 'Numbered list',
    icon: Icons.format_list_numbered,
    command: _toggleBlock(WebworkRichTextBlock.numberedList),
  ),
  WebworkFormattingAction(
    id: 'webwork.format.todoList',
    label: 'Checklist',
    icon: Icons.checklist,
    command: _toggleBlock(WebworkRichTextBlock.todoList),
  ),
  WebworkFormattingAction(
    id: 'webwork.format.outdent',
    label: 'Decrease indent',
    icon: Icons.format_indent_decrease,
    command: (_, _) async => const WebworkOutdent(),
  ),
  WebworkFormattingAction(
    id: 'webwork.format.indent',
    label: 'Increase indent',
    icon: Icons.format_indent_increase,
    command: (_, _) async => const WebworkIndent(),
  ),
  WebworkFormattingAction(
    id: 'webwork.format.codeBlock',
    label: 'Code block',
    icon: Icons.terminal,
    command: _toggleBlock(WebworkRichTextBlock.code),
  ),
  WebworkFormattingAction(
    id: 'webwork.format.divider',
    label: 'Divider',
    icon: Icons.horizontal_rule,
    command: (_, _) async => const WebworkInsertDivider(),
  ),
  WebworkFormattingAction(
    id: 'webwork.format.pageBreak',
    label: 'Page break',
    icon: Icons.insert_page_break,
    command: (_, _) async => const WebworkInsertPageBreak(),
  ),
];

/// Asks for a colour from [WebworkFormattingGroup.palette], or none: a record
/// holding the colour (null for none), or null when dismissed.
Future<(String?,)?> showWebworkColorDialog(
  BuildContext context, {
  required String title,
}) => showDialog<(String?,)>(
  context: context,
  // Scrollable as a whole, title included: at double text on a phone the
  // palette is taller than the screen.
  builder: (context) => AlertDialog(
    key: const Key('webwork-format-color-dialog'),
    scrollable: true,
    title: Text(title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SimpleDialogOption(
          key: const Key('webwork-format-color-none'),
          onPressed: () => Navigator.pop(context, (null,)),
          child: const Text('None'),
        ),
        for (final entry in WebworkFormattingGroup.palette.entries)
          SimpleDialogOption(
            key: Key('webwork-format-color-${entry.key.toLowerCase()}'),
            onPressed: () => Navigator.pop(context, (entry.value,)),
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
                Flexible(child: Text(entry.key)),
              ],
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  ),
);
