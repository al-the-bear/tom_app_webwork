/// The D5 §5 three-way merge view — the one place a Webwork conflict is
/// resolved, whichever path produced it.
///
/// A conflict reaches this view from a save that lost a CAS race (D1 §8.4
/// records), from a D28 §4 sync cycle, or from the status line's conflict
/// field. All arrive as [TomSyncConflict] records, so D28 §8's "adds no new
/// conflict UI" is not a rule anyone has to remember — there is exactly one view
/// and every producer routes to it.
///
/// **Two kinds of conflict, one queue.** A D28 §9 sync unit is a document or a
/// collaboration sidecar, so the queue holds section conflicts (D1 §8.3, one per
/// section) alongside annotation conflicts (D11 §7.2, one per `(section, kind,
/// id)`). They differ only in what a *row* renders and what confirming one
/// writes; the list, the selection, the decision bar and the confirm flow are
/// shared. The view itself is `tom_reusable_ui`'s [TomMergeView]; what is
/// Webwork's is the rows (a sealed [_ConflictRow] over the three conflict
/// kinds), the two renderers it registers, and what confirming writes.
///
/// The section panes render through the shell's own
/// [WebworkContentViewRegistry] with `readOnly: true`, so a spreadsheet conflict
/// is compared as a grid and a rich text conflict as rich text, using the *same*
/// renderer the editor uses. A second, merge-only renderer per content type
/// would be a renderer that is only exercised during conflicts — wrong exactly
/// where being wrong costs the most.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:flutter/material.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../content/content_view_registry.dart';
import '../shell/app_state.dart';
import '../sync/sync_controller.dart';

/// Opens the merge view over the workspace's flagged conflicts.
///
/// Scoped to [locator] when given — the per-document indicator's action — and
/// to every conflicted container otherwise, because a user with two conflicted
/// documents has one queue of work rather than two.
///
/// The app state is read **here** and re-provided inside the dialog, rather
/// than looked up from the dialog's own context. `showDialog` mounts its
/// subtree under the root navigator's overlay, which sits *above* the
/// [WebworkAppScope] the shell installs inside `MaterialApp.home` — so a
/// lookup from inside the route finds nothing and asserts, at precisely the
/// moment a user clicked a conflict. Re-providing keeps the dialog listening
/// to the same state, so resolving a conflict still empties the list live.
///
/// [conflicts] hands the view a caller's own conflicts directly (D5 S13) —
/// any `(base, ours, theirs)` triple, as [webworkSectionConflict], for a
/// document open at [WebworkDocumentConflicts.locator]. The view then shows
/// those and nothing else, and resolves them exactly as it resolves the
/// workspace's own.
Future<void> showWebworkMergeView(
  BuildContext context, {
  String? locator,
  WebworkDocumentConflicts? conflicts,
}) {
  final state = WebworkAppState.of(context);
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => WebworkAppScope(
      state: state,
      child: Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: WebworkMergeView(locator: locator, conflicts: conflicts),
      ),
    ),
  );
}

/// The merge view proper, over the workspace's queue or a caller's own
/// conflicts.
class WebworkMergeView extends StatelessWidget {
  /// Restricts the queue to one container; null shows every conflicted one.
  final String? locator;

  /// Conflicts a caller hands over directly rather than through the
  /// workspace's queue (D5 S13: the view accepts any `(base, ours, theirs)`
  /// triple from any caller). When given, the view shows these and nothing
  /// else, and [locator] is ignored.
  ///
  /// They are resolved like the queue's: the chosen version is written into
  /// the document open at their locator, the §8.4 record is retired, and the
  /// workspace's flag for the section — if the queue held one too — is
  /// cleared. A confirmed row leaves the list.
  final WebworkDocumentConflicts? conflicts;

