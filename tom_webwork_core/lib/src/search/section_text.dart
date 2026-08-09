import '../model/section.dart';

/// Extracts the plain, searchable text of a section's body (spec_core_model
/// §5.2). Returns the flattened text **without** the headline — the headline is
/// indexed separately by [WebworkSearch].
///
/// Extractors read the format-defined raw `content` maps directly (format spec
/// §7). They deliberately do **not** import the Flutter content-type packages:
/// `tom_webwork_core` is plain Dart and must not depend on
/// `tom_webwork_documents`/`_spreadsheets`/`_calendars`. Consumers MAY override
/// a type's extractor (e.g. to reuse a richer content-type projection) by
/// passing a custom map to [WebworkSearch].
typedef WebworkSectionTextExtractor = String Function(WebworkSection section);

/// The default per-type text extractors. Password and container sections
/// contribute no body text (only their headline is indexed); passwords MUST
/// never expose UserName/Password/URL to the index.
Map<WebworkSectionType, WebworkSectionTextExtractor>
    defaultSectionTextExtractors() => {
          WebworkSectionType.text: _extractText,
          WebworkSectionType.spreadsheet: _extractSpreadsheet,
          WebworkSectionType.todo: _extractTodo,
          WebworkSectionType.kanban: _extractKanban,
          WebworkSectionType.calendar: _extractCalendar,
          WebworkSectionType.container: _extractNone,
          WebworkSectionType.password: _extractNone,
        };

String _extractNone(WebworkSection section) => '';

/// The plain text of a section body, or of the single anchorable sub-unit named
/// by [blockId] (D2 §4.1).
///
/// This is the projection the D11 §8 annotation panel quotes from, and it is
/// here rather than in the panel for the reason the extractors above are here:
/// reading the raw `content` maps is the only way to project *any* section type
/// from a package that may not depend on the content-type packages.
///
/// It also makes the D10 §7 rule structural rather than presentational. A
/// password section's extractor is [_extractNone], so this returns the empty
/// string for one no matter what is asked of it — hiding the quote affordance in
/// the panel is then the second guarantee, not the only one.
///
/// An unresolvable [blockId] yields the empty string rather than falling back to
/// the whole section: quoting the entire body when the quoted block has been
/// deleted would put text in a comment that the user never selected.
String webworkSectionPlainText(WebworkSection section, {String? blockId}) {
  if (blockId == null) {
    final extractor = defaultSectionTextExtractors()[section.type];
    return extractor == null ? '' : extractor(section);
  }
  return switch (section.type) {
    WebworkSectionType.text => _textBlockRun(section, blockId),
    WebworkSectionType.spreadsheet => _cellText(section, blockId),
    WebworkSectionType.todo => _listEntryText(section, 'items', blockId,
        const ['title', 'description']),
    WebworkSectionType.calendar => _listEntryText(section, 'appointments',
        blockId, const ['title', 'description', 'location']),
    _ => '',
  };
}

/// Text: the delta runs of the block with [blockId] and of its descendants.
String _textBlockRun(WebworkSection section, String blockId) {
  Object? find(Object? node) {
    if (node is Map) {
      if (node['id'] == blockId) return node;
      return find(node['children']);
    }
    if (node is List) {
      for (final item in node) {
        final hit = find(item);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  final block = find(section.content['blocks']);
  if (block == null) return '';
  final runs = <String>[];
  void walk(Object? node) {
    if (node is Map) {
      for (final entry in node.entries) {
        if (entry.key == 'insert' && entry.value is String) {
          runs.add(entry.value as String);
        } else {
          walk(entry.value);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        walk(item);
      }
    }
  }

  walk(block);
  return runs.join(' ');
}

String _cellText(WebworkSection section, String cellRef) {
  final cells = section.content['cells'];
  if (cells is! Map) return '';
  final cell = cells[cellRef];
  if (cell is! Map) return '';
  final value = cell['value'];
  if (value != null) return '$value';
  final formula = cell['formula'];
  return formula is String ? formula : '';
}

String _listEntryText(
    WebworkSection section, String key, String id, List<String> fields) {
  final list = section.content[key];
  if (list is! List) return '';
  for (final entry in list) {
    if (entry is! Map || entry['id'] != id) continue;
    return [
      for (final field in fields)
        if (entry[field] is String) entry[field] as String,
    ].join(' ');
  }
  return '';
}

/// Text: all delta text runs of all blocks (`content.blocks` in the
/// `appflowy-doc/1` dialect). Collects every string `insert` value found
/// anywhere in the block tree; embed/object inserts (non-string) are skipped.
String _extractText(WebworkSection section) {
  final runs = <String>[];
  void walk(Object? node) {
    if (node is Map) {
      for (final entry in node.entries) {
        if (entry.key == 'insert' && entry.value is String) {
          runs.add(entry.value as String);
        } else {
          walk(entry.value);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        walk(item);
      }
    }
  }

  walk(section.content['blocks']);
  return runs.join(' ');
}

/// Spreadsheet: cell values and formula source strings (`content.cells`).
/// `$ref` cells contribute nothing (the referenced section is indexed on its
/// own).
String _extractSpreadsheet(WebworkSection section) {
  final cells = section.content['cells'];
  if (cells is! Map) return '';
  final parts = <String>[];
  for (final cell in cells.values) {
    if (cell is! Map) continue;
    final value = cell['value'];
    if (value != null) parts.add('$value');
    final formula = cell['formula'];
    if (formula is String) parts.add(formula);
  }
  return parts.join(' ');
}

/// Todo: the title of each item (`content.items[].title`) — D8 §3.1 indexes
/// item titles and the section headline, not the other facets.
///
/// This reads the raw body rather than going through [WebworkTodoCodec] on
/// purpose: an indexer must stay lenient. The codec is a validating wire
/// boundary and throws on a malformed item, which is right on load and wrong
/// while building a search index over sections that may be mid-edit.
String _extractTodo(WebworkSection section) {
  final items = section.content['items'];
  if (items is! List) return '';
  final parts = <String>[];
  for (final item in items) {
    if (item is Map && item['title'] is String) {
      parts.add(item['title'] as String);
    }
  }
  return parts.join(' ');
}

/// Kanban: column names (`content.columns[].name`).
String _extractKanban(WebworkSection section) {
  final columns = section.content['columns'];
  if (columns is! List) return '';
  final parts = <String>[];
  for (final column in columns) {
    if (column is Map && column['name'] is String) {
      parts.add(column['name'] as String);
    }
  }
  return parts.join(' ');
}

/// Calendar: appointment titles, descriptions, and locations
/// (`content.appointments[]`).
String _extractCalendar(WebworkSection section) {
  final appointments = section.content['appointments'];
  if (appointments is! List) return '';
  final parts = <String>[];
  for (final appointment in appointments) {
    if (appointment is! Map) continue;
    for (final key in const ['title', 'description', 'location']) {
      final value = appointment[key];
      if (value is String) parts.add(value);
    }
  }
  return parts.join(' ');
}
