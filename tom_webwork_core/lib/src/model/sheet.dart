import '../formula/formula_engine.dart';
import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'document.dart';
import 'errors.dart';
import 'mutation.dart';
import 'ref.dart';
import 'rich_text.dart' show WebworkEmbedResolver;
import 'section.dart';

/// The §5.3 spreadsheet body format identifier semantics: each cell is
/// exactly one of **value / formula / embedded section** (requirement r).
enum WebworkSheetCellKind { value, formula, section }

/// A spreadsheet cell address like `B12` (column letters + 1-based row).
class CellAddress implements Comparable<CellAddress> {
  /// 0-based column index (`A` = 0, `Z` = 25, `AA` = 26, …).
  final int column;

  /// 1-based row number as written in the address.
  final int row;

  const CellAddress(this.column, this.row);

  /// Parses `A1`-style addresses. Throws [FormatException] on anything else.
  static CellAddress parse(String address) {
    final match = _pattern.firstMatch(address);
    if (match == null) {
      throw FormatException('Not a cell address: "$address"');
    }
    return CellAddress(
      columnIndexFromLetters(match.group(1)!),
      int.parse(match.group(2)!),
    );
  }

  static final _pattern = RegExp(r'^([A-Z]+)([1-9][0-9]*)$');

  static int columnIndexFromLetters(String letters) {
    var index = 0;
    for (final unit in letters.codeUnits) {
      index = index * 26 + (unit - 0x41 + 1);
    }
    return index - 1;
  }

  static String lettersFromColumnIndex(int index) {
    var n = index + 1;
    final buffer = StringBuffer();
    while (n > 0) {
      n--;
      buffer.writeCharCode(0x41 + n % 26);
      n ~/= 26;
    }
    return String.fromCharCodes(buffer.toString().codeUnits.reversed);
  }

  String encode() => '${lettersFromColumnIndex(column)}$row';

  @override
  int compareTo(CellAddress other) =>
      column != other.column ? column - other.column : row - other.row;

  @override
  bool operator ==(Object other) =>
      other is CellAddress && other.column == column && other.row == row;

  @override
  int get hashCode => Object.hash(column, row);

  @override
  String toString() => encode();
}

/// One cell of a Webwork spreadsheet — exactly one of value / formula /
/// embedded section (§5.3, requirement r).
class WebworkSheetCell {
  /// Literal value (`{ value: 42 }`). Numbers, strings, bools.
  final Object? value;

  /// Excel-style formula including the leading `=` (`{ formula: "=A1*2" }`).
  final String? formula;

  /// Embedded section reference (`{ $ref: "#uuid" }`).
  final WebworkRef? ref;

  WebworkSheetCell.value(this.value)
      : formula = null,
        ref = null;

  WebworkSheetCell.formula(String this.formula)
      : value = null,
        ref = null {
    if (!formula!.startsWith('=')) {
      throw FormatException('Formula must start with "=": "$formula"');
    }
  }

  WebworkSheetCell.section(WebworkRef this.ref)
      : value = null,
        formula = null;

  WebworkSheetCellKind get kind => formula != null
      ? WebworkSheetCellKind.formula
      : ref != null
          ? WebworkSheetCellKind.section
          : WebworkSheetCellKind.value;

  /// Parses a §5.3 cell map, enforcing the exactly-one-of rule.
  static WebworkSheetCell fromMap(String address, Map<String, Object?> map) {
    final keys =
        map.keys.where((k) => k == 'value' || k == 'formula' || k == r'$ref');
    if (keys.length != 1) {
      throw FormatException(
        'Cell $address must hold exactly one of value/formula/\$ref, '
        'got: ${map.keys.join(', ')}',
      );
    }
    return switch (keys.first) {
      'formula' => WebworkSheetCell.formula(map['formula'] as String),
      r'$ref' => WebworkSheetCell.section(WebworkRef.parse(map[r'$ref'] as String)),
      _ => WebworkSheetCell.value(map['value']),
    };
  }

  Map<String, Object?> toMap() => switch (kind) {
        WebworkSheetCellKind.value => {'value': value},
        WebworkSheetCellKind.formula => {'formula': formula},
        WebworkSheetCellKind.section => {r'$ref': ref!.encode()},
      };
}

/// A spreadsheet column definition (`{ key: A, width: 120 }`).
class WebworkSheetColumn {
  final String key;
  final double? width;

  const WebworkSheetColumn({required this.key, this.width});
}

/// A D7 §1.1 per-row override: the row's height, set by dragging its divider.
/// A row with no entry uses the §6 default.
class WebworkSheetRow {
  /// 1-based row number, as in an A1 address.
  final int row;
  final double? height;

  const WebworkSheetRow({required this.row, this.height});
}

/// The in-memory spreadsheet body (§5.3 `type: spreadsheet`).
class WebworkSheet {
  final List<WebworkSheetColumn> columns;
  final Map<CellAddress, WebworkSheetCell> cells;

