/// The D6 editor's style, taken from the theme it is drawn under.
///
/// `EditorStyle.desktop` with no `textStyleConfiguration` falls back to
/// appflowy_editor's own `TextStyle(fontSize: 16, color: Colors.black)` and a
/// fixed cyan caret: black on the dark theme's surface, so a text section with
/// content looked empty and could not visibly be typed into (the user's report
/// of 2026-10-11, wonetesta2). Every colour and the font family here come from
/// [ThemeData], so the editor follows the app's theme in both brightnesses and
/// whenever the theme changes.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';

/// The editor style for [theme].
///
/// [padding] and [textScaleFactor] are the two values that depend on the
/// editor's layout and the platform's text scale rather than on the theme.
EditorStyle webworkEditorStyle(
  ThemeData theme, {
  required EdgeInsets padding,
  required double textScaleFactor,
}) {
  final scheme = theme.colorScheme;
  final body = theme.textTheme.bodyLarge!;
  return EditorStyle.desktop(
    padding: padding,
    textScaleFactor: textScaleFactor,
    cursorColor: scheme.primary,
    selectionColor: scheme.primary.withValues(alpha: 0.3),
    textStyleConfiguration: TextStyleConfiguration(
      // The size stays the editor's 16, which the body sizes its headings
      // against; everything else is the theme's body text.
      text: body.copyWith(fontSize: 16, color: scheme.onSurface),
      href: TextStyle(
        color: scheme.primary,
        decoration: TextDecoration.underline,
        decorationColor: scheme.primary,
      ),
      code: TextStyle(
        fontFamily: 'monospace',
        color: scheme.onSurface,
        backgroundColor: scheme.surfaceContainerHighest,
      ),
    ),
  );
}

/// The two standard blocks that paint a colour of their own, redrawn in the
/// theme's (wonetestb4).
///
/// appflowy_editor draws a checked `todo_list` item in `Colors.grey.shade400`
/// (1.7:1 on white), its checkbox as a fixed cyan SVG, and the `quote` bar in
/// `#00BCF0` — in both themes. Here the checkbox and the bar are the scheme's
/// primary and checked text is struck through in `onSurfaceVariant`, which the
/// theme keeps at AA contrast on every surface it draws on.
///
/// [textScaleFactor] is the editor's, so the checkbox and the bar grow with
/// the text beside them.
Map<String, BlockComponentBuilder> webworkThemedBlockBuilders(
  ThemeData theme, {
  required double textScaleFactor,
}) {
  final scheme = theme.colorScheme;
  final standardTodo = standardBlockComponentBuilderMap[TodoListBlockKeys.type]
      as TodoListBlockComponentBuilder;
  final standardQuote = standardBlockComponentBuilderMap[QuoteBlockKeys.type]!;
  return {
    TodoListBlockKeys.type: TodoListBlockComponentBuilder(
      configuration: standardTodo.configuration,
      toggleChildrenTriggers: standardTodo.toggleChildrenTriggers,
      textStyleBuilder: (checked) => checked
          ? TextStyle(
              decoration: TextDecoration.lineThrough,
              decorationColor: scheme.onSurfaceVariant,
              color: scheme.onSurfaceVariant,
            )
          : const TextStyle(),
      iconBuilder: (context, node, onCheck) => _WebworkTodoCheckbox(
        checked: node.attributes[TodoListBlockKeys.checked] == true,
        onCheck: onCheck,
        colour: scheme.primary,
        scale: textScaleFactor,
      ),
    ),
    QuoteBlockKeys.type: QuoteBlockComponentBuilder(
      configuration: standardQuote.configuration,
      iconBuilder: (context, node) => _WebworkQuoteBar(colour: scheme.primary, scale: textScaleFactor),
    ),
  };
}

class _WebworkTodoCheckbox extends StatelessWidget {
  const _WebworkTodoCheckbox({
    required this.checked,
    required this.onCheck,
    required this.colour,
    required this.scale,
  });

  final bool checked;
  final VoidCallback onCheck;
  final Color colour;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: const Key('webwork-todo-block-checkbox'),
        behavior: HitTestBehavior.opaque,
        onTap: onCheck,
        child: Container(
          constraints:
              const BoxConstraints(minWidth: 26, minHeight: 22) * scale,
          padding: const EdgeInsets.only(right: 4),
          child: Icon(
            checked ? Icons.check_box : Icons.check_box_outline_blank,
            size: 20 * scale,
            color: colour,
          ),
        ),
      ),
    );
  }
}

class _WebworkQuoteBar extends StatelessWidget {
  const _WebworkQuoteBar({required this.colour, required this.scale});

  final Color colour;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('webwork-quote-bar'),
      alignment: Alignment.center,
      constraints: const BoxConstraints(minWidth: 26, minHeight: 22) * scale,
      padding: const EdgeInsets.only(right: 4),
      child: Container(width: 4 * scale, color: colour),
    );
  }
}
