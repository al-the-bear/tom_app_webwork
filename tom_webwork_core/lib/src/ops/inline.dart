/// D5 §3.1 — inlining an embedded section: the inverse of extraction.
///
/// The reference is replaced by the part's content, merged into the host at
/// the reference's position, and the part is deleted **iff** that leaves it
/// unreferenced and the caller asked for the deletion.
///
/// A part of another type is converted by the **same** §2 conversion an
/// extraction would use, read with the part as the source and the host's type
/// as the target — there is one matrix, not one per direction. Two kinds of
/// conversion are withheld from inlining although extraction offers them,
/// because inlining would destroy what extraction merely sets aside: a sheet
/// into anything but a sheet replaces its formulas with their values, and
/// anything but a script into a script puts prose into source that runs.
library;

import '../formula/formula_engine.dart';
import '../formula/formula_rewrite.dart';
import '../model/rich_text_sets.dart';
import '../model/appointment.dart';
import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/rich_text.dart';
import '../model/script.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import '../model/todo.dart';
import '../model/todo_list.dart';
import 'extraction.dart';
import 'section_refs.dart';

/// Whether the part leaves with its content or a copy of it does.
enum WebworkInlineMode {
  /// The content moves, keeping its identities; the reference goes.
  move,

  /// A copy is inlined under **new** block, item and appointment identity and
  /// the part stays where it is — the answer to a shared part.
  copy,
}

/// The part types that can be inlined into a [host]-typed section.
Set<WebworkSectionType> webworkInlineSources(WebworkSectionType host) => {
      for (final part in WebworkSectionType.values)
        if (webworkInlineRefusal(host: host, part: part) == null) part,
    };

/// Why a [part]-typed section cannot be inlined into a [host]-typed one, or
/// null when it can.
String? webworkInlineRefusal({
  required WebworkSectionType host,
  required WebworkSectionType part,
}) {
  if (webworkTypeWithholdsContent(host) ||
      webworkTypeWithholdsContent(part)) {
    return 'a password section is never inlined: protected content is not '
        'moved between sections.';
  }
  if (host == WebworkSectionType.unknown ||
      part == WebworkSectionType.unknown) {
    return 'a section of a type this build does not know is kept as it was '
        'read: nothing is inlined into it or out of it.';
  }
  if (host == part) {
    return webworkExtractionTargets(host).contains(host)
        ? null
        : 'a ${host.name} section has no inline.';
  }
  if (part == WebworkSectionType.spreadsheet) {
    return 'a spreadsheet inlined into a ${host.name} section would have its '
        'formulas replaced by their values. It stays an embedded section.';
  }
  if (host == WebworkSectionType.script) {
    return 'a ${part.name} section inlined into a script would put prose into '
        'source that runs. It stays an embedded section.';
  }
  if (part == WebworkSectionType.kanban) {
    return 'a board holds no items of its own to inline.';
  }
  if (!webworkExtractionTargets(part).contains(host)) {
    return 'a ${part.name} section cannot be expressed inside a ${host.name} '
        'section. It stays an embedded section.';
  }
  return null;
}

/// Raised when an inline is refused. Nothing has been written.
class WebworkInlineRefused implements Exception {
  final WebworkSectionType host;
  final WebworkSectionType? part;
  final String reason;
  final List<String> itemIds;

  const WebworkInlineRefused(
    this.host,
    this.part,
    this.reason, {
    this.itemIds = const [],
  });

  @override
  String toString() =>
      'WebworkInlineRefused(${part?.name ?? '?'} into ${host.name}): $reason';
}

/// What an inline did.
class WebworkInline {
  /// Whether the part was deleted. False in copy mode, for a part in another
  /// document, and for a part something else still references.
  final bool partDeleted;

  /// Units whose facets did not all survive the conversion.
  final List<String> lossyItems;

  const WebworkInline({required this.partDeleted, this.lossyItems = const []});
}