  const WebworkMergeView({super.key, this.locator, this.conflicts});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return TomMergeView(
      rows: _rows(app),
      renderers: webworkMergeRenderers(),
      // A caller's own conflicts have no queue to retire them, so the view
      // remembers which it settled.
      rememberSettled: conflicts != null,
      needsSave: (row) => webworkResolutionNeedsSave(
        isSectionConflict: row is _SectionScopedRow,
        isTracked: app.sync.isTracked(row.locator),
      ),
      onConfirm: (row, resolution) =>
          _confirm(app, row as _ConflictRow, resolution),
    );
  }

  List<_ConflictRow> _rows(WebworkAppState app) {
    final handed = conflicts;
    final groups = handed == null
        ? [
            for (final group in app.sync.conflicts)
              if (locator == null || group.locator == locator) group,
          ]
        : [handed];
    return [
      for (final group in groups)
        for (final conflict in group.conflicts)
          _ConflictRow.of(
            locator: group.locator,
            conflict: conflict,
            // A reopened §8.4 record carries only the version that *lost*;
            // the one that won is whatever the live document holds now.
            document: app.workspace.documents[group.locator],
          ),
    ];
  }

  /// Writes the decision into the live container and retires the conflict flag.
  ///
  /// Both branches do the same two things in the same order — **write, then
  /// retire** — through the container's own ordinary mutation path, so the
  /// flag is purely a flag: the resolution is already in the working copy by
  /// the time it is cleared, and the next cycle publishes it like any other
  /// edit. The superseded version is not discarded here: the next save
  /// retains the live version in history as it does for any overwritten
  /// section, and the merge already retained the auto-loser.
  Future<void> _confirm(
    WebworkAppState app,
    _ConflictRow row,
    TomMergeResolution resolution,
  ) async {
    switch (row) {
      case _SectionScopedRow(:final sectionId):
        final document = app.workspace.documents[row.locator];
        if (document != null) {
          // One group, through core (D5 §9): the chosen version is written
          // with the §2.3 field updates, so the section keeps its identity,
          // and the record's retirement is the last step of the same group —
          // one decision, one undo entry (D2 §7).
          webworkResolveSectionConflict(
            document,
            sectionId,
            resolution.value as WebworkSection?,
          );
        }
        app.sync.resolved(row.locator, sectionId: sectionId);

      case _AnnotationRow(:final conflict):
        // Retired by identity, not by anchor: a sidecar merge flags one
        // conflict per annotation item and several can share a section.
        await app.sync.resolveAnnotation(
          row.locator,
          conflict,
          resolution.value as Map<String, Object?>?,
        );
    }
  }
}

/// The renderers the merge view draws Webwork's versions with: a section
/// through the shell's own content-view registry (passwords as a masked field
/// table), an annotation item as a field table.
TomMergeRendererRegistry webworkMergeRenderers() => TomMergeRendererRegistry()
  ..register(_sectionKind, (context, request) {
    final row = request.row as _SectionScopedRow;
    final app = WebworkAppState.of(context);
    return WebworkMergeSectionBody(
      section: request.value as WebworkSection,
      document: app.workspace.documents[row.locator],
      readOnly: request.readOnly,
      onChanged: request.onChanged,
      counterpart: row.counterpartOf(request.label),
    );
  })
  ..register(_annotationKind, (context, request) {
    final row = request.row as _AnnotationRow;
    return WebworkAnnotationMergeBody(
      kind: row.conflict.kind,
      item: request.value as Map<String, Object?>,
    );
  });

const _sectionKind = 'webwork-section';
const _annotationKind = 'webwork-annotation';

/// Whether resolving this conflict leaves the decision **only in memory**, so
/// the view has to say so (`woneprpc49`).
///
/// Resolution writes the chosen side into the open document and marks it dirty.
/// It deliberately does **not** re-save, and that is the decision rather than
/// an omission:
///
/// * a re-save can lose its own race, and would then re-open this view from
///   inside its own dismissal;
/// * `_confirm` is per ROW, so re-saving on confirm would mean N saves for N
///   conflicts, each able to race;
/// * and the view is reached from two producers — a save the user made, and a
///   sync cycle they did not. Injecting a save into the second is the kind of
///   second write path seam S8 exists against.
///
/// So the resolution travels the way every other edit does, and what carries it
/// depends on the workspace. Two cases do NOT need saying, and conflating them
/// would make the statement noise:
///
/// * an **annotation** resolution is already on disk — `resolveAnnotation`
///   goes through the D11 store, and every store mutation flushes (§7.3);
/// * a **synced** document is carried by the next cycle without the user doing
///   anything, and the sync indicator is the surface for that. Asked through
///   [WebworkSyncController.isTracked] and NOT through `statusFor`, which is
///   non-null in a local-only workspace too — `recordConflicts` synthesizes a
///   status there on purpose, so a predicate built on it would suppress this
///   statement in exactly the case that needs it.
///
/// Which leaves the one case the user cannot otherwise know about: a section
/// conflict in a workspace with no loop over this document. There, the save
/// that would have persisted it has already finished — it is what produced the
/// conflict — so nothing is coming.
@visibleForTesting
bool webworkResolutionNeedsSave({
  required bool isSectionConflict,
  required bool isTracked,
}) => isSectionConflict && !isTracked;

