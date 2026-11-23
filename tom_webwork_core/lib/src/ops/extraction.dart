/// D5 §1–§2 — extracting a selection into its own section, with or without a
/// change of type.
///
/// One entrance, [webworkExtractSelection], over the whole §2 matrix. A row is
/// a function from a selection to the new section's body plus what is left of
/// the host; the structural half — one new section, an embedded `$ref` in the
/// host, one undo group — is [webworkExtractToEmbedded], the same for every row.
///
/// **Where the host keeps the position.** Every extraction leaves an embedded
/// child slot, which is what makes the new part reachable from the tree.
/// A host whose body is positional also marks the place **in the body**: a
/// `webwork_embed` block in a text body (D6 §3), a section cell in a sheet
/// (D7 §1.1), an embed marker in a script source (D33 §6.3). The slot is
/// authoritative for resolution and the body for position, which is D33 §6.3's
/// rule applied to all three.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_formula/tom_formula.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import '../model/rich_text_sets.dart';
import '../model/appointment.dart';
import '../model/password_exclusion.dart';
import '../model/ref.dart';
import '../model/rich_text.dart';
import '../model/script.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import '../model/todo_list.dart';
import '../serialize/serialized_block.dart';
import 'extract.dart';
import 'promote_todo.dart';
import 'section_refs.dart';
import '../formula/sheet_references.dart';

// ---------------------------------------------------------------------------
// Selections (D5 §1.2)
// ---------------------------------------------------------------------------

/// What is selected inside a host section — one shape per source type.
sealed class WebworkSelection {
  const WebworkSelection();

  /// The section type this selection is a selection *of*.
  WebworkSectionType get sourceType;
}

/// `text`: a contiguous range of **top-level** blocks.
class WebworkBlockRange extends WebworkSelection {
  /// Index of the first block.
  final int start;
  final int count;

  const WebworkBlockRange(this.start, this.count);

  @override
  WebworkSectionType get sourceType => WebworkSectionType.text;
}

/// `spreadsheet`: a rectangular cell range.
class WebworkCellRange extends WebworkSelection {
  final CellRect rect;

  const WebworkCellRange(this.rect);

  @override
  WebworkSectionType get sourceType => WebworkSectionType.spreadsheet;
}

/// `todo`: one or more items, by id. They need not be contiguous.
class WebworkItemSelection extends WebworkSelection {
  final List<String> itemIds;

  const WebworkItemSelection(this.itemIds);

  @override
  WebworkSectionType get sourceType => WebworkSectionType.todo;
}

/// `calendar`: one or more appointments, by id. A series moves whole.
class WebworkAppointmentSelection extends WebworkSelection {
  final List<String> appointmentIds;

  const WebworkAppointmentSelection(this.appointmentIds);

  @override
  WebworkSectionType get sourceType => WebworkSectionType.calendar;
}

/// `container`: a contiguous range of child slots.
class WebworkChildRange extends WebworkSelection {
  final int start;
  final int count;

  const WebworkChildRange(this.start, this.count);

  @override
  WebworkSectionType get sourceType => WebworkSectionType.container;
}

/// `script`: a contiguous range of source lines, **1-based**.
class WebworkLineRange extends WebworkSelection {
  final int firstLine;
  final int count;

  const WebworkLineRange(this.firstLine, this.count);

  @override
  WebworkSectionType get sourceType => WebworkSectionType.script;
}

// ---------------------------------------------------------------------------
// The matrix (D5 §2)
// ---------------------------------------------------------------------------

