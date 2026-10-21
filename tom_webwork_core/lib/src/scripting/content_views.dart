/// The D32 §2.4 typed content views: one per section type, over the D2 §2.3
/// mutation API.
///
/// ## What a view is
///
/// A **typed projection of the same `content` map** D2 §2.1 stores. A view
/// parses through the type's registered codec, and every write re-serializes
/// through that same codec and lands as one `updateContent` — the command the
/// structural DOM already has. No view introduces a command kind, reaches a
/// store, or touches a section field, which is seam S27 holding by construction
/// rather than by review.
///
/// That whole-body write is also why a view is cheap to reason about: the
/// inverse of any view operation is the previous body, which the D2 mutation
/// API already computes, so a script's tenth todo tick reverses exactly like
/// its first.
///
/// ## Why the views exist at all
///
/// Without them a script reaches a body only as a raw `Map`. Every interesting
/// script is about a *type* — ticking a todo, writing a cell, reading an
/// appointment — so raw-map access makes each one a re-implementation of a
/// codec the author cannot see, and it is the only route by which a script
/// could write a body shape the codec would reject.
///
/// ## The dispatch is total
///
/// [webworkContentViewFor] is total over `WebworkSectionType.values`, asserted
/// on every run, for the reason the §5.2 extractors and the §7 projections are:
/// a type absent from the table would answer with *nothing*, which reads
/// exactly like a body that has nothing in it. A tenth section type is a
/// compile-time hole here, not a silent no-op.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:tom_core_formula/tom_core_formula.dart';
import '../model/rich_text_sets.dart';
import '../model/appointment.dart';
import '../model/board.dart';
import '../model/dataset.dart';
import '../model/ref.dart';
import '../model/rich_text.dart';
import '../model/script.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import '../model/todo.dart';
import '../model/todo_list.dart';
import '../ops/sheet_structure.dart';
import '../serialize/print_job.dart';
import '../serialize/serialized_block.dart';
import '../search/section_text.dart';
import 'dom.dart';
import '../formula/sheet_references.dart';

/// D32 §2.4's common base.
///
/// The family is named `Webwork<Type>ContentView` rather than
/// `Webwork<Type>View`, because the short form is the natural name for a
/// **widget** and the content-type packages own that space: `tom_webwork_calendars`
/// already declares a `WebworkCalendarView`, the D9 §7 editor. Two unrelated
/// things under one name is an ambiguous-import error for whoever consumes both,
/// which is exactly what happened. The script-facing names are unaffected — the
/// bridge registers these as `CalendarView`, `TodoView` and so on, which is the
/// spec's vocabulary and the one a script author reads.
abstract class WebworkContentView {
  WebworkContentView(this.section);

  /// The section this view projects. Live, never a snapshot.
  final WebworkSectionHandle section;

  /// The type's plain-text projection (D6 §1) — **the same one search indexes**.
  ///
  /// Sourced from the one S9 structural visitor rather than re-derived per
  /// view: a second projection is a second answer to "what does this section
  /// say", and the password rule in particular must not be restated anywhere a
  /// later edit could weaken it.
  String get plainText => webworkSectionPlainText(section.rawSection);

  @override
  String toString() => '$runtimeType(${section.id})';
}

/// The view for a section whose body a script has no typed surface for.
///
/// `container` has no body at all (children are `section.children`); a
/// `dataset`'s table is D25's and its editing surface is not in wave 1. Both
/// are answered with a view that says so, rather than with an absence that
/// would read as "this type has nothing in it".
class WebworkBodylessContentView extends WebworkContentView {
  WebworkBodylessContentView(super.section);
}

// ---------------------------------------------------------------------------
// text
// ---------------------------------------------------------------------------

/// One block of a `text` body, read-only (D6 §2.2).
class WebworkTextBlock {
  WebworkTextBlock(this.index, this._raw);

  /// Position in the body's block list.
  final int index;
  final Map<String, Object?> _raw;

  /// The D6 §2.2 block type (`paragraph`, `heading`, `webwork_embed`, …).
  String get type => _raw['type']?.toString() ?? WebworkBlockType.paragraph.wire;

  /// The block's stable id (D2 §4.1's anchor), or null for a block authored
  /// before ids were stamped.
  String? get id => _raw['id'] as String?;

  /// The block's own attributes map, as stored.
  Map<String, Object?> get attributes {
    final data = _raw['data'];
    return data is Map ? Map<String, Object?>.from(data) : const {};
  }

  /// The block's **undecorated** text.
  ///
  /// Through the D5 §7 projection, not a walk of its own — one flattening of a
  /// body, with two emitters over it. A block with children contributes theirs
  /// too, because a list item's sub-items are part of what it says.
  String get text => const WebworkRichTextCodec()
      .textLines({'blocks': [_raw]})
      .where((line) => line.isNotEmpty)
      .join('\n');

