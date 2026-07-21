import 'package:flutter/material.dart';
import 'package:pluto_grid/pluto_grid.dart';
import 'package:webwork_core/webwork_core.dart';
import 'package:webwork_documents/webwork_documents.dart';

import 'formula_engine.dart';
import 'sheet_model.dart';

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
        return WebworkSectionView(
          section: section,
          depth: embedDepth,
          resolver: resolver,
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
    this.onContentChanged,
  });

  /// The spreadsheet section (type must be [WebworkSectionType.spreadsheet]).
  final WebworkSection section;

  /// Resolves `$ref`s for section-in-cell rendering.
  final WebworkSectionResolver resolver;

  /// Number of grid rows; defaults to the sheet's highest populated row.
  final int? rowCount;

  /// Called with the re-serialized §5.3 content after every cell edit.
  final void Function(Map<String, Object?> content)? onContentChanged;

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
    _persist();
    setState(() => _editGeneration++);
  }

  void _persist() {
    _codec.storeSheetInSection(widget.section, _sheet);
    widget.onContentChanged?.call(widget.section.content);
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
    final columns = <PlutoColumn>[
      for (var c = 0; c < _sheet.columns.length; c++)
        PlutoColumn(
          title: _sheet.columns[c].key,
          field: _sheet.columns[c].key,
          width: _sheet.columns[c].width ?? PlutoGridSettings.columnWidth,
          type: PlutoColumnType.text(),
          renderer: (rendererContext) {
            final address = CellAddress(c, rendererContext.rowIdx + 1);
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
          for (var c = 0; c < _sheet.columns.length; c++)
            _sheet.columns[c].key:
                PlutoCell(value: _rawOf(CellAddress(c, r))),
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
        final column = _sheet.columns
            .indexWhere((col) => col.key == event.column.field);
        applyRawEdit(
          CellAddress(column, event.rowIdx + 1),
          event.value?.toString() ?? '',
        );
      },
    );
  }

  /// The grid's state manager once loaded (test hook).
  PlutoGridStateManager? get stateManager => _stateManager;
}
