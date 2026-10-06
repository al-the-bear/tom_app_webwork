/// Every reference a section holds, wherever it holds it.
///
/// A section refers to another in one of four places: a `children` slot
/// (format spec §3.2), a `webwork_embed` block in a text body (D6 §3), a
/// section cell in a sheet (D7 §1.1), or an embed marker in a script source
/// (D33 §6.3). Sharing, cycles and "is this part still referenced" are
/// questions about all four, so they are answered from one list.
library;

import '../formula/formula_engine.dart';
import '../formula/formula_rewrite.dart';
import '../model/change_event.dart';
import '../model/rich_text.dart' show webworkEmbedRef;
import '../model/rich_text_sets.dart';
import '../model/document.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';

/// The D33 §6.3 marker: a `//` line comment carrying a reference string.
final RegExp webworkScriptEmbedMarker =
    RegExp(r'^(\s*)//\s*webwork:embed\s+(\S+)\s*$');

/// The marker line for [ref], indented by [indent].
String webworkScriptEmbedMarkerLine(WebworkRef ref, {String indent = ''}) =>
    '$indent// webwork:embed ${ref.encode()}';

/// One D33 §6.3 marker line of a script source.
class WebworkScriptMarker {
  /// 1-based line of the marker in the source.
  final int line;

  /// The marker's own indentation.
  final String indent;

  /// The reference string, as written.
  final String ref;

  const WebworkScriptMarker(this.line, this.indent, this.ref);
}

/// The D33 §6.3 markers of [source], in source order.
List<WebworkScriptMarker> webworkScriptMarkers(String source) {
  final lines = source.split('\n');
  return [
    for (var i = 0; i < lines.length; i++)
      if (webworkScriptEmbedMarker.firstMatch(lines[i]) case final match?)
        WebworkScriptMarker(i + 1, match.group(1)!, match.group(2)!),
  ];
}

/// Where a script's markers and its child slots disagree (D33 §6.3).
///
/// The `children` entry is authoritative for resolution and the marker for
/// position, so each needs the other: a marker naming no child slot has
/// nothing to resolve, and an embedded slot no marker names has no place in
/// the source. Each renders the D5 §3.3 placeholder and neither is removed.
class WebworkScriptEmbedMismatch {
  /// Markers whose reference is no child slot's — a malformed reference
  /// included.
  final List<WebworkScriptMarker> unmatchedMarkers;

  /// Embedded child slots whose reference no marker carries, in slot order.
  final List<WebworkChild> unmarkedSlots;

  const WebworkScriptEmbedMismatch(this.unmatchedMarkers, this.unmarkedSlots);

  bool get isEmpty => unmatchedMarkers.isEmpty && unmarkedSlots.isEmpty;
}

/// The mismatches between [section]'s markers and its child slots. Empty for
/// a section that is not a script.
WebworkScriptEmbedMismatch webworkScriptEmbedMismatches(
    WebworkSection section) {
  if (section.type != WebworkSectionType.script) {
    return const WebworkScriptEmbedMismatch([], []);
  }
  final source = section.content['source'];
  return webworkScriptEmbedMismatchesOf(
    source is String ? source : '',
    section.children,
  );
}

/// [webworkScriptEmbedMismatches] over a bare [source] and the [children] it
/// is held with — the form the D5 §7 script projection asks, which has the
/// script and its slots but no section.
WebworkScriptEmbedMismatch webworkScriptEmbedMismatchesOf(
  String source,
  List<WebworkChild> children,
) {
  final markers = webworkScriptMarkers(source);
  final marked = {
    for (final marker in markers) ?webworkScriptMarkerRef(marker),
  };
  final slotted = {for (final child in children) child.ref};
  return WebworkScriptEmbedMismatch(
    [
      for (final marker in markers)
        if (!slotted.contains(webworkScriptMarkerRef(marker))) marker,
    ],
    [
      for (final child in children)
        if (child.embedded && !marked.contains(child.ref)) child,
    ],
  );
}