  /// The block as the §7 IR sees it — heading level, list state, inline runs.
  ///
  /// The structured read a script gets instead of the raw map: `spans` carries
  /// the D6 §2.3 attributes, so a script can tell a bold phrase from a link.
  List<WebworkSerializedBlock> get serialized =>
      const WebworkRichTextCodec().project({'blocks': [_raw]});

  Map<String, Object?> toMap() => Map<String, Object?>.from(_raw);
}

/// The `text` view (D32 §2.4).
///
/// **It carries no `EditorState`, and that is a limit rather than an
/// omission.** §2.5 specifies `TextView` over `appflowy_editor`'s public
/// `EditorState`/`Transaction` API; that package is Flutter-only and lives in
/// `tom_webwork_documents`, while this view must run in `tom_webwork_core` and,
/// at run time, inside a plain-Dart worker isolate with no Flutter binding.
/// There is no arrangement in which a script holds a live editor.
///
/// So the surface is the one a script can actually be given: the stored block
/// list, read as blocks and edited as blocks. It is strictly less than §2.5
/// asks for and it is honest about which part.
class WebworkTextContentView extends WebworkContentView {
  WebworkTextContentView(super.section);

  List<Map<String, Object?>> get _blocks {
    final raw = section.content['blocks'];
    if (raw is! List) return [];
    return [
      for (final block in raw)
        if (block is Map) Map<String, Object?>.from(block),
    ];
  }

  /// The body as the D5 §7 IR — the structured read.
  ///
  /// The same projection print, export and copy-with-formatting use, so a
  /// script sees the document the way every other consumer does.
  List<WebworkSerializedBlock> get serialized =>
      const WebworkRichTextCodec().project(section.content);

  /// The body's **undecorated** text, one entry per block — this section's
  /// own words only.
  ///
  /// An embedded section is not in it: an embed block carries a reference and
  /// no words, and the words it stands for belong to another section (which is
  /// also how the D2 §5.2 index counts them). For the section as a reader
  /// sees it, embeds included, read [expandedLines].
  List<String> get lines => const WebworkRichTextCodec()
      .textLines(section.content)
      .where((line) => line.isNotEmpty)
      .toList();

  /// [lines] joined with newlines — this section's own words.
  String get text => lines.join('\n');

  /// The words a reader of this section sees, one entry per block: its body
  /// with every embedded section expanded in place (D5 §7, the section's page
  /// — its sub-sections are pages of their own and not included).
  ///
  /// Read through `webworkRenderText`, the §8 entry point, so it is the same
  /// walk print and copy use. A reference that cannot be expanded — to a
  /// section that is not there, to a document that is not loaded, or in a
  /// cycle — is a **marker line** naming it, never a silent gap: a script
  /// must be able to tell that something is missing from the answer. In a run,
  /// the document is the run's replica, so an embed from another document
  /// reads as that marker.
  List<String> get expandedLines {
    final document = section.rawSection.document;
    if (document == null) return lines;
    return webworkRenderText(document: document, rootId: section.id).lines;
  }

  /// [expandedLines] joined with newlines.
  String get expandedText => expandedLines.join('\n');

  /// The body's blocks, in order.
  List<WebworkTextBlock> get blocks {
    final raw = _blocks;
    return [
      for (var i = 0; i < raw.length; i++) WebworkTextBlock(i, raw[i]),
    ];
  }

  void _store(List<Map<String, Object?>> blocks) =>
      section.setContent({...section.content, 'blocks': blocks});

  /// An id for a newly inserted block, unique within [blocks].
  ///
  /// **A block without one cannot be annotated.** A block id is the D2 §4.1
  /// anchor, and `Node.toJson` emits none — the editor mints a `nanoid(6)` on
  /// load and the C1 codec stamps it on the next write, so a block a *script*
  /// created would carry no id until somebody opened the section in the editor
  /// and saved it. A comment written against it in the meantime would anchor to
  /// nothing.
  ///
  /// The `s-` prefix is what makes collision impossible rather than unlikely:
  /// the editor's ids are bare nanoids, so a minted one cannot be mistaken for
  /// one, and the numeric tail is taken past the highest this body already
  /// carries. The *shape* is otherwise free — the codec restores whatever
  /// string it finds.
  static String _mintBlockId(List<Map<String, Object?>> blocks) {
    var highest = 0;
    for (final block in blocks) {
      final id = block['id'];
      if (id is! String || !id.startsWith('s-')) continue;
      final n = int.tryParse(id.substring(2));
      if (n != null && n > highest) highest = n;
    }
    return 's-${highest + 1}';
  }

