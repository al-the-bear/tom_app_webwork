import 'dart:async';

import 'package:tom_formula/tom_formula.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:pluto_grid/pluto_grid.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import 'formula_bar.dart';
import 'grid_style.dart';
import 'sheet_clipboard.dart';

/// Renders one Webwork spreadsheet cell.
///
/// This is the *cell*-level renderer: PlutoGrid's `renderer` hook is
/// per-column, but Webwork's cell model decides per cell — so this widget
/// takes precedence over any column-wide default by branching on the cell's
/// kind (value / formula / embedded section), which is the §2.3 C2
/// "cell renderer over column renderer" requirement realized at the
/// Webwork layer.
class WebworkSheetCellView extends StatelessWidget {
  const WebworkSheetCellView({
    super.key,
    required this.address,
    required this.cell,
    required this.engine,
    required this.scope,
  });

  final CellAddress address;
  final FormulaCell? cell;
  final SheetEngine engine;
  final WebworkRenderScope scope;

  /// Rendered headline level for a section embedded in this cell (§3.7 —
  /// cells are a compact host context, so embeds start at a small level).
  static const _embedDepth = 3;

  @override
  Widget build(BuildContext context) {
    final cell = this.cell;
    if (cell == null) return const SizedBox.shrink();
    switch (cell.kind) {
      case FormulaCellKind.embedded:
        // A section lays out at its natural height; the grid row is a host
        // of a fixed height — 4× base by default, D7 §6 — so the embed
        // scrolls (and clips) within the cell instead of overflowing it.
        // Through the embed view, so a cell that names an unloaded document
        // loads it (D3 §2.4) and one that cannot resolve says why, as every
        // other embed does.
        return ClipRect(
          child: SingleChildScrollView(
            child: WebworkEmbedView(
              refString: cell.ref!.encode(),
              depth: _embedDepth,
              scope: scope,
            ),
          ),
        );
      case FormulaCellKind.formula:
        final value = Text(
          engine.valueOf(address).display,
          style: const TextStyle(fontStyle: FontStyle.italic),
        );
        // D7 §2.3: a cross-section reference is stored as its UUID and shown
        // by its target's headline.
        final headlines = webworkFormulaReferenceHeadlines(
          cell.formula!,
          scope.resolver,
        );
        if (headlines.isEmpty) return value;
        return Tooltip(
          key: Key('webwork-sheet-cell-refs-${address.encode()}'),
          message: 'Reads ${headlines.join('\n')}',
          child: value,
        );
      case FormulaCellKind.value:
        return Text(formulaValueOfLiteral(cell.value).display);
    }
  }
}

/// A PlutoGrid over a Webwork spreadsheet section (§5.3 body).
///
/// The grid's cell *values* hold the raw form (literal text or `=formula`);
/// display always goes through [WebworkSheetCellView], which shows computed
/// results for formulas and renders embedded sections in place. Edits flow
/// through [SheetEngine.setRaw], which recalculates dependents, and the
/// section content is rewritten on every change (no separate save step).
///
/// Where it is the section's editor — editable and with a bounded height, a
/// tab — a D7 §5.1 formula bar sits above it. A section cell (§5.2) holds no
/// raw value in the grid and takes no typing; its reference shows read-only in
/// the bar with an *Open section* affordance. Copy, paste and fill (§5.4) move
/// cell sources through core, with references shifted. A row-number column
/// leads the grid; dragging the divider under a row number writes the row's
/// D7 §6 height, and resizing a column writes `columns.width`.
///
/// Every row is drawn at its D7 §6 height — `WebworkSheet.heightOf`: its
/// `rows.height` override, else 4× [baseRowHeight] for a row holding a
/// section cell, else the base — through the grid's per-row `PlutoRow.height`
/// (the `tom_pluto_grid` fork, `pluto_grid_fork.yaml`).
class WebworkSheetGrid extends StatefulWidget {
  /// The height a grid of [rows] rows takes where nothing bounds it (D6 §1):
  /// header plus rows plus the grid's own chrome, capped so a large sheet
  /// embedded in a host is a scrolling band rather than the whole page. The
  /// rows are counted at their D7 §6 heights when [sheet] is given, at the
  /// base height otherwise.
  static double embeddedHeight(int rows, {WebworkSheet? sheet}) {
    const chrome =
        2 * (PlutoGridSettings.gridPadding + PlutoGridSettings.gridBorderWidth);
    var body = 0.0;
    for (var r = 1; r <= rows; r++) {
      body +=
          (sheet?.heightOf(r, base: baseRowHeight) ?? baseRowHeight) +
          PlutoGridSettings.rowBorderWidth;
    }
    final natural = PlutoGridSettings.rowTotalHeight + body + chrome;
    return natural < maxEmbeddedHeight ? natural : maxEmbeddedHeight;
  }

  /// The cap on [embeddedHeight].
  @visibleForTesting
  static const double maxEmbeddedHeight = 400;

  /// The base row height of D7 §6 — the height every row has unless it holds
  /// a section cell or carries an override.
  static const double baseRowHeight = PlutoGridSettings.rowHeight;

  const WebworkSheetGrid({
    this.onBlockSelected,
    super.key,
    required this.section,
    required this.scope,
    this.rowCount,
    this.onChanged,
    this.readOnly = false,
    this.onEmbedSection,
    this.onFrameCommands,
    this.onActionFocus,
    this.onContextMenu,
  });

  /// The spreadsheet section (type must be [WebworkSectionType.spreadsheet]).
  final WebworkSection section;

  /// Resolves `$ref`s for section-in-cell rendering.
  final WebworkRenderScope scope;

