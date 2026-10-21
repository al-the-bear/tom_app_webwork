/// D7 §2.3 / §4.1 across sheets: the engines of every loaded spreadsheet,
/// and an edit in one recalculating the dependents in every other that reads
/// it.
///
/// A [SheetEngine] indexes the `(sectionId, address)` pairs its formulas read
/// in other sheets, but an engine only hears about its own edits. Carrying an
/// edit to the sheets that read the edited cell needs somebody who holds them
/// all, and that is this registry: one engine per `spreadsheet` section of
/// every document it follows, kept current from each document's D2 §8.2 change
/// stream. It is in core, not in the shell, so a headless caller — a script
/// run, an agent tool, an export — recalculates exactly as the editor does;
/// the shell owns one instance and feeds it its open documents.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'dart:async';
import 'dart:collection';

import '../model/change_event.dart';
import '../model/document.dart';
import '../model/errors.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import 'sheet_references.dart';

/// Cells of one sheet whose value changed because a sheet they read changed.
final class WebworkSheetRecalculation {
  /// The document the recalculated sheet is in.
  final WebworkDocument document;

  /// The recalculated sheet's section id.
  final String sectionId;

  /// The cells whose value changed.
  final Set<CellAddress> addresses;

  const WebworkSheetRecalculation(this.document, this.sectionId, this.addresses);

  @override
  String toString() =>
      'WebworkSheetRecalculation($sectionId, ${addresses.toList()..sort()})';
}

/// The registry of [SheetEngine]s per followed document.
///
/// **How an edit travels.** The §8.2 stream is synchronous and fires after the
/// mutation is applied, so when a sheet's body changes the registry brings
/// that sheet's engine in line with what is now stored
/// ([SheetEngine.synchronize]) — which is nothing at all when the edit was
/// made *through* the engine, as the grid makes it — and takes the cells whose
/// value changed. Every other engine then recalculates the cells that read
/// one of them ([SheetEngine.recalculateReaders]), and the cells **those**
/// changed travel on in turn, so a chain of sheets converges in one call.
/// Each engine reads another sheet from its stored body, never from that
/// sheet's engine, so a value is a function of the stored bodies alone: a
/// second visit to a cell recomputes what the first did, reports no change,
/// and the walk ends — across a cross-section cycle too.
///
/// [recalculated] reports what the walk changed, per sheet. It never reports
/// the edited sheet's own cells: whoever edited it knows, and the §8.2 event
/// already says so.
///
/// A section reached in a document this registry does not follow is read
/// through [resolver] like any other reference, and a change there is not
/// heard — a document that is not open is not being edited.
class WebworkSheetEngines {
  /// [resolver] is how a §2.3 reference into another document finds it — the
  /// shell's open set. [backend] defaults to the process's one.
  WebworkSheetEngines({
    this.resolver = const WebworkNoExternalDocuments(),
    FormulaEvaluationBackend? backend,
  }) : backend = backend ?? formulaBackend;

  final WebworkDocumentResolver resolver;
  final FormulaEvaluationBackend backend;

  static const _codec = WebworkSheetCodec();

  final Map<String, _Followed> _followed = {};

  final StreamController<WebworkSheetRecalculation> _recalculated =
      StreamController<WebworkSheetRecalculation>.broadcast(sync: true);

  /// Synchronous, in the order the walk visits the sheets.
  Stream<WebworkSheetRecalculation> get recalculated => _recalculated.stream;

  /// Follows [document] under [locator]: an engine per `spreadsheet` section,
  /// kept current from its §8.2 stream. Replaces whatever was followed under
  /// [locator] before; following the same document again is a no-op.
  ///
  /// A sheet elsewhere that reads one of these sections may have been reading
  /// `#REF!` until now, so they are recalculated.
  void follow(String locator, WebworkDocument document) {
    final existing = _followed[locator];
    if (existing != null && identical(existing.document, document)) return;
    final departed = existing == null ? const <String>[] : _drop(locator);
    final followed = _Followed(document);
    _followed[locator] = followed;
    for (final section in document.sections.values) {
      if (section.type != WebworkSectionType.spreadsheet) continue;
      final entry = _build(section);
      if (entry != null) followed.engines[section.id] = entry;
    }
    followed.subscription =
        document.changes.listen((event) => _onChange(followed, event));
    _propagate({
      for (final id in departed) id: null,
      for (final id in followed.engines.keys) id: null,
    });
  }

  /// Stops following the document under [locator]; the sheets that read its
  /// sections are recalculated against what is still there.
  void unfollow(String locator) {
    if (!_followed.containsKey(locator)) return;
    _propagate({for (final id in _drop(locator)) id: null});
  }

  /// The engine of [section], or null when its document is not followed or
  /// it is not a spreadsheet whose body parses.
  SheetEngine? engineFor(WebworkSection section) {
    final document = section.document;
    if (document == null) return null;
    for (final followed in _followed.values) {
      if (!identical(followed.document, document)) continue;
      final entry = followed.engines[section.id];
      if (entry != null && identical(entry.section, section)) {
        return entry.engine;
      }
    }
    return null;
  }

