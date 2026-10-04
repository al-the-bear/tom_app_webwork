/// The D4 §2.4 **Structure** group: extract-to-section, inline-section and
/// insert-reference (D5 §1–§3).
///
/// Each flow decides nothing about content. The conversions, the refusals and
/// the one undo group are core's; what is here is what only a shell has — the
/// active section, the selection an editor reported, the set of open
/// documents — and the dialogs that put a question to the user.
///
/// None of the three needs a host: they write to a document that is already
/// open, so they are reachable in a shell with no `WebworkShellActions`, as
/// saving is.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';

import '../keys/key_prompt.dart';
import '../shell/app_state.dart';
import '../shell/created_section_notice.dart';
import 'section_picker.dart';
import 'structure_dialogs.dart';

const _uuid = Uuid();

String _newId() => _uuid.v4();

/// The active tab's document, locator and section, or null with nothing open.
({WebworkDocument document, String locator, WebworkSection section})? _active(
  WebworkAppState app,
) {
  final tab = app.workspace.activeTab;
  if (tab == null) return null;
  final document = app.workspace.documentFor(tab);
  final section = app.workspace.sectionFor(tab);
  if (document == null || section == null) return null;
  return (
    document: document,
    locator: tab.documentLocator,
    section: section,
  );
}

/// Why the active section offers no extraction, or null when it does.
String? webworkExtractUnavailable(WebworkSection? section) {
  if (section == null) return 'Nothing is open.';
  if (section.type == WebworkSectionType.kanban) {
    return 'A card is extracted from the board itself: use "Promote to '
        'section" on the card.';
  }
  if (webworkExtractionTargets(section.type).isEmpty) {
    return section.type == WebworkSectionType.password
        ? 'A password section is never extracted from.'
        : 'A ${section.type.name} section has no extraction.';
  }
  return null;
}

/// Why the active section offers no inline, or null when it does.
String? webworkInlineUnavailable(WebworkSection? section) {
  if (section == null) return 'Nothing is open.';
  if (webworkOutgoingRefs(section).isEmpty) {
    return 'This section holds no embedded section or reference.';
  }
  return null;
}

/// Why the active section takes no reference, or null when it does.
String? webworkReferenceUnavailable(WebworkSection? section) {
  if (section == null) return 'Nothing is open.';
  if (section.type == WebworkSectionType.password) {
    return 'A password section holds no references.';
  }
  return null;
}

/// D5 §1–§2: extracts a selection of the active section into a new section.
///
/// Returns the new section, or null when nothing was extracted.
Future<WebworkSection?> runWebworkExtract(BuildContext context) async {
  final app = WebworkAppState.of(context);
  final active = _active(app);
  if (active == null) return null;
  final unavailable = webworkExtractUnavailable(active.section);
  if (unavailable != null) {
    await showWebworkStructureNotice(context,
        title: 'Cannot extract', message: unavailable);
    return null;
  }
  final reported = app.blockSelection;
  final request = await showWebworkExtractDialog(
    context,
    section: active.section,
    anchor: reported != null &&
            reported.appliesTo(active.locator, active.section.id)
        ? reported.blockId
        : null,
  );
  if (request == null || !context.mounted) return null;

  final WebworkExtraction result;
  final hostBefore = active.section.clone();
  try {
    result = await _withAnnotations(
      app,
      active.locator,
      _extractLabel,
      () => webworkExtractSelection(
        host: active.section,
        selection: request.selection,
        target: request.target,
        newSectionId: _newId(),
        newId: _newId,
        label: _extractLabel,
      ),
      (store, author, result) => webworkFollowExtraction(
        store,
        hostBefore: hostBefore,
        host: active.section,
        selection: request.selection,
        extraction: result,
        author: author,
        now: DateTime.now().toUtc(),
        label: _extractLabel,
      ),
    );
  } on WebworkExtractionRefused catch (refused) {
    if (!context.mounted) return null;
    await showWebworkStructureNotice(
      context,
      title: 'Not extracted',
      message: 'Nothing was changed: ${refused.reason}',
      items: refused.itemIds,
    );
    return null;
  }
  if (!context.mounted) return result.section;
  if (result.opensEditor) {
    // §2 rule 1: the target holds the result but it is not yet what the user
    // will want, so its editor opens at once. The one exception to the rule
    // every other section-creating action follows (woneprpd107, D4 §6.1) —
    // and the spec's, because the next act here is to finish the section.
    app.workspace
        .openSection(locator: active.locator, sectionId: result.section.id);
  }
  final name = webworkQuotedHeadline(result.section);
  showWebworkCreatedSectionNotice(
    context,
    app,
    section: result.section,
    message: result.lossyItems.isEmpty
        ? 'Extracted to $name.'
        : 'Extracted to $name. ${result.lossyItems.length} '
            'item${result.lossyItems.length == 1 ? '' : 's'} could not keep '
            'every detail in a ${result.section.type.name} section.',
  );
  return result.section;
}