/// The §2 matrix: the target types a selection in a [source] section may
/// become. Empty where the type has no extraction at all.
///
/// Exhaustive over the section types, so a type added later has to be given a
/// row rather than inheriting "nothing" by accident.
Set<WebworkSectionType> webworkExtractionTargets(WebworkSectionType source) =>
    switch (source) {
      WebworkSectionType.text => const {
          WebworkSectionType.text,
          WebworkSectionType.todo,
          WebworkSectionType.spreadsheet,
          WebworkSectionType.calendar,
          WebworkSectionType.container,
          WebworkSectionType.script,
        },
      WebworkSectionType.spreadsheet => const {
          WebworkSectionType.text,
          WebworkSectionType.todo,
          WebworkSectionType.spreadsheet,
        },
      // A board card is the todo item behind it (§1.2), so the board's row is
      // the todo row.
      WebworkSectionType.todo || WebworkSectionType.kanban => const {
          WebworkSectionType.text,
          WebworkSectionType.todo,
          WebworkSectionType.calendar,
        },
      WebworkSectionType.calendar => const {
          WebworkSectionType.text,
          WebworkSectionType.todo,
          WebworkSectionType.calendar,
        },
      WebworkSectionType.container => const {WebworkSectionType.container},
      WebworkSectionType.script => const {
          WebworkSectionType.text,
          WebworkSectionType.script,
        },
      // Protected content is never moved by selection (§1.2).
      WebworkSectionType.password => const {},
      // D25 gives the dataset no extraction adapter.
      WebworkSectionType.dataset => const {},
      // An opaque section is kept as it was read and never edited (D6 §1);
      // nothing is extracted from it and nothing becomes one.
      WebworkSectionType.unknown => const {},
    };

/// Why [source] → [target] is not offered, or null when it is.
String? webworkExtractionRefusal(
  WebworkSectionType source,
  WebworkSectionType target,
) {
  if (webworkTypeWithholdsContent(source) ||
      webworkTypeWithholdsContent(target)) {
    return 'a password section is never extracted from or into: protected '
        'content is not moved by selection.';
  }
  if (webworkExtractionTargets(source).isEmpty) {
    return 'a ${source.name} section has no extraction.';
  }
  if (!webworkExtractionTargets(source).contains(target)) {
    return 'a ${source.name} selection cannot become a ${target.name} '
        'section: the conversion has no meaning-preserving reading.';
  }
  return null;
}

/// What an extraction produced.
class WebworkExtraction {
  /// The new section, already attached and referenced from the host.
  final WebworkSection section;

  /// Selected units whose facets did not all survive, by id or position.
  final List<String> lossyItems;

  /// Whether the target's editor should open at once for completion (§2
  /// rule 1) — the result is held by the target but is not yet what the user
  /// will want it to be.
  final bool opensEditor;

  const WebworkExtraction({
    required this.section,
    this.lossyItems = const [],
    this.opensEditor = false,
  });
}

/// Raised when a selection cannot be extracted — §2's "a programmatic attempt
/// MUST be refused with the reason named". Nothing has been written.
class WebworkExtractionRefused implements Exception {
  final WebworkSectionType source;
  final WebworkSectionType target;
  final String reason;

  /// The units the refusal is about, so a caller can point at them.
  final List<String> itemIds;

  const WebworkExtractionRefused(
    this.source,
    this.target,
    this.reason, {
    this.itemIds = const [],
  });

  @override
  String toString() =>
      'WebworkExtractionRefused(${source.name} → ${target.name}): $reason';
}

// ---------------------------------------------------------------------------
// The entrance
// ---------------------------------------------------------------------------

/// Extracts [selection] out of [host] into a new [target]-typed section.
///
/// [newSectionId] names the new section. [newId] mints every other identity
/// the conversion needs — block, item and appointment ids, and the one extra
/// section `text → container` creates — so the caller decides what an id is.
///
/// One undo group. A refusal is decided before anything is written.
WebworkExtraction webworkExtractSelection({
  required WebworkSection host,
  required WebworkSelection selection,
  required WebworkSectionType target,
  required String newSectionId,
  required String Function() newId,
  String label = 'Extract to section',
}) {
  final document = host.document;
  if (document == null) {
    throw StateError('Section ${host.id} has no document to extract into');
  }
  final refusal = webworkExtractionRefusal(host.type, target);
  if (refusal != null) {
    throw WebworkExtractionRefused(host.type, target, refusal);
  }
  if (selection.sourceType != host.type) {
    throw WebworkExtractionRefused(
      host.type,
      target,
      host.type == WebworkSectionType.kanban
          ? 'a card is extracted from the section that holds its item, not '
              'from the board.'
          : 'the selection is a ${selection.sourceType.name} selection and '
              'the section is ${host.type.name}.',
    );
  }
  final job = _Job(host, target, newSectionId, newId, label);
  return switch (selection) {
    WebworkBlockRange() => _fromText(job, selection),
    WebworkCellRange() => _fromSheet(job, selection),
    WebworkItemSelection() => _fromTodo(job, selection),
    WebworkAppointmentSelection() => _fromCalendar(job, selection),
    WebworkChildRange() => _fromContainer(job, selection),
    WebworkLineRange() => _fromScript(job, selection),
  };
}