  /// Inserts a block at [index] (append when it equals the length).
  ///
  /// [type] must be a D6 §2.2 block a wave-1 writer makes: S20 closes the set,
  /// so a name outside it — or a block D6 reserves for a later wave — is a
  /// [WebworkDomException] and the run fails, rather than a body the editor
  /// would then keep as an unknown block forever. The set is
  /// [WebworkBlockType]'s; nothing here lists it a second time.
  WebworkTextBlock insertBlock(
    int index,
    String type, {
    Map<String, Object?>? attributes,
    String? text,
  }) {
    final known = WebworkBlockType.tryParse(type);
    if (known == null || known.reserved) {
      throw WebworkDomException(
        '"$type" is not a block type a script may insert. The D6 §2.2 set '
        'is closed: ${[
          for (final t in WebworkBlockType.values)
            if (!t.reserved) t.wire,
        ].join(', ')}.',
      );
    }
    final blocks = _blocks;
    if (index < 0 || index > blocks.length) {
      throw WebworkDomException(
        'Block index $index is out of range for section ${section.id} '
        '(length ${blocks.length}).',
      );
    }
    final data = <String, Object?>{
      ...?attributes,
      if (text != null)
        'delta': [
          {'insert': text},
        ],
    };
    blocks.insert(index, {'type': type, 'id': _mintBlockId(blocks), 'data': data});
    _store(blocks);
    return WebworkTextBlock(index, blocks[index]);
  }

  void removeBlock(int index) {
    final blocks = _blocks;
    if (index < 0 || index >= blocks.length) {
      throw WebworkDomException(
        'Block index $index is out of range for section ${section.id} '
        '(length ${blocks.length}).',
      );
    }
    blocks.removeAt(index);
    _store(blocks);
  }

  /// Appends a paragraph — the commonest thing a script does to prose.
  ///
  /// Sugar over [insertBlock] and deliberately not a second write path: it
  /// exists because "append a paragraph" should not require a script author to
  /// know that the end of the list is `blocks.length`.
  WebworkTextBlock appendParagraph(String text) =>
      insertBlock(_blocks.length, WebworkBlockType.paragraph.wire, text: text);

  /// Replaces the text of the block at [index], **keeping its id**.
  ///
  /// The id is why this exists rather than leaving a caller to remove and
  /// re-insert. A block's id is the D2 §4.1 annotation anchor, so a
  /// remove-then-insert silently orphans every comment, todo and appointment
  /// attached to that paragraph — and looks like it worked. Everything else the
  /// block carries survives too, since only the delta is replaced.
  void setBlockText(int index, String text) {
    final blocks = _blocks;
    if (index < 0 || index >= blocks.length) {
      throw WebworkDomException(
        'Block index $index is out of range for section ${section.id} '
        '(length ${blocks.length}).',
      );
    }
    final block = blocks[index];
    final data = block['data'];
    block['data'] = <String, Object?>{
      if (data is Map) ...Map<String, Object?>.from(data),
      'delta': [
        {'insert': text},
      ],
    };
    _store(blocks);
  }

  /// Inserts the D6 §3 `webwork_embed` block pointing at [ref].
  void embedSection(int index, WebworkRef ref) => insertBlock(
        index,
        'webwork_embed',
        attributes: {'ref': ref.encode()},
      );
}

// ---------------------------------------------------------------------------
// spreadsheet
// ---------------------------------------------------------------------------

/// One cell of a sheet (D32 §2.4).
///
/// [value] is always the **computed** value (D7 §4) and is never written back:
/// there is no "set computed value" operation anywhere on this surface, which
/// is what keeps D7 §1.1's "computed values are never persisted" true for a
/// caller wave 1 cannot enumerate the operations of.
class WebworkCellHandle {
  WebworkCellHandle(this.address, this._cell, this._engine);

  /// A1 address (D7 §1.1).
  final String address;
  final FormulaCell? _cell;
  final SheetEngine _engine;

  /// Literal text, the `=formula` source, or the encoded `$ref` — whichever
  /// this cell holds. Empty for an empty cell.
  String get raw => switch (_cell?.kind) {
        FormulaCellKind.formula => _cell!.formula!,
        FormulaCellKind.embedded => _cell!.ref!.encode(),
        FormulaCellKind.value => '${_cell!.value ?? ''}',
        null => '',
      };

  /// The computed value (D7 §4) as a formula value — what the `formula`
  /// namespace takes, so a cell passed to it keeps its kind rather than being
  /// flattened first.
  FormulaValue get formulaValue =>
      _engine.valueOf(CellAddress.parse(address));

  /// The computed value (D7 §4) as plain Dart — a number, a string, a bool —
  /// or null for an empty cell, a section cell, or an error, which [error]
  /// names instead.
  ///
  /// The sealed [FormulaValue] stops here, at the script boundary: a script
  /// reads cells to compute with them in ordinary Dart, and a value it has to
  /// unwrap first is one it cannot add to anything.
  Object? get value => switch (formulaValue) {
        FormulaError() => null,
        final computed => formulaValueToDart(computed),
      };