/// D5 §3.1: inlines one of the active section's references.
///
/// Returns whether anything was inlined.
Future<bool> runWebworkInline(BuildContext context) async {
  final app = WebworkAppState.of(context);
  final active = _active(app);
  if (active == null) return false;
  final unavailable = webworkInlineUnavailable(active.section);
  if (unavailable != null) {
    await showWebworkStructureNotice(context,
        title: 'Cannot inline', message: unavailable);
    return false;
  }
  final resolver = app.resolver;
  final candidates = <WebworkInlineCandidate>[];
  for (final ref in webworkOutgoingRefs(active.section).toSet()) {
    final part = active.document.resolveRef(ref, resolver: resolver);
    // A positional body holds a reference in its slot *and* at its place in
    // the body, which is one holding. Two slots, or two places, is two.
    final slots =
        active.section.children.where((child) => child.ref == ref).length;
    final places =
        webworkBodyRefs(active.section).where((other) => other == ref).length;
    final held = slots > places ? slots : places;
    // Every site but this one.
    final sites = part == null
        ? const <WebworkReferenceSite>[]
        : [
            for (final site in webworkReferenceSites(
              document: part.document ?? active.document,
              sectionId: part.id,
              others: app.workspace.documents,
              resolver: resolver,
            ))
              if (!(site.sectionId == active.section.id &&
                  (site.documentLocator == null
                      ? identical(part.document, active.document)
                      : site.documentLocator == active.locator)))
                site,
          ];
    candidates.add(WebworkInlineCandidate(
      ref: ref,
      part: part,
      refusal: part == null
          ? 'The reference does not resolve.'
          : webworkInlineRefusal(host: active.section.type, part: part.type),
      sharedWith: sites,
      heldTwice: held > 1,
    ));
  }
  final choice = await showWebworkInlineDialog(
    context,
    host: active.section,
    candidates: candidates,
  );
  if (choice == null || !context.mounted) return false;

  final hostBefore = active.section.clone();
  final part = choice.candidate.part?.clone();
  try {
    final result = await _withAnnotations(
      app,
      active.locator,
      _inlineLabel,
      () => webworkInlineEmbedded(
        host: active.section,
        ref: choice.candidate.ref,
        newId: _newId,
        mode: choice.mode,
        deletePart: choice.deletePart,
        resolver: resolver,
        label: _inlineLabel,
      ),
      (store, author, result) async => part == null
          ? const WebworkAnnotationFollow(edits: [])
          : webworkFollowInline(
              store,
              part: part,
              hostBefore: hostBefore,
              host: active.section,
              ref: choice.candidate.ref,
              result: result,
              author: author,
              now: DateTime.now().toUtc(),
              label: _inlineLabel,
            ),
    );
    if (!context.mounted) return true;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(switch ((choice.mode, result.partDeleted)) {
        (WebworkInlineMode.copy, _) =>
          'Inlined a copy. The section itself is unchanged.',
        (_, true) => 'Inlined, and the section was deleted.',
        (_, false) => 'Inlined. The section was kept.',
      }),
    ));
    return true;
  } on WebworkInlineRefused catch (refused) {
    if (!context.mounted) return false;
    await showWebworkStructureNotice(
      context,
      title: 'Not inlined',
      message: 'Nothing was changed: ${refused.reason}',
      items: refused.itemIds,
    );
    return false;
  }
}