  /// Number of grid rows; null to size the grid from the sheet
  /// ([shownRows]).
  final int? rowCount;

  /// The columns an editable grid shows at least — A to J (D7 §5.1).
  static const int _minimumColumns = 10;

  /// The rows an editable grid shows at least (D7 §5.1).
  static const int _minimumRows = 30;

  /// The columns the grid draws for [sheet] (D7 §5.1): every declared
  /// column and every column a cell sits in; an editable grid also at least
  /// [_minimumColumns] and always one empty column past the content, so there
  /// is somewhere to type. None of the extra columns is written to the body
  /// until a cell lands in it.
  static int shownColumns(WebworkSheet sheet, {required bool editable}) {
    var used = sheet.columns.length;
    for (final address in sheet.cells.keys) {
      if (address.column + 1 > used) used = address.column + 1;
    }
    if (!editable) return used;
    return used + 1 > _minimumColumns ? used + 1 : _minimumColumns;
  }

  /// The rows the grid draws for [sheet] (D7 §5.1): through the last row a
  /// cell uses; an editable grid also at least [_minimumRows] and always one
  /// empty row below the content.
  static int shownRows(WebworkSheet sheet, {required bool editable}) {
    final used = sheet.maxRow;
    if (!editable) return used;
    return used + 1 > _minimumRows ? used + 1 : _minimumRows;
  }

  /// Called after every cell edit that actually changed the body.
  final VoidCallback? onChanged;

  /// Reports the selected cell as a D2 §4.1 block anchor, or clears it.
  ///
  /// The id is the cell's **A1 reference**, because that is what
  /// `webworkSectionPlainText` resolves against `content.cells` — a row index
  /// or a PlutoGrid row key would name nothing.
  final ValueChanged<String?>? onBlockSelected;

  /// Renders the sheet without cell editing — the D5 §5 merge panes, which
  /// show a version of a section rather than offer it for editing.
  ///
  /// Enforced on the columns rather than by wrapping the widget, so the grid
  /// keeps scrolling and selection: a merge pane the user cannot scroll is a
  /// merge pane they cannot read.
  final bool readOnly;

  /// The shell's D6 §3.2 *Embed section…* flow for this section, called with
  /// the cell's A1 address — `WebworkContentViewContext.onEmbedSection`. It
  /// owns the picker, the cycle refusal and the one undo group that writes
  /// the cell and its slot. Null where there is no shell, and then *Embed
  /// section in cell…* is not offered.
  final Future<void> Function(String? afterBlockId)? onEmbedSection;

  /// Hands the section frame this grid's commands for its overflow menu
  /// (D7 §5.3) — `WebworkContentViewContext.onFrameCommands`.
  final VoidCallback Function(WebworkFrameCommandSource source)?
  onFrameCommands;

  /// Reports the current cell to the D12 §3.3 action table, with the sheet's
  /// row and column actions performed here — `WebworkContentViewContext
  /// .onActionFocus`. A sheet always has a current cell for the commands,
  /// A1 until one is chosen, as the frame menu always has.
  final ValueChanged<WebworkBodyFocus?>? onActionFocus;

  /// A host that draws the cell's context menu (D12 §3.3) — given the cell,
  /// the position and [WebworkSheetGridState.commandsAt] — or null, and the
  /// grid draws it itself. `WebworkContentViewContext.onContextMenu`.
  final WebworkBodyContextMenu? onContextMenu;

  @override
  State<WebworkSheetGrid> createState() => WebworkSheetGridState();
}

class WebworkSheetGridState extends State<WebworkSheetGrid> {
  static const _codec = WebworkSheetCodec();

  /// The field of the leading row-number column. Not a column of the sheet:
  /// no address is ever derived from it.
  static const _rowHeaderField = '#';

  late WebworkSheet _sheet;
  late SheetEngine _engine;
  PlutoGridStateManager? _stateManager;
  int _editGeneration = 0;

  /// The engine driving this grid (exposed for tests and toolbars).
  SheetEngine get engine => _engine;

  /// The cell the formula bar shows and the commands act on. Kept here, not
  /// only in PlutoGrid, because the grid is rebuilt on every edit and the
  /// cursor has to survive that.
  final ValueNotifier<CellAddress?> active = ValueNotifier(null);

  /// The row whose divider is being dragged, and the height it has reached.
  final ValueNotifier<(int, double)?> _rowDrag = ValueNotifier(null);

  /// Withdraws this grid's commands from the frame's overflow menu.
  VoidCallback? _withdrawFrameCommands;

  /// The body [_sheet] was read from. A body the section holds that is not
  /// this one was written by something else — an undo, a merge, a script, a
  /// D7 §6 row or column operation — and the grid reloads rather than go on
  /// showing, and then writing back, a sheet the section no longer holds.
  Map<String, Object?>? _seen;

  /// Why the body could not be read — a D7 §1.1 violation such as a column
  /// key that is not its position's letters — or null. The grid then shows
  /// the reason instead of a sheet it would misplace.
  WebworkFormatException? _formatError;

  /// The registry's [WebworkSheetEngines.recalculated], while there is one.
  StreamSubscription<WebworkSheetRecalculation>? _recalculations;

  @override
  void initState() {
    super.initState();
    _load();
    _listen();
    _registerFrameCommands();
    active.addListener(_reportActionFocus);
    _reportActionFocus();
  }

  /// The cell the commands act on: the active one, or A1.
  CellAddress get _commandCell => active.value ?? const CellAddress(0, 1);

  void _reportActionFocus() {
    final report = widget.onActionFocus;
    if (report == null) return;
    if (widget.readOnly) {
      report(null);
      return;
    }
    report(_focusFor(_commandCell));
  }