  /// The D7 §1.1 `rows:` overrides. Carried so that a write through the codec
  /// keeps them, and so that a D7 §6 row operation can move them with their
  /// rows.
  final List<WebworkSheetRow> rows;

  WebworkSheet({
    required this.columns,
    Map<CellAddress, WebworkSheetCell>? cells,
    List<WebworkSheetRow>? rows,
  })  : cells = cells ?? {},
        rows = rows ?? [];

  /// Highest row number present, or 0 for an empty sheet.
  int get maxRow =>
      cells.isEmpty ? 0 : cells.keys.map((a) => a.row).reduce((a, b) => a > b ? a : b);

  /// The D7 §6 multiple of the base height a row holding a section cell
  /// defaults to.
  static const int _sectionRowFactor = 4;

  /// The height of [row] (1-based) under D7 §6: its `rows:` override when it
  /// has one, else [_sectionRowFactor] × [base] when the row holds a section
  /// cell, else [base].
  double heightOf(int row, {required double base}) {
    for (final override in rows) {
      if (override.row == row && override.height != null) {
        return override.height!;
      }
    }
    final holdsSection = cells.entries.any((entry) =>
        entry.key.row == row && entry.value.kind == WebworkSheetCellKind.section);
    return holdsSection ? base * _sectionRowFactor : base;
  }
}

/// Codec between [WebworkSheet] and the §5.3 spreadsheet `content` map.
///
/// Emission is deterministic (columns in listed order, cells sorted by
/// column-then-row) so saves through [webworkEmitYamlDocument] are byte-identical.
class WebworkSheetCodec {
  const WebworkSheetCodec();

  /// Reads a §7.2 `content` map.
  ///
  /// D7 §1.1 makes a column's key its positional letters, so a `columns` list
  /// whose keys do not run `A`, `B`, … in order is a malformed body and is
  /// refused with a [WebworkFormatException] naming the column — the key is
  /// what every reader takes the column's address from, and one that disagreed
  /// with the position would show a column under the wrong letters and write
  /// its width to the wrong one. [sheetFromSection] adds the section.
  WebworkSheet sheetFromContent(Map<String, Object?> content) {
    final rawColumns = content['columns'] as List? ?? const [];
    final columns = <WebworkSheetColumn>[];
    for (var position = 0; position < rawColumns.length; position++) {
      final raw = rawColumns[position] as Map;
      final key = raw['key'];
      final expected = CellAddress.lettersFromColumnIndex(position);
      if (key != expected) {
        throw WebworkFormatException(
          'spreadsheet column ${position + 1} has key "$key"; D7 §1.1 '
          'requires its positional letters "$expected"',
        );
      }
      columns.add(WebworkSheetColumn(
        key: expected,
        width: (raw['width'] as num?)?.toDouble(),
      ));
    }
    final cells = <CellAddress, WebworkSheetCell>{};
    ((content['cells'] as Map?) ?? const {}).forEach((key, raw) {
      final address = CellAddress.parse(key as String);
      cells[address] = WebworkSheetCell.fromMap(
        key,
        (raw as Map).map((k, v) => MapEntry(k.toString(), v)),
      );
    });
    final rows = [
      for (final raw in (content['rows'] as List? ?? const []))
        WebworkSheetRow(
          row: int.parse('${(raw as Map)['key']}'),
          height: (raw['height'] as num?)?.toDouble(),
        ),
    ];
    return WebworkSheet(columns: columns, cells: cells, rows: rows);
  }

  WebworkSheet sheetFromSection(WebworkSection section) {
    if (section.type != WebworkSectionType.spreadsheet) {
      throw StateError(
        'Section ${section.id} is ${section.type.name}, not spreadsheet',
      );
    }
    try {
      return sheetFromContent(section.content);
    } on WebworkFormatException catch (e) {
      throw e.at(sectionId: section.id);
    }
  }

  /// Emits [sheet] as a §7.2 `content` map.
  ///
  /// `columns` covers every cell: a column a cell sits in but [sheet] does
  /// not declare is emitted bare (`{key}`), with the ones before it, because a
  /// cell in a column the body does not declare is one no grid draws and no
  /// projection prints (D7 §1.1). The editor shows columns past the declared
  /// ones to type into (§5.1), so this is what a first entry in one of them
  /// writes. Columns past the widest cell are never added.
  Map<String, Object?> contentFromSheet(WebworkSheet sheet) {
    final sortedAddresses = sheet.cells.keys.toList()..sort();
    var widest = sheet.columns.length - 1;
    for (final address in sheet.cells.keys) {
      if (address.column > widest) widest = address.column;
    }
    return {
      'columns': [
        for (final column in sheet.columns)
          {
            'key': column.key,
            if (column.width != null) 'width': column.width,
          },
        for (var c = sheet.columns.length; c <= widest; c++)
          {'key': CellAddress.lettersFromColumnIndex(c)},
      ],
      // Sorted numerically (§1.1), and omitted when empty so a sheet with no
      // overrides keeps the body it always had.
      if (sheet.rows.isNotEmpty)
        'rows': [
          for (final row in [...sheet.rows]
            ..sort((a, b) => a.row.compareTo(b.row)))
            {
              'key': '${row.row}',
              if (row.height != null) 'height': row.height,
            },
        ],
      'cells': {
        for (final address in sortedAddresses)
          address.encode(): sheet.cells[address]!.toMap(),
      },
    };
  }