/// The reference [marker] carries, or null when it is not a §4.1 reference —
/// which counts as matching no slot (D33 §6.3).
WebworkRef? webworkScriptMarkerRef(WebworkScriptMarker marker) {
  try {
    return WebworkRef.parse(marker.ref);
  } on FormatException {
    return null;
  }
}

/// The D5 §3.3 placeholder for a marker no child slot matches (D33 §6.3) —
/// one sentence for the script body, the print and the clipboard alike.
String webworkScriptUnmatchedMarkerLabel(String ref) =>
    'No embedded section is attached for this marker: $ref';

/// The D5 §3.3 placeholder for an embedded slot no marker places (D33 §6.3).
String webworkScriptUnmarkedSlotLabel(WebworkRef ref) =>
    'Embedded section with no marker in the source: ${ref.encode()}';

/// Every reference [section] holds: its child slots first, then the ones in
/// its body, in body order. A reference held twice appears twice.
List<WebworkRef> webworkOutgoingRefs(WebworkSection section) => [
      for (final child in section.children) child.ref,
      ...webworkBodyRefs(section),
    ];

/// The embedded child slots of [section] that its body does **not** place.
///
/// D5 §1.1: an extraction leaves the host visually unchanged, so every
/// `embedded: true` slot has to be drawn somewhere in the host. Three bodies
/// mark the place of a reference themselves — a text body's `webwork_embed`
/// block, a sheet's section cell, a script's `//` marker (D33 §6.3) — and
/// draw it there; every other body (a checklist, a calendar, a container, a
/// board) has no place to put one. What is left over is drawn **after** the
/// body, which is the rule the D5 §7 serialize visitor applies: a slot whose
/// reference the body already placed is the same reference a second time,
/// not a second embed.
///
/// The visitor subtracts one more thing: a slot whose **placeholder** the
/// body drew. A script's embedded slot with no marker has no line to stand
/// at, so the script body shows it after the source as the D5 §3.3
/// placeholder (woneqr49); it is listed here — nothing in the source places
/// it — and the frame and the visitor each leave it to the body.
///
/// Slot order, and a slot repeated in `children` appears once per repetition.
List<WebworkChild> webworkUnplacedEmbeds(WebworkSection section) {
  final placed = webworkBodyRefs(section).toSet();
  return [
    for (final child in section.children)
      if (child.embedded && !placed.contains(child.ref)) child,
  ];
}

/// The references [section] holds **in its body**.
List<WebworkRef> webworkBodyRefs(WebworkSection section) {
  final out = <WebworkRef>[];
  void add(Object? raw) {
    if (raw is! String) return;
    try {
      out.add(WebworkRef.parse(raw));
    } on FormatException {
      // A malformed reference is a D5 §3.3 placeholder, not a reference.
    }
  }

  switch (section.type) {
    case WebworkSectionType.text:
      out.addAll(_textBodyRefs(section.content['blocks']));
    case WebworkSectionType.spreadsheet:
      final cells = section.content['cells'];
      if (cells is Map) {
        for (final cell in cells.values) {
          if (cell is Map) add(cell[r'$ref']);
        }
      }
    case WebworkSectionType.script:
      final source = section.content['source'];
      if (source is String) {
        for (final line in source.split('\n')) {
          final match = webworkScriptEmbedMarker.firstMatch(line);
          if (match != null) add(match.group(2));
        }
      }
    default:
      break;
  }
  return out;
}

/// The references the `webwork_embed` blocks of a text body's [blocks] hold,
/// in body order. A malformed one is a D5 §3.3 placeholder, not a reference;
/// nothing under an embed is body (D6 §3.1).
List<WebworkRef> _textBodyRefs(Object? blocks) {
  final out = <WebworkRef>[];
  void walk(Object? nodes) {
    if (nodes is! List) return;
    for (final node in nodes) {
      if (node is! Map) continue;
      if (node['type'] == webworkEmbedBlockType) {
        final data = node['data'] ?? node['attributes'];
        final ref = data is Map ? webworkEmbedRef(data[webworkEmbedRefKey]) : null;
        if (ref != null) out.add(ref);
        continue;
      }
      walk(node['children']);
    }
  }

  walk(blocks);
  return out;
}