  /// [cell] as the D12 §3.3 focus: its address, and the sheet's row and
  /// column actions performed here, so the grid redraws at once.
  WebworkBodyFocus _focusFor(CellAddress cell) => WebworkBodyFocus(
    kind: WebworkFocusKind.cell,
    unit: cell.encode(),
    perform: {
      for (final action in webworkActionsIn(WebworkActionGroup.sheet))
        action.id: () => restructure(webworkSheetShiftFor(action.id, cell)!),
    },
  );

  void _registerFrameCommands() {
    _withdrawFrameCommands?.call();
    _withdrawFrameCommands = widget.readOnly
        ? null
        : widget.onFrameCommands?.call(() => commandsAt(_commandCell));
  }

  /// Takes the engine from the shell's registry where there is one, so that an
  /// edit here reaches every open sheet that reads this one and theirs reach
  /// here (D7 §2.3). Without a registry the grid builds its own, resolving a
  /// cross-document reference through the scope's open set.
  void _load() {
    _seen = widget.section.content;
    final engines = widget.scope.sheetEngines;
    final shared = engines?.engineFor(widget.section);
    if (shared != null) {
      _engine = shared;
      _sheet = engines!.sheetFor(widget.section)!;
      _formatError = null;
      return;
    }
    try {
      _sheet = _codec.sheetFromSection(widget.section);
      _formatError = null;
    } on WebworkFormatException catch (e) {
      _formatError = e;
      _sheet = WebworkSheet(columns: const []);
    }
    _engine = webworkSheetEngine(
      widget.section,
      sheet: _sheet,
      resolver: widget.scope.documents,
    );
  }

  /// Repaints when another sheet's edit changed a cell of this one.
  void _listen() {
    unawaited(_recalculations?.cancel());
    _recalculations = widget.scope.sheetEngines?.recalculated.listen((event) {
      if (!mounted ||
          event.sectionId != widget.section.id ||
          !identical(event.document, widget.section.document)) {
        return;
      }
      setState(() => _editGeneration++);
    });
  }