/// Inlines the section [ref] names into [host], which must hold that
/// reference.
///
/// [deletePart] is the explicit confirmation §3.1 requires before a part is
/// deleted; without it the part is left in the document, unreferenced by this
/// host. Sharing is the caller's question to ask first, through
/// [webworkReferenceSites].
WebworkInline webworkInlineEmbedded({
  required WebworkSection host,
  required WebworkRef ref,
  required String Function() newId,
  WebworkInlineMode mode = WebworkInlineMode.move,
  bool deletePart = true,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  String label = 'Inline section',
}) {
  final document = host.document;
  if (document == null) {
    throw StateError('Section ${host.id} has no document');
  }
  Never refuse(WebworkSectionType? part, String reason,
          {List<String> itemIds = const []}) =>
      throw WebworkInlineRefused(host.type, part, reason, itemIds: itemIds);

  if (!webworkOutgoingRefs(host).contains(ref)) {
    refuse(null, 'the section holds no reference ${ref.encode()}.');
  }
  final part = document.resolveRef(ref, resolver: resolver);
  if (part == null) {
    refuse(
      null,
      'the reference ${ref.encode()} does not resolve, so there is nothing '
      'to inline. Delete the reference instead.',
    );
  }
  if (part.id == host.id) {
    refuse(part.type, 'a section cannot be inlined into itself.');
  }
  final refusal = webworkInlineRefusal(host: host.type, part: part.type);
  if (refusal != null) refuse(part.type, refusal);

  final copying = mode == WebworkInlineMode.copy;
  final lossy = <String>[];

  // The part's body, as a body of the host's type.
  final Map<String, Object?> body;
  if (part.type == host.type) {
    body = part.content;
  } else {
    try {
      final converted = _convert(part, host.type, newId);
      body = converted.content;
      lossy.addAll(converted.lossy);
    } on WebworkExtractionRefused catch (e) {
      refuse(part.type, e.reason, itemIds: e.itemIds);
    }
  }

  final slot = host.children.indexWhere((child) => child.ref == ref);
  final Map<String, Object?>? hostContent;
  try {
    hostContent = switch (host.type) {
      WebworkSectionType.text => _intoText(host, ref, body, copying, newId),
      WebworkSectionType.todo => _intoTodo(host, body, copying, newId),
      WebworkSectionType.calendar => _intoCalendar(host, body, copying, newId),
      WebworkSectionType.spreadsheet =>
        _intoSheet(host, ref, part, body, copying),
      WebworkSectionType.script => _intoScript(host, ref, body),
      _ => null,
    };
  } on _Occupied catch (e) {
    refuse(part.type, e.reason, itemIds: e.cells);
  }

  // The part's own slots come with it: a container's are its content, and
  // any other part's are the sub-sections that hung under it.
  final children = [...host.children];
  if (slot >= 0) children.removeAt(slot);
  children.insertAll(
    slot >= 0 ? slot : children.length,
    [
      for (final child in part.children)
        if (!children.contains(child)) child,
    ],
  );

  final external = !ref.isInternal;
  // A part from another document brings the bytes its images name (D21 §8);
  // within one document the store is shared and this is a no-op. Here, after
  // every refusal, so a refused inline adds nothing to the store.
  final partStore = part.document?.assets;
  if (partStore != null) document.assets.copyReferenced(partStore, [part]);
  var deleted = false;
  document.runGroup(label, () {
    if (hostContent != null) {
      document.updateContent(host.id, hostContent, label: label);
    }
    document.setChildren(host.id, children, label: label);
    if (copying || external || !deletePart) return;
    // A sheet's formulas elsewhere may still read the part by reference.
    final stillReferenced = webworkReferenceSites(
      document: document,
      sectionId: part.id,
    ).isNotEmpty;
    if (stillReferenced) return;
    // Its slots have moved to the host, so nothing under it goes with it.
    document.setChildren(part.id, const [], label: label);
    document.deleteSection(part.id, label: label);
    deleted = true;
  });
  return WebworkInline(partDeleted: deleted, lossyItems: lossy);
}

// ---------------------------------------------------------------------------
// Conversion — the §2 matrix, read from the part's side
// ---------------------------------------------------------------------------

({Map<String, Object?> content, List<String> lossy}) _convert(
  WebworkSection part,
  WebworkSectionType target,
  String Function() newId,
) {
  final selection = _everything(part);
  if (selection == null) {
    return (content: const <String, Object?>{}, lossy: const <String>[]);
  }
  // A scratch document, so the conversion runs through the one entrance and
  // writes nothing the caller's document will ever see.
  const scratchId = 'inline-scratch';
  final scratch = WebworkDocument.of(rootId: part.id, sections: [
    WebworkSection(
      id: part.id,
      headline: part.headline,
      type: part.type,
      content: part.content,
    ),
  ]);
  final result = webworkExtractSelection(
    host: scratch.sections[part.id]!,
    selection: selection,
    target: target,
    newSectionId: scratchId,
    newId: newId,
  );
  return (content: result.section.content, lossy: result.lossyItems);
}

