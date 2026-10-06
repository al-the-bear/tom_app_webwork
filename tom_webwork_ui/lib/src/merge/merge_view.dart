/// The D5 §5 three-way merge view — the one place a Webwork conflict is
/// resolved, whichever path produced it.
///
/// A conflict reaches this view from a save that lost a CAS race (D1 §8.4
/// records), from a D28 §4 sync cycle, or from the status line's conflict
/// field. All arrive as [WebworkSyncConflict] records, so D28 §8's "adds no new
/// conflict UI" is not a rule anyone has to remember — there is exactly one view
/// and every producer routes to it.
///
/// **Two kinds of conflict, one queue.** A D28 §9 sync unit is a document or a
/// collaboration sidecar, so the queue holds section conflicts (D1 §8.3, one per
/// section) alongside annotation conflicts (D11 §7.2, one per `(section, kind,
/// id)`). They differ only in what a *row* renders and what confirming one
/// writes; the list, the selection, the decision bar and the confirm flow are
/// shared. That is why the heterogeneity is a sealed [_ConflictRow] rather than
/// a second view — the fork is at the renderer, not at the door.
///
/// The section panes render through the shell's own
/// [WebworkContentViewRegistry] with `readOnly: true`, so a spreadsheet conflict
/// is compared as a grid and a rich text conflict as rich text, using the *same*
/// renderer the editor uses. A second, merge-only renderer per content type
/// would be a renderer that is only exercised during conflicts — wrong exactly
/// where being wrong costs the most.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../content/content_view_registry.dart';
import '../shell/app_state.dart';
import '../sync/sync_controller.dart';

/// What the user has decided for one conflicted item.
///
/// A resolution can be a **deletion** (the side they picked deleted the thing),
/// which is why this is a wrapper and not a nullable value: `null` would be
/// indistinguishable from "not decided yet", and confirming a decision nobody
/// made is how content disappears.
///
/// [value] is a [WebworkSection] for a document conflict and a serialized
/// annotation item for a sidecar one. Untyped for the same reason
/// [WebworkAnnotationConflict] carries maps: comments, todos and appointments
/// share no supertype, and inventing one to satisfy this class would put a model
/// decision in a widget. The typed accessors below are how callers get back to
/// solid ground.
class WebworkMergeResolution {
  /// The chosen version, or null to delete it.
  final Object? value;

  /// Which side it came from, for the label. Null once hand-edited.
  final String? source;

  const WebworkMergeResolution({required this.value, this.source});

  bool get deletes => value == null;

  /// The chosen section — null for a deletion *and* for a sidecar conflict.
  WebworkSection? get section =>
      value is WebworkSection ? value! as WebworkSection : null;

  /// The chosen annotation item — null for a deletion *and* for a document
  /// conflict.
  Map<String, Object?>? get annotation =>
      value is Map<String, Object?> ? value! as Map<String, Object?> : null;
}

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
/// any `(base, ours, theirs)` triple, as [WebworkMergeConflict.triple], for a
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

/// The merge view proper: a conflict list on the left, the read-only sides plus
/// the result on the right.
class WebworkMergeView extends StatefulWidget {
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
  State<WebworkMergeView> createState() => _WebworkMergeViewState();
}

class _WebworkMergeViewState extends State<WebworkMergeView> {
  /// Decisions taken but not yet confirmed, keyed by [_ConflictRow.key].
  final Map<String, WebworkMergeResolution> _resolutions = {};

  String? _selectedKey;

  /// Rows of [WebworkMergeView.conflicts] already confirmed. The queue's rows
  /// leave when the queue retires them; a caller's own have no queue, so the
  /// view remembers.
  final Set<String> _settled = {};

  /// The working decision for [row], seeded on first sight.
  ///
  /// Seeded here rather than rebuilt inline because a hand-edited result must
  /// survive a rebuild: recreating the default on every `build` would silently
  /// throw away every keystroke the user typed into the result editor.
  ///
  /// D5 §5 seeds it with *ours* — what this device believes, and the side the
  /// automatic merge may have overruled, so the version most at risk of being
  /// lost without a person looking is the one put in front of them.
  WebworkMergeResolution _resolutionFor(_ConflictRow row) =>
      _resolutions.putIfAbsent(row.key, () => row.seed);

