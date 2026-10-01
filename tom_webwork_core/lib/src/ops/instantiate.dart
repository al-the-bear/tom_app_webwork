/// D27 §3 — stamping a template: a deep copy of a subtree under fresh UUIDs.
///
/// The twelfth D2 §2.3 operation. It is a free function over the mutation API,
/// like extraction and inline, rather than a new mutation kind: every write it
/// makes is an ordinary `attachSection` or `setChildren`, so the D2 §8.2
/// events, the undo entry and D31's "no new mutation kinds" reservation all
/// hold without anything new for them to know about.
library;

import '../formula/formula_engine.dart';
import '../formula/formula_rewrite.dart';
import '../model/change_event.dart';
import '../model/document.dart';
import '../model/ref.dart';
import '../model/rich_text_sets.dart';
import '../model/section.dart';
import 'section_refs.dart';

/// Why a template could not be stamped. Raised before anything is written.
class WebworkTemplateRefused implements Exception {
  final String templateId;
  final String reason;

  const WebworkTemplateRefused(this.templateId, this.reason);

  @override
  String toString() => 'Cannot instantiate template $templateId: $reason';
}

/// Deep-copies the subtree rooted at [templateId] into [document] under fresh
/// UUIDs, inserts the copy's root as a child of [parentId] at [index]
/// (appended when null), and returns the new root's id (D27 §3.1–§3.2).
///
/// * **The subtree** is the template root plus every section reachable from it
///   through internal child slots. External and cross-document slots are
///   boundaries, and so is a `password` section: protected content is never
///   deep-copied (D27 §2.2/§4.4), so a slot naming one stays pointing at the
///   original.
/// * **One fresh UUID per copied section**, from [newId]; `created` and
///   `modified` are [now]. The instance shares no UUID with the template —
///   which is the whole difference from `$ref` transclusion.
/// * **The remap rule (§3.3)**: a reference is rewritten iff it is internal
///   and its target was copied. That holds wherever a section holds a
///   reference — child slots (keeping `embedded` and `alias`), `webwork_embed`
///   blocks, sheet section cells, script embed markers, and the sheet a
///   formula reads. Everything else is copied verbatim, a broken reference
///   included: it is a value (D1 §4.3), never a phantom copy.
/// * **[clearTemplateFlag]** (default true): the instance root is not itself a
///   template. Sections below it keep whatever flag they carried.
/// * **From another open document**: pass it as [source] together with the
///   [sourceLocator] [document] knows it by. An internal reference that leaves
///   the copied subtree then names the source document explicitly, since in
///   [document] the bare id would point at nothing — and the copies bring the
///   assets they show (D21 §8). A template in a document that is not open
///   cannot be named here at all.
///
/// One undo group: the copies and the new slot undo together. The template is
/// only read, never written (§3.4). Placeholder substitution (§4) is D27's
/// wave-2 half and is not performed.
String webworkInstantiateTemplate({
  required WebworkDocument document,
  required String templateId,
  required String parentId,
  required String Function() newId,
  int? index,
  bool clearTemplateFlag = true,
  WebworkDocument? source,
  String? sourceLocator,
  DateTime? now,
  String label = 'Instantiate template',
  WebworkChangeOrigin origin = WebworkChangeOrigin.user,
}) {
  final from = source ?? document;
  final crossDocument = !identical(from, document);
  if (crossDocument && sourceLocator == null) {
    throw ArgumentError.value(
      sourceLocator,
      'sourceLocator',
      'is required when the template is in another document',
    );
  }
  final template = from.sections[templateId];
  if (template == null) {
    throw WebworkTemplateRefused(templateId, 'no such section.');
  }
  if (template.type == WebworkSectionType.password) {
    throw WebworkTemplateRefused(
      templateId,
      'a password section is never copied — its content is KDBX-only.',
    );
  }
  final parent = document.sections[parentId];
  if (parent == null) {
    throw WebworkTemplateRefused(
      templateId,
      'the target parent $parentId '
      'is not a section of this document.',
    );
  }
  if (index != null && (index < 0 || index > parent.children.length)) {
    throw RangeError.range(index, 0, parent.children.length, 'index');
  }

  // 1. The closed subtree, in walk order (root first).
  final order = webworkTemplateSubtree(from, templateId);
  final ids = {for (final id in order) id: newId()};

  // 2. The remap, as one function over reference strings and references.
  WebworkRef remap(WebworkRef ref) {
    if (!ref.isInternal) return ref;
    final copied = ids[ref.sectionId];
    if (copied != null) return WebworkRef.section(copied);
    return crossDocument ? ref.toExternal(sourceLocator!) : ref;
  }

  String remapString(String raw) {
    try {
      return remap(WebworkRef.parse(raw)).encode();
    } on FormatException {
      return raw; // a malformed reference is a placeholder, kept as it is
    }
  }

  final stamp = (now ?? DateTime.now()).toUtc();
  final copies = [
    for (final id in order)
      _copy(
        from.sections[id]!,
        id: ids[id]!,
        at: stamp,
        template: id == templateId && clearTemplateFlag
            ? false
            : from.sections[id]!.template,
        remap: remap,
        remapString: remapString,
      ),
  ];

  final rootId = ids[templateId]!;
  document.runGroup(label, () {
    for (final copy in copies) {
      document.attachSection(copy, label: label, origin: origin);
    }
    final children = [...parent.children];
    children.insert(
      index ?? children.length,
      WebworkChild(ref: WebworkRef.section(rootId)),
    );
    document.setChildren(parentId, children, label: label, origin: origin);
  });
  if (crossDocument) document.assets.copyReferenced(from.assets, copies);
  return rootId;
}