class _Job {
  final WebworkSection host;
  final WebworkSectionType target;
  final String newSectionId;
  final String Function() newId;
  final String label;

  _Job(this.host, this.target, this.newSectionId, this.newId, this.label);

  WebworkRef get ref => WebworkRef.section(newSectionId);

  Never refuse(String reason, {List<String> itemIds = const []}) =>
      throw WebworkExtractionRefused(host.type, target, reason,
          itemIds: itemIds);

  /// The structural half, in one group: the host's body changes, any further
  /// section arrives, and the new section is attached and referenced.
  WebworkExtraction commit({
    required String headline,
    required Map<String, Object?> content,
    Map<String, Object?>? hostContent,
    List<WebworkChild>? hostChildren,
    List<WebworkChild>? children,
    List<WebworkSection> further = const [],
    int? childIndex,
    List<String> lossy = const [],
    bool opensEditor = false,
  }) {
    final document = host.document!;
    final section = WebworkSection(
      id: newSectionId,
      headline: webworkDerivedHeadline(headline),
      type: target,
      content: content,
      children: children,
    );
    document.runGroup(label, () {
      if (hostContent != null) {
        document.updateContent(host.id, hostContent, label: label);
      }
      if (hostChildren != null) {
        document.setChildren(host.id, hostChildren, label: label);
      }
      for (final extra in further) {
        document.attachSection(extra, label: label);
      }
      webworkExtractToEmbedded(
        doc: document,
        hostId: host.id,
        extracted: section,
        childIndex: childIndex,
        label: label,
      );
    });
    return WebworkExtraction(
      section: section,
      lossyItems: lossy,
      opensEditor: opensEditor,
    );
  }
}

// ---------------------------------------------------------------------------
// Shared body builders
// ---------------------------------------------------------------------------