  /// The queue, with the conflicts that offer a comparison first.
  ///
  /// A conflict a person can decide between is worth their attention before
  /// one where a side cannot be shown and the only decision is to keep what
  /// is there. Within each half the order is the queue's own.
  List<_ConflictRow> _rows(WebworkAppState app) {
    final handed = widget.conflicts;
    final groups = handed == null
        ? [
            for (final group in app.sync.conflicts)
              if (widget.locator == null || group.locator == widget.locator)
                group,
          ]
        : [handed];
    final rows = [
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
    final open = [
      for (final row in rows)
        if (!_settled.contains(row.key)) row,
    ];
    return [
      for (final row in open)
        if (row.comparable) row,
      for (final row in open)
        if (!row.comparable) row,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final rows = _rows(app);

    if (rows.isEmpty) {
      return _Frame(
        title: 'Resolve conflicts',
        child: const Center(
          key: Key('webwork-merge-empty'),
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Text('No conflicts to resolve.'),
          ),
        ),
      );
    }

    final selected = rows.firstWhere(
      (row) => row.key == _selectedKey,
      orElse: () => rows.first,
    );

    return _Frame(
      title: 'Resolve conflicts (${rows.length})',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 720;
          final detail = _MergeDetail(
            key: ValueKey(selected.key),
            row: selected,
            narrow: narrow,
            resolution: _resolutionFor(selected),
            onResolutionChanged: (resolution) =>
                setState(() => _resolutions[selected.key] = resolution),
            onConfirm: () => _confirm(app, selected),
            needsSave: webworkResolutionNeedsSave(
              isSectionConflict: selected is _SectionScopedRow,
              isTracked: app.sync.isTracked(selected.locator),
            ),
          );

          if (narrow) {
            return Column(
              children: [
                _ConflictDropdown(
                  rows: rows,
                  selected: selected,
                  onSelected: (row) => setState(() => _selectedKey = row.key),
                ),
                const Divider(height: 1),
                Expanded(child: detail),
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 260,
                child: _ConflictList(
                  rows: rows,
                  selected: selected,
                  onSelected: (row) => setState(() => _selectedKey = row.key),
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(child: detail),
            ],
          );
        },
      ),
    );
  }

  /// Writes the decision into the live container and retires the conflict flag.
  ///
  /// Both branches do the same two things in the same order — **write, then
  /// retire** — through the container's own ordinary mutation path. That is
  /// what makes the flag purely a flag: the resolution is already in the
  /// working copy by the time it is cleared, and the next cycle publishes it
  /// like any other edit.
  ///
  /// The superseded version is **not** discarded here: the version that is live
  /// right now goes into `.history/` (or the KDBX entry's history) on the next
  /// save exactly as any overwritten section does, and the merge already
  /// snapshotted the auto-loser. So "retains both conflicting versions" needs
  /// no machinery of its own — it needs this code to not invent a second write
  /// path that bypasses the one that does it.
  Future<void> _confirm(WebworkAppState app, _ConflictRow row) async {
    // Through the seeding accessor, not a raw lookup: a row confirmed without
    // ever being touched must resolve to *ours*, not to a missing decision that
    // reads as a deletion.
    final resolution = _resolutionFor(row);

    switch (row) {
      case _SectionScopedRow(:final sectionId):
        final document = app.workspace.documents[row.locator];
        if (document != null) {
          // One group, through core (D5 §9): the chosen version is written
          // with the §2.3 field updates — `updateContent`, `updateHeadline`,
          // `updateCategories` and the rest — so the section keeps its
          // identity and every index hears an edit rather than a removal and
          // an addition. A deletion is `deleteSection`.
          //
          // The record's retirement is the **last step of the same group**.
          // Confirming is one decision, and D2 §7 makes one decision one undo
          // entry; with the retirement outside the group, undo put the old
          // section back while the document went on claiming it was settled
          // — unsettled content under a settled record, which is the one
          // combination §8.4 exists to prevent (wonecodeprpd3). Without the
          // retirement the queue would empty on screen and stay full on
          // disk, and the conflict would be waiting again the next time the
          // document was opened.
          webworkResolveSectionConflict(
            document,
            sectionId,
            resolution.section,
          );
        }
        app.sync.resolved(row.locator, sectionId: sectionId);

      case _AnnotationRow(:final conflict):
        // Retired by identity, not by anchor: a sidecar merge flags one
        // conflict per annotation item and several can share a section, so
        // clearing the anchor would discard the comments next to this one.
        await app.sync.resolveAnnotation(
          row.locator,
          conflict,
          resolution.annotation,
        );
    }

    if (!mounted) return;
    setState(() {
      if (widget.conflicts != null) _settled.add(row.key);
      _resolutions.remove(row.key);
      _selectedKey = null;
    });
  }
}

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
}) =>
    isSectionConflict && !isTracked;