/// The ids [webworkInstantiateTemplate] copies for [templateId], root first,
/// in depth-first child-slot order — so a caller that mints the fresh ids
/// itself (the D32 DOM, which must mint them before its command crosses an
/// isolate) knows how many to mint and in which order they are used.
List<String> webworkTemplateSubtree(
  WebworkDocument document,
  String templateId,
) {
  final order = <String>[];
  final seen = <String>{};
  void collect(String id) {
    if (!seen.add(id)) return;
    order.add(id);
    for (final child in document.sections[id]!.children) {
      if (!child.ref.isInternal) continue;
      final target = document.sections[child.ref.sectionId];
      if (target == null) continue;
      // Protected content is never deep-copied (D27 §2.2/§4.4): the slot
      // stays pointing at the original.
      if (target.type == WebworkSectionType.password) continue;
      collect(target.id);
    }
  }

  if (document.sections.containsKey(templateId)) collect(templateId);
  return order;
}

WebworkSection _copy(
  WebworkSection original, {
  required String id,
  required DateTime at,
  required bool template,
  required WebworkRef Function(WebworkRef) remap,
  required String Function(String) remapString,
}) => WebworkSection(
  id: id,
  headline: original.headline,
  type: original.type,
  categories: original.categories,
  content: _remapBody(original, remap, remapString),
  children: [
    for (final child in original.children) child.withRef(remap(child.ref)),
  ],
  created: at,
  modified: at,
  presentation: original.presentation,
  template: template,
);

/// [section]'s content with every body reference passed through the remap —
/// the four body places `webworkBodyRefs` reads, plus the sheet a formula
/// names (D7 §2.3), which is a reference too.
Map<String, Object?> _remapBody(
  WebworkSection section,
  WebworkRef Function(WebworkRef) remap,
  String Function(String) remapString,
) {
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
              final match? => webworkScriptEmbedMarkerLine(
                remap(WebworkRef.parse(match.group(2)!)),
                indent: match.group(1)!,
              ),
              null => line,
            },
        ].join('\n');
      }
    default:
      break;
  }
  return content;
}

/// A mutable deep copy of a frozen content value.
Object? _thaw(Object? value) => switch (value) {
  Map() => {for (final e in value.entries) '${e.key}': _thaw(e.value)},
  List() => [for (final v in value) _thaw(v)],
  _ => value,
};