const _extractLabel = 'Extract to section';
const _inlineLabel = 'Inline section';

/// Runs a structural [operation] on the document open at [locator] and moves
/// the annotations it carried with it ([follow]), as **one** history entry —
/// D5 §1.1: undo returns the block and its comment together.
///
/// A document group cannot hold a collaboration write, so the two meet in the
/// document's [WebworkUndoStack.group], where both are recorded. A refusal
/// from [operation] is thrown before anything is written and leaves no entry.
///
/// A store write that fails is **reported** through the history and does not
/// undo the operation: the extraction stands, the annotations not yet moved
/// stay on the section they were on (kept, shown at section level), and the
/// moves already made are in the entry, so undo reverses all of it. A flush
/// that fails is a delivery failure (D11 §7.3), reported the same way.
///
/// With no collaboration store for the document there is nothing to follow,
/// and the operation runs on its own.
Future<T> _withAnnotations<T>(
  WebworkAppState app,
  String locator,
  String label,
  T Function() operation,
  Future<WebworkAnnotationFollow> Function(
    WebworkAnnotationStore store,
    String author,
    T result,
  ) follow,
) async {
  final store = app.annotationsFor(locator);
  final author = app.annotations?.author;
  final history = app.undoFor(locator);
  if (store == null || author == null) return operation();

  Future<(T, WebworkAnnotationFollow)> run() async {
    final result = operation();
    final followed = await follow(store, author, result);
    if (history != null) followed.edits.forEach(history.recordAnnotation);
    return (result, followed);
  }

  final (result, followed) =
      history == null ? await run() : await history.group(label, run);
  void report(WebworkDiagnosticNotice notice) {
    if (history != null) {
      history.onFailure(notice);
    } else {
      app.annotations?.reportDeliveryFailure(store.scope, notice);
    }
  }

  if (followed.failed) {
    report(webworkAnnotationFollowNotice(
      scope: store.scope.folder,
      sectionId: followed.failedSectionId ?? '',
      label: label,
      moved: followed.moved,
      error: followed.error!,
    ));
  }
  if (followed.edits.isNotEmpty) {
    try {
      await store.flush();
    } catch (error) {
      report(webworkAnnotationDeliveryNotice(
        scope: store.scope.folder,
        sectionId: followed.edits.first.sectionId,
        label: label,
        error: error,
      ));
    }
  }
  return result;
}

/// D5 §3.2: inserts a reference to an existing section into the active one.
///
/// Returns whether a reference was inserted.
Future<bool> runWebworkInsertReference(BuildContext context) async {
  final app = WebworkAppState.of(context);
  final active = _active(app);
  if (active == null) return false;
  final reported = app.blockSelection;
  return _insertReference(
    context,
    app: app,
    locator: active.locator,
    section: active.section,
    anchor: reported != null &&
            reported.appliesTo(active.locator, active.section.id)
        ? reported.blockId
        : null,
    embedOnly: false,
  );
}

/// D6 §3.2: embeds a section into [section], a section of the document open
/// at [locator], after the block [afterBlockId] — what a body's own "Embed
/// section…" command runs.
///
/// The same picker, the same checks and the same write as
/// [runWebworkInsertReference]. It differs in who says where: the body that
/// asked names its own section and block, where the icon bar reads the active
/// tab and the selection last reported.
///
/// Returns whether a section was embedded.
Future<bool> runWebworkEmbedSection(
  BuildContext context, {
  required String locator,
  required WebworkSection section,
  String? afterBlockId,
}) =>
    _insertReference(
      context,
      app: WebworkAppState.of(context),
      locator: locator,
      section: section,
      anchor: afterBlockId,
      embedOnly: true,
    );