// ── Rows ──────────────────────────────────────────────────────────────────

/// One conflict in the queue, in the shape the view renders it.
///
/// Sealed over the two things a D28 §9 unit can produce. The base carries only
/// what the *list* needs — a key, a name, a subtitle and the sides — so adding a
/// row kind means teaching the renderer, never the list, the selection or the
/// decision bar.
sealed class _ConflictRow {
  final String locator;

  const _ConflictRow({required this.locator});

  /// Builds the row that can render [conflict].
  ///
  /// The one place the queue's heterogeneity is resolved, and a dispatch rather
  /// than a method on the conflict: how a conflict is *displayed* is a UI
  /// decision, and [WebworkSyncConflict] deliberately carries nothing but its
  /// anchor.
  static _ConflictRow of({
    required String locator,
    required WebworkSyncConflict conflict,
    WebworkDocument? document,
  }) =>
      switch (conflict) {
        WebworkMergeConflict() => _SectionRow(locator: locator, conflict: conflict),
        WebworkConflictRecord() => _RecordRow(
            locator: locator,
            conflict: conflict,
            kept: document?.sections[conflict.sectionId],
          ),
        WebworkAnnotationConflict() =>
          _AnnotationRow(locator: locator, conflict: conflict),
        _ => throw ArgumentError.value(
            conflict,
            'conflict',
            'No merge row renders this conflict kind',
          ),
      };

  /// Identifies the row across rebuilds and keys its pending decision.
  ///
  /// Segments are joined with a NUL because every part is user-controlled text:
  /// a separator that can occur inside a segment lets two different conflicts
  /// produce one key, which would silently apply one row's decision to another.
  String get key;

  String get headline;
  String get subtitle;

  /// The versions on offer, in D5 §5 order. A missing side is simply absent —
  /// the two-pane degradation is this list being shorter, not a second layout.
  List<_Side> get sides;

  /// The decision this row starts on.
  WebworkMergeResolution get seed;

  /// Whether every side can be shown, so that there is something to compare.
  ///
  /// False for a §8.4 record whose superseded state is no longer in the
  /// container (D1 §9.6). A side that *deleted* the section can be shown: it
  /// is a version, and taking it is a decision.
  bool get comparable => sides.every((side) => !side.unreachable);

  static String _join(List<String> parts) => parts.join('\u0000');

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
}

/// A document section conflict (D1 §8.3), as the merge that produced it saw it.
final class _SectionRow extends _SectionScopedRow {
  final WebworkMergeConflict conflict;

  const _SectionRow({required super.locator, required this.conflict});

  @override
  String get sectionId => conflict.sectionId;

  /// The section that still exists on at least one side — what the list row
  /// names. Both sides being deletions is not a conflict, so one is non-null.
  WebworkSection? get representative =>
      conflict.ours ?? conflict.theirs ?? conflict.base;

  @override
  String get key => _ConflictRow._join([locator, conflict.sectionId]);

  @override
  String get headline => representative?.headline ?? conflict.sectionId;

  @override
  String get subtitle => '${representative?.type.name ?? '?'} · '
      '${_ConflictRow._when(representative?.modified)}';

  @override
  List<_Side> get sides => [
        if (conflict.base != null) _Side('base', conflict.base),
        _Side('ours', conflict.ours),
        _Side('theirs', conflict.theirs),
      ];

  /// Cloned, because the result pane is editable and typing into it must not
  /// mutate the conflict record the list still renders from.
  @override
  WebworkMergeResolution get seed =>
      WebworkMergeResolution(value: conflict.ours?.clone(), source: 'ours');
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
  final WebworkConflictRecord conflict;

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
  String get sectionId => conflict.sectionId;

  @override
  String get key => _ConflictRow._join([locator, conflict.sectionId]);

  @override
  String get headline =>
      kept?.headline ?? conflict.retained?.headline ?? conflict.sectionId;

