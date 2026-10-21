/// D7 §2.3 — how a spreadsheet section's formulas reach other spreadsheets.
///
/// The engine is `tom_core_formula`'s and knows nothing of documents: a quoted
/// reference reaches it as a string and is resolved through a
/// [FormulaReferenceResolver]. This is Webwork's: a reference is a D1 §4
/// unified reference, resolved from the document that holds it (a locator is
/// relative to that document, format spec §4.1), and the sheet it names is a
/// `spreadsheet` section whose cells the §5.3 codec reads.
library;

import 'package:tom_core_formula/tom_core_formula.dart';

import '../model/document.dart';
import '../model/errors.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../model/sheet.dart';

/// Resolves the D7 §2.3 references written in a section of [document],
/// through [documents] for a reference into another document.
///
/// A reference names a section by id; an internal one (`#<uuid>`) is local.
/// It resolves only to a `spreadsheet` section, whose own references then
/// resolve from **its** document. A section no document holds resolves
/// nothing, and a body the codec refuses reads as `#REF!` throughout.
final class WebworkSheetReferences implements FormulaReferenceResolver {
  /// The document the references are written in; null resolves nothing.
  final WebworkDocument? document;

  /// What a reference into another document is resolved through.
  final WebworkDocumentResolver documents;

  const WebworkSheetReferences(
    this.document, {
    this.documents = const WebworkNoExternalDocuments(),
  });

  @override
  FormulaSheetName? nameOf(String reference) {
    final ref = _parse(reference);
    return ref == null
        ? null
        : FormulaSheetName(ref.sectionId, local: ref.isInternal);
  }

  @override
  FormulaSheetTarget? resolve(String reference) {
    final ref = _parse(reference);
    final holder = document;
    if (ref == null || holder == null) return null;
    final section = holder.resolveRef(ref, resolver: documents);
    if (section == null || section.type != WebworkSectionType.spreadsheet) {
      return null;
    }
    final home = section.document;
    return FormulaSheetTarget(
      id: section.id,
      references: home == null || identical(home, holder)
          ? this
          : WebworkSheetReferences(home, documents: documents),
      cells: () => _cellsOf(section),
    );
  }

  static Map<CellAddress, FormulaCell>? _cellsOf(WebworkSection section) {
    try {
      return const WebworkSheetCodec().sheetFromSection(section).cells;
    } on WebworkFormatException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static WebworkRef? _parse(String reference) {
    try {
      return WebworkRef.parse(reference);
    } on FormatException {
      return null;
    }
  }
}

/// The engine over a `spreadsheet` [section]'s body, resolving its D7 §2.3
/// references from the section's own document and [resolver].
///
/// [sheet], when given, is the body already read: the engine then computes
/// over **its** cells map, so an edit made through the engine is in [sheet]
/// too — which is what an editor that stores [sheet] afterwards relies on.
SheetEngine webworkSheetEngine(
  WebworkSection section, {
  WebworkSheet? sheet,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  FormulaEvaluationBackend? backend,
}) => SheetEngine(
  (sheet ?? const WebworkSheetCodec().sheetFromSection(section)).cells,
  selfId: section.id,
  references: WebworkSheetReferences(section.document, documents: resolver),
  backend: backend,
);