  /// The formula source including its leading `=`, or null.
  String? get formula => _cell?.formula;

  /// The embedded section reference (D7 §5.2), or null.
  WebworkRef? get ref => _cell?.ref;

  /// One of the fixed D7 §4.3 error tokens, or null.
  ///
  /// Separate from [value] rather than encoded into it, because a formula that
  /// evaluated to `#REF!` and one that evaluated to nothing are different
  /// facts, and a script branching on `value == null` must not be told they are
  /// the same.
  String? get error => switch (formulaValue) {
        FormulaError(:final token) => token,
        _ => null,
      };

  @override
  String toString() => 'WebworkCellHandle($address)';
}

/// A rectangular range of cells (D32 §2.4) — the lowering target of D34 §2.
class WebworkRangeHandle extends Iterable<WebworkCellHandle> {
  WebworkRangeHandle(this._view, this.r1, this.c1, this.r2, this.c2);

  final WebworkSheetContentView _view;

  /// 0-based, inclusive at both ends.
  final int r1;
  final int c1;
  final int r2;
  final int c2;

  int get rowCount => r2 - r1 + 1;
  int get columnCount => c2 - c1 + 1;

  /// Computed values, row-major.
  List<List<Object?>> get values => [
        for (var r = r1; r <= r2; r++)
          [
            for (var c = c1; c <= c2; c++) _view.cellAt(r, c).value,
          ],
      ];

  @override
  Iterator<WebworkCellHandle> get iterator => [
        for (var r = r1; r <= r2; r++)
          for (var c = c1; c <= c2; c++) _view.cellAt(r, c),
      ].iterator;
}

/// The `spreadsheet` view (D32 §2.4).
class WebworkSheetContentView extends WebworkContentView {
  WebworkSheetContentView(super.section);

  static const _codec = WebworkSheetCodec();

  WebworkSheet get _sheet => _codec.sheetFromContent(section.content);

  /// A freshly built engine over the current body.
  ///
  /// Rebuilt per access rather than cached, because a view is a live projection
  /// and a script's own write between two reads must be visible in the second.
  /// The cost is a parse of the body's formulas, which is the same cost the
  /// grid pays when a section is opened.
  SheetEngine get _liveEngine => webworkSheetEngine(section.rawSection);

  /// Highest row number holding a cell, or 0 for an empty sheet.
  int get rowCount => _sheet.maxRow;

  /// Number of declared columns.
  int get columnCount => _sheet.columns.length;

  /// One cell by A1 address. Out of bounds is an **empty cell**, not an error
  /// (D32 §2.4) — a sheet has no bounds a read can fall outside of.
  WebworkCellHandle cell(String a1) {
    final address = CellAddress.parse(a1);
    final sheet = _sheet;
    return WebworkCellHandle(
      address.encode(),
      sheet.cells[address],
      _liveEngine,
    );
  }

  /// One cell by **0-based** row and column index.
  WebworkCellHandle cellAt(int row, int column) =>
      cell(CellAddress(column, row + 1).encode());

  /// A rectangular range by **0-based, inclusive** indices —
  /// `range(0, 0, 2, 2)` is A1:C3.
  ///
  /// The two coordinate systems are kept apart by parameter type on purpose
  /// (D32 §2.4): `cell` takes an A1 string and `range` takes integers, so
  /// mixing them is a compile error rather than an off-by-one.
  WebworkRangeHandle range(int r1, int c1, int r2, int c2) {
    if (r1 > r2 || c1 > c2 || r1 < 0 || c1 < 0) {
      throw WebworkDomException(
        'Range ($r1,$c1)-($r2,$c2) is not a rectangle with non-negative '
        'corners.',
      );
    }
    return WebworkRangeHandle(this, r1, c1, r2, c2);
  }

  void _store(WebworkSheet sheet) =>
      section.setContent(_codec.contentFromSheet(sheet));

  /// Writes a literal value, clearing any formula or embedded section.
  void setValue(String a1, Object? value) {
    final sheet = _sheet;
    sheet.cells[CellAddress.parse(a1)] = FormulaCell.value(value);
    _store(sheet);
  }

  /// Writes a D7 §2 formula source. The leading `=` is required and checked by
  /// the cell itself, so a missing one fails here rather than as a string
  /// literal three saves later.
  void setFormula(String a1, String source) {
    final sheet = _sheet;
    sheet.cells[CellAddress.parse(a1)] = FormulaCell.formula(source);
    _store(sheet);
  }

  /// Embeds a section in a cell (D7 §5.2).
  void embedSection(String a1, WebworkRef ref) {
    final sheet = _sheet;
    sheet.cells[CellAddress.parse(a1)] = FormulaCell.embedded(ref);
    _store(sheet);
  }