  @override
  String get subtitle => '${kept?.type.name ?? conflict.retained?.type.name ?? '?'}'
      ' · ${_ConflictRow._when(kept?.modified)}'
      ' · unresolved from an earlier session'
      '${conflict.retained == null ? ' · nothing to compare' : ''}';

  @override
  List<_Side> get sides => [
        _Side('kept', kept),
        _Side(
          'superseded',
          conflict.retained,
          // Reached when the record survived a reopen but its snapshot did
          // not — the `.history/` file was pruned, or the KDBX entry history
          // trimmed. The record is deliberately kept in that state (D1 §9.6)
          // because *which section is unsettled* is not re-derivable; what is
          // gone is only the losing content.
          absentBecause: 'The superseded state is no longer in the container '
              'this document was read from, so it cannot be shown. The section '
              'is still unsettled.',
        ),
      ];

  /// Cloned for the reason [_SectionRow.seed] is: the result pane is editable
  /// and must not write through to the live section the row is rendering.
  @override
  WebworkMergeResolution get seed =>
      WebworkMergeResolution(value: kept?.clone(), source: 'kept');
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
  String get key => _ConflictRow._join([
        locator,
        conflict.sectionId,
        conflict.kind.name,
        conflict.id,
      ]);

  @override
  String get headline => summarize(conflict.ours ?? conflict.theirs) ?? conflict.id;

  @override
  String get subtitle =>
      '${conflict.kind.name} · kept ${conflict.winner.name} · '
      '${conflict.sectionId}';

  /// Two sides, never three: [webworkMergeAnnotations] classifies against a base but
  /// does not retain it in the record, and showing an empty "base" pane would
  /// claim there was no ancestor rather than that it is not carried.
  @override
  List<_Side> get sides => [
        _Side('ours', conflict.ours),
        _Side('theirs', conflict.theirs),
      ];

  /// Not cloned: an annotation side is never edited in place here — the
  /// decision is pick-a-side, and the item's own editor is in the collaboration
  /// panel.
  @override
  WebworkMergeResolution get seed =>
      WebworkMergeResolution(value: conflict.ours, source: 'ours');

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

/// One version of the conflicted thing.
///
/// [value] is a [WebworkSection] or a serialized annotation item, matching the
/// row that produced it; null means this side deleted it.
class _Side {
  final String label;
  final Object? value;

  /// What to say when [value] is null, when the reason is not a deletion.
  ///
  /// A null side reads as "(deleted on this side)" by default, and for every
  /// side but one that is the truth. The exception is a §8.4 record reopened
  /// from a container whose snapshot has gone: the superseded state was not
  /// deleted, it is **unreachable**, and rendering the two the same way tells
  /// the person deciding that one side chose to remove the section when
  /// nobody did.
  final String? absentBecause;

  const _Side(this.label, this.value, {this.absentBecause});

  /// Whether this side cannot be shown, as distinct from having deleted.
  bool get unreachable => value == null && absentBecause != null;
}

// ── Chrome ────────────────────────────────────────────────────────────────

class _Frame extends StatelessWidget {
  final String title;
  final Widget child;

  const _Frame({required this.title, required this.child});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 1000,
        height: 640,
        child: Column(
          children: [
            AppBar(
              title: Text(title),
              automaticallyImplyLeading: false,
              actions: [
                TextButton(
                  key: const Key('webwork-merge-close'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
                const SizedBox(width: 8),
              ],
            ),
            Expanded(child: child),
          ],
        ),
      );
}

class _ConflictList extends StatelessWidget {
  final List<_ConflictRow> rows;
  final _ConflictRow selected;
  final ValueChanged<_ConflictRow> onSelected;

  const _ConflictList({
    required this.rows,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) => ListView.builder(
        key: const Key('webwork-merge-conflict-list'),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          return ListTile(
            dense: true,
            selected: row.key == selected.key,
            title: Text(row.headline, overflow: TextOverflow.ellipsis),
            subtitle: Text(row.subtitle, overflow: TextOverflow.ellipsis),
            onTap: () => onSelected(row),
          );
        },
      );
}

class _ConflictDropdown extends StatelessWidget {
  final List<_ConflictRow> rows;
  final _ConflictRow selected;
  final ValueChanged<_ConflictRow> onSelected;

