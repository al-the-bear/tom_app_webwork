import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../content/content_view_registry.dart';
import '../shell/app_state.dart';
import 'script_actions.dart';
import 'script_controller.dart';
import 'script_result_panel.dart';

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
///
/// **It reports no D2 §4.1 block selection.** A script body is one block
/// scalar (D33 §2): a line is a position in a string that every edit moves,
/// not a unit with an identity a comment could stay attached to, and
/// `webworkSectionHasBlock` answers false for a `script` section. A script
/// section anchors as itself; the caret is not an anchor.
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

  /// Focused when a §5.4 frame is activated, so the caret the jump moved is a
  /// caret the reader can see and type from.
  late final FocusNode _focus;
  late String _lastStored;

  @override
  void initState() {
    super.initState();
    _lastStored = _codec.scriptFromContent(widget.data.section.content).source;
    _text = TextEditingController(text: _lastStored)
      ..addListener(_onTextChanged);
    _gutter = ScrollController();
    _editor = ScrollController()..addListener(_mirrorScroll);
    _focus = FocusNode();
  }

  @override
  void didUpdateWidget(WebworkScriptSectionBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reconcile();
  }

  WebworkScriptController? _scripts;

  /// Whether this rendering is the section's **own live editor**, which is the
  /// only place §5.4's panel and §5.1's shortcut belong.
  ///
  /// Two contexts are excluded and each would have been wrong in its own way.
  /// An **embed** (`depth > 0`) draws a section that lives somewhere else while
  /// carrying the *rooting* document, so its run state would be filed under the
  /// host's locator — a cross-document embed would report, and start, runs
  /// against the wrong document. A **read-only** body is the D5 §5 merge pane,
  /// which draws three historical versions of one section: three panels, all
  /// showing the same live verdict, which is about none of the three.
  bool get _isOwnEditor => widget.data.depth == 0 && !widget.data.readOnly;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Subscribed rather than read in `build`, because the panel below reports a
    // run that is **in flight**: output arrives, elapsed time advances and the
    // verdict lands with nothing else in the tree rebuilding.
    final scripts = WebworkAppState.maybeOf(context)?.scripts;
    if (identical(scripts, _scripts)) return;
    _scripts?.removeListener(_onScripts);
    _scripts = scripts;
    scripts?.addListener(_onScripts);
  }

  void _onScripts() {
    if (mounted) setState(() {});
  }

  /// D33 §5.4's jump: activating a frame puts the caret on its line.
  ///
  /// A **direct call** from the panel this widget builds, rather than a request
  /// routed through the controller. The two are halves of one content view —
  /// §5.4 puts the panel "inside the section frame, below the editor" — and an
  /// indirection between them is where a silent "nothing happened" hides: a
  /// routed request has to be addressed, and addressing it needs the locator,
  /// which is null in every context that has no shell around it.
  ///
  /// Clamped rather than refused when the line is past the end — the source can
  /// have been edited since the run, and landing at the last line is a better
  /// answer than doing nothing while the reader watches.
  void _jumpTo(WebworkScriptFrame frame) {
    final lines = _text.text.split('\n');
    // A frame inside a section spliced into this one (D33 §6.3) has no line
    // of its own here; what stands for it in this source is its marker.
    final embedded = frame.sectionId;
    final marker = embedded == null
        ? -1
        : lines.indexWhere((line) =>
            webworkScriptEmbedMarker.firstMatch(line)?.group(2) ==
            WebworkRef.section(embedded).encode());
    final index = (marker >= 0 ? marker : frame.line - 1)
        .clamp(0, lines.length - 1);
    var offset = 0;
    for (var i = 0; i < index; i++) {
      offset += lines[i].length + 1;
    }
    final column = ((frame.column ?? 1) - 1).clamp(0, lines[index].length);
    final target = (offset + column).clamp(0, _text.text.length).toInt();
    _text.selection = TextSelection.collapsed(offset: target);
    _focus.requestFocus();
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
    _scripts?.removeListener(_onScripts);
    _focus.dispose();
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
        if (app != null && _isOwnEditor) ...{
          const SingleActivator(LogicalKeyboardKey.enter, control: true):
              () => _run(app),
          const SingleActivator(LogicalKeyboardKey.enter, meta: true):
              () => _run(app),
        },
      },
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The editor fills what is left where there is a bottom to fill
            // to, and takes a capped slice where there is not. The §3.7 frame
            // lays a body out inside a `Column`, which hands a non-flex child
            // an unbounded height — so a flex child there is not a layout that
            // looks wrong but an assertion during layout. Same decision, and
            // for the same reason, as the D9 day list.
            if (constraints.hasBoundedHeight)
              Expanded(child: _editor_(mono, lineCount))
            else
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: _minEditorHeight,
                  maxHeight: _maxEditorHeight,
                ),
                child: _editor_(mono, lineCount),
              ),
            if (app != null && _isOwnEditor) _panel(app),
          ],
        ),
      ),
    );
  }

  /// The smallest the editor is drawn where nothing bounds it — about ten
  /// lines, which is enough for a program to be recognisable as one.
  static const _minEditorHeight = 180.0;

  /// And the largest. A long script scrolls rather than pushing the §5.4 panel
  /// off the bottom of an embedding host, which is the one place the panel
  /// would be unreachable rather than merely far away.
  static const _maxEditorHeight = 520.0;

  Widget _editor_(TextStyle? mono, int lineCount) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Gutter(controller: _gutter, lineCount: lineCount, style: mono),
          Expanded(
            child: TextField(
              key: const Key('webwork-script-source'),
              controller: _text,
              focusNode: _focus,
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
      );

  /// The D33 §5.4 panel, which §5.4 places "inside the section frame, below the
  /// editor" — so it is built here, by the body, and not by the frame: the
  /// frame dispatches over every section type and a `script` case in it would
  /// be the parallel `switch` the content-view registry exists to retire.
  Widget _panel(WebworkAppState app) {
    final scripts = app.scripts;
    final locator = webworkLocatorOf(app, widget.data.document);
    if (locator == null) return const SizedBox.shrink();
    final id = widget.data.section.id;
    return WebworkScriptResultPanel(
      state: scripts.stateFor(locator, id),
      result: scripts.resultFor(locator, id),
      runningFor: scripts.runningFor(locator, id),
      output: scripts.transcriptFor(locator, id),
      onCancel: scripts.isRunning(locator, id)
          ? () => scripts.cancel(locator, id)
          : null,
      // Unconditional: this panel is only built where [_isOwnEditor], so there
      // is always an editor above it to move. The parameter stays nullable for
      // callers that have none — the panel is a widget anyone may render.
      onFrameSelected: _jumpTo,
      expanded: scripts.expandedFor(locator, id),
      onExpandedChanged: (value) => scripts.setExpanded(locator, id, value),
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