  @override
  void didUpdateWidget(WebworkSheetGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.scope.sheetEngines, oldWidget.scope.sheetEngines)) {
      _listen();
    }
    if (widget.onFrameCommands != oldWidget.onFrameCommands ||
        widget.readOnly != oldWidget.readOnly) {
      _registerFrameCommands();
    }
    // Re-reported only when read-only changes. The callback itself is a new
    // closure on every parent build, and re-reporting on that would make the
    // report, the shell's rebuild and this update chase each other.
    if (widget.readOnly != oldWidget.readOnly) _reportActionFocus();
    if (!identical(widget.section, oldWidget.section) ||
        !identical(widget.section.content, _seen) ||
        !identical(widget.scope.sheetEngines, oldWidget.scope.sheetEngines)) {
      _load();
      _editGeneration++;
    }
  }

  /// Shows what a write through core left in the section, and reports it.
  void _afterWrite({bool changed = true}) {
    if (!mounted) return;
    setState(() {
      _load();
      _editGeneration++;
    });
    if (changed) widget.onChanged?.call();
  }

  /// Applies a D7 §6 row or column operation — through the shell when there
  /// is one, so that the other open documents and the annotation anchors
  /// follow and the whole of it is one Undo; through core alone otherwise.
  Future<void> restructure(WebworkSheetShift shift) async {
    final viaShell = widget.scope.restructureSheet;
    if (viaShell != null) {
      await viaShell(widget.section, shift);
    } else {
      webworkRestructureSheet(widget.section, shift);
    }
    _afterWrite();
  }

  // -------------------------------------------------------------------------
  // Selection

  /// The rectangle the user has selected — the current cell, stretched to the
  /// cell a shift-selection reached — or the [active] cell alone.
  CellRect? get selection {
    final manager = _stateManager;
    final current = manager == null
        ? null
        : _addressOf(manager.currentColumn?.field, manager.currentRowIdx);
    final anchor = current ?? active.value;
    if (anchor == null) return null;
    final reached = manager?.currentSelectingPosition;
    final end = reached == null || current == null
        ? null
        : _addressAt(manager!, reached);
    return CellRect(anchor, end ?? anchor);
  }

  /// The range a command opened at [address] acts on: the selection when the
  /// address lies in it, the cell alone otherwise.
  CellRect _rangeAt(CellAddress address) {
    final selected = selection;
    return selected != null && selected.contains(address)
        ? selected
        : CellRect(address, address);
  }

  CellAddress? _addressOf(String? field, int? rowIdx) {
    if (field == null || rowIdx == null || field == _rowHeaderField) {
      return null;
    }
    return CellAddress(CellAddress.columnIndexFromLetters(field), rowIdx + 1);
  }

  CellAddress? _addressAt(
    PlutoGridStateManager manager,
    PlutoGridCellPosition position,
  ) {
    final column = position.columnIdx;
    final row = position.rowIdx;
    if (column == null || row == null) return null;
    final columns = manager.refColumns;
    if (column < 0 || column >= columns.length) return null;
    return _addressOf(columns[column].field, row) ??
        // The row-number column: the row's first cell.
        CellAddress(0, row + 1);
  }

  // -------------------------------------------------------------------------
  // Commands (D7 §5.3)

  /// Every command for the cell at [address], in menu order: the clipboard
  /// group, the cell group (*Embed section in cell…*, *Open section*, *Clear
  /// cell*), D7 §6's six row and column commands, and D34 §3.4's *Show as
  /// Dart*. The cell's context menu and the section frame's overflow menu both
  /// draw this list, so they cannot offer different things.
  ///
  /// A read-only grid offers what changes nothing: *Copy*, *Open section* and
  /// *Show as Dart* (diagnostic only, D34 §1.4).
  @visibleForTesting
  List<WebworkFrameCommand> commandsAt(CellAddress address) {
    final editable = !widget.readOnly;
    final cell = _sheet.cells[address];
    final range = _rangeAt(address);
    final occupied = _sheet.cells.keys.any(range.contains);
    final formula = cell?.formula;
    final ref = cell?.ref;
    final open = widget.scope.onOpenSection;
    return [
      WebworkFrameCommand(
        id: 'clipboard.copy',
        label: 'Copy',
        run: () => copy(range),
      ),
      if (editable) ...[
        WebworkFrameCommand(
          id: 'clipboard.paste',
          label: 'Paste',
          run: () => paste(range.topLeft),
        ),
        WebworkFrameCommand(
          id: 'clipboard.fill-down',
          label: 'Fill down',
          enabled: range.height > 1,
          run: () async => fill(range, WebworkSheetFill.down),
        ),
        WebworkFrameCommand(
          id: 'clipboard.fill-right',
          label: 'Fill right',
          enabled: range.width > 1,
          run: () async => fill(range, WebworkSheetFill.right),
        ),
      ],
      if (editable && widget.onEmbedSection != null)
        WebworkFrameCommand(
          id: 'cell.embed',
          label: 'Embed section in cell…',
          enabled: cell == null,
          run: () => _embedSectionAt(address),
        ),
      if (ref != null && open != null)
        WebworkFrameCommand(
          id: 'cell.open',
          label: 'Open section',
          run: () async => _openSectionAt(address),
        ),
      if (editable)
        WebworkFrameCommand(
          id: 'cell.clear',
          label: range.width * range.height > 1 ? 'Clear cells' : 'Clear cell',
          enabled: occupied,
          run: () async => clear(range),
        ),
      // D7 §6's row and column commands: the shared `webwork.sheet.*` actions
      // of the D12 §3.3 table, performed here so the grid redraws at once.
      if (editable)
        for (final action in webworkActionsIn(WebworkActionGroup.sheet))
          WebworkFrameCommand(
            id: action.id,
            label: webworkSheetActionLabel(action, address),
            run: () => restructure(webworkSheetShiftFor(action.id, address)!),
          ),
      if (formula != null)
        WebworkFrameCommand(
          id: 'formula.show-as-dart',
          label: 'Show as Dart',
          run: () => showWebworkFormulaAsDart(
            context,
            address: address,
            source: formula,
          ),
        ),
    ];
  }

  /// Opens the cell's context menu at [position] in global coordinates — what
  /// a right-click on a cell does: [commandsAt], grouped. When a host draws
  /// context menus it is asked first, for this cell, with these commands;
  /// the grid draws them itself when it has no host or the host drew nothing.
  Future<void> _showCommands(CellAddress address, Offset position) async {
    final commands = commandsAt(address);
    final host = widget.onContextMenu;
    if (host != null) {
      // The right-clicked cell becomes the current one, as a tap would make
      // it: the menu's entries act where the pointer is.
      if (active.value != address) {
        active.value = address;
        final manager = _stateManager;
        if (manager != null) _restoreActive(manager);
      }
      final drawn = await host(_focusFor(address), position, commands);
      if (drawn || !mounted) return;
    }
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final items = <PopupMenuEntry<WebworkFrameCommand>>[];
    String? group;
    for (final command in commands) {
      if (group != null && command.group != group) {
        items.add(const PopupMenuDivider());
      }
      group = command.group;
      items.add(
        PopupMenuItem(
          key: command.id == 'formula.show-as-dart'
              ? const Key('webwork-sheet-show-as-dart')
              : Key('webwork-sheet-command-${command.id}'),
          value: command,
          enabled: command.enabled,
          // A right-click is a pointer's gesture, so the menu is a desktop
          // one: dense enough that every group fits on a laptop screen. The
          // frame's overflow menu, which is the touch path, keeps full height.
          height: 36,
          child: Text(command.label),
        ),
      );
    }
    final chosen = await showMenu<WebworkFrameCommand>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: items,
    );
    if (chosen == null || !mounted) return;
    await chosen.run();
  }

  /// Copies [range] (D7 §5.4): the sources to the grid clipboard, the
  /// computed values as plain text to the system's.
  Future<void> copy(CellRect range) => WebworkSheetClipboard.put(
    webworkCopySheetCells(
      widget.section,
      range,
      engine: _engine,
      resolver: widget.scope.documents,
    ),
    _clipboard,
  );

  /// The host's plain-text clipboard; the system's where there is no host.
  WebworkTextClipboard get _clipboard =>
      widget.scope.host?.clipboard ?? const WebworkSystemTextClipboard();

  /// Pastes the clipboard with its top-left at [at], as one undo entry.
  /// Returns whether the body changed. A refused paste — a section that
  /// would embed itself — says why and writes nothing.
  Future<bool> paste(CellAddress at) async {
    if (widget.readOnly) return false;
    final clip = await WebworkSheetClipboard.take(at, _clipboard);
    if (clip == null || !mounted) return false;
    final before = widget.section.content;
    try {
      webworkPasteSheetCells(
        host: widget.section,
        clip: clip,
        at: at,
        resolver: widget.scope.documents,
      );
    } on WebworkReferenceRefused catch (refused) {
      // The answer is known now; the dialog only reports it, so the paste
      // does not wait for it to be dismissed.
      if (mounted) unawaited(_refuse('Not pasted', refused.reason));
      return false;
    }
    final changed = !identical(before, widget.section.content);
    _afterWrite(changed: changed);
    return changed;
  }

  /// Fills [range] down or right from its first row or column (D7 §2.2), as
  /// one undo entry. Returns whether anything changed.
  bool fill(CellRect range, WebworkSheetFill direction) {
    if (widget.readOnly) return false;
    final changed = webworkFillSheetCells(
      host: widget.section,
      range: range,
      direction: direction,
      resolver: widget.scope.documents,
    );
    if (changed) _afterWrite();
    return changed;
  }

  /// D7 §5.2 *Clear cell*: empties [range]. A section cell loses its `$ref`
  /// and the section itself stays where it is.
  bool clear(CellRect range) {
    if (widget.readOnly) return false;
    final changed = webworkClearSheetCells(widget.section, range);
    if (changed) _afterWrite();
    return changed;
  }

  /// D7 §5.3 *Embed section in cell…*, through the shell's picker and its
  /// cycle refusal.
  Future<void> _embedSectionAt(CellAddress address) async {
    final embed = widget.onEmbedSection;
    if (embed == null || widget.readOnly) return;
    final section = widget.section;
    final before = section.content;
    await embed(address.encode());
    if (!mounted) return;
    _afterWrite(changed: !identical(before, section.content));
  }

  /// Opens the section a section cell at [address] embeds as a tab (§5.2).
  void _openSectionAt(CellAddress address) {
    final ref = _sheet.cells[address]?.ref;
    final open = widget.scope.onOpenSection;
    if (ref == null || open == null) return;
    final target = widget.scope.resolver(ref);
    if (target != null) open(target);
  }

  Future<void> _refuse(String title, String reason) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('webwork-sheet-refused'),
      title: Text(title),
      content: Text('Nothing was changed: $reason'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  // -------------------------------------------------------------------------
  // Editing

  /// Applies a raw edit (as a user typing into the cell or the formula bar
  /// would) and refreshes the grid and the section content. Returns whether
  /// it was applied.
  ///
  /// A section cell is never edited as text (D7 §5.2): an edit aimed at one is
  /// refused here whatever sent it. An empty entry over a cell clears it.
  @visibleForTesting
  bool applyRawEdit(CellAddress address, String raw) {
    if (widget.readOnly) return false;
    final cell = _sheet.cells[address];
    if (cell?.kind == FormulaCellKind.embedded) return false;
    if (raw.isEmpty) {
      return cell != null && clear(CellRect(address, address));
    }
    _engine.setRaw(address, raw);
    _persist('Edit cell ${address.encode()}');
    setState(() => _editGeneration++);
    return true;
  }

  /// The one write in this view. Neither captures an inverse nor stamps
  /// `modified` — the §2.3 mutation the codec performs owns both, and its
  /// inverse reaches the document's recorder without passing through here.
  void _persist(String label) {
    final undo = _codec.storeSheetInSection(
      widget.section,
      _sheet,
      label: label,
    );
    // Null means the recalculated sheet serialized to the body that was already
    // stored: retyping a cell's existing value is a keystroke, not an edit.
    _seen = widget.section.content;
    if (undo == null) return;
    widget.onChanged?.call();
  }

  /// The raw form of [address] — what the formula bar and the in-cell editor
  /// show. A section cell's is its reference string.
  String _rawOf(CellAddress address) {
    final cell = _sheet.cells[address];
    if (cell == null) return '';
    return switch (cell.kind) {
      FormulaCellKind.formula => cell.formula!,
      FormulaCellKind.embedded => cell.ref!.encode(),
      FormulaCellKind.value => formulaValueOfLiteral(cell.value).display,
    };
  }

  /// What the grid's own cell holds as its editable value: the raw form, and
  /// **nothing** for a section cell, which has no text to edit (§5.2).
  String _plutoValueOf(CellAddress address) =>
      _sheet.cells[address]?.kind == FormulaCellKind.embedded
      ? ''
      : _rawOf(address);

  bool _isSectionCell(PlutoRow row, PlutoCell cell) {
    // The row's number is its header cell's value — PlutoGrid's own indexes
    // move with sorting and paging, the number does not.
    final number = int.tryParse('${row.cells[_rowHeaderField]?.value}');
    if (number == null) return false;
    final address = _addressOf(cell.column.field, number - 1);
    return address != null &&
        _sheet.cells[address]?.kind == FormulaCellKind.embedded;
  }

  // -------------------------------------------------------------------------
  // Heights and widths (D7 §6)

  /// The height row [row] (1-based) is drawn at: `WebworkSheet.heightOf`.
  double heightOf(int row) =>
      _sheet.heightOf(row, base: WebworkSheetGrid.baseRowHeight);

  /// What the grid's row carries as its own height: null where the row is
  /// the base height, so a sheet without overrides or section rows keeps
  /// the grid's fixed-extent list.
  double? _rowHeightOverride(int row) {
    final height = heightOf(row);
    return height == WebworkSheetGrid.baseRowHeight ? null : height;
  }

  /// Draws row [row] at [height] while a divider drag lasts — the grid's own
  /// row, not the document: the end of the drag writes, and the grid is
  /// rebuilt from the sheet then. Null puts the row back at its stored
  /// height (a cancelled drag).
  void _previewRowHeight(int row, double? height) {
    final manager = _stateManager;
    if (manager == null) return;
    for (final plutoRow in manager.refRows) {
      // The row's number is its header cell's value (see `_isSectionCell`).
      if ('${plutoRow.cells[_rowHeaderField]?.value}' != '$row') continue;
      manager.setRowHeight(plutoRow, height ?? _rowHeightOverride(row));
      return;
    }
  }

  /// Writes [height] as row [row]'s height — the end of a divider drag. One
  /// undo entry.
  bool _setRowHeight(int row, double height) {
    if (widget.readOnly) return false;
    final changed = webworkSetSheetRowHeight(widget.section, row, height);
    if (changed) _afterWrite();
    return changed;
  }

  /// Writes every column PlutoGrid has been resized to since the body was
  /// read into `columns.width` — called when the pointer that resized it
  /// lifts, so one drag is one undo entry.
  bool _commitColumnWidths() {
    final manager = _stateManager;
    if (manager == null || widget.readOnly) return false;
    final resized = <(int, double)>[];
    for (final column in manager.refColumns) {
      if (column.field == _rowHeaderField) continue;
      final index = CellAddress.columnIndexFromLetters(column.field);
      final stored = _widthOf(column.field);
      if ((column.width - stored).abs() >= 0.5) {
        resized.add((index, column.width.roundToDouble()));
      }
    }
    if (resized.isEmpty) return false;
    final document = widget.section.document;
    void write() {
      for (final (index, width) in resized) {
        webworkSetSheetColumnWidth(widget.section, index, width);
      }
    }

    if (document == null || resized.length == 1) {
      write();
    } else {
      document.runGroup('Resize columns', write);
    }
    _afterWrite();
    return true;
  }

  /// The width column [key] is drawn at: its declared width, or the grid's
  /// default for a column without one or not declared yet.
  double _widthOf(String key) {
    final index = CellAddress.columnIndexFromLetters(key);
    final declared =
        index < _sheet.columns.length ? _sheet.columns[index].width : null;
    return declared ?? PlutoGridSettings.columnWidth;
  }

  // -------------------------------------------------------------------------
  // Build

  @override
  Widget build(BuildContext context) {
    final formatError = _formatError;
    if (formatError != null) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          'This spreadsheet cannot be shown: ${formatError.message}',
          key: const Key('webwork-sheet-format-error'),
        ),
      );
    }
    final editable = !widget.readOnly;
    final rows =
        widget.rowCount ?? WebworkSheetGrid.shownRows(_sheet, editable: editable);
    final keys = [
      for (var c = 0;
          c < WebworkSheetGrid.shownColumns(_sheet, editable: editable);
          c++)
        CellAddress.lettersFromColumnIndex(c),
    ];
    // The §5.3 column `key` *is* the address letter(s) ("A", "B", "AA"), and
    // D7 §1.1 has the codec refuse a key that is not its position's letters,
    // so deriving the address from the key and from the position agree.
    final columns = <PlutoColumn>[
      // The row numbers, and the row dividers D7 §6 drags. First and frozen,
      // so PlutoGrid's column positions are the list's.
      PlutoColumn(
        title: '',
        field: _rowHeaderField,
        width: 48,
        minWidth: 32,
        type: PlutoColumnType.text(),
        readOnly: true,
        enableEditingMode: false,
        enableSorting: false,
        enableColumnDrag: false,
        enableContextMenu: false,
        enableDropToResize: false,
        frozen: PlutoColumnFrozen.start,
        cellPadding: EdgeInsets.zero,
        renderer: (rendererContext) => _RowHeader(
          row: rendererContext.rowIdx + 1,
          height: () => heightOf(rendererContext.rowIdx + 1),
          drag: _rowDrag,
          onPreview: _previewRowHeight,
          onResized: editable ? _setRowHeight : null,
        ),
      ),
      for (final key in keys)
        PlutoColumn(
          title: key,
          field: key,
          width: _widthOf(key),
          type: PlutoColumnType.text(),
          enableEditingMode: editable,
          // §5.2: a section cell takes no typing — PlutoGrid will not enter
          // its editor, so a keystroke on it does nothing.
          checkReadOnly: _isSectionCell,
          renderer: (rendererContext) {
            final address = CellAddress(
              CellAddress.columnIndexFromLetters(key),
              rendererContext.rowIdx + 1,
            );
            return WebworkSheetCellView(
              address: address,
              cell: _sheet.cells[address],
              engine: _engine,
              scope: widget.scope,
            );
          },
        ),
    ];
    // Each row at its D7 §6 height; the grid lays the list out by them.
    final plutoRows = <PlutoRow>[
      for (var r = 1; r <= rows; r++)
        PlutoRow(
          height: _rowHeightOverride(r),
          cells: {
            _rowHeaderField: PlutoCell(value: '$r'),
            for (final key in keys)
              key: PlutoCell(
                value: _plutoValueOf(
                  CellAddress(CellAddress.columnIndexFromLetters(key), r),
                ),
              ),
          },
        ),
    ];
    // Rebuild the grid from scratch on every edit: cell renderers read the
    // engine, so a fresh build shows recalculated values.
    final grid = PlutoGrid(
      key: ValueKey(_editGeneration),
      columns: columns,
      rows: plutoRows,
      configuration: PlutoGridConfiguration(
        // Surfaces and text from the theme (wonetesta2): PlutoGrid's own
        // style is light whatever the app's theme, and the renderers inherit
        // the theme's text colour — light on white in the dark theme.
        style: webworkSheetGridStyle(Theme.of(context)),
        shortcut: PlutoGridShortcut(actions: _shortcuts()),
        // A read-only grid — embedded in a host's frame, or a D5 §5 merge
        // pane — is narrower than its columns more often than not, and
        // nobody hovers a view to find out it scrolls: its scrollbars are
        // always drawn, so a clipped column is discoverable (wonetestb3).
        scrollbar: PlutoGridScrollbarConfig(isAlwaysShown: widget.readOnly),
      ),
      onLoaded: (event) {
        _detachSelection();
        final manager = event.stateManager;
        _stateManager = manager;
        _restoreActive(manager);
        manager.addListener(_onManagerChanged);
      },
      // D7 §5.3: the commands are the cell's context menu. A read-only grid (a
      // D5 §5 merge pane) offers only those that change nothing.
      onRowSecondaryTap: (event) {
        final address = _addressOf(event.cell.column.field, event.rowIdx);
        if (address == null) return;
        unawaited(_showCommands(address, event.offset));
      },
      onChanged: (event) {
        final address = _addressOf(event.column.field, event.rowIdx);
        if (address == null) return;
        applyRawEdit(address, event.value?.toString() ?? '');
      },
    );
    // A column resize is a drag on the header; it is written when the pointer
    // lifts, so the whole drag is one edit.
    final resizable = editable
        ? Listener(onPointerUp: (_) => _commitColumnWidths(), child: grid)
        : grid;
    // A PlutoGrid lays itself out to fill its constraints, so it needs a
    // bounded height. It has one in a tab and none where the §3.7 frame draws
    // it — an embedded sheet, or a sheet in a section cell — because the
    // frame lays a body out inside a `Column`, which hands a non-flex child
    // an unbounded height, and nothing above the frame can correct that. So
    // the decision is made here, where the row count is known: fill where
    // there is a bottom, and otherwise take exactly the rows' own height, up
    // to a cap above which the grid scrolls on its own. The formula bar is the
    // editor's (§5.1), so it is drawn where the grid is one — editable, in a
    // place with a bottom — and never in an embed.
    // A cell *editor* is a text field, and a host offers text actions for it
    // (D12 §3.1); focus on the grid itself stays structural, which
    // `tomFocusedEditingSurface` decides.
    return TomEditingSurface(
      kind: TomEditingSurfaceKind.sheetCell,
      perform: widget.readOnly ? null : tomPerformFocusedTextCommand,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.hasBoundedHeight) {
            return SizedBox(
              height: WebworkSheetGrid.embeddedHeight(rows, sheet: _sheet),
              child: resizable,
            );
          }
          if (!editable) return resizable;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder(
                valueListenable: active,
                builder: (context, address, _) => _formulaBar(address),
              ),
              Expanded(child: resizable),
            ],
          );
        },
      ),
    );
  }

  Widget _formulaBar(CellAddress? address) {
    final cell = address == null ? null : _sheet.cells[address];
    final isSection = cell?.kind == FormulaCellKind.embedded;
    final pick = widget.scope.pickSheetReference;
    return WebworkFormulaBar(
      address: address,
      raw: address == null ? '' : _rawOf(address),
      isSection: isSection,
      editable: !widget.readOnly,
      onCommit: (text) {
        if (address != null) applyRawEdit(address, text);
      },
      headlinesOf: (formula) =>
          webworkFormulaReferenceHeadlines(formula, widget.scope.resolver),
      onOpenSection: isSection && widget.scope.onOpenSection != null
          ? () => _openSectionAt(address!)
          : null,
      onPickReference: pick == null
          ? null
          : () => pick(context, widget.section),
    );
  }

  /// D7 §5.4's keys: copy, paste, fill down and fill right, on Control and on
  /// Command — in place of PlutoGrid's own copy and paste, which move the
  /// grid's display strings rather than cell sources and write one undo entry
  /// per pasted cell.
  Map<ShortcutActivator, PlutoGridShortcutAction> _shortcuts() {
    final mine = <LogicalKeyboardKey, void Function()>{
      LogicalKeyboardKey.keyC: () {
        final range = selection;
        if (range != null) unawaited(copy(range));
      },
      if (!widget.readOnly) ...{
        LogicalKeyboardKey.keyV: () {
          final range = selection;
          if (range != null) unawaited(paste(range.topLeft));
        },
        LogicalKeyboardKey.keyD: () {
          final range = selection;
          if (range != null) fill(range, WebworkSheetFill.down);
        },
        LogicalKeyboardKey.keyR: () {
          final range = selection;
          if (range != null) fill(range, WebworkSheetFill.right);
        },
      },
    };
    return {
      ...PlutoGridShortcut.defaultActions,
      for (final MapEntry(:key, :value) in mine.entries) ...{
        LogicalKeySet(LogicalKeyboardKey.control, key): _GridAction(value),
        LogicalKeySet(LogicalKeyboardKey.meta, key): _GridAction(value),
      },
    };
  }

  /// The state manager once loaded (test hook).
  PlutoGridStateManager? get stateManager => _stateManager;

  /// Puts PlutoGrid's cursor back on [active] after a rebuild.
  void _restoreActive(PlutoGridStateManager manager) {
    final address = active.value;
    if (address == null) return;
    final rowIdx = address.row - 1;
    final field = CellAddress.lettersFromColumnIndex(address.column);
    if (rowIdx >= manager.refRows.length) return;
    final cell = manager.refRows[rowIdx].cells[field];
    if (cell == null) return;
    manager.setCurrentCell(cell, rowIdx, notify: false);
  }

  /// The id last reported, so the state manager's ordinary chatter — it
  /// notifies for scrolling, focus and every recalculated cell — does not
  /// re-report a selection that has not moved.
  String? _reported;

  void _onManagerChanged() {
    final manager = _stateManager;
    final address = _addressOf(
      manager?.currentColumn?.field,
      manager?.currentRowIdx,
    );
    // §5.2: a keystroke, Enter or F2 on a section cell would open PlutoGrid's
    // text editor over the section — read-only, by `checkReadOnly`, but an
    // empty box where the section was. The editor is never opened there.
    if (manager != null &&
        manager.isEditing &&
        address != null &&
        _sheet.cells[address]?.kind == FormulaCellKind.embedded) {
      manager.setEditing(false);
      return;
    }
    if (address != null && address != active.value) _setActive(address);
    _reportSelection(address);
  }

  /// Moves [active], after the frame when PlutoGrid notified mid-build.
  void _setActive(CellAddress address) {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) active.value = address;
      });
      return;
    }
    active.value = address;
  }

  void _reportSelection(CellAddress? address) {
    String? id;
    if (address != null) {
      // An empty cell has no entry in `content.cells`, so its reference
      // resolves to nothing and must not be reported — selecting blank space
      // is not selecting a block.
      final ref = address.encode();
      if (webworkSectionHasBlock(widget.section, ref)) id = ref;
    }
    if (id == _reported) return;
    _reported = id;
    widget.onBlockSelected?.call(id);
  }

  void _detachSelection() {
    _stateManager?.removeListener(_onManagerChanged);
    _stateManager = null;
  }

  @override
  void dispose() {
    // The grid is rebuilt wholesale on every edit (see `_editGeneration`), so
    // this runs only when the view itself goes away — clearing an anchor that
    // would otherwise outlive the section showing it.
    widget.onBlockSelected?.call(null);
    widget.onActionFocus?.call(null);
    active.removeListener(_reportActionFocus);
    _withdrawFrameCommands?.call();
    _detachSelection();
    unawaited(_recalculations?.cancel());
    active.dispose();
    _rowDrag.dispose();
    super.dispose();
  }
}