  const _ConflictDropdown({
    required this.rows,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: DropdownButton<String>(
          key: const Key('webwork-merge-conflict-picker'),
          isExpanded: true,
          value: selected.key,
          items: [
            for (final row in rows)
              DropdownMenuItem(
                value: row.key,
                child: Text(row.headline, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (key) =>
              onSelected(rows.firstWhere((row) => row.key == key)),
        ),
      );
}

/// One conflict: the read-only sides, the result, and the decision buttons.
class _MergeDetail extends StatelessWidget {
  final _ConflictRow row;
  final bool narrow;
  final WebworkMergeResolution resolution;
  final ValueChanged<WebworkMergeResolution> onResolutionChanged;
  final VoidCallback onConfirm;
  final bool needsSave;

  const _MergeDetail({
    super.key,
    required this.row,
    required this.narrow,
    required this.resolution,
    required this.onResolutionChanged,
    required this.onConfirm,
    required this.needsSave,
  });

  /// The shortest the detail column may be laid out at; below this it scrolls.
  ///
  /// The column divides what it is given between two panes and a decision bar,
  /// so a short viewport does not make the panes small — it makes them
  /// *degenerate*. At a phone landscape's 312 px of dialog the sides ended up
  /// 31 px tall: not a cramped comparison, no comparison at all. Fixing the
  /// column's floor and scrolling past it keeps every part legible and moves
  /// the cost to a gesture the user already expects.
  static const double _minDetailHeight = 420;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final column = _column(context);
          if (constraints.maxHeight >= _minDetailHeight) return column;
          return SingleChildScrollView(
            child: SizedBox(height: _minDetailHeight, child: column),
          );
        },
      );

  Widget _column(BuildContext context) {
    final app = WebworkAppState.of(context);
    final document = app.workspace.documents[row.locator];
    final sides = row.sides;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            '${row.headline}  ·  ${row.locator}',
            style: Theme.of(context).textTheme.titleSmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Expanded(
          flex: 3,
          child: narrow
              ? _SideTabs(sides: sides, row: row, document: document)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final side in sides)
                      Expanded(
                        child: _SidePane(
                          side: side,
                          row: row,
                          document: document,
                        ),
                      ),
                  ],
                ),
        ),
        const Divider(height: 1),
        _DecisionBar(
          // A side that cannot be shown cannot be taken. Its null is not a
          // deletion, and a button that offered it as one would delete a
          // section nobody decided to remove.
          sides: [
            for (final side in sides)
              if (!side.unreachable) side,
          ],
          keepsWhatIsThere: !row.comparable,
          current: resolution,
          onResolutionChanged: onResolutionChanged,
          onConfirm: onConfirm,
          needsSave: needsSave,
        ),
        const Divider(height: 1),
        Expanded(
          flex: 2,
          child: _ResultPane(
            row: row,
            document: document,
            resolution: resolution,
            onEdited: () => onResolutionChanged(
              WebworkMergeResolution(value: resolution.value),
            ),
          ),
        ),
      ],
    );
  }
}

class _SideTabs extends StatelessWidget {
  final List<_Side> sides;
  final _ConflictRow row;
  final WebworkDocument? document;

  const _SideTabs({
    required this.sides,
    required this.row,
    required this.document,
  });

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: sides.length,
        child: Column(
          children: [
            TabBar(
              tabs: [for (final side in sides) Tab(text: side.label)],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  for (final side in sides)
                    _SidePane(side: side, row: row, document: document),
                ],
              ),
            ),
          ],
        ),
      );
}

/// One read-only side, rendered in whatever the row's content actually is.
class _SidePane extends StatelessWidget {
  final _Side side;
  final _ConflictRow row;
  final WebworkDocument? document;

  const _SidePane({
    required this.side,
    required this.row,
    required this.document,
  });

  @override
  Widget build(BuildContext context) => _PaneFrame(
        label: side.label,
        child: _MergeBody(
          row: row,
          value: side.value,
          label: side.label,
          document: document,
          readOnly: true,
          absentBecause: side.absentBecause,
        ),
      );
}

/// Renders one version of whatever the row conflicts over.
///
/// The single fork between the two row kinds. Everything above it — the list,
/// the tabs, the decision bar, the confirm flow — is shared, which is the
/// concrete form "D28 adds no new conflict UI" takes in this file.
class _MergeBody extends StatelessWidget {
  final _ConflictRow row;
  final Object? value;

  /// Which side this is, or `result` for the outcome pane. Used only to pick
  /// the *other* side for the password same-or-different verdict.
  final String label;

