import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pluto_grid/pluto_grid.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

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
    this.embedDepth = 3,
  });

  final CellAddress address;
  final WebworkSheetCell? cell;
  final SheetEngine engine;
  final WebworkRenderScope scope;

  /// Rendered headline level for a section embedded in this cell (§3.7 —
  /// cells are a compact host context, so embeds start at a small level).
  final int embedDepth;

  @override
  Widget build(BuildContext context) {
    final cell = this.cell;
    if (cell == null) return const SizedBox.shrink();
    switch (cell.kind) {
      case WebworkSheetCellKind.section:
        // A section lays out at its natural height; the grid row is a
        // fixed-height host, so the embed scrolls (and clips) within the
        // cell instead of overflowing it. Through the embed view, so a cell
        // that names an unloaded document loads it (D3 §2.4) and one that
        // cannot resolve says why, as every other embed does.
        return ClipRect(
          child: SingleChildScrollView(
            child: WebworkEmbedView(
              refString: cell.ref!.encode(),
              depth: embedDepth,
              scope: scope,
            ),
          ),
        );
      case WebworkSheetCellKind.formula:
        return Text(
          engine.valueOf(address).display,
          style: const TextStyle(fontStyle: FontStyle.italic),
        );
      case WebworkSheetCellKind.value:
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
class WebworkSheetGrid extends StatefulWidget {
  /// The height a grid of [rows] rows takes where nothing bounds it (D6 §1):
  /// header plus rows plus the grid's own chrome, capped so a large sheet
  /// embedded in a host is a scrolling band rather than the whole page.
  static double embeddedHeight(int rows) {
    const chrome =
        2 * (PlutoGridSettings.gridPadding + PlutoGridSettings.gridBorderWidth);
    final natural = PlutoGridSettings.rowTotalHeight * (rows + 1) + chrome;
    return natural < maxEmbeddedHeight ? natural : maxEmbeddedHeight;
  }

  /// The cap on [embeddedHeight].
  static const double maxEmbeddedHeight = 400;

  const WebworkSheetGrid({
    this.onBlockSelected,
    super.key,
    required this.section,
    required this.scope,
    this.rowCount,
    this.onChanged,
    this.readOnly = false,
  });

  /// The spreadsheet section (type must be [WebworkSectionType.spreadsheet]).
  final WebworkSection section;

  /// Resolves `$ref`s for section-in-cell rendering.
  final WebworkRenderScope scope;

  /// Number of grid rows; defaults to the sheet's highest populated row.
  final int? rowCount;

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

  @override
  State<WebworkSheetGrid> createState() => WebworkSheetGridState();
}

class WebworkSheetGridState extends State<WebworkSheetGrid> {
  static const _codec = WebworkSheetCodec();

  late WebworkSheet _sheet;
  late SheetEngine _engine;
  PlutoGridStateManager? _stateManager;
  int _editGeneration = 0;

  /// The engine driving this grid (exposed for tests and toolbars).
  SheetEngine get engine => _engine;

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
  }

  /// Takes the engine from the shell's registry where there is one, so that an
  /// edit here reaches every open sheet that reads this one and theirs reach
  /// here (D7 §2.3). Without a registry the grid builds its own, resolving a
  /// cross-document reference through the scope's open set.
  void _load() {
    _seen = widget.section.content;
    final shared = widget.scope.sheetEngines?.engineFor(widget.section);
    if (shared != null) {
      _engine = shared;
      _sheet = shared.sheet;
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
    final document = widget.section.document;
    final documents = widget.scope.documents;
    _engine = SheetEngine(
      _sheet,
      resolveSection: document == null
          ? null
          : (ref) => document.resolveRef(ref, resolver: documents),
      selfId: widget.section.id,
      resolver: documents,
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
    if (!identical(widget.section, oldWidget.section) ||
        !identical(widget.section.content, _seen) ||
        !identical(widget.scope.sheetEngines, oldWidget.scope.sheetEngines)) {
      _load();
      _editGeneration++;
    }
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
    if (!mounted) return;
    setState(() {
      _load();
      _editGeneration++;
    });
    widget.onChanged?.call();
  }

  /// Opens the cell's context menu at [position] in global coordinates — what
  /// a right-click on a cell does: D7 §5.3's row and column commands, unless
  /// the grid is read-only, and D34 §3.4's *Show as Dart* for a formula cell.
  ///
  /// *Show as Dart* is offered on a read-only grid too: it is diagnostic only,
  /// introduces no editing path, and lowering is performed whichever backend
  /// evaluates (D34 §1.4).
  Future<void> showCommands(CellAddress address, Offset position) async {
    final shifts = widget.readOnly
        ? const <(String, WebworkSheetShift)>[]
        : webworkSheetCommandsAt(address);
    final formula = _sheet.cells[address]?.formula;
    if (shifts.isEmpty && formula == null) return;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final chosen = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        for (final (label, shift) in shifts)
          PopupMenuItem(value: shift, child: Text(label)),
        if (shifts.isNotEmpty && formula != null) const PopupMenuDivider(),
        if (formula != null)
          const PopupMenuItem(
            key: Key('webwork-sheet-show-as-dart'),
            value: _showAsDart,
            child: Text('Show as Dart'),
          ),
      ],
    );
    if (chosen == null || !mounted) return;
    if (chosen is WebworkSheetShift) {
      await restructure(chosen);
    } else if (chosen == _showAsDart && formula != null) {
      await showWebworkFormulaAsDart(context, address: address, source: formula);
    }
  }

  /// Applies a raw edit (as a user typing into the cell would) and refreshes
  /// the grid + section content.
  void applyRawEdit(CellAddress address, String raw) {
    _engine.setRaw(address, raw);
    _persist('Edit cell ${address.encode()}');
    setState(() => _editGeneration++);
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

  String _rawOf(CellAddress address) {
    final cell = _sheet.cells[address];
    if (cell == null) return '';
    return switch (cell.kind) {
      WebworkSheetCellKind.formula => cell.formula!,
      WebworkSheetCellKind.section => cell.ref!.encode(),
      WebworkSheetCellKind.value => formulaValueOfLiteral(cell.value).display,
    };
  }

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
    final rows = widget.rowCount ?? _sheet.maxRow;
    // The §5.3 column `key` *is* the address letter(s) ("A", "B", "AA"), and
    // D7 §1.1 has the codec refuse a key that is not its position's letters,
    // so deriving the address from the key and from the position agree.
    final columns = <PlutoColumn>[
      for (final column in _sheet.columns)
        PlutoColumn(
          title: column.key,
          field: column.key,
          width: column.width ?? PlutoGridSettings.columnWidth,
          type: PlutoColumnType.text(),
          enableEditingMode: !widget.readOnly,
          renderer: (rendererContext) {
            final address = CellAddress(
              CellAddress.columnIndexFromLetters(column.key),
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
    final plutoRows = <PlutoRow>[
      for (var r = 1; r <= rows; r++)
        PlutoRow(
          cells: {
            for (final column in _sheet.columns)
              column.key: PlutoCell(
                value: _rawOf(
                  CellAddress(
                    CellAddress.columnIndexFromLetters(column.key),
                    r,
                  ),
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
      onLoaded: (event) {
        _detachSelection();
        _stateManager = event.stateManager..addListener(_reportSelection);
      },
      // D7 §5.3: the row and column commands are the cell's context menu. A
      // read-only grid (a D5 §5 merge pane) offers none of them, and keeps
      // only D34 §3.4's diagnostic *Show as Dart*.
      onRowSecondaryTap: (event) => showCommands(
            CellAddress(
              CellAddress.columnIndexFromLetters(event.cell.column.field),
              event.rowIdx + 1,
            ),
            event.offset,
          ),
      onChanged: (event) {
        applyRawEdit(
          CellAddress(
            CellAddress.columnIndexFromLetters(event.column.field),
            event.rowIdx + 1,
          ),
          event.value?.toString() ?? '',
        );
      },
    );
    // A PlutoGrid lays itself out to fill its constraints, so it needs a
    // bounded height. It has one in a tab and none where the §3.7 frame draws
    // it — an embedded sheet, or a sheet in a section cell — because the
    // frame lays a body out inside a `Column`, which hands a non-flex child
    // an unbounded height, and nothing above the frame can correct that. So
    // the decision is made here, where the row count is known: fill where
    // there is a bottom, and otherwise take exactly the rows' own height, up
    // to a cap above which the grid scrolls on its own.
    // A cell *editor* is a text field, and a host offers text actions for it
    // (D12 §3.1); focus on the grid itself stays structural, which
    // `webworkFocusedEditingSurface` decides.
    return WebworkEditingSurface(
      kind: WebworkEditingSurfaceKind.sheetCell,
      perform: widget.readOnly ? null : webworkPerformFocusedTextCommand,
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.hasBoundedHeight
            ? grid
            : SizedBox(
                height: WebworkSheetGrid.embeddedHeight(rows),
                child: grid,
              ),
      ),
    );
  }

  /// The grid's state manager once loaded (test hook).
  PlutoGridStateManager? get stateManager => _stateManager;

  /// The id last reported, so the state manager's ordinary chatter — it
  /// notifies for scrolling, focus and every recalculated cell — does not
  /// re-report a selection that has not moved.
  String? _reported;

  void _reportSelection() {
    final manager = _stateManager;
    final column = manager?.currentColumn;
    final row = manager?.currentRowIdx;
    String? id;
    if (column != null && row != null) {
      final address = CellAddress(
        CellAddress.columnIndexFromLetters(column.field),
        row + 1,
      );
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
    _stateManager?.removeListener(_reportSelection);
    _stateManager = null;
  }

  @override
  void dispose() {
    // The grid is rebuilt wholesale on every edit (see `_editGeneration`), so
    // this runs only when the view itself goes away — clearing an anchor that
    // would otherwise outlive the section showing it.
    widget.onBlockSelected?.call(null);
    _detachSelection();
    unawaited(_recalculations?.cancel());
    super.dispose();
  }
}

/// The menu value for D34 §3.4's *Show as Dart*.
const Object _showAsDart = #showAsDart;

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
  final lowered = webworkFormulaLowering.lower(source);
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
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: lowered)),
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

/// D7 §5.3's row and column commands for the cell at [address], each with
/// the D7 §6 operation it performs. Above and left insert at the cell's own
/// index, which pushes the cell itself along.
List<(String, WebworkSheetShift)> webworkSheetCommandsAt(CellAddress address) {
  final row = address.row - 1;
  final column = address.column;
  return [
    ('Insert row above', WebworkSheetShift.insertRows(row)),
    ('Insert row below', WebworkSheetShift.insertRows(row + 1)),
    ('Delete row ${address.row}', WebworkSheetShift.deleteRows(row)),
    ('Insert column left', WebworkSheetShift.insertColumns(column)),
    ('Insert column right', WebworkSheetShift.insertColumns(column + 1)),
    (
      'Delete column ${CellAddress.lettersFromColumnIndex(column)}',
      WebworkSheetShift.deleteColumns(column),
    ),
  ];
}