/// One of the grid's own key actions.
class _GridAction extends PlutoGridShortcutAction {
  final void Function() run;

  const _GridAction(this.run);

  @override
  void execute({
    required PlutoKeyManagerEvent keyEvent,
    required PlutoGridStateManager stateManager,
  }) {
    // While a cell is being edited the keys are the text field's.
    if (stateManager.isEditing) return;
    run();
  }
}

/// A row number, with the divider under it that D7 §6 drags.
///
/// The height a drag reaches is shown while it lasts — as the number, and as
/// the row itself, which [onPreview] redraws at it — and written when it
/// ends; the row's stored height is the number's tooltip.
class _RowHeader extends StatelessWidget {
  final int row;
  final double Function() height;
  final ValueNotifier<(int, double)?> drag;
  final void Function(int row, double? height) onPreview;
  final bool Function(int row, double height)? onResized;

  const _RowHeader({
    required this.row,
    required this.height,
    required this.drag,
    required this.onPreview,
    required this.onResized,
  });

  static const double _minHeight = 16;

  @override
  Widget build(BuildContext context) {
    final resize = onResized;
    return Stack(
      fit: StackFit.expand,
      children: [
        Tooltip(
          message: 'Row $row · ${height().round()} px',
          child: Center(
            child: ValueListenableBuilder(
              valueListenable: drag,
              builder: (context, dragging, _) => Text(
                dragging != null && dragging.$1 == row
                    ? '${dragging.$2.round()}'
                    : '$row',
                key: Key('webwork-sheet-row-header-$row'),
              ),
            ),
          ),
        ),
        if (resize != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 6,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeRow,
              child: GestureDetector(
                key: Key('webwork-sheet-row-divider-$row'),
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: (_) => drag.value = (row, height()),
                onVerticalDragUpdate: (details) {
                  final current = drag.value;
                  if (current == null) return;
                  final next = current.$2 + details.delta.dy;
                  final reached = next < _minHeight ? _minHeight : next;
                  drag.value = (row, reached);
                  onPreview(row, reached);
                },
                onVerticalDragEnd: (_) {
                  final reached = drag.value;
                  drag.value = null;
                  if (reached == null) return;
                  // A write that changed nothing rebuilds nothing, so the
                  // previewed row is put back at its stored height here.
                  if (!resize(row, reached.$2.roundToDouble())) {
                    onPreview(row, null);
                  }
                },
                onVerticalDragCancel: () {
                  drag.value = null;
                  onPreview(row, null);
                },
              ),
            ),
          ),
      ],
    );
  }
}