  final WebworkDocument? document;
  final bool readOnly;
  final VoidCallback? onChanged;

  /// Why this pane is empty, when "deleted" is not the reason.
  final String? absentBecause;

  const _MergeBody({
    super.key,
    required this.row,
    required this.value,
    required this.label,
    required this.document,
    required this.readOnly,
    this.onChanged,
    this.absentBecause,
  });

  @override
  Widget build(BuildContext context) {
    final absent = absentBecause;
    if (value == null && absent != null) {
      return _AbsentSide(key: const Key('webwork-merge-absent'), reason: absent);
    }
    return _body(context);
  }

  Widget _body(BuildContext context) => switch (row) {
        _SectionRow(:final conflict) => WebworkMergeSectionBody(
            section: value is WebworkSection ? value! as WebworkSection : null,
            document: document,
            readOnly: readOnly,
            onChanged: onChanged,
            counterpart: switch (label) {
              'ours' => conflict.theirs,
              'theirs' => conflict.ours,
              _ => null,
            },
          ),
        _RecordRow(:final conflict, :final kept) => WebworkMergeSectionBody(
            section: value is WebworkSection ? value! as WebworkSection : null,
            document: document,
            readOnly: readOnly,
            onChanged: onChanged,
            // The same pane body as a live conflict, because a record's two
            // sides are two versions of a section like any other; only which
            // side faces which differs, and it is the row's two labels rather
            // than ours/theirs.
            counterpart: switch (label) {
              'kept' => conflict.retained,
              'superseded' => kept,
              _ => null,
            },
          ),
        _AnnotationRow(:final conflict) => WebworkAnnotationMergeBody(
            kind: conflict.kind,
            item: value is Map<String, Object?>
                ? value! as Map<String, Object?>
                : null,
          ),
      };
}

class _PaneFrame extends StatelessWidget {
  final String label;
  final Widget child;

  const _PaneFrame({required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border(
          right: BorderSide(color: theme.dividerColor),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            color: theme.colorScheme.surfaceContainerHighest,
            child: Text(label, style: theme.textTheme.labelSmall),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _DecisionBar extends StatelessWidget {
  final List<_Side> sides;
  final WebworkMergeResolution current;
  final ValueChanged<WebworkMergeResolution> onResolutionChanged;
  final VoidCallback onConfirm;

  /// See [webworkResolutionNeedsSave] — stated BEFORE Confirm rather than
  /// after, because a consequence a user learns about once they have already
  /// acted is one they cannot take into account.
  final bool needsSave;

  /// Whether a side of this conflict cannot be shown, so that the decision
  /// on offer is to keep the version there is. The bar then says that, and
  /// does not look like a choice between two things.
  final bool keepsWhatIsThere;

  const _DecisionBar({
    required this.keepsWhatIsThere,
    required this.sides,
    required this.current,
    required this.onResolutionChanged,
    required this.onConfirm,
    required this.needsSave,
  });

  /// Lays the take-buttons, the result label and Confirm out as a [Wrap], not a
  /// [Row].
  ///
  /// The bar's width is not something this widget can bound: the number of
  /// sides is 2 or 3 depending on whether a base exists, the labels are text,
  /// and D5 §5 requires the same view on a phone. A [Row] here overflows the
  /// moment the detail column is narrower than the buttons' intrinsic width —
  /// which the phone layout always is. Wrapping trades a right-aligned Confirm
  /// for a bar that is correct at every width.
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // One side and nothing edited: there is nothing to take that is
            // not already the result.
            for (final side in sides)
              if (!(keepsWhatIsThere &&
                  sides.length == 1 &&
                  current.source == side.label))
                OutlinedButton(
                key: Key('webwork-merge-take-${side.label}'),
                onPressed: () => onResolutionChanged(
                  WebworkMergeResolution(
                    value: side.value is WebworkSection
                        ? (side.value! as WebworkSection).clone()
                        : side.value,
                    source: side.label,
                  ),
                ),
                child: Text(
                  side.value == null
                      ? 'Delete (${side.label})'
                      : 'Use ${side.label}',
                ),
              ),
            Text(
              current.deletes
                  ? 'Result: delete'
                  : 'Result: ${current.source ?? 'edited'}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            FilledButton(
              key: const Key('webwork-merge-confirm'),
              onPressed: onConfirm,
              child: Text(
                keepsWhatIsThere && current.source == 'kept' && !current.deletes
                    ? 'Keep this version'
                    : 'Confirm',
              ),
            ),
            // Only when it is true and only when the user cannot otherwise
            // know: a line that is always there is a line nobody reads, and
            // one that said this over an annotation or a synced document would
            // be false.
            if (needsSave)
              Text(
                key: const Key('webwork-merge-needs-save'),
                'Saved with your next save',
                style: Theme.of(context).textTheme.labelSmall,
              ),
          ],
        ),
      );
}

class _ResultPane extends StatelessWidget {
  final _ConflictRow row;
  final WebworkDocument? document;
  final WebworkMergeResolution resolution;
  final VoidCallback onEdited;