  void clearCell(String a1) {
    final sheet = _sheet;
    sheet.cells.remove(CellAddress.parse(a1));
    _store(sheet);
  }

  /// Inserts an empty row before the **0-based** row index [at] (row `at + 1`),
  /// with the full D7 §6 rewrite: cells below move down, every formula that
  /// read them — here and in the document's other sheets — still reads them,
  /// and the run's owner moves the annotation anchors with them.
  void insertRow(int at) =>
      section.applySheetShift(WebworkSheetShift.insertRows(at));

  /// Deletes the **0-based** row [at]. A reference to one of its cells becomes
  /// `#REF!` (D7 §2.2); a range through it narrows.
  void deleteRow(int at) =>
      section.applySheetShift(WebworkSheetShift.deleteRows(at));

  /// Inserts an empty column before the **0-based** column index [at]; widths
  /// move with their columns.
  void insertColumn(int at) =>
      section.applySheetShift(WebworkSheetShift.insertColumns(at));

  /// Deletes the **0-based** column [at].
  void deleteColumn(int at) =>
      section.applySheetShift(WebworkSheetShift.deleteColumns(at));

  /// The computed value of [a1] — a convenience over `cell(a1).value` that
  /// exists because it is what D34's lowered expressions read.
  Object? valueOf(String a1) => cell(a1).value;

  /// Every address holding a cell, sorted.
  List<String> get addresses {
    final keys = _sheet.cells.keys.toList()..sort();
    return [for (final key in keys) key.encode()];
  }

  /// The engine over the current body, for a caller that needs more than one
  /// value and would otherwise rebuild it per cell.
  SheetEngine get engine => _liveEngine;
}

// ---------------------------------------------------------------------------
// todo
// ---------------------------------------------------------------------------

/// The `todo` view (D32 §2.4).
///
/// Every mutator reads the list, edits it and writes the whole body back, which
/// is what D8 §3.3's write-through does and for the same reason: `updateContent`
/// is whole-body, so a read-modify-write is one mutation with one inverse
/// rather than three that a merge could interleave.
class WebworkTodoContentView extends WebworkContentView {
  WebworkTodoContentView(super.section);

  static const _codec = WebworkTodoCodec();

  WebworkTodoList get _list => _codec.listFromContent(section.content);

  void _store(WebworkTodoList list) =>
      section.setContent(_codec.contentFromList(list));

  /// The items, in stored order. Detached: editing one changes nothing until it
  /// is handed back through [update].
  ///
  /// Two things make that true, and it is worth being precise about which does
  /// the work. `_list` **re-parses the body on every access**, so the items a
  /// caller receives were never the document's to begin with; that is the
  /// guarantee today. The `copy()` is a second guard with no discriminator
  /// while the re-parse holds — removing it leaves the suite green — and it is
  /// kept because the re-parse is a *performance* property, and memoising it is
  /// the obvious optimisation for somebody who would have no way to know it was
  /// load-bearing.
  List<WebworkTodo> get items => [for (final item in _list.items) item.copy()];

  /// The item with [id], or null.
  WebworkTodo? item(String id) => _list.byId(id)?.copy();

  /// Appends an item, or inserts it at [index].
  WebworkTodo add({
    required String id,
    required String title,
    String? description,
    String status = 'not-started',
    String? priority,
    DateTime? due,
    String? estimate,
    List<String> tags = const [],
    int? index,
  }) {
    final list = _list;
    if (list.byId(id) != null) {
      throw WebworkDomException(
        'Section ${section.id} already has a todo item with id "$id".',
      );
    }
    // Created today, and completed today when it is added as completed — the
    // same facts a checklist row records (D8 §2.1). A script has no identity,
    // so `author` and `completed_by` stay absent.
    final today = DateTime.now();
    final item = WebworkTodo(
      id: id,
      title: title,
      description: description,
      priority: priority == null ? null : WebworkTodoPriority.fromWire(priority),
      due: due,
      estimate: estimate,
      tags: tags,
    )
      ..recordCreation(on: today)
      ..changeStatus(WebworkTodoStatus.fromWire(status), on: today);
    list.items.insert(index ?? list.items.length, item);
    _store(list);
    return item;
  }

  /// Sets [id]'s status. The status is a **string** — the one the document
  /// itself stores — because a script writes what it reads and the wire form is
  /// the only spelling both ends share.
  void setStatus(String id, String status) =>
      update(id, status: status);

  /// Ticks [id] to `completed`. The single most common thing a script does to a
  /// todo, spelled so it does not need the enum's wire name.
  void complete(String id) => setStatus(id, WebworkTodoStatus.completed.wire);