/// Writes [content] into the `text` [section] and, **in the same undo
/// group**, removes the embedded child slot of every `webwork_embed` block
/// the write took out of the body (D6 §3.3, D5 §3.3).
///
/// An embed is a reference, and a reference is a child slot and its place in
/// the body, written together by core (D5 §3.2). Deleting the block in the
/// editor is deleting the reference, so the slot goes with it — one step for
/// undo to put back, and never a slot left with no place, which the §3.7
/// frame would then draw after the body as an embed the user just deleted.
/// Only the reference goes: the section it named stays where it is.
///
/// A block removed from the body takes **one** `embedded` slot with its
/// reference, the last one; a reference held by two blocks keeps a slot for
/// the one that is left. A slot that is not `embedded` — an ordinary
/// sub-section — was never the block's and is not touched.
///
/// Returns whether the write changed anything.
bool webworkWriteTextBody(
  WebworkSection section,
  Map<String, Object?> content, {
  String label = 'Edit document',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) {
  final remaining = <WebworkRef, int>{};
  for (final ref in _textBodyRefs(content['blocks'])) {
    remaining[ref] = (remaining[ref] ?? 0) + 1;
  }
  final removed = <WebworkRef, int>{};
  for (final ref in _textBodyRefs(section.content['blocks'])) {
    final left = remaining[ref] ?? 0;
    if (left > 0) {
      remaining[ref] = left - 1;
    } else {
      removed[ref] = (removed[ref] ?? 0) + 1;
    }
  }
  final children = [...section.children];
  for (var i = children.length - 1; i >= 0 && removed.isNotEmpty; i--) {
    final child = children[i];
    final count = removed[child.ref];
    if (!child.embedded || count == null) continue;
    children.removeAt(i);
    if (count == 1) {
      removed.remove(child.ref);
    } else {
      removed[child.ref] = count - 1;
    }
  }

  bool write() {
    final body = webworkWriteContent(section, content,
        label: label, origin: origin);
    final slots = webworkWriteChildren(section, children,
        label: label, origin: origin);
    return body != null || slots != null;
  }

  final document = section.document;
  return document == null ? write() : document.runGroup(label, write);
}

/// [section]'s content with every body reference passed through [remap] —
/// the three body places [webworkBodyRefs] reads (a `webwork_embed` block, a
/// sheet section cell, a script embed marker), plus the sheet a formula names
/// (D7 §2.3), which is a reference too.
///
/// The one rewriter every operation that moves a section between reference
/// spaces uses — template instantiation (D27 §3.3) and integrate-on-save
/// (D5 §4.2 step 4) — so a body reference is never rewritten by one rule and
/// its slot by another. A malformed reference string is a D5 §3.3
/// placeholder and is kept as written. Returns a fresh, mutable map; the
/// section is not touched.
Map<String, Object?> webworkRemapBodyRefs(
  WebworkSection section,
  WebworkRef Function(WebworkRef) remap,
) {
  String remapString(String raw) {
    try {
      return remap(WebworkRef.parse(raw)).encode();
    } on FormatException {
      return raw;
    }
  }

  final content = _thaw(section.content) as Map<String, Object?>;
  switch (section.type) {
    case WebworkSectionType.text:
      void walk(Object? nodes) {
        if (nodes is! List) return;
        for (final node in nodes) {
          if (node is! Map) continue;
          if (node['type'] == webworkEmbedBlockType) {
            final data = node['data'] ?? node['attributes'];
            final raw = data is Map ? data[webworkEmbedRefKey] : null;
            if (raw is String) data[webworkEmbedRefKey] = remapString(raw);
            continue; // D6 §3.1: no children to remap.
          }
          walk(node['children']);
        }
      }
      walk(content['blocks']);
    case WebworkSectionType.spreadsheet:
      final cells = content['cells'];
      if (cells is Map) {
        for (final cell in cells.values) {
          if (cell is! Map) continue;
          final raw = cell[r'$ref'];
          if (raw is String) cell[r'$ref'] = remapString(raw);
          final formula = cell['formula'];
          if (formula is String) {
            cell['formula'] = webworkRewriteFormula(
              formula,
              (reference) => switch (reference) {
                CellReference(:final sheet?) || RangeReference(:final sheet?) =>
                  webworkReferenceInSheet(reference, remapString(sheet)),
                _ => reference,
              },
            );
          }
        }
      }
    case WebworkSectionType.script:
      final source = content['source'];
      if (source is String) {
        content['source'] = [
          for (final line in source.split('\n'))
            switch (webworkScriptEmbedMarker.firstMatch(line)) {
              final match? => _remapMarker(match, remap),
              null => line,
            },
        ].join('\n');
      }
    default:
      break;
  }
  return content;
}

String _remapMarker(RegExpMatch match, WebworkRef Function(WebworkRef) remap) {
  try {
    return webworkScriptEmbedMarkerLine(
      remap(WebworkRef.parse(match.group(2)!)),
      indent: match.group(1)!,
    );
  } on FormatException {
    return match.group(0)!;
  }
}

/// A mutable deep copy of a frozen content value.
Object? _thaw(Object? value) => switch (value) {
      Map() => {for (final e in value.entries) '${e.key}': _thaw(e.value)},
      List() => [for (final v in value) _thaw(v)],
      _ => value,
    };

/// One place a section is referenced from.
class WebworkReferenceSite {
  /// Locator of the document holding the reference, or null for the document
  /// the question was asked about.
  final String? documentLocator;

  /// The section holding the reference.
  final String sectionId;
  final String headline;

  /// How many times that section holds it.
  final int count;

  const WebworkReferenceSite({
    required this.documentLocator,
    required this.sectionId,
    required this.headline,
    required this.count,
  });

  @override
  String toString() =>
      '${documentLocator ?? ''}#$sectionId${count > 1 ? ' ×$count' : ''}';
}

/// Every section that references [sectionId] of [document] — in [document]
/// itself and in each of [others], keyed by the locator it is open under.
///
/// A reference in another document counts when it resolves to [document]
/// through [resolver] as seen from **that** document, which is what makes a
/// relative locator comparable. Documents that are not loaded cannot be seen,
/// and nothing here pretends otherwise (D5 §3.1).
List<WebworkReferenceSite> webworkReferenceSites({
  required WebworkDocument document,
  required String sectionId,
  Map<String, WebworkDocument> others = const {},
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
}) {
  final sites = <WebworkReferenceSite>[];
  for (final holder in document.sections.values) {
    final count = webworkOutgoingRefs(holder)
        .where((ref) => ref.isInternal && ref.sectionId == sectionId)
        .length;
    if (count > 0) {
      sites.add(WebworkReferenceSite(
        documentLocator: null,
        sectionId: holder.id,
        headline: holder.headline,
        count: count,
      ));
    }
  }
  for (final entry in others.entries) {
    if (identical(entry.value, document)) continue;
    for (final holder in entry.value.sections.values) {
      final count = webworkOutgoingRefs(holder)
          .where((ref) =>
              !ref.isInternal &&
              ref.sectionId == sectionId &&
              identical(
                  resolver.documentFrom(entry.value, ref.documentLocator!),
                  document))
          .length;
      if (count > 0) {
        sites.add(WebworkReferenceSite(
          documentLocator: entry.key,
          sectionId: holder.id,
          headline: holder.headline,
          count: count,
        ));
      }
    }
  }
  return sites;
}