Map<String, Object?> _paragraph(String id, String text) => {
      'id': id,
      'type': WebworkBlockType.paragraph.wire,
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

Map<String, Object?> _textBody(List<Map<String, Object?>> blocks) =>
    {'format': webworkDocFormat, 'blocks': blocks};

/// A D6 §2.2 `table` block over [rows], in the editor's stored dialect: the
/// cells are children placed by position, each holding one paragraph.
Map<String, Object?> _tableBlock(
  List<List<String>> rows,
  String Function() newId,
) {
  final width = rows.fold<int>(0, (w, r) => r.length > w ? r.length : w);
  return {
    'id': newId(),
    'type': WebworkBlockType.table.wire,
    'data': {'colsLen': width, 'rowsLen': rows.length},
    'children': [
      for (var row = 0; row < rows.length; row++)
        for (var column = 0; column < width; column++)
          {
            'id': newId(),
            'type': 'table/cell',
            'data': {'rowPosition': row, 'colPosition': column},
            'children': [
              _paragraph(
                newId(),
                column < rows[row].length ? rows[row][column] : '',
              ),
            ],
          },
    ],
  };
}

/// A sheet over [rows]: numeric text becomes a number, as a typed cell would.
Map<String, Object?> _sheetBody(List<List<String>> rows) {
  final width = rows.fold<int>(0, (w, r) => r.length > w ? r.length : w);
  final sheet = WebworkSheet(
    columns: [
      for (var column = 0; column < width; column++)
        WebworkSheetColumn(key: CellAddress.lettersFromColumnIndex(column)),
    ],
  );
  for (var row = 0; row < rows.length; row++) {
    for (var column = 0; column < rows[row].length; column++) {
      final text = rows[row][column];
      if (text.isEmpty) continue;
      sheet.cells[CellAddress(column, row + 1)] =
          FormulaCell.value(num.tryParse(text) ?? text);
    }
  }
  return const WebworkSheetCodec().contentFromSheet(sheet);
}

final RegExp _isoDate = RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b');

/// The first ISO date in [text], or null. Only a date that exists counts:
/// `2026-02-31` is text, not a date.
DateTime? _dateIn(String text) {
  for (final match in _isoDate.allMatches(text)) {
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final date = DateTime.utc(year, month, day);
    if (date.year == year && date.month == month && date.day == day) {
      return date;
    }
  }
  return null;
}

Map<String, Object?> _calendarBody(List<CalendarAppointment> appointments) =>
    const WebworkCalendarCodec().contentFromAppointments(appointments);

Map<String, Object?> _todoBody(List<TomItem> items) =>
    const WebworkTodoCodec().contentFromList(WebworkTodoList(items: items));

// ---------------------------------------------------------------------------
// text blocks
// ---------------------------------------------------------------------------

List<Map<String, Object?>> _blocksOf(WebworkSection section) => [
      for (final block in (section.content['blocks'] as List? ?? const []))
        if (block is Map) _thaw(block),
    ];

Map<String, Object?> _thaw(Map<Object?, Object?> map) => {
      for (final entry in map.entries)
        entry.key.toString(): switch (entry.value) {
          final Map<Object?, Object?> m => _thaw(m),
          final List<Object?> l => [
              for (final item in l)
                item is Map<Object?, Object?> ? _thaw(item) : item,
            ],
          final other => other,
        },
    };

const _rich = WebworkRichTextCodec();

/// The words of one stored block and everything nested in it, a line each.
List<String> _linesOf(Map<String, Object?> block) => [
      for (final line in _rich.textLines({
        'blocks': [block],
      }))
        if (line.trim().isNotEmpty) line.trim(),
    ];

bool _holdsEmbed(Object? node) {
  if (node is List) return node.any(_holdsEmbed);
  if (node is! Map) return false;
  return node['type'] == webworkEmbedBlockType || _holdsEmbed(node['children']);
}

WebworkExtraction _fromText(_Job job, WebworkBlockRange selection) {
  final blocks = _blocksOf(job.host);
  if (selection.count < 1 ||
      selection.start < 0 ||
      selection.start + selection.count > blocks.length) {
    job.refuse('the block range ${selection.start}+${selection.count} is '
        'outside the section, which has ${blocks.length} blocks.');
  }
  final selected =
      blocks.sublist(selection.start, selection.start + selection.count);
  final spanning = [
    for (var i = 0; i < selected.length; i++)
      if (_holdsEmbed(selected[i])) '${selection.start + i}',
  ];
  if (spanning.isNotEmpty) {
    job.refuse(
      'the selection spans an embedded section, which is already a part. '
      'Extract around it, or move its reference.',
      itemIds: spanning,
    );
  }

  final lines = [for (final block in selected) _linesOf(block)];
  final headline = lines.expand((l) => l).firstOrNull ?? '';
  final hostContent = {
    ...job.host.content,
    'blocks': [
      ...blocks.sublist(0, selection.start),
      {
        'id': job.newId(),
        'type': webworkEmbedBlockType,
        'data': {webworkEmbedRefKey: job.ref.encode()},
      },
      ...blocks.sublist(selection.start + selection.count),
    ],
  };

  switch (job.target) {
    case WebworkSectionType.text:
      return job.commit(
        headline: headline,
        content: _textBody(selected),
        hostContent: hostContent,
      );

    case WebworkSectionType.todo:
      // One item per top-level block: its first line is the title, and what
      // is nested under it is the description rather than lost.
      return job.commit(
        headline: headline,
        content: _todoBody([
          for (var i = 0; i < selected.length; i++)
            if (lines[i].isNotEmpty)
              TomItem(
                id: job.newId(),
                headline: lines[i].first,
                description:
                    lines[i].length > 1 ? lines[i].skip(1).join('\n') : null,
                status: selected[i]['type'] == WebworkBlockType.todoList.wire &&
                        (selected[i]['data'] as Map?)?['checked'] == true
                    ? TomTodoStatus.completed
                    : TomTodoStatus.notStarted,
              ),
        ]),
        hostContent: hostContent,
      );

    case WebworkSectionType.spreadsheet:
      final rows = <List<String>>[];
      for (var i = 0; i < selected.length; i++) {
        if (selected[i]['type'] == WebworkBlockType.table.wire) {
          final projected = _rich.project({
            'blocks': [selected[i]],
          });
          for (final block in projected) {
            if (block is WebworkTableBlock) rows.addAll(block.rows);
          }
        } else {
          rows.add([lines[i].join(' ')]);
        }
      }
      return job.commit(
        headline: headline,
        content: _sheetBody(rows),
        hostContent: hostContent,
      );

    case WebworkSectionType.calendar:
      final undated = [
        for (var i = 0; i < selected.length; i++)
          if (_dateIn(lines[i].join(' ')) == null) '${selection.start + i}',
      ];
      if (undated.isNotEmpty) {
        job.refuse(
          'an appointment needs a date, and ${undated.length} of the selected '
          'block${undated.length == 1 ? ' carries' : 's carry'} none. Write '
          'the date into the text as YYYY-MM-DD first, or choose a target '
          'that needs no date.',
          itemIds: undated,
        );
      }
      return job.commit(
        headline: headline,
        content: _calendarBody([
          for (var i = 0; i < selected.length; i++)
            CalendarAppointment(
              id: job.newId(),
              title: lines[i].first,
              description:
                  lines[i].length > 1 ? lines[i].skip(1).join('\n') : null,
              start: _dateIn(lines[i].join(' '))!,
              end: _dateIn(lines[i].join(' '))!,
              allDay: true,
            ),
        ]),
        hostContent: hostContent,
      );

    case WebworkSectionType.container:
      // "Blocks become one text child": the container is the new part and the
      // blocks live in a text section under it.
      final child = WebworkSection(
        id: job.newId(),
        headline: webworkDerivedHeadline(headline),
        type: WebworkSectionType.text,
        content: _textBody(selected),
      );
      return job.commit(
        headline: headline,
        content: const {},
        children: [WebworkChild(ref: WebworkRef.section(child.id))],
        further: [child],
        hostContent: hostContent,
      );

    case WebworkSectionType.script:
      return job.commit(
        headline: headline,
        content: const WebworkScriptCodec().contentFromScript(WebworkScript(
          source: lines.map((l) => l.join('\n')).join('\n'),
        )),
        hostContent: hostContent,
        opensEditor: true,
      );

    default:
      job.refuse(webworkExtractionRefusal(job.host.type, job.target)!);
  }
}

// ---------------------------------------------------------------------------
// spreadsheet range
// ---------------------------------------------------------------------------

const _sheets = WebworkSheetCodec();

WebworkExtraction _fromSheet(_Job job, WebworkCellRange selection) {
  final rect = selection.rect;
  final sheet = _sheets.sheetFromSection(job.host);
  final inside = {
    for (final entry in sheet.cells.entries)
      if (rect.contains(entry.key)) entry.key: entry.value,
  };
  if (inside.isEmpty) {
    job.refuse('the range $rect holds no cells.');
  }
  // §1.2: a section cell is an embedded section, already a part. Moving it
  // would carry the reference into the new sheet and leave the host's slot
  // behind with nothing in its body placing it.
  final embedded = [
    for (final entry in inside.entries)
      if (entry.value.kind == FormulaCellKind.embedded) entry.key,
  ]..sort((a, b) =>
      a.row != b.row ? a.row.compareTo(b.row) : a.column.compareTo(b.column));
  if (embedded.isNotEmpty) {
    final cells = [for (final address in embedded) address.encode()];
    job.refuse(
      'the range $rect holds ${cells.length == 1 ? 'a section cell' : '${cells.length} section cells'} '
      '(${cells.join(', ')}), and an embedded section is already a part. '
      'Extract around it, or move its reference.',
      itemIds: cells,
    );
  }

  // Computed values, for the two lossy targets and for the headline.
  final engine = webworkSheetEngine(job.host);
  String shown(CellAddress address) {
    final cell = sheet.cells[address];
    if (cell == null) return '';
    return engine.valueOf(address).display;
  }

  final rows = [
    for (var row = rect.topLeft.row; row <= rect.bottomRight.row; row++)
      [
        for (var column = rect.topLeft.column;
            column <= rect.bottomRight.column;
            column++)
          shown(CellAddress(column, row)),
      ],
  ];
  final headline =
      rows.expand((r) => r).firstWhere((c) => c.isNotEmpty, orElse: () => '');

  // A range that straddles the selection cannot be said to point at "the same
  // cells" from either side once half of them have moved.
  final straddling = <String>[];
  for (final entry in sheet.cells.entries) {
    final formula = entry.value.formula;
    if (formula == null) continue;
    for (final reference in formulaReferences(formula)) {
      if (reference is RangeReference &&
          reference.sheet == null &&
          rect.overlaps(reference.start, reference.end) &&
          !rect.containsRect(reference.start, reference.end)) {
        straddling.add(entry.key.encode());
        break;
      }
    }
  }
  if (straddling.isNotEmpty) {
    job.refuse(
      'a formula reads a range that lies partly inside $rect and partly '
      'outside it, so it cannot keep pointing at the same cells. Select the '
      'whole range it reads, or none of it.',
      itemIds: straddling,
    );
  }

  bool movedBy(FormulaNode reference) => switch (reference) {
        CellReference(:final address, :final sheet) =>
          sheet == null && rect.contains(address),
        RangeReference(:final start, :final end, :final sheet) =>
          sheet == null && rect.containsRect(start, end),
        _ => false,
      };

  // What stays: every cell outside the range, its references to moved cells
  // now pointing into the new sheet, and the section cell holding the place.
  const origin = CellAddress(0, 1);
  final hostRef = "#${job.host.id}";
  final remaining = WebworkSheet(columns: sheet.columns, rows: sheet.rows);
  for (final entry in sheet.cells.entries) {
    if (rect.contains(entry.key)) continue;
    final formula = entry.value.formula;
    remaining.cells[entry.key] = formula == null
        ? entry.value
        : FormulaCell.formula(rewriteFormulaReferences(
            formula,
            (reference) => movedBy(reference)
                ? moveFormulaReference(
                    reference,
                    from: rect,
                    to: origin,
                    sheet: job.ref.encode(),
                  )
                : reference,
          ));
  }
  remaining.cells[rect.topLeft] = FormulaCell.embedded(job.ref);
  final hostContent = {
    ...job.host.content,
    ..._sheets.contentFromSheet(remaining),
  };

  switch (job.target) {
    case WebworkSectionType.spreadsheet:
      final moved = WebworkSheet(
        columns: [
          for (var column = 0; column < rect.width; column++)
            WebworkSheetColumn(
              key: CellAddress.lettersFromColumnIndex(column),
              width: rect.topLeft.column + column < sheet.columns.length
                  ? sheet.columns[rect.topLeft.column + column].width
                  : null,
            ),
        ],
      );
      for (final entry in inside.entries) {
        final formula = entry.value.formula;
        moved.cells[rect.rebase(entry.key, origin)] = formula == null
            ? entry.value
            : FormulaCell.formula(rewriteFormulaReferences(
                formula,
                (reference) => switch (reference) {
                  CellReference(:final sheet) ||
                  RangeReference(:final sheet) when sheet != null =>
                    reference,
                  _ => movedBy(reference)
                      ? moveFormulaReference(
                          reference,
                          from: rect,
                          to: origin,
                          sheet: null,
                        )
                      // D7 §8: a cell left behind is read through a
                      // cross-section reference back at the host.
                      : formulaReferenceInSheet(reference, hostRef),
                },
              ));
      }
      return job.commit(
        headline: headline,
        content: _sheets.contentFromSheet(moved),
        hostContent: hostContent,
      );

    case WebworkSectionType.text:
      return job.commit(
        headline: headline,
        content: _textBody([_tableBlock(rows, job.newId)]),
        hostContent: hostContent,
      );

    case WebworkSectionType.todo:
      // One item per row; the first column is the title, and the rest of the
      // row is kept as the description rather than dropped.
      final empty = [
        for (var i = 0; i < rows.length; i++)
          if (rows[i].first.isEmpty) '${rect.topLeft.row + i}',
      ];
      if (empty.isNotEmpty) {
        job.refuse(
          'an item takes its text from the first column of its row, and '
          'row${empty.length == 1 ? '' : 's'} ${empty.join(', ')} '
          '${empty.length == 1 ? 'has' : 'have'} none there.',
          itemIds: empty,
        );
      }
      return job.commit(
        headline: headline,
        content: _todoBody([
          for (final row in rows)
            TomItem(
              id: job.newId(),
              headline: row.first,
              description: row.skip(1).where((c) => c.isNotEmpty).isEmpty
                  ? null
                  : row.skip(1).where((c) => c.isNotEmpty).join(' | '),
            ),
        ]),
        hostContent: hostContent,
      );

    default:
      job.refuse(webworkExtractionRefusal(job.host.type, job.target)!);
  }
}

// ---------------------------------------------------------------------------
// todo items — the row D8 §3.4 owns
// ---------------------------------------------------------------------------

WebworkExtraction _fromTodo(_Job job, WebworkItemSelection selection) =>
    webworkPromoteTodoItems(
      host: job.host,
      itemIds: selection.itemIds,
      newSectionId: job.newSectionId,
      target: switch (job.target) {
        WebworkSectionType.text => WebworkTodoExtractionTarget.text,
        WebworkSectionType.calendar => WebworkTodoExtractionTarget.calendar,
        _ => WebworkTodoExtractionTarget.todo,
      },
      label: job.label,
      newBlockId: job.newId,
    );

// ---------------------------------------------------------------------------
// calendar appointments
// ---------------------------------------------------------------------------

const _calendars = WebworkCalendarCodec();

WebworkExtraction _fromCalendar(
  _Job job,
  WebworkAppointmentSelection selection,
) {
  final all = _calendars.appointmentsFromSection(job.host);
  final wanted = selection.appointmentIds.toSet();
  if (wanted.isEmpty) job.refuse('nothing is selected.');
  final selected = [
    for (final appointment in all)
      if (wanted.remove(appointment.id)) appointment,
  ];
  if (wanted.isNotEmpty) {
    job.refuse(
      'the section holds no appointment ${wanted.join(', ')}.',
      itemIds: wanted.toList(),
    );
  }
  final taken = selection.appointmentIds.toSet();
  final hostContent = {
    ...job.host.content,
    ..._calendarBody([
      for (final appointment in all)
        if (!taken.contains(appointment.id)) appointment,
    ]),
  };
  final headline = selected.first.title;

  switch (job.target) {
    case WebworkSectionType.calendar:
      return job.commit(
        headline: headline,
        content: _calendarBody(selected),
        hostContent: hostContent,
      );

    case WebworkSectionType.text:
      // Title and date text, as the type's own §7 projection words it.
      return job.commit(
        headline: headline,
        content: _textBody([
          for (final appointment in selected)
            _paragraph(
              job.newId(),
              _calendars
                  .project([appointment])
                  .map(webworkSerializedBlockText)
                  .join(' '),
            ),
        ]),
        hostContent: hostContent,
      );

    case WebworkSectionType.todo:
      // A todo has a due date and nothing else a series or a time of day
      // could go into; what it cannot hold is named rather than dropped
      // quietly.
      return job.commit(
        headline: headline,
        content: _todoBody([
          for (final appointment in selected)
            TomItem(
              id: appointment.id,
              headline: appointment.title,
              description: appointment.description,
              due: DateTime.utc(
                appointment.start.year,
                appointment.start.month,
                appointment.start.day,
              ),
            ),
        ]),
        hostContent: hostContent,
        lossy: [
          for (final appointment in selected)
            if (appointment.recurrence != null ||
                appointment.location != null ||
                !appointment.allDay ||
                appointment.end != appointment.start)
              appointment.id,
        ],
      );

    default:
      job.refuse(webworkExtractionRefusal(job.host.type, job.target)!);
  }
}

// ---------------------------------------------------------------------------
// container children
// ---------------------------------------------------------------------------

WebworkExtraction _fromContainer(_Job job, WebworkChildRange selection) {
  final children = job.host.children;
  if (selection.count < 1 ||
      selection.start < 0 ||
      selection.start + selection.count > children.length) {
    job.refuse('the child range ${selection.start}+${selection.count} is '
        'outside the section, which has ${children.length} children.');
  }
  final moved =
      children.sublist(selection.start, selection.start + selection.count);
  final first = job.host.document!.resolveRef(moved.first.ref);
  return job.commit(
    headline: first?.headline ?? '',
    content: const {},
    // Moved, not copied: the slots keep their refs, their embedded flags and
    // their aliases, so every child keeps its id.
    children: moved,
    hostChildren: [
      ...children.sublist(0, selection.start),
      ...children.sublist(selection.start + selection.count),
    ],
    childIndex: selection.start,
  );
}

// ---------------------------------------------------------------------------
// script line range
// ---------------------------------------------------------------------------

/// Leading whitespace of [line].
String _indentOf(String line) =>
    line.substring(0, line.length - line.trimLeft().length);

/// [lines] with the shallowest non-blank one at column 0 (D33 §6.1), and the
/// indentation that was removed.
({List<String> lines, String indent}) webworkDedent(List<String> lines) {
  String? shallowest;
  for (final line in lines) {
    if (line.trim().isEmpty) continue;
    final indent = _indentOf(line);
    if (shallowest == null || indent.length < shallowest.length) {
      shallowest = indent;
    }
  }
  final indent = shallowest ?? '';
  return (
    lines: [
      for (final line in lines)
        line.trim().isEmpty
            ? ''
            : (line.startsWith(indent)
                ? line.substring(indent.length)
                : line.trimLeft()),
    ],
    indent: indent,
  );
}

/// D33 §6.1's derived headline: the first non-blank, non-comment line; when
/// the selection is only comments, the first comment with its marker stripped.
String _scriptHeadline(List<String> lines) {
  String? comment;
  for (final line in lines) {
    final text = line.trim();
    if (text.isEmpty) continue;
    if (text.startsWith('//')) {
      comment ??= text.replaceFirst(RegExp(r'^/+\s*'), '');
      continue;
    }
    return text;
  }
  return comment ?? '';
}

WebworkExtraction _fromScript(_Job job, WebworkLineRange selection) {
  final script = const WebworkScriptCodec().scriptFromSection(job.host);
  final lines = script.source.split('\n');
  final first = selection.firstLine - 1;
  if (selection.count < 1 || first < 0 || first + selection.count > lines.length) {
    job.refuse('lines ${selection.firstLine}–'
        '${selection.firstLine + selection.count - 1} are outside the source, '
        'which has ${lines.length} lines.');
  }
  final selected = lines.sublist(first, first + selection.count);
  final markers = [
    for (var i = 0; i < selected.length; i++)
      if (webworkScriptEmbedMarker.hasMatch(selected[i])) '${first + i + 1}',
  ];
  if (markers.isNotEmpty) {
    job.refuse(
      'the selection spans an embed marker, which stands for a section that '
      'is already a part. Extract around it.',
      itemIds: markers,
    );
  }
  if (selected.every((line) => line.trim().isEmpty)) {
    job.refuse('the selected lines are blank.');
  }
  final dedented = webworkDedent(selected);
  final source = dedented.lines.join('\n');
  // The host's remaining source is a write too, so it is normalized (D33
  // §2.4) like the extracted part, which the codec normalizes on its way in.
  final hostContent = {
    ...job.host.content,
    'source': webworkNormalizeScriptSource([
      ...lines.sublist(0, first),
      webworkScriptEmbedMarkerLine(job.ref, indent: dedented.indent),
      ...lines.sublist(first + selection.count),
    ].join('\n')),
  };

  switch (job.target) {
    case WebworkSectionType.script:
      return job.commit(
        headline: _scriptHeadline(dedented.lines),
        content: const WebworkScriptCodec().contentFromScript(
          WebworkScript(language: script.language, source: source),
        ),
        hostContent: hostContent,
      );

    case WebworkSectionType.text:
      // Non-executable prose (D6 §2.2): one code block, which does not run.
      return job.commit(
        headline: _scriptHeadline(dedented.lines),
        content: _textBody([
          {
            'id': job.newId(),
            'type': WebworkBlockType.code.wire,
            'data': {
              'language': script.language,
              'delta': [
                {'insert': source},
              ],
            },
          },
        ]),
        hostContent: hostContent,
      );

    default:
      job.refuse(webworkExtractionRefusal(job.host.type, job.target)!);
  }
}