  /// Updates the named fields of [id]. Fields not named are left as they are;
  /// there is deliberately no "clear this field" spelling on this surface,
  /// because `null` already means "not named" and one symbol cannot mean both.
  void update(
    String id, {
    String? title,
    String? description,
    String? status,
    String? priority,
    DateTime? due,
    String? estimate,
    List<String>? tags,
  }) {
    final list = _list;
    final item = list.byId(id);
    if (item == null) {
      throw WebworkDomException(
        'Section ${section.id} has no todo item with id "$id".',
      );
    }
    if (title != null) item.title = title;
    if (description != null) item.description = description;
    if (status != null) {
      item.changeStatus(WebworkTodoStatus.fromWire(status), on: DateTime.now());
    }
    if (priority != null) item.priority = WebworkTodoPriority.fromWire(priority);
    if (due != null) item.due = due;
    if (estimate != null) item.estimate = estimate;
    if (tags != null) item.tags = List.of(tags);
    _store(list);
  }

  void remove(String id) {
    final list = _list;
    final before = list.items.length;
    list.items.removeWhere((item) => item.id == id);
    if (list.items.length == before) {
      throw WebworkDomException(
        'Section ${section.id} has no todo item with id "$id".',
      );
    }
    _store(list);
  }

  /// Moves an item within the list. Order is the display order (D8 §2.1), so
  /// this is a user-visible edit rather than a tidy.
  void reorder(int fromIndex, int toIndex) {
    final list = _list;
    if (fromIndex < 0 ||
        fromIndex >= list.items.length ||
        toIndex < 0 ||
        toIndex >= list.items.length) {
      throw WebworkDomException(
        'Todo indices ($fromIndex -> $toIndex) are out of range for section '
        '${section.id} (length ${list.items.length}).',
      );
    }
    final item = list.items.removeAt(fromIndex);
    list.items.insert(toIndex, item);
    _store(list);
  }
}

// ---------------------------------------------------------------------------
// kanban
// ---------------------------------------------------------------------------

/// The `kanban` view (D32 §2.4).
///
/// Columns have **no stable id** (D8 §5.1), so everything here is addressed by
/// index. That is the model's shape rather than this surface's choice, and a
/// script that renames a column keeps its position.
class WebworkKanbanContentView extends WebworkContentView {
  WebworkKanbanContentView(super.section);

  static const _codec = WebworkBoardCodec();

  WebworkBoard get _board => _codec.boardFromContent(section.content);

  void _store(WebworkBoard board) =>
      section.setContent(_codec.contentFromBoard(board));

  /// Column names, left to right.
  List<String> get columnNames =>
      [for (final column in _board.columns) column.name];

  int get columnCount => _board.columns.length;

  /// Whether the column at [index] is a manual one (D8 §5.1).
  bool isManualColumn(int index) => _columnAt(index).manual;

  /// The `match:` block of a condition column, as the map the body stores, or
  /// null for a manual column.
  Map<String, Object?>? matchOf(int index) => _columnAt(index).match?.toMap();

  /// The anchor references of a manual column, in display order.
  List<String> orderOf(int index) =>
      [for (final anchor in _columnAt(index).order) anchor.encode()];

  WebworkBoardColumn _columnAt(int index) {
    final columns = _board.columns;
    if (index < 0 || index >= columns.length) {
      throw WebworkDomException(
        'Column index $index is out of range for section ${section.id} '
        '(length ${columns.length}).',
      );
    }
    return columns[index];
  }

  void renameColumn(int index, String name) {
    final board = _board;
    _columnAt(index);
    board.columns[index].name = name;
    _store(board);
  }

  /// Moves a card between **manual** columns, or within one.
  ///
  /// Only manual columns, because a condition column's membership is derived
  /// from its `match:` and has no order to move a card into — D8 §7.1 turns a
  /// drop on a condition column into an *edit of the todo*, which a script
  /// makes directly through [WebworkTodoContentView] and which this surface therefore
  /// does not duplicate.
  void moveCard({
    required int fromColumn,
    required int fromIndex,
    required int toColumn,
    required int toIndex,
  }) {
    final board = _board;
    final from = _columnAt(fromColumn);
    final to = _columnAt(toColumn);
    if (!from.manual || !to.manual) {
      throw WebworkDomException(
        'moveCard works between manual columns only; a condition column\'s '
        'membership follows its match: block, so move a card into one by '
        'editing the todo it projects.',
      );
    }
    if (fromIndex < 0 || fromIndex >= from.order.length) {
      throw WebworkDomException(
        'Card index $fromIndex is out of range for column $fromColumn '
        '(length ${from.order.length}).',
      );
    }
    final anchor = board.columns[fromColumn].order.removeAt(fromIndex);
    final target = board.columns[toColumn].order;
    target.insert(toIndex.clamp(0, target.length), anchor);
    _store(board);
  }
}

