import 'package:flutter/material.dart';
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
    required this.resolver,
    this.embedDepth = 3,
  });

  final CellAddress address;
  final WebworkSheetCell? cell;
  final SheetEngine engine;
  final WebworkSectionResolver resolver;

  /// Rendered headline level for a section embedded in this cell (§3.7 —
  /// cells are a compact host context, so embeds start at a small level).
  final int embedDepth;

  @override
  Widget build(BuildContext context) {
    final cell = this.cell;
    if (cell == null) return const SizedBox.shrink();
    switch (cell.kind) {
      case SheetCellKind.section:
        final section = resolver(cell.ref!);
        if (section == null) {
          return Text('[unresolved reference: ${cell.ref!.encode()}]');
        }
        // A section lays out at its natural height; the grid row is a
        // fixed-height host, so the embed scrolls (and clips) within the
        // cell instead of overflowing it.
        return ClipRect(
          child: SingleChildScrollView(
            child: WebworkSectionView(
              section: section,
              depth: embedDepth,
              resolver: resolver,
            ),
          ),
        );
      case SheetCellKind.formula:
        return Text(
          FormulaEvaluator.displayValue(engine.valueOf(address)),
          style: const TextStyle(fontStyle: FontStyle.italic),
        );
      case SheetCellKind.value:
        return Text(FormulaEvaluator.displayValue(cell.value));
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
  const WebworkSheetGrid({
    super.key,
    required this.section,
    required this.resolver,
    this.rowCount,
    this.onChanged,
    this.onEdit,
    this.readOnly = false,
  });

  /// The spreadsheet section (type must be [WebworkSectionType.spreadsheet]).
  final WebworkSection section;

  /// Resolves `$ref`s for section-in-cell rendering.
  final WebworkSectionResolver resolver;

  /// Number of grid rows; defaults to the sheet's highest populated row.
  final int? rowCount;

  /// Called after every cell edit that actually changed the body.
  final VoidCallback? onChanged;

  /// Receives the per-step inverse of each cell edit (see [WebworkSectionEdit]).
  ///
  /// The same pair as the calendar and board editors carry, and for the same
  /// reason: one shape for "an in-place editor wrote to its section", so the
  /// shell binds one thing rather than a different callback per content type.
  final WebworkMutationSink? onEdit;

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

  @override
  void initState() {
    super.initState();
    _sheet = _codec.sheetFromSection(widget.section);
    _engine = SheetEngine(_sheet);
  }

  /// Applies a raw edit (as a user typing into the cell would) and refreshes
  /// the grid + section content.
  void applyRawEdit(CellAddress address, String raw) {
    _engine.setRaw(address, raw);
    _persist('Edit cell ${address.encode()}');
    setState(() => _editGeneration++);
  }

  /// The one write in this view. Neither captures an inverse nor stamps
  /// `modified` — both come back from the §2.3 mutation the codec performs.
  void _persist(String label) {
    final undo = _codec.storeSheetInSection(widget.section, _sheet, label: label);
    // Null means the recalculated sheet serialized to the body that was already
    // stored: retyping a cell's existing value is a keystroke, not an edit.
    if (undo == null) return;
    widget.onEdit?.call(undo);
    widget.onChanged?.call();
  }

  String _rawOf(CellAddress address) {
    final cell = _sheet.cells[address];
    if (cell == null) return '';
    return switch (cell.kind) {
      SheetCellKind.formula => cell.formula!,
      SheetCellKind.section => cell.ref!.encode(),
      SheetCellKind.value => FormulaEvaluator.displayValue(cell.value),
    };
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rowCount ?? _sheet.maxRow;
    // The §5.3 column `key` *is* the address letter(s) ("A", "B", "AA"), so
    // the cell address derives from the key — not from the list position —
    // and a sheet whose columns don't start at "A" still maps correctly.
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
              resolver: widget.resolver,
            );
          },
        ),
    ];
    final plutoRows = <PlutoRow>[
      for (var r = 1; r <= rows; r++)
        PlutoRow(cells: {
          for (final column in _sheet.columns)
            column.key: PlutoCell(
              value: _rawOf(CellAddress(
                CellAddress.columnIndexFromLetters(column.key),
                r,
              )),
            ),
        }),
    ];
    // Rebuild the grid from scratch on every edit: cell renderers read the
    // engine, so a fresh build shows recalculated values.
    return PlutoGrid(
      key: ValueKey(_editGeneration),
      columns: columns,
      rows: plutoRows,
      onLoaded: (event) => _stateManager = event.stateManager,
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
  }

  /// The grid's state manager once loaded (test hook).
  PlutoGridStateManager? get stateManager => _stateManager;
}