// ── Rows ──────────────────────────────────────────────────────────────────

/// One conflict in the queue, in the shape the view renders it.
///
/// Sealed over the two things a D28 §9 unit can produce. The base carries only
/// what the *list* needs — a key, a name, a subtitle and the sides — so adding a
/// row kind means teaching the renderer, never the list, the selection or the
/// decision bar.
sealed class _ConflictRow extends TomMergeRow {
  @override
  final String locator;

  const _ConflictRow({required this.locator});

  /// Builds the row that can render [conflict].
  ///
  /// The one place the queue's heterogeneity is resolved, and a dispatch rather
  /// than a method on the conflict: how a conflict is *displayed* is a UI
  /// decision, and [TomSyncConflict] deliberately carries nothing but its
  /// anchor.
  static _ConflictRow of({
    required String locator,
    required TomSyncConflict conflict,
    WebworkDocument? document,
  }) => switch (conflict) {
    TomMergeConflict<WebworkSection>() => _SectionRow(locator: locator, conflict: conflict),
    TomConflictRecord<WebworkSection>() => _RecordRow(
      locator: locator,
      conflict: conflict,
      kept: document?.sections[conflict.key],
    ),
    WebworkAnnotationConflict() => _AnnotationRow(
      locator: locator,
      conflict: conflict,
    ),
    _ => throw ArgumentError.value(
      conflict,
      'conflict',
      'No merge row renders this conflict kind',
    ),
  };

  static String _when(DateTime? at) =>
      at == null ? 'unknown' : at.toLocal().toString().split('.').first;
}

/// A conflict on a document **section**, at either of the two resolutions one
/// can reach the view in.
///
/// Both settle the same way — write the chosen version into the open document,
/// clear the §8.4 record, retire the flag — so [_MergeViewState._confirm]
/// matches this rather than each subclass, and adding a third grade of section
/// conflict would not give it a third branch to forget.
sealed class _SectionScopedRow extends _ConflictRow {
  const _SectionScopedRow({required super.locator});

  /// The section this row settles.
  String get sectionId;

  @override
  String get kind => _sectionKind;

  /// The version facing the pane labelled [label], used solely to answer "is
  /// the password the same?" without revealing either value; null for the
  /// base and the result.
  WebworkSection? counterpartOf(String label);

  /// Cloned, because the result pane is editable and typing into it must not
  /// mutate the version the row still renders.
  @override
  Object? take(TomMergeSide side) => (side.value as WebworkSection?)?.clone();
}

/// A document section conflict (D1 §8.3), as the merge that produced it saw it.
final class _SectionRow extends _SectionScopedRow {
  final TomMergeConflict<WebworkSection> conflict;

  const _SectionRow({required super.locator, required this.conflict});

  @override
  String get sectionId => conflict.key;

  /// The section that still exists on at least one side — what the list row
  /// names. Both sides being deletions is not a conflict, so one is non-null.
  WebworkSection? get representative =>
      conflict.ours ?? conflict.theirs ?? conflict.base;

  @override
  String get key => TomMergeRow.joinKey([locator, conflict.key]);

  @override
  String get headline => representative?.headline ?? conflict.key;

  @override
  String get subtitle =>
      '${representative?.type.name ?? '?'} · '
      '${_ConflictRow._when(representative?.modified)}';

  @override
  List<TomMergeSide> get sides => [
    if (conflict.base != null) TomMergeSide('base', conflict.base),
    TomMergeSide('ours', conflict.ours),
    TomMergeSide('theirs', conflict.theirs),
  ];

  /// Cloned, because the result pane is editable and typing into it must not
  /// mutate the conflict record the list still renders from.
  @override
  TomMergeResolution get seed =>
      TomMergeResolution(value: conflict.ours?.clone(), source: 'ours');

  /// The one editable result: D5 §5's "or hand-edit the result".
  @override
  bool get resultEditable => true;

  @override
  WebworkSection? counterpartOf(String label) => switch (label) {
    'ours' => conflict.theirs,
    'theirs' => conflict.ours,
    _ => null,
  };
}