  /// The body [engineFor]'s engine computes over — the same cells map, with
  /// the columns and rows a viewer draws — or null when there is no engine.
  WebworkSheet? sheetFor(WebworkSection section) {
    final document = section.document;
    if (document == null) return null;
    for (final followed in _followed.values) {
      if (!identical(followed.document, document)) continue;
      final entry = followed.engines[section.id];
      if (entry != null && identical(entry.section, section)) {
        return entry.sheet;
      }
    }
    return null;
  }

  /// Every engine, for inspection.
  Iterable<SheetEngine> get engines => [
        for (final followed in _followed.values)
          for (final entry in followed.engines.values) entry.engine,
      ];

  /// Cancels every subscription and closes [recalculated].
  void dispose() {
    for (final locator in _followed.keys.toList()) {
      _drop(locator);
    }
    unawaited(_recalculated.close());
  }

  /// Removes [locator]'s document and returns its sheets' ids.
  List<String> _drop(String locator) {
    final followed = _followed.remove(locator);
    if (followed == null) return const [];
    unawaited(followed.subscription?.cancel());
    return followed.engines.keys.toList();
  }

  _Entry? _build(WebworkSection section) {
    try {
      final sheet = _codec.sheetFromSection(section);
      return _Entry(
        section,
        sheet,
        webworkSheetEngine(
          section,
          sheet: sheet,
          resolver: resolver,
          backend: backend,
        ),
      );
    } on WebworkFormatException {
      // A body that does not parse has no engine; whoever opens it is told why.
      return null;
    } on FormatException {
      return null;
    }
  }

  void _onChange(_Followed followed, WebworkChangeEvent event) {
    if (!event.isSectionScoped) return;
    final id = event.sectionId;
    if (id == null) return;
    final section = followed.document.sections[id];
    final entry = followed.engines[id];
    if (section == null || section.type != WebworkSectionType.spreadsheet) {
      if (followed.engines.remove(id) != null) _propagate({id: null});
      return;
    }
    if (entry == null || !identical(entry.section, section)) {
      _rebuild(followed, section);
      return;
    }
    if (event.kind != WebworkChangeKind.contentChanged) return;
    final WebworkSheet fresh;
    try {
      fresh = _codec.sheetFromSection(section);
    } on WebworkFormatException {
      followed.engines.remove(id);
      _propagate({id: null});
      return;
    } on FormatException {
      followed.engines.remove(id);
      _propagate({id: null});
      return;
    }
    final engine = entry.engine;
    if (!_sameLayout(entry.sheet, fresh)) {
      // A D7 §6 row or column operation, or a width — the engine's sheet is
      // what a viewer draws its columns from, so it is replaced, not patched.
      _rebuild(followed, section);
      return;
    }
    final changed = engine.synchronize(fresh.cells);
    if (changed.isNotEmpty) _propagate({id: changed});
  }

  void _rebuild(_Followed followed, WebworkSection section) {
    final entry = _build(section);
    if (entry == null) {
      followed.engines.remove(section.id);
    } else {
      followed.engines[section.id] = entry;
    }
    _propagate({section.id: null});
  }

  /// Carries [initial] — section id → its changed cells, or null for "any" —
  /// to every engine that reads them, and on from there.
  void _propagate(Map<String, Set<CellAddress>?> initial) {
    final pending = Queue<(String, Set<CellAddress>?)>.of([
      for (final MapEntry(:key, :value) in initial.entries) (key, value),
    ]);
    while (pending.isNotEmpty) {
      final (sectionId, addresses) = pending.removeFirst();
      for (final followed in _followed.values) {
        for (final MapEntry(key: readerId, value: entry)
            in followed.engines.entries.toList()) {
          // A sheet's own cells were settled by its own engine.
          if (readerId == sectionId) continue;
          final changed =
              entry.engine.recalculateReaders(sectionId, addresses);
          if (changed.isEmpty) continue;
          _recalculated.add(
            WebworkSheetRecalculation(followed.document, readerId, changed),
          );
          pending.add((readerId, changed));
        }
      }
    }
  }

  static bool _sameLayout(WebworkSheet a, WebworkSheet b) {
    if (a.columns.length != b.columns.length || a.rows.length != b.rows.length) {
      return false;
    }
    for (var i = 0; i < a.columns.length; i++) {
      if (a.columns[i].key != b.columns[i].key ||
          a.columns[i].width != b.columns[i].width) {
        return false;
      }
    }
    for (var i = 0; i < a.rows.length; i++) {
      if (a.rows[i].row != b.rows[i].row ||
          a.rows[i].height != b.rows[i].height) {
        return false;
      }
    }
    return true;
  }
}

final class _Followed {
  _Followed(this.document);

  final WebworkDocument document;
  final Map<String, _Entry> engines = {};
  StreamSubscription<WebworkChangeEvent>? subscription;
}

final class _Entry {
  _Entry(this.section, this.sheet, this.engine);

  final WebworkSection section;

  /// The body [engine] computes over: its cells map is the engine's.
  final WebworkSheet sheet;
  final SheetEngine engine;
}