/// D34 §3.4 — the lowered Dart expression of the formula [source], in a
/// copyable, read-only panel.
///
/// Diagnostic only: there is no "edit as Dart", the formula bar keeps showing
/// the source, and nothing here is stored (§3.3). Its use is teaching — it is
/// how a user discovers the `formula` namespace a script can call, by looking
/// at a formula they already understand.
Future<void> showWebworkFormulaAsDart(
  BuildContext context, {
  required CellAddress address,
  required String source,
}) {
  final lowered = formulaLowering.lower(source);
  return showDialog<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return AlertDialog(
        key: const Key('webwork-sheet-dart-panel'),
        title: Text('${address.encode()} as Dart'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(source, style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              if (lowered == null)
                const Text(
                  'This formula does not parse, so it has no Dart form. It '
                  'shows #ERROR! in the cell.',
                  key: Key('webwork-sheet-dart-unparseable'),
                )
              else
                SelectableText(
                  lowered,
                  key: const Key('webwork-sheet-dart-expression'),
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              const SizedBox(height: 8),
              Text(
                'What the formula computes, written with the formula library '
                'a script can call. Read-only: the cell keeps its formula.',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          if (lowered != null)
            TextButton(
              key: const Key('webwork-sheet-dart-copy'),
              onPressed: () => (WebworkSectionEditorHost.maybeOf(context)
                          ?.clipboard ??
                      const WebworkSystemTextClipboard())
                  .setText(lowered),
              child: const Text('Copy'),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );
}