/// The selection that is all of [part]'s body, or null when it has none.
WebworkSelection? _everything(WebworkSection part) {
  switch (part.type) {
    case WebworkSectionType.text:
      final blocks = part.content['blocks'];
      return blocks is List && blocks.isNotEmpty
          ? WebworkBlockRange(0, blocks.length)
          : null;
    case WebworkSectionType.todo:
      final items = const WebworkTodoCodec().listFromSection(part).items;
      return items.isEmpty
          ? null
          : WebworkItemSelection([for (final item in items) item.id]);
    case WebworkSectionType.calendar:
      final all = const WebworkCalendarCodec().appointmentsFromSection(part);
      return all.isEmpty
          ? null
          : WebworkAppointmentSelection([for (final a in all) a.id]);
    case WebworkSectionType.script:
      final source = (part.content['source'] as String?) ?? '';
      return source.trim().isEmpty
          ? null
          : WebworkLineRange(1, source.split('\n').length);
    default:
      return null;
  }
}

// ---------------------------------------------------------------------------
// Merging into the host, by host type
// ---------------------------------------------------------------------------

Map<String, Object?> _thawMap(Map<Object?, Object?> map) => {
      for (final entry in map.entries)
        entry.key.toString(): switch (entry.value) {
          final Map<Object?, Object?> m => _thawMap(m),
          final List<Object?> l => [
              for (final item in l)
                item is Map<Object?, Object?> ? _thawMap(item) : item,
            ],
          final other => other,
        },
    };

Map<String, Object?> _reidentified(
  Map<String, Object?> block,
  String Function() newId,
) =>
    {
      ...block,
      'id': newId(),
      if (block['children'] is List)
        'children': [
          for (final child in block['children'] as List)
            child is Map<String, Object?> ? _reidentified(child, newId) : child,
        ],
    };

Map<String, Object?> _intoText(
  WebworkSection host,
  WebworkRef ref,
  Map<String, Object?> body,
  bool copying,
  String Function() newId,
) {
  final blocks = [
    for (final block in (host.content['blocks'] as List? ?? const []))
      if (block is Map) _thawMap(block),
  ];
  var incoming = [
    for (final block in (body['blocks'] as List? ?? const []))
      if (block is Map) _thawMap(block),
  ];
  if (copying) {
    incoming = [for (final block in incoming) _reidentified(block, newId)];
  }
  final at = blocks.indexWhere((block) {
    if (block['type'] != webworkEmbedBlockType) return false;
    final data = block['data'];
    return data is Map && data[webworkEmbedRefKey] == ref.encode();
  });
  if (at >= 0) {
    blocks.replaceRange(at, at + 1, incoming);
  } else {
    blocks.addAll(incoming);
  }
  return {...host.content, 'format': webworkDocFormat, 'blocks': blocks};
}

Map<String, Object?> _intoTodo(
  WebworkSection host,
  Map<String, Object?> body,
  bool copying,
  String Function() newId,
) {
  const codec = WebworkTodoCodec();
  final items = codec.listFromSection(host).items;
  final taken = {for (final item in items) item.id};
  for (final item in codec.listFromContent(body).items) {
    final map = item.toMap();
    if (copying || !taken.add(item.id)) map['id'] = newId();
    items.add(WebworkTodo.fromMap(map));
  }
  return {
    ...host.content,
    ...codec.contentFromList(WebworkTodoList(items: items)),
  };
}

Map<String, Object?> _intoCalendar(
  WebworkSection host,
  Map<String, Object?> body,
  bool copying,
  String Function() newId,
) {
  const codec = WebworkCalendarCodec();
  final all = codec.appointmentsFromSection(host);
  final taken = {for (final a in all) a.id};
  for (final appointment in codec.appointmentsFromContent(body)) {
    final map = appointment.toMap();
    if (copying || !taken.add(appointment.id)) map['id'] = newId();
    all.add(WebworkAppointment.fromMap(map));
  }
  return {...host.content, ...codec.contentFromAppointments(all)};
}

class _Occupied implements Exception {
  final String reason;
  final List<String> cells;
  const _Occupied(this.reason, this.cells);
}