// ---------------------------------------------------------------------------
// calendar
// ---------------------------------------------------------------------------

/// The `calendar` view (D32 §2.4).
///
/// Times are **UTC**, as the model stores them (D9 §3.2). The local-display
/// conversion is a UI boundary and lives in `tom_webwork_calendars`; a script
/// that saw local times would be a second place that boundary is decided, and
/// the one place a sync job and an agent must agree is the stored instant.
class WebworkCalendarContentView extends WebworkContentView {
  WebworkCalendarContentView(super.section);

  static const _codec = WebworkCalendarCodec();

  List<CalendarAppointment> get _appointments =>
      _codec.appointmentsFromContent(section.content);

  void _store(List<CalendarAppointment> appointments) =>
      section.setContent(_codec.contentFromAppointments(appointments));

  /// The appointments this calendar's own body holds, sorted as stored.
  ///
  /// The D9 §6.1 sidecar appointments are **not** here: they live in the
  /// collaboration store, which is not part of the document a run is scoped to.
  List<CalendarAppointment> get appointments => _appointments;

  CalendarAppointment? appointment(String id) {
    for (final appointment in _appointments) {
      if (appointment.id == id) return appointment;
    }
    return null;
  }

  CalendarAppointment add({
    required String id,
    required String title,
    required DateTime start,
    required DateTime end,
    bool allDay = false,
    String? description,
    String? location,
  }) {
    final appointments = _appointments;
    if (appointments.any((a) => a.id == id)) {
      throw WebworkDomException(
        'Section ${section.id} already has an appointment with id "$id".',
      );
    }
    final appointment = CalendarAppointment(
      id: id,
      title: title,
      start: start,
      end: end,
      allDay: allDay,
      description: description,
      location: location,
    );
    appointments.add(appointment);
    _store(appointments);
    return appointment;
  }

  /// Updates the named fields of [id]. `start`/`end` move together or alone;
  /// the model rejects an end before its start, here as everywhere.
  void update(
    String id, {
    String? title,
    String? description,
    String? location,
    DateTime? start,
    DateTime? end,
  }) {
    final appointments = _appointments;
    final index = appointments.indexWhere((a) => a.id == id);
    if (index < 0) {
      throw WebworkDomException(
        'Section ${section.id} has no appointment with id "$id".',
      );
    }
    final current = appointments[index];
    appointments[index] = CalendarAppointment(
      id: current.id,
      title: title ?? current.title,
      start: start ?? current.start,
      end: end ?? current.end,
      allDay: current.allDay,
      description: description ?? current.description,
      location: location ?? current.location,
      createdIn: current.createdIn,
      recurrence: current.recurrence,
      exceptions: current.exceptions,
    );
    _store(appointments);
  }

  void remove(String id) {
    final appointments = _appointments;
    final before = appointments.length;
    appointments.removeWhere((a) => a.id == id);
    if (appointments.length == before) {
      throw WebworkDomException(
        'Section ${section.id} has no appointment with id "$id".',
      );
    }
    _store(appointments);
  }
}

// ---------------------------------------------------------------------------
// password
// ---------------------------------------------------------------------------

/// The `password` view (D32 §2.4) — deliberately thin.
///
/// **No member returns a field value, under any profile.** Two things hold it,
/// neither of them a check in this class. Inside a run, the isolate snapshot is
/// encoded through `WebworkSectionCodec`, which withholds a password body
/// entirely (format §7.6), so there is no value to return. On every DOM, the
/// section handle's own `content` and `rawSection` withhold the body through
/// the one S9 predicate, so a host-side DOM over a loaded document shows a
/// script no more than a run does. [fieldNames] reports what the body actually
/// carries — keys, never values — and is empty inside a run, instead of naming
/// fields that are not there.
///
/// [plainText] is the Title only (D32 §2.4, the D2 §5.2 rule): the one S9
/// visitor gives a password section no body text, and what remains is the
/// headline, which is what this view's whole surface is.
///
/// See D32 §5 for why this is a *surface-shape* decision and explicitly not a
/// containment claim.
class WebworkPasswordContentView extends WebworkContentView {
  WebworkPasswordContentView(super.section);

  /// The entry's title — the section headline, which is the whole of what this
  /// view exposes.
  String get title => section.headline;

  /// Which fields the body carries — **names, never values**.
  ///
  /// Read from the model section, because the handle's own `content` and
  /// `rawSection` withhold a password body on every DOM (§2.4 / §5): this is
  /// the one reader that may look, and it returns keys only. Empty inside a
  /// script run, because the snapshot carries no password body at all — the
  /// exclusion there is the shape of the data, not a rule this getter applies.
  Set<String> get fieldNames =>
      section.modelSection.content.keys.toSet();

