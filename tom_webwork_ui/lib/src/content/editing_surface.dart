import 'package:flutter/material.dart';

/// What kind of editing surface holds the keyboard focus.
///
/// A host — Tom Forge (D12 §3.1) — offers different actions depending on it,
/// and the kind is the whole of what it needs to know. It is read from the
/// **real** focus: see [webworkFocusedEditingSurface].
enum WebworkEditingSurfaceKind {
  /// A D6 rich-text body.
  richText,

  /// A D7 spreadsheet cell **editor** — the cell's text field, not the grid.
  /// A grid-level range operation is a Webwork action, not a text one.
  sheetCell,

  /// A D10 password field. Clipboard actions are never offered for it: its
  /// reveal / copy / clear are password-domain affordances with auto-clear.
  password,
}

/// The editing commands a surface may perform for a host, closed on purpose:
/// a host maps its own action ids onto these, and a surface answers only
/// these.
enum WebworkEditingCommand { cut, copy, paste, selectAll }

/// Marks the subtree of a content body that is an editing surface.
///
/// Built by the body itself — the document editor around its rich-text editor,
/// the grid around PlutoGrid — so the shell and a host can tell which kind of
/// surface the keyboard is in without naming the content package (S26).
/// [perform] runs a command against the surface; null means the surface
/// performs none, whatever its kind.
class WebworkEditingSurface extends StatelessWidget {
  const WebworkEditingSurface({
    super.key,
    required this.kind,
    required this.child,
    this.perform,
  });

  final WebworkEditingSurfaceKind kind;
  final bool Function(WebworkEditingCommand command)? perform;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// The editing surface the primary focus is in, or null.
///
/// Read from `FocusManager.instance.primaryFocus` — the focus the keyboard
/// actually has, not a flag a body sets — by walking up from the focused
/// node to the nearest [WebworkEditingSurface]. When [within] is given, a
/// surface outside that subtree does not count: a host asks about its own
/// rendering, not about another pane that happens to hold focus.
///
/// A [WebworkEditingSurfaceKind.sheetCell] surface counts only while a text
/// field inside it has the focus — the cell editor. Focus on the grid itself is
/// structural.
WebworkEditingSurface? webworkFocusedEditingSurface({BuildContext? within}) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null || !context.mounted) return null;
  if (within != null && !_isWithin(context, within)) return null;
  final surface = context
      .findAncestorWidgetOfExactType<WebworkEditingSurface>();
  if (surface == null) return null;
  if (surface.kind == WebworkEditingSurfaceKind.sheetCell &&
      context.widget is! EditableText &&
      context.findAncestorWidgetOfExactType<EditableText>() == null) {
    return null;
  }
  return surface;
}

bool _isWithin(BuildContext context, BuildContext within) {
  if (identical(context, within)) return true;
  var found = false;
  context.visitAncestorElements((element) {
    if (identical(element, within)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

/// Performs [command] on the text field that has the focus, through the text
/// intents Flutter's own text fields answer — what a cell editor built on a
/// `TextField` passes as its [WebworkEditingSurface.perform].
bool webworkPerformFocusedTextCommand(WebworkEditingCommand command) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final Intent intent = switch (command) {
    WebworkEditingCommand.cut => CopySelectionTextIntent.cut(
      SelectionChangedCause.keyboard,
    ),
    WebworkEditingCommand.copy => CopySelectionTextIntent.copy,
    WebworkEditingCommand.paste => const PasteTextIntent(
      SelectionChangedCause.keyboard,
    ),
    WebworkEditingCommand.selectAll => const SelectAllTextIntent(
      SelectionChangedCause.keyboard,
    ),
  };
  // Found first, because `maybeInvoke` answers with the action's result —
  // null for these — whether or not an action ran.
  if (Actions.maybeFind<Intent>(context, intent: intent) == null) return false;
  Actions.invoke(context, intent);
  return true;
}
