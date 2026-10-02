/// Which sub-unit ids of a section a D2 §4.1 **block anchor** may name.
///
/// D11 §7.2 and D2 §4.2 both forbid deleting an annotation whose anchor no
/// longer resolves — it must degrade in *presentation*. That rule is
/// unenforceable without an answer to "does this anchor still resolve", and the
/// only place that answer can live is here: the panel that renders the
/// degradation is in `tom_webwork_ui`, which may not depend on the content-type
/// packages (seam S26), and the D11 merge in this package needs the same
/// answer.
///
/// Like the [WebworkSectionTextExtractor] set next door, this reads the
/// **format-defined raw `content` maps** (D1 §7) rather than importing
/// `tom_webwork_documents`/`_spreadsheets`/`_calendars`. Same reason, same
/// consequence: a body that is mid-edit or slightly malformed yields fewer
/// anchors rather than throwing, because an exception here would degrade a
/// whole panel over one bad block.
///
/// The map is **total over `WebworkSectionType.values`** — a new section type
/// must state what it anchors, and stating "nothing" is a decision rather than
/// an omission. Three types deliberately anchor nothing:
///
/// * `container` has no body of its own;
/// * `kanban` columns have **no stable id** (D8 §5.2), so there is nothing an
///   anchor could survive a rename against;
/// * `password` is excluded by D11 §8 / D10 §7 — a password section takes
///   section-level annotations only, and an anchorable field id would be the
///   first step toward quoting a field's contents.
library;

import 'section.dart';

/// The anchorable sub-unit ids of one section's body.
typedef WebworkSectionAnchorExtractor = Set<String> Function(
    WebworkSection section);

/// The default per-type anchor extractors. See the library doc for why three
/// types return the empty set.
Map<WebworkSectionType, WebworkSectionAnchorExtractor>
    webworkDefaultSectionAnchorExtractors() => {
          WebworkSectionType.text: _textBlocks,
          WebworkSectionType.spreadsheet: _spreadsheetCells,
          WebworkSectionType.todo: _todoItems,
          WebworkSectionType.calendar: _calendarAppointments,
          WebworkSectionType.script: _none,
          WebworkSectionType.kanban: _none,
          WebworkSectionType.container: _none,
          WebworkSectionType.password: _none,
        };

/// The ids a block anchor on [section] may name, using the default extractors.
///
/// An anchor is orphaned exactly when it is absent from this set — including
/// for the types that anchor nothing, where *every* block anchor is orphaned
/// and will therefore render degraded rather than disappear.
Set<String> webworkSectionAnchors(WebworkSection section) =>
    (webworkDefaultSectionAnchorExtractors()[section.type] ?? _none)(section);

Set<String> _none(WebworkSection section) => const {};

/// Text: every block id in the `appflowy-doc/1` block tree (`content.blocks`),
/// walked recursively so a nested block is as anchorable as a top-level one.
Set<String> _textBlocks(WebworkSection section) {
  final ids = <String>{};
  void walk(Object? node) {
    if (node is Map) {
      final id = node['id'];
      if (id is String && id.isNotEmpty) ids.add(id);
      walk(node['children']);
    } else if (node is List) {
      for (final item in node) {
        walk(item);
      }
    }
  }

  walk(section.content['blocks']);
  return ids;
}

/// Spreadsheet: the cell keys themselves (`content.cells`), which are the A1
/// references D7 addresses a cell by.
Set<String> _spreadsheetCells(WebworkSection section) {
  final cells = section.content['cells'];
  if (cells is! Map) return const {};
  return {
    for (final key in cells.keys)
      if (key is String && key.isNotEmpty) key,
  };
}

/// Todo: the item uuids (`content.items[].id`) — the same ids a D8 §5.4 board
/// anchor qualifies a section with.
Set<String> _todoItems(WebworkSection section) => _idsOf(section, 'items');

/// Calendar: the appointment uuids (`content.appointments[].id`).
Set<String> _calendarAppointments(WebworkSection section) =>
    _idsOf(section, 'appointments');

Set<String> _idsOf(WebworkSection section, String key) {
  final list = section.content[key];
  if (list is! List) return const {};
  return {
    for (final item in list)
      if (item is Map && item['id'] is String && (item['id'] as String).isNotEmpty)
        item['id'] as String,
  };
}