  const _ResultPane({
    required this.row,
    required this.document,
    required this.resolution,
    required this.onEdited,
  });

  @override
  Widget build(BuildContext context) => _PaneFrame(
        label: 'result',
        child: resolution.deletes
            ? const Center(
                key: Key('webwork-merge-result-delete'),
                child: Text('This will be deleted.'),
              )
            : _MergeBody(
                key: ValueKey(resolution.value),
                row: row,
                value: resolution.value,
                label: 'result',
                document: document,
                // The result is the one editable pane (D5 §5, "or hand-edit the
                // result") — except for passwords, which
                // [WebworkMergeSectionBody] keeps masked whatever this says, and
                // for annotations, whose decision is pick-a-side and whose
                // editor lives in the collaboration panel.
                readOnly: row is! _SectionRow,
                onChanged: onEdited,
              ),
      );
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
      ..sort((a, b) => a == 'id'
          ? -1
          : b == 'id'
              ? 1
              : a.compareTo(b));

    return ListView(
      key: const Key('webwork-merge-annotation-table'),
      padding: const EdgeInsets.all(12),
      children: [
        _row(context, 'kind', kind.name),
        for (final field in fields)
          _row(context, field, '${item[field] ?? ''}'),
      ],
    );
  }

  Widget _row(BuildContext context, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 90,
              child: Text(label, style: Theme.of(context).textTheme.labelSmall),
            ),
            Expanded(child: SelectableText(value)),
          ],
        ),
      );
}

class _PasswordMergeTable extends StatelessWidget {
  final WebworkSection section;
  final WebworkSection? counterpart;

  const _PasswordMergeTable({required this.section, this.counterpart});

  @override
  Widget build(BuildContext context) {
    // D10 §2.3 / §5: the secret is compared by digest — the typed view holds
    // a `WebworkProtectedValue`, and two of them are equal when their SHA-256
    // digests are. No plaintext is read here, so none can be drawn.
    final fields = WebworkPasswordFields.of(section);
    final ours = fields.password?.digest;
    final theirs = counterpart == null
        ? null
        : WebworkPasswordFields.of(counterpart!).password?.digest;
    final verdict = counterpart == null
        ? '••••••••'
        : (ours == theirs ? '•••••••• (same)' : '•••••••• (differs)');

    return ListView(
      key: const Key('webwork-merge-password-table'),
      padding: const EdgeInsets.all(12),
      children: [
        _row(context, 'Title', section.headline),
        _row(context, 'UserName', fields.username ?? ''),
        _row(context, 'URL', fields.url ?? ''),
        _row(context, 'Password', verdict),
      ],
    );
  }

  Widget _row(BuildContext context, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 90,
              child: Text(label,
                  style: Theme.of(context).textTheme.labelSmall),
            ),
            Expanded(child: SelectableText(value)),
          ],
        ),
      );
}

/// A side that is empty for a stated reason other than deletion.
///
/// Deliberately not the `(deleted on this side)` line every other empty pane
/// shows. The three-way view exists so a person can decide between two states,
/// and "this side chose to remove the section" and "this side's content is
/// gone from the container" call for opposite decisions — the first is a
/// deletion to accept or reject, the second is a loss to work around.
class _AbsentSide extends StatelessWidget {
  const _AbsentSide({super.key, required this.reason});

  final String reason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Scrolls rather than centres, for the reason `WebworkFallbackSectionBody`
    // gives: the view stacks three panes and a decision bar in one column, so a
    // side pane can legitimately be 30 px tall. A body that demands a floor
    // there overflows instead of degrading — which this one did, on its first
    // run, in exactly the pane it exists to explain.
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.history_toggle_off,
                size: 20, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 8),
            Text(
              reason,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