Future<bool> _insertReference(
  BuildContext context, {
  required WebworkAppState app,
  required String locator,
  required WebworkSection section,
  required String? anchor,
  required bool embedOnly,
}) async {
  final active = (locator: locator, section: section);
  final unavailable = webworkReferenceUnavailable(active.section);
  if (unavailable != null) {
    await showWebworkStructureNotice(context,
        title: 'Cannot insert a reference', message: unavailable);
    return false;
  }
  final picked = await showWebworkSectionPicker(
    context,
    app: app,
    fromLocator: active.locator,
    host: active.section,
    embedOnly: embedOnly,
  );
  if (picked == null || !context.mounted) return false;

  try {
    webworkInsertReference(
      host: active.section,
      ref: picked.ref,
      newId: _newId,
      embedded: picked.embedded,
      blockIndex: _blockAfter(active.section, anchor),
      cell: _emptyCell(active.section, anchor),
      resolver: app.resolver,
      holderLocator: active.locator,
    );
  } on WebworkReferenceRefused catch (refused) {
    if (!context.mounted) return false;
    await showWebworkStructureNotice(
      context,
      title: 'Reference not inserted',
      message: 'Nothing was changed: ${refused.reason}',
    );
    return false;
  }
  return true;
}

/// The block index just after the block the editor reported, or null.
int? _blockAfter(WebworkSection host, String? anchor) {
  if (anchor == null || host.type != WebworkSectionType.text) return null;
  final blocks = host.content['blocks'];
  if (blocks is! List) return null;
  final at = blocks.indexWhere((b) => b is Map && b['id'] == anchor);
  return at < 0 ? null : at + 1;
}

/// The cell the editor reported, when it is empty; null otherwise.
CellAddress? _emptyCell(WebworkSection host, String? anchor) {
  if (anchor == null || host.type != WebworkSectionType.spreadsheet) {
    return null;
  }
  final cells = host.content['cells'];
  if (cells is Map && cells.containsKey(anchor)) return null;
  try {
    return CellAddress.parse(anchor);
  } on FormatException {
    return null;
  }
}

/// Opens [locator] into the workspace so a reference into it can be read and
/// checked. Returns the opened document, or null when it could not be opened.
Future<WebworkDocument?> webworkOpenForReference(
  BuildContext context,
  String locator,
) async {
  final app = WebworkAppState.of(context);
  final already = app.workspace.documents[locator];
  if (already != null) return already;
  final returnTo = app.workspace.activeTab;
  try {
    final open = await withWebworkKeyFlow(
      context,
      locator,
      () => app.lifecycle.open(locator),
    );
    if (open == null) return null;
    app.workspace.openDocument(open);
    // Opening reveals the document's root as a tab; the reference is being
    // inserted somewhere else, and that is where the user still is.
    if (returnTo != null) {
      app.workspace.openSection(
        locator: returnTo.documentLocator,
        sectionId: returnTo.sectionId,
      );
    }
    return open.document;
  } on Object {
    return null;
  }
}

/// One action of the §2.4 Structure group, as a surface offers it.
class WebworkStructureAction {
  final String id;
  final String label;
  final IconData icon;

  /// Why it does not apply to the active section, or null when it does.
  final String? unavailable;
  final Future<void> Function(BuildContext context) run;

  const WebworkStructureAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.unavailable,
    required this.run,
  });
}

/// The Structure group for [active], in §2.4's order. One list, so the icon
/// bar and the phone's overflow menu cannot offer different things.
List<WebworkStructureAction> webworkStructureActions(WebworkSection? active) =>
    [
      WebworkStructureAction(
        id: 'extract',
        label: 'Extract to section',
        icon: Icons.call_split,
        unavailable: webworkExtractUnavailable(active),
        run: runWebworkExtract,
      ),
      WebworkStructureAction(
        id: 'inline',
        label: 'Inline section',
        icon: Icons.call_merge,
        unavailable: webworkInlineUnavailable(active),
        run: runWebworkInline,
      ),
      WebworkStructureAction(
        id: 'insert-reference',
        label: 'Insert reference',
        icon: Icons.add_link,
        unavailable: webworkReferenceUnavailable(active),
        run: runWebworkInsertReference,
      ),
    ];
