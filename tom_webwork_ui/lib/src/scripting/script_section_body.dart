import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../content/content_view_registry.dart';
import '../content/section_renderer.dart';
import '../shell/app_state.dart';
import 'script_actions.dart';
import 'script_controller.dart';
import 'script_result_panel.dart';
import 'script_source_editor.dart';

/// The body of a D33 `script` section: the §3 analyzer-backed editor where the
/// composition root supplies one ([WebworkAppState.scriptSourceEditor]), and
/// the §3.7 **degraded editor** — plain monospaced source with line numbers,
/// no analyzer — where it does not, or where the one it supplied declines or
/// fails.
///
/// §3.7 is explicit that the fallback is *part of C9, not an outage*:
/// "editing, saving, extraction, serialization and **execution** all work
/// unchanged; only authoring assistance is lost." That holds because
/// everything except the surface is this widget's: the writes, the
/// reconciliation, the shortcut, the §5.4 panel and its jump work the same
/// over either surface.
///
/// **Diagnostics are advisory** (§5.3). They are shown in a strip below the
/// editor and read by nothing else: they are computed from the section's own
/// source, so they are wrong by construction for a name a spliced section
/// supplies (§3.4), and Run neither waits for them nor asks about them.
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

  /// The analyzer-backed session, when the root supplied an editor and it
  /// accepted this section; null means the §3.7 field is showing.
  WebworkScriptEditorSession? _session;

  /// Set once the root's editor declined or failed for this section, so a
  /// rebuild does not try again and flicker between the two surfaces.
  bool _fellBack = false;

  List<WebworkScriptDiagnostic> _diagnostics = const [];
  bool _diagnosticsOpen = false;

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
    _openSession();
    final scripts = WebworkAppState.maybeOf(context)?.scripts;
    if (identical(scripts, _scripts)) return;
    _scripts?.removeListener(_onScripts);
    _scripts = scripts;
    scripts?.addListener(_onScripts);
    // A tab opened by a jump from another section's panel (§6.3) finds its
    // reveal waiting; after the frame, so the field and focus exist.
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeReveal());
  }

  void _onScripts() {
    if (!mounted) return;
    setState(() {});
    _takeReveal();
  }

  /// Mounts the root's analyzer-backed editor, once, if there is one and it
  /// will take this section.
  void _openSession() {
    if (_session != null || _fellBack) return;
    final editor = WebworkAppState.maybeOf(context)?.scriptSourceEditor;
    if (editor == null) return;
    final WebworkScriptEditorSession? session;
    try {
      session = editor.open(
        initialSource: _lastStored,
        readOnly: widget.data.readOnly,
        onChanged: _writeSource,
        onDiagnostics: (found) {
          if (mounted) setState(() => _diagnostics = found);
        },
        onUnavailable: _fallBack,
      );
    } on Object {
      // An editor that throws while opening is one that cannot analyse here;
      // §3.6 says that is a fallback, not a failure of the section.
      _fellBack = true;
      return;
    }
    if (session == null) {
      _fellBack = true;
      return;
    }
    _session = session;
  }

  /// §3.6 / §3.7: the session failed after it opened. The plain field takes
  /// over, over the source as it now is, and nothing is written — the field
  /// is only being shown what is already stored.
  void _fallBack() {
    if (!mounted || _session == null) return;
    final session = _session!;
    _session = null;
    _fellBack = true;
    session.dispose();
    setState(() {
      _diagnostics = const [];
      _text.value = TextEditingValue(text: _lastStored);
    });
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
  ///
  /// The exception is a frame inside a **spliced** section (§6.3), whose line is
  /// that section's own: the section opens as its own tab and its body puts the
  /// caret there, through a reveal left on the controller — the one jump that
  /// has to be routed, because its editor may not exist yet.
  void _jumpTo(WebworkScriptFrame frame) {
    final embedded = frame.sectionId;
    // A frame inside a section spliced into this one (D33 §6.3) is that
    // section's line, not this one's: open it as its own tab and let its body
    // put the caret there. Only where a shell can open a tab — without one the
    // marker that stands for it in this source is the honest landing place.
    if (embedded != null && _openSpliced(embedded, frame)) return;
    final lines = _source.split('\n');
    final marker = embedded == null
        ? -1
        : lines.indexWhere((line) =>
            webworkScriptEmbedMarker.firstMatch(line)?.group(2) ==
            WebworkRef.section(embedded).encode());
    _revealAt(marker >= 0 ? marker + 1 : frame.line, frame.column);
  }

  /// Opens the spliced section [sectionId] as a tab and leaves it the reveal.
  /// Answers whether it could.
  bool _openSpliced(String sectionId, WebworkScriptFrame frame) {
    final app = WebworkAppState.maybeOf(context);
    if (app == null) return false;
    final locator = webworkLocatorOf(app, widget.data.document);
    if (locator == null) return false;
    final target = widget.data.document.sections[sectionId];
    if (target == null || target.type != WebworkSectionType.script) {
      return false;
    }
    app.scripts.requestReveal(
      locator,
      sectionId,
      line: frame.line,
      column: frame.column,
    );
    app.workspace.openSection(locator: locator, sectionId: sectionId);
    return true;
  }

  /// Takes a reveal another section's jump left for this one, if there is
  /// one. Only the section's own live editor takes it — an embed of the same
  /// section is not where the reader was sent.
  void _takeReveal() {
    if (!mounted || !_isOwnEditor) return;
    final app = WebworkAppState.maybeOf(context);
    if (app == null) return;
    final locator = webworkLocatorOf(app, widget.data.document);
    if (locator == null) return;
    final reveal = app.scripts.takeReveal(locator, widget.data.section.id);
    if (reveal != null) _revealAt(reveal.line, reveal.column);
  }

  /// Puts the caret on 1-based [line], [column]; clamped into the source.
  void _revealAt(int line, int? column) {
    final lines = _source.split('\n');
    final index = (line - 1).clamp(0, lines.length - 1);
    var offset = 0;
    for (var i = 0; i < index; i++) {
      offset += lines[i].length + 1;
    }
    final col = ((column ?? 1) - 1).clamp(0, lines[index].length);
    final session = _session;
    if (session != null) {
      session.revealLine(index + 1, col + 1);
      return;
    }
    final target = (offset + col).clamp(0, _text.text.length).toInt();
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
    final session = _session;
    if (session != null) {
      session.replaceSource(stored);
      return;
    }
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
  void _onTextChanged() => _writeSource(_text.text);

  /// The source as it stands in whichever surface is showing.
  String get _source => _session == null ? _text.text : _lastStored;

  /// One write per edit, from either surface.
  ///
  /// The source is normalized (D33 §2.4) before it is stored, and
  /// [_lastStored] holds the **normalized** text — what the model now holds.
  /// The field keeps what the user typed: a trailing space is stripped from
  /// the model, not from under the caret, because [_reconcile] compares the
  /// document against [_lastStored] and so sees no foreign edit to take back.
  void _writeSource(String source) {
    if (widget.data.readOnly) return;
    final normalized = webworkNormalizeScriptSource(source);
    if (normalized == _lastStored) return;
    _lastStored = normalized;
    _codec.storeScriptInSection(
      widget.data.section,
      WebworkScript(
        language: _codec.scriptFromContent(widget.data.section.content).language,
        source: normalized,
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
    _session?.dispose();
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
    final markers = _markers();
    final mismatch = webworkScriptEmbedMismatches(widget.data.section);
    final listed = markers.isNotEmpty || mismatch.unmarkedSlots.isNotEmpty;
    // D33 §6.3: "the renderer replaces the marker line with the embedded
    // section rendered scope-aware". Inside a host the body is a view, so it
    // can do exactly that.
    if (widget.data.depth > 0 && listed) {
      return _withMarkersReplaced(theme, mono, mismatch);
    }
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
              Expanded(child: _surface(mono, lineCount))
            else
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: _minEditorHeight,
                  maxHeight: _maxEditorHeight,
                ),
                child: _surface(mono, lineCount),
              ),
            // The own editor keeps the marker as the editable line it is —
            // moving or deleting it is how the author moves the embed — so the
            // sections it places are drawn beside the editor, each under the
            // line it sits at.
            if (_isOwnEditor && listed)
              if (constraints.hasBoundedHeight)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * _embedShare,
                  ),
                  child: SingleChildScrollView(
                    child: _markerEmbeds(theme, markers, mismatch),
                  ),
                )
              else
                _markerEmbeds(theme, markers, mismatch),
            if (_diagnostics.isNotEmpty) _diagnosticsStrip(theme),
            if (app != null && _isOwnEditor) _panel(app),
          ],
        ),
      ),
    );
  }

  /// The share of a bounded editor's height the marker embeds may take before
  /// they scroll.
  static const _embedShare = 0.4;

  /// The D33 §6.3 markers in the source, in source order.
  List<WebworkScriptMarker> _markers() => webworkScriptMarkers(_source);

  /// What a marker draws: the section it names, or — when no child slot
  /// carries its reference — the D5 §3.3 placeholder. The `children` entry is
  /// authoritative for resolution, so a marker without one resolves nothing,
  /// even where its reference would.
  Widget _markerTarget(
    WebworkScriptMarker marker,
    WebworkScriptEmbedMismatch mismatch,
  ) =>
      mismatch.unmatchedMarkers.any((m) => m.line == marker.line)
          ? _ScriptEmbedPlaceholder(
              key: Key('webwork-script-unmatched-marker-${marker.line}'),
              label: 'No embedded section is attached for this marker: '
                  '${marker.ref}',
            )
          : _embed(marker.ref);

  /// The placeholders for the embedded slots no marker places, in slot order.
  /// They have no line, so they come after the source.
  List<Widget> _unmarkedSlots(WebworkScriptEmbedMismatch mismatch) => [
        for (var i = 0; i < mismatch.unmarkedSlots.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: _ScriptEmbedPlaceholder(
              key: Key('webwork-script-unmarked-slot-$i'),
              label: 'Embedded section with no marker in the source: '
                  '${mismatch.unmarkedSlots[i].ref.encode()}',
            ),
          ),
      ];

  /// The section a marker names, drawn one level deeper than this body — the
  /// frame rebases it and guards depth and cycles (D5 §6).
  Widget _embed(String ref) => WebworkEmbedView(
        refString: ref,
        scope: widget.data.scope,
        depth: widget.data.depth + 1,
        ancestors: {...widget.data.ancestors, widget.data.section.id},
        inheritedCategories: widget.data.categories,
      );

  /// The source as a read-only view with every marker line replaced by the
  /// section it names, at the marker's own indentation (D33 §6.3).
  Widget _withMarkersReplaced(
    ThemeData theme,
    TextStyle? mono,
    WebworkScriptEmbedMismatch mismatch,
  ) {
    final unmatched = {for (final m in mismatch.unmatchedMarkers) m.line};
    final lines = _source.split('\n');
    // A source ends with a newline; the empty line after it is not a line.
    while (lines.length > 1 && lines.last.isEmpty) {
      lines.removeLast();
    }
    final parts = <Widget>[];
    final run = <String>[];
    void flush() {
      if (run.isEmpty) return;
      parts.add(SelectableText(run.join('\n'), style: mono));
      run.clear();
    }

    for (var i = 0; i < lines.length; i++) {
      final match = webworkScriptEmbedMarker.firstMatch(lines[i]);
      if (match == null) {
        run.add(lines[i]);
        continue;
      }
      flush();
      parts.add(Padding(
        key: Key('webwork-script-embed-line-${i + 1}'),
        // The marker's indentation, in the monospaced cell width the code
        // around it is drawn in.
        padding: EdgeInsets.only(
          left: match.group(1)!.length * ((mono?.fontSize ?? 14) * 0.6),
          top: 4,
          bottom: 4,
        ),
        child: unmatched.contains(i + 1)
            ? _ScriptEmbedPlaceholder(
                key: Key('webwork-script-unmatched-marker-${i + 1}'),
                label: 'No embedded section is attached for this marker: '
                    '${match.group(2)!}',
              )
            : _embed(match.group(2)!),
      ));
    }
    flush();
    parts.addAll(_unmarkedSlots(mismatch));
    return Container(
      key: const Key('webwork-script-source-view'),
      color: theme.colorScheme.surfaceContainerLowest,
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: parts,
      ),
    );
  }

  /// The own editor's list of the sections its markers place, each under the
  /// line its marker is on.
  Widget _markerEmbeds(
    ThemeData theme,
    List<WebworkScriptMarker> markers,
    WebworkScriptEmbedMismatch mismatch,
  ) =>
      Padding(
        key: const Key('webwork-script-embeds'),
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final marker in markers)
              Padding(
                key: Key('webwork-script-embed-line-${marker.line}'),
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Line ${marker.line}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    _markerTarget(marker, mismatch),
                  ],
                ),
              ),
            ..._unmarkedSlots(mismatch),
          ],
        ),
      );

  /// The smallest the editor is drawn where nothing bounds it — about ten
  /// lines, which is enough for a program to be recognisable as one.
  static const _minEditorHeight = 180.0;

  /// And the largest. A long script scrolls rather than pushing the §5.4 panel
  /// off the bottom of an embedding host, which is the one place the panel
  /// would be unreachable rather than merely far away.
  static const _maxEditorHeight = 520.0;

  /// The analyzer-backed session where one is mounted, the §3.7 field
  /// otherwise.
  Widget _surface(TextStyle? mono, int lineCount) {
    final session = _session;
    if (session == null) return _editor_(mono, lineCount);
    return KeyedSubtree(
      key: const Key('webwork-script-analyzed-source'),
      child: session.build(context),
    );
  }

  /// §3.5's diagnostics strip — collapsible, and **advisory** (§5.3): it says
  /// so, because a reader who sees a red count next to a Run button will
  /// otherwise assume one gates the other.
  Widget _diagnosticsStrip(ThemeData theme) {
    final errors = _diagnostics.where((d) => d.isError).length;
    final summary = errors == _diagnostics.length
        ? '$errors ${errors == 1 ? 'problem' : 'problems'}'
        : '$errors errors, ${_diagnostics.length - errors} warnings';
    return Container(
      key: const Key('webwork-script-diagnostics'),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            key: const Key('webwork-script-diagnostics-toggle'),
            onTap: () => setState(() => _diagnosticsOpen = !_diagnosticsOpen),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                '$summary — advisory: names a spliced section supplies show '
                'here as undefined, and the run decides.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
          if (_diagnosticsOpen)
            for (final d in _diagnostics)
              InkWell(
                onTap: () => _session?.revealLine(d.line, d.column),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
                  child: Text(
                    '${d.line}:${d.column} ${d.message}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: d.isError ? theme.colorScheme.error : null,
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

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
      // A clock, read by the panel on each tick while the run is in flight.
      elapsed: () => scripts.runningFor(locator, id) ?? Duration.zero,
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

/// D5 §3.3's placeholder for a marker and a slot that do not meet (D33 §6.3).
/// It names what was stored and removes nothing: which half is wrong is the
/// author's to say.
class _ScriptEmbedPlaceholder extends StatelessWidget {
  const _ScriptEmbedPlaceholder({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.link_off, size: 14, color: theme.colorScheme.error),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}