  /// Replaces [section]'s body with [sheet]'s, through the D2 §2.3 mutation
  /// API. Returns the inverse, or null when the body was already this.
  WebworkSectionEdit? storeSheetInSection(
    WebworkSection section,
    WebworkSheet sheet, {
    String label = 'Edit sheet',
  }) {
    if (section.type != WebworkSectionType.spreadsheet) {
      throw StateError(
        'Section ${section.id} is ${section.type.name}, not spreadsheet',
      );
    }
    return webworkWriteContent(section, contentFromSheet(sheet), label: label);
  }

  /// The D5 §7 projection: a table of **computed values, not formulas**.
  ///
  /// Computing them is the whole reason the formula engine lives in
  /// `tom_webwork_core` rather than in the Flutter spreadsheet package. §7's
  /// single serializer runs headless — in an export backend, in a print job,
  /// in an agent tool — and a serializer that could not evaluate would have had
  /// to emit `=A1*2` and call it a table.
  ///
  /// A cell holding an embedded section is **placed at its cell** (D7 §7,
  /// D5 §1.1), in the one form a table allows: a table cell cannot hold a
  /// block stream, so the cell shows the reference label — `↳ ` and the
  /// section's headline, or the reference as written when it does not resolve
  /// — and the section itself follows **immediately after the table**, as a
  /// [WebworkEmbedBlock] the visitor expands there, before anything else of
  /// the host, in cell order (row-major). The visitor owns the expansion (it
  /// owns the depth budget and the ancestor path); the projection names the
  /// position and stops. Formula errors print as their Excel code (`#DIV/0!`),
  /// because a printed sheet that silently blanks its broken cells is worse
  /// than one that admits them.
  ///
  /// [engine] is supplied by a caller that can resolve D7 §2.3 references —
  /// [projectBody] does — and built over the sheet alone otherwise, in which
  /// case a reference into another sheet prints as `#REF!`. [resolve], when
  /// given, names the section a section cell points at, for the label and the
  /// embed's headline.
  List<WebworkSerializedBlock> project(
    WebworkSheet sheet, {
    SheetEngine? engine,
    WebworkEmbedResolver? resolve,
  }) {
    if (sheet.cells.isEmpty) return const [];
    engine ??= SheetEngine(sheet);
    final maxColumn = sheet.cells.keys
        .map((a) => a.column)
        .reduce((a, b) => a > b ? a : b);
    final rows = <List<String>>[];
    final embeds = <WebworkSerializedBlock>[];
    for (var row = 1; row <= sheet.maxRow; row++) {
      final texts = <String>[];
      for (var column = 0; column <= maxColumn; column++) {
        final address = CellAddress(column, row);
        final cell = sheet.cells[address];
        if (cell?.kind == WebworkSheetCellKind.section) {
          final ref = cell!.ref!;
          final target = resolve?.call(ref);
          texts.add(_sectionCellLabel(ref, target));
          embeds.add(WebworkEmbedBlock(
            ref: ref,
            sectionId: target?.id ?? '',
            headline: target?.headline ?? '',
            blocks: const [],
          ));
        } else {
          texts.add(_cellText(cell, engine, address));
        }
      }
      rows.add(texts);
    }
    return [WebworkTableBlock(rows), ...embeds];
  }

  /// What a section cell shows in a projected table (D7 §7): `↳ ` and the
  /// headline of [target], or the reference as written when there is none.
  static String _sectionCellLabel(WebworkRef ref, WebworkSection? target) {
    final headline = target?.headline;
    return '↳ ${headline == null || headline.isEmpty ? ref.encode() : headline}';
  }

  /// [project] over a `spreadsheet` section — the [WebworkSectionProjection]
  /// the §7 registry binds. A section cell's target is named through the
  /// context's own document and resolver, as the visitor would name it.
  List<WebworkSerializedBlock> projectBody(WebworkProjectionContext context) =>
      project(
        sheetFromSection(context.section),
        engine: SheetEngine.forSection(
          context.section,
          resolver: context.resolver,
        ),
        resolve: (ref) =>
            context.document.resolveRef(ref, resolver: context.resolver),
      );

  /// The plain-text flavor of [project] — derived, never written twice.
  List<String> plainTextLines(WebworkSheet sheet) =>
      const WebworkPlainTextEmitter().emit(project(sheet));

  static String _cellText(
    WebworkSheetCell? cell,
    SheetEngine engine,
    CellAddress address,
  ) =>
      cell == null ? '' : engine.valueOf(address).display;
}