/// The §8.4 record of a conflict nobody resolved before the document was
/// closed (D1 §8.4).
///
/// The same conflict a [_SectionRow] shows, minus what only the merge that
/// produced it could know. A record survives a save because it carries the two
/// facts a later session cannot re-derive — *which section*, and *where the
/// losing version was retained* — so this row has two sides: the version that
/// was kept, which is simply the live section, and the one that was superseded,
/// read back out of history on load.
///
/// **No ancestor, and that is not a gap.** The base a conflict was classified
/// against is consumed by the merge that produced the record — the pull adopts
/// the incoming side as the next ancestor — so it is gone before the save that
/// stores the record. Two panes is the degradation D5 §5 specifies.
///
/// The sides are deliberately not labelled `ours` and `theirs`. After a reload
/// nobody knows which side was which: `retained` is whichever version lost, and
/// a label that guessed would be read as a fact by the person deciding.
final class _RecordRow extends _SectionScopedRow {
  final TomConflictRecord<WebworkSection> conflict;

  /// The live section — the version the merge chose, as it stands now.
  ///
  /// Null when the section has since been deleted, which leaves the row with
  /// one side and makes "keep it deleted" the decision on offer. That is a real
  /// state, not a broken row: the record outlives the section it anchors on.
  final WebworkSection? kept;

  const _RecordRow({
    required super.locator,
    required this.conflict,
    required this.kept,
  });

  @override
  String get sectionId => conflict.key;

  @override
  String get key => TomMergeRow.joinKey([locator, conflict.key]);

  @override
  String get headline =>
      kept?.headline ?? conflict.retained?.headline ?? conflict.key;

  @override
  String get subtitle =>
      '${kept?.type.name ?? conflict.retained?.type.name ?? '?'}'
      ' · ${_ConflictRow._when(kept?.modified)}'
      ' · unresolved from an earlier session'
      '${conflict.retained == null ? ' · nothing to compare' : ''}';

  @override
  List<TomMergeSide> get sides => [
    TomMergeSide('kept', kept),
    TomMergeSide(
      'superseded',
      conflict.retained,
      // Reached when the record survived a reopen but its snapshot did
      // not — the `.history/` file was pruned, or the KDBX entry history
      // trimmed. The record is deliberately kept in that state (D1 §9.6)
      // because *which section is unsettled* is not re-derivable; what is
      // gone is only the losing content.
      absentBecause:
          'The superseded state is no longer in the container '
          'this document was read from, so it cannot be shown. The section '
          'is still unsettled.',
    ),
  ];

  /// Cloned for the reason [_SectionRow.seed] is: the result pane is editable
  /// and must not write through to the live section the row is rendering.
  @override
  TomMergeResolution get seed =>
      TomMergeResolution(value: kept?.clone(), source: 'kept');

  /// A record's two sides are two versions of a section like any other; only
  /// which faces which differs.
  @override
  WebworkSection? counterpartOf(String label) => switch (label) {
    'kept' => conflict.retained,
    'superseded' => kept,
    _ => null,
  };
}

/// A collaboration-sidecar annotation conflict (D11 §7.2).
///
/// Anchored on a section like every other conflict, but keyed one level finer:
/// the merge runs per `(section, kind, id)` because two people annotating the
/// same section are not in conflict, and a row per *item* is what lets the view
/// say so.
final class _AnnotationRow extends _ConflictRow {
  final WebworkAnnotationConflict conflict;

  const _AnnotationRow({required super.locator, required this.conflict});

  @override
  String get kind => _annotationKind;

  @override
  String get key => TomMergeRow.joinKey([
    locator,
    conflict.sectionId,
    conflict.kind.name,
    conflict.id,
  ]);

  @override
  String get headline =>
      summarize(conflict.ours ?? conflict.theirs) ?? conflict.id;

  @override
  String get subtitle =>
      '${conflict.kind.name} · kept ${conflict.winner.name} · '
      '${conflict.sectionId}';

  /// Two sides, never three: [webworkMergeAnnotations] classifies against a base but
  /// does not retain it in the record, and showing an empty "base" pane would
  /// claim there was no ancestor rather than that it is not carried.
  @override
  List<TomMergeSide> get sides => [
    TomMergeSide('ours', conflict.ours),
    TomMergeSide('theirs', conflict.theirs),
  ];

  /// Not cloned: an annotation side is never edited in place here — the
  /// decision is pick-a-side, and the item's own editor is in the collaboration
  /// panel.
  @override
  TomMergeResolution get seed =>
      TomMergeResolution(value: conflict.ours, source: 'ours');

