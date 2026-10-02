/// Every reference a section holds, wherever it holds it.
///
/// A section refers to another in one of four places: a `children` slot
/// (format spec §3.2), a `webwork_embed` block in a text body (D6 §3), a
/// section cell in a sheet (D7 §1.1), or an embed marker in a script source
/// (D33 §6.3). Sharing, cycles and "is this part still referenced" are
/// questions about all four, so they are answered from one list.
library;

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
      void walk(Object? nodes) {
        if (nodes is! List) return;
        for (final node in nodes) {
          if (node is! Map) continue;
          if (node['type'] == webworkEmbedBlockType) {
            final data = node['data'] ?? node['attributes'];
            if (data is Map) add(data[webworkEmbedRefKey]);
          }
          walk(node['children']);
        }
      }
      walk(section.content['blocks']);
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