  /// Always true. A password section has no unprotected mode.
  bool get isProtected => true;

  /// The Title, and nothing else (D32 §2.4). The body's own projection — the
  /// S9 visitor's — is empty for a password section, so the Title is all
  /// there is to say.
  @override
  String get plainText => title;
}

// ---------------------------------------------------------------------------
// script
// ---------------------------------------------------------------------------

/// The `script` view (D33 §2 / D32 §2.4).
///
/// **There is no `run()`.** A script cannot start a script: the host that owns
/// running lives in `tom_webwork_scripts`, on the other side of the isolate
/// boundary from the interpreter, and nothing inside a run holds one. That is a
/// consequence of the execution model rather than a permission — and it is the
/// same shape as D32 §4.3's block on agent→script→agent recursion, reached from
/// a different direction.
class WebworkScriptContentView extends WebworkContentView {
  WebworkScriptContentView(super.section);

  static const _codec = WebworkScriptCodec();

  WebworkScript get _script => _codec.scriptFromContent(section.content);

  /// The source text (D33 §2).
  String get source => _script.source;

  /// The language, `dart` unless the body says otherwise.
  String get language => _script.language;

  set source(String value) => section.setContent(
        _codec.contentFromScript(
          WebworkScript(language: _script.language, source: value),
        ),
      );
}

// ---------------------------------------------------------------------------
// dataset
// ---------------------------------------------------------------------------

/// The `dataset` view (D25 §2.1), read-only in wave 1.
///
/// D32 §2.4's table predates D25, so this type has no row in it; the dispatch
/// below is total over the enum, which is what surfaced the gap. Reading is
/// implemented because the search extractor and the §7 projection already read
/// the same table; **writing is not**, because a dataset's editing surface —
/// property kinds, relations, rollups — is D25's and is not in wave 1. A script
/// that needs to write one writes the body through `setContent`, which is the
/// unsweetened route that exists for exactly this case.
class WebworkDatasetContentView extends WebworkContentView {
  WebworkDatasetContentView(super.section);

  WebworkDataset get _dataset => WebworkDataset.fromSection(section.rawSection);

  /// Declared property names, in order.
  List<String> get columnNames =>
      [for (final property in _dataset.schema) property.name];

  /// Stored records, each as a property-name → value map. Empty for a §2.3
  /// section-backed dataset, whose rows live in the sections it selects.
  List<Map<String, Object?>> get rows => [
        for (final record in _dataset.records)
          Map<String, Object?>.from(record.values),
      ];

  /// Whether the body matches D25 §2.1 at all. A malformed dataset reads as
  /// empty here, and this is the only way to tell that from an empty one.
  bool get wellFormed => _dataset.wellFormed;

  /// Whether the rows are declared by a §2.3 `source` query rather than stored.
  bool get sectionBacked => _dataset.sectionBacked;
}

// ---------------------------------------------------------------------------
// the dispatch
// ---------------------------------------------------------------------------

/// The per-type view constructors, **total over `WebworkSectionType.values`**.
///
/// Listed rather than switched so the totality can be asserted as a fact about
/// the map instead of trusted as a property of a `switch` somebody might add a
/// `default:` to.
final Map<WebworkSectionType,
        WebworkContentView Function(WebworkSectionHandle)>
    webworkContentViewBuilders = {
  WebworkSectionType.text: WebworkTextContentView.new,
  WebworkSectionType.spreadsheet: WebworkSheetContentView.new,
  WebworkSectionType.todo: WebworkTodoContentView.new,
  WebworkSectionType.kanban: WebworkKanbanContentView.new,
  WebworkSectionType.calendar: WebworkCalendarContentView.new,
  WebworkSectionType.password: WebworkPasswordContentView.new,
  WebworkSectionType.script: WebworkScriptContentView.new,
  WebworkSectionType.dataset: WebworkDatasetContentView.new,
  WebworkSectionType.container: WebworkBodylessContentView.new,
  // An opaque section (D6 §1): a body this build cannot read is shown as
  // none, and the section stays readable by its headline and type name.
  WebworkSectionType.unknown: WebworkBodylessContentView.new,
};

/// The typed view of [section].
///
/// Raises rather than returning null for an unregistered type: a missing view
/// would otherwise be answered with a bodyless one, which reads exactly like a
/// section that has no body — the failure mode the §5.2 extractors and the §7
/// projections were each fixed for.
WebworkContentView webworkContentViewFor(WebworkSectionHandle section) {
  final build = webworkContentViewBuilders[section.type];
  if (build == null) {
    throw StateError(
      'No content view is registered for section type '
      '"${section.type.name}". The table in content_views.dart is total over '
      'WebworkSectionType.values; a new type is a hole there, not a silent '
      'no-op.',
    );
  }
  return build(section);
}