  /// A one-line name for an annotation item, from whichever of its text fields
  /// exists.
  ///
  /// Field-name-driven rather than kind-driven so that a D11 schema that grows
  /// a field does not silently start rendering rows as bare UUIDs.
  static String? summarize(Map<String, Object?>? item) {
    if (item == null) return null;
    for (final field in const ['body', 'title', 'text', 'summary']) {
      final value = item[field];
      if (value is String && value.trim().isNotEmpty) return value;
    }
    return null;
  }
}

/// Renders one version of a conflicted section.
///
/// Everything except passwords goes through the shell's content-view registry,
/// so the comparison uses the section's real editor. Passwords never do: D10
/// forbids a plaintext surface, and the registry's builders are editors, not
/// redaction layers. They get the D5 §5 field table instead — Title/UserName/URL
/// visible, the password itself reported only as same-or-different against the
/// other side.
class WebworkMergeSectionBody extends StatelessWidget {
  final WebworkSection? section;
  final WebworkDocument? document;
  final bool readOnly;
  final VoidCallback? onChanged;

  /// The other side, used solely to answer "is the password the same?" without
  /// revealing either value.
  final WebworkSection? counterpart;

  const WebworkMergeSectionBody({
    super.key,
    required this.section,
    required this.document,
    required this.readOnly,
    this.onChanged,
    this.counterpart,
  });

  @override
  Widget build(BuildContext context) {
    final section = this.section;
    if (section == null) {
      return const Center(child: Text('(deleted on this side)'));
    }
    if (section.type == WebworkSectionType.password) {
      return _PasswordMergeTable(section: section, counterpart: counterpart);
    }

    final document = this.document;
    if (document == null) {
      return const Center(child: Text('(document is no longer open)'));
    }

    return WebworkAppState.of(context).registry.build(
      context,
      WebworkContentViewContext(
        // Depth 0, like a tab: a merge pane shows one *version* of a
        // section at its own scope, not embedded in anything.
        scope: WebworkAppState.of(context).renderScopeFor(document),
        section: section,
        ancestors: {section.id},
        readOnly: readOnly,
        onChanged: onChanged,
      ),
    );
  }
}

/// Renders one version of a conflicted annotation item (D11 §7.2).
///
/// A field table over the serialized map rather than the item's own editor,
/// and deliberately so: an annotation is a handful of scalar fields, the two
/// sides differ in one or two of them, and what the user needs is to see
/// *which*. Standing up the comment/todo/appointment editors read-only would
/// hide exactly that behind three different layouts.
///
/// Driven by the map's own keys, so a D11 schema that grows a field shows it
/// here without this widget being taught about it.
class WebworkAnnotationMergeBody extends StatelessWidget {
  final WebworkAnnotationKind kind;
  final Map<String, Object?>? item;

  const WebworkAnnotationMergeBody({
    super.key,
    required this.kind,
    required this.item,
  });

  @override
  Widget build(BuildContext context) {
    final item = this.item;
    if (item == null) {
      return const Center(child: Text('(deleted on this side)'));
    }

    // `id` first because it is the identity the merge keyed on; the rest
    // alphabetically, so the same field lands on the same line in both panes
    // and a difference is a difference in the text, not in the layout.
    final fields = item.keys.toList()
      ..sort(
        (a, b) => a == 'id'
            ? -1
            : b == 'id'
            ? 1
            : a.compareTo(b),
      );

    return TomMergeFieldTable(
      key: const Key('webwork-merge-annotation-table'),
      fields: [
        ('kind', kind.name),
        for (final field in fields) (field, '${item[field] ?? ''}'),
      ],
    );
  }
}

class _PasswordMergeTable extends StatelessWidget {
  final WebworkSection section;
  final WebworkSection? counterpart;

  const _PasswordMergeTable({required this.section, this.counterpart});

  @override
  Widget build(BuildContext context) {
    // D10 §2.3 / §5: the secret is compared by digest — the typed view holds
    // a `TomProtectedValue`, and two of them are equal when their SHA-256
    // digests are. No plaintext is read here, so none can be drawn.
    final fields = WebworkPasswordFields.of(section);
    final ours = fields.password?.digest;
    final theirs = counterpart == null
        ? null
        : WebworkPasswordFields.of(counterpart!).password?.digest;
    final verdict = counterpart == null
        ? '••••••••'
        : (ours == theirs ? '•••••••• (same)' : '•••••••• (differs)');

    return TomMergeFieldTable(
      key: const Key('webwork-merge-password-table'),
      fields: [
        ('Title', section.headline),
        ('UserName', fields.username ?? ''),
        ('URL', fields.url ?? ''),
        ('Password', verdict),
      ],
    );
  }
}
