import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../content/content_view_registry.dart';
import '../shell/app_state.dart';
import 'script_actions.dart';

/// The D33 §3.7 **degraded editor**: a plain monospaced source editor with
/// line numbers, no analyzer, no completion and no diagnostics.
///
/// §3.7 is explicit that this is *part of C9, not an outage*: "editing, saving,
/// extraction, serialization and **execution** all work unchanged; only
/// authoring assistance is lost." §3 wants `tom_dart_editor` — an analyzer-
/// backed editor with a summary-fed `AnalysisDriver` — and mounting it is a
/// separate piece of work; what makes the fallback legitimate rather than a
/// stub is that everything except assistance is here.
///
/// **It lives in the shell rather than in a content-type package**, which is
/// the one thing about it that needs saying. Every other body lives with its
/// type — the D6 editor in `tom_webwork_documents`, the grid in
/// `tom_webwork_spreadsheets`. C9 has no Flutter package and cannot have one:
/// `tom_webwork_scripts` is plain Dart because a run happens in a worker
/// isolate with no Flutter binding (seam ARC5-R4). So D33's UI already lives
/// here — `WebworkScriptResultPanel` does — and this joins it.
class WebworkScriptSectionBody extends StatefulWidget {
  final WebworkContentViewContext data;

  const WebworkScriptSectionBody({super.key, required this.data});

  @override
  State<WebworkScriptSectionBody> createState() =>
      _WebworkScriptSectionBodyState();
}

class _WebworkScriptSectionBodyState extends State<WebworkScriptSectionBody> {
  static const _codec = WebworkScriptCodec();

  late final TextEditingController _text;
  late final ScrollController _gutter;
  late final ScrollController _editor;
  late String _lastStored;

  @override
  void initState() {
    super.initState();
    _lastStored = _codec.scriptFromContent(widget.data.section.content).source;
    _text = TextEditingController(text: _lastStored)
      ..addListener(_onTextChanged);
    _gutter = ScrollController();
    _editor = ScrollController()..addListener(_mirrorScroll);
  }

  @override
  void didUpdateWidget(WebworkScriptSectionBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reconcile();
  }

  /// Takes the body back from the document when something other than this
  /// editor changed it — an undo, a merge, a script, an agent tool.
  ///
  /// Compared against [_lastStored] rather than against the field, because the
  /// field is what the user is typing into: reconciling on every difference
  /// would fight the keystroke that has not been written yet.
  void _reconcile() {
    final stored =
        _codec.scriptFromContent(widget.data.section.content).source;
    if (stored == _lastStored) return;
    _lastStored = stored;
    if (_text.text == stored) return;
    // The caret is restored where it can be. A reconciliation is somebody
    // else's edit landing underneath this one, so there is no honest mapping
    // of the old offset onto the new text — clamping keeps it in range rather
    // than pretending.
    final offset = _text.selection.baseOffset.clamp(0, stored.length);
    _text.value = TextEditingValue(
      text: stored,
      selection: TextSelection.collapsed(offset: offset),
    );
  }

  /// Every keystroke writes, for the reason the D6 editor does: a debounce buys
  /// a tidier undo stack and pays with a window in which a save writes a
  /// document missing the last seconds of typing.
  void _onTextChanged() {
    if (widget.data.readOnly) return;
    if (_text.text == _lastStored) return;
    _lastStored = _text.text;
    _codec.storeScriptInSection(
      widget.data.section,
      WebworkScript(
        language: _codec.scriptFromContent(widget.data.section.content).language,
        source: _text.text,
      ),
    );
    widget.data.onChanged?.call();
  }

  void _mirrorScroll() {
    if (!_gutter.hasClients || !_editor.hasClients) return;
    if (_gutter.offset != _editor.offset) _gutter.jumpTo(_editor.offset);
  }

  @override
  void dispose() {
    _text
      ..removeListener(_onTextChanged)
      ..dispose();
    _editor
      ..removeListener(_mirrorScroll)
      ..dispose();
    _gutter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _reconcile();
    final theme = Theme.of(context);
    final mono = theme.textTheme.bodyMedium?.copyWith(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['Menlo', 'Consolas', 'Courier New'],
      height: 1.4,
    );
    final lineCount = '\n'.allMatches(_text.text).length + 1;
    // Nullable, because this body is useful without a shell around it: the
    // D5 §5 merge view draws a section read-only, and §3.7's editor is an
    // editor rather than a run button. Where there is no controller there is
    // nothing for the shortcut to reach, and no menu either — the §5.1
    // affordance lives on the shell's own frame bar.
    final app = WebworkAppState.maybeOf(context);

    // §5.1 — "plus a keyboard shortcut". Scoped to the editor rather than
    // installed on the shell, so it means "run the thing I am looking at": a
    // global chord would need the active tab to be the authority, which is a
    // second answer to a question the focused body already has.
    return CallbackShortcuts(
      bindings: {
        if (app != null) ...{
          const SingleActivator(LogicalKeyboardKey.enter, control: true):
              () => _run(app),
          const SingleActivator(LogicalKeyboardKey.enter, meta: true):
              () => _run(app),
        },
      },
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Gutter(controller: _gutter, lineCount: lineCount, style: mono),
          Expanded(
            child: TextField(
              key: const Key('webwork-script-source'),
              controller: _text,
              scrollController: _editor,
              readOnly: widget.data.readOnly,
              maxLines: null,
              expands: true,
              style: mono,
              textAlignVertical: TextAlignVertical.top,
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.fromLTRB(8, 8, 8, 8),
                hintText: 'void main() { }',
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _run(WebworkAppState app) {
    final locator = webworkLocatorOf(app, widget.data.document);
    if (locator == null) return;
    runWebworkScriptSection(
      app,
      locator: locator,
      section: widget.data.section,
    );
  }
}

/// The line-number column.
///
/// Non-interactive and non-selectable: it is scenery, and a gutter a user can
/// select from turns a copy of the program into a copy of the program with its
/// line numbers in it.
class _Gutter extends StatelessWidget {
  final ScrollController controller;
  final int lineCount;
  final TextStyle? style;

  const _Gutter({
    required this.controller,
    required this.lineCount,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final numbers = style?.copyWith(
      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
    );
    return Container(
      width: 16.0 + 8.0 * '$lineCount'.length,
      color: theme.colorScheme.surfaceContainerHighest,
      child: SingleChildScrollView(
        controller: controller,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 1; i <= lineCount; i++)
              Text('$i', style: numbers, textAlign: TextAlign.right),
          ],
        ),
      ),
    );
  }
}