Map<String, Object?> _intoSheet(
  WebworkSection host,
  WebworkRef ref,
  WebworkSection part,
  Map<String, Object?> body,
  bool copying,
) {
  const codec = WebworkSheetCodec();
  final sheet = codec.sheetFromSection(host);
  final incoming = codec.sheetFromContent(body);

  // The section cell holds the place. Without one, the range lands below
  // everything the sheet already has.
  CellAddress? held;
  for (final entry in sheet.cells.entries) {
    if (entry.value.ref == ref) {
      held = entry.key;
      break;
    }
  }
  final at = held ?? CellAddress(0, sheet.maxRow + 1);
  if (held != null) sheet.cells.remove(held);
  if (incoming.cells.isEmpty) {
    return {...host.content, ...codec.contentFromSheet(sheet)};
  }

  const origin = CellAddress(0, 1);
  final corner = incoming.cells.keys.reduce((a, b) => CellAddress(
        a.column > b.column ? a.column : b.column,
        a.row > b.row ? a.row : b.row,
      ));
  final from = WebworkCellRect(origin, corner);
  final occupied = [
    for (final address in incoming.cells.keys)
      if (sheet.cells.containsKey(from.rebase(address, at)))
        from.rebase(address, at).encode(),
  ];
  if (occupied.isNotEmpty) {
    throw _Occupied(
      'the range would land on ${occupied.length == 1 ? 'a cell that is' : 'cells that are'} '
      'not empty (${occupied.join(', ')}). Clear '
      '${occupied.length == 1 ? 'it' : 'them'} first.',
      occupied,
    );
  }

  bool namesHost(String? sheetRef) =>
      sheetRef != null && _names(sheetRef, host.id);
  bool namesPart(String? sheetRef) =>
      sheetRef != null && _names(sheetRef, part.id);

  // Host formulas that read the part now read their own sheet — unless the
  // part stays, in which case they go on reading the part.
  if (!copying) {
    for (final entry in sheet.cells.entries.toList()) {
      final formula = entry.value.formula;
      if (formula == null) continue;
      sheet.cells[entry.key] = WebworkSheetCell.formula(webworkRewriteFormula(
        formula,
        (reference) => switch (reference) {
          CellReference(:final sheet) ||
          RangeReference(:final sheet) when namesPart(sheet) =>
            webworkMoveReference(reference, from: from, to: at, sheet: null),
          _ => reference,
        },
      ));
    }
  }
  for (final entry in incoming.cells.entries) {
    final formula = entry.value.formula;
    sheet.cells[from.rebase(entry.key, at)] = formula == null
        ? entry.value
        : WebworkSheetCell.formula(webworkRewriteFormula(
            formula,
            (reference) => switch (reference) {
              // A reference back at the host comes home.
              CellReference(:final sheet) ||
              RangeReference(:final sheet) when namesHost(sheet) =>
                webworkReferenceInSheet(reference, null),
              CellReference(:final sheet) ||
              RangeReference(:final sheet) when sheet != null =>
                reference,
              _ =>
                webworkMoveReference(reference, from: from, to: at, sheet: null),
            },
          ));
  }
  return {...host.content, ...codec.contentFromSheet(sheet)};
}

bool _names(String reference, String sectionId) {
  try {
    final ref = WebworkRef.parse(reference);
    return ref.isInternal && ref.sectionId == sectionId;
  } on FormatException {
    return false;
  }
}

Map<String, Object?> _intoScript(
  WebworkSection host,
  WebworkRef ref,
  Map<String, Object?> body,
) {
  const codec = WebworkScriptCodec();
  final script = codec.scriptFromSection(host);
  final lines = script.source.split('\n');
  final incoming = codec.scriptFromContent(body).source.split('\n');
  final at = lines.indexWhere((line) {
    final match = webworkScriptEmbedMarker.firstMatch(line);
    return match != null && match.group(2) == ref.encode();
  });
  if (at >= 0) {
    final indent = webworkScriptEmbedMarker.firstMatch(lines[at])!.group(1)!;
    lines.replaceRange(at, at + 1, [
      for (final line in incoming) line.isEmpty ? '' : '$indent$line',
    ]);
  } else {
    lines.addAll(incoming);
  }
  return {
    ...host.content,
    ...codec.contentFromScript(
      WebworkScript(language: script.language, source: lines.join('\n')),
    ),
  };
}
