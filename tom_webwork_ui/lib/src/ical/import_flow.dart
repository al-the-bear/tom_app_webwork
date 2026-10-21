/// The D9 §6.2 iCalendar import flow: source → decode → **review** → apply.
///
/// §6.2 requires the warnings report to be "shown to the user before the import
/// is applied". The whole reason the codec takes a `TZID=` wall-clock as UTC
/// rather than rejecting the file is that the user is *told* — so a report
/// nobody reads would reinstate, one layer up, the exact silence the codec's
/// warning set removed. This file is where the telling happens.
///
/// The ordering is bought by the split in `tom_webwork_core`: deciding what
/// would change ([WebworkICalImportPlan.compute]) is a separate, pure step from
/// doing it ([WebworkICalImportPlan.applyTo]). Everything here is presentation
/// over that plan — no import arithmetic lives in a widget, which is why the
/// counts and the grouping are settled by a plain Dart test.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:flutter/material.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';

import '../shell/app_state.dart';
import '../shell/created_section_notice.dart';

/// The human-readable heading for one warning kind.
///
/// Public because the label *is* the report — a test that asserts the three
/// classes are on screen must name them the way the dialog does, and a second
/// copy of these strings in a test file is a second place for them to drift.
String webworkICalWarningKindLabel(ICalendarWarningKind kind) =>
    switch (kind) {
      ICalendarWarningKind.mintedUid => 'Missing UID — one was generated',
      ICalendarWarningKind.assumedUtc => 'Local time taken as UTC',
      ICalendarWarningKind.unsupportedRecurrence =>
        'Recurrence rule not supported',
      ICalendarWarningKind.droppedProperty => 'Property not stored',
      ICalendarWarningKind.skippedComponent => 'Component skipped',
      ICalendarWarningKind.detachedOccurrence =>
        'Changed occurrence imported as its own appointment',
    };

/// Runs the import against the section the active tab is showing.
///
/// Returns nothing: the import is recorded on the document's own history as
/// one entry, whichever sections and annotations it wrote.
///
/// [pickFile] is the host's native picker; when omitted the source dialog
/// offers pasting alone, which is also what makes the flow testable and what
/// keeps a web build working without a file API.
Future<void> runWebworkICalendarImport(
  BuildContext context, {
  Future<String?> Function()? pickFile,
}) async {
  // Read before the first `await`: `showDialog` mounts under the root
  // navigator's overlay, which sits above the WebworkAppScope the shell
  // installs inside `MaterialApp.home`, so a lookup from a later context finds
  // nothing and asserts.
  final app = WebworkAppState.of(context);
  final tab = app.workspace.activeTab;
  final section = tab == null ? null : app.workspace.sectionFor(tab);

  if (section == null || section.type != WebworkSectionType.calendar) {
    // Reachable from a host that wires the command into a menu rather than the
    // calendar-gated icon-bar button. Saying so is cheap; failing silently is
    // the defect this whole flow exists to remove.
    await _showNotice(
      context,
      title: 'No calendar section open',
      message: 'Open the calendar section you want to import into, then try '
          'again.',
    );
    return;
  }

  final ics = await showWebworkICalSourceDialog(context, pickFile: pickFile);
  if (ics == null || !context.mounted) return;

  final WebworkICalImport decoded;
  try {
    decoded = const WebworkICalendarCodec().decode(ics);
  } on FormatException catch (e) {
    // A file that is not iCalendar at all is a different failure from one the
    // codec could read but had to reinterpret — the second produces warnings,
    // the first produces nothing to review.
    await _showNotice(
      context,
      title: 'Not an iCalendar file',
      message: e.message,
    );
    return;
  }

  // The folder's collaboration store, when one is open. An anchored component
  // that belongs on a section which cannot hold it in its body goes there, and
  // the plan has to know before the review whether it can — an anchor that
  // cannot be honoured is part of the report.
  final locator = tab!.documentLocator;
  final annotations = app.annotations?.storeFor(locator);
  final history = app.undoFor(locator);
  await annotations?.load();
  if (!context.mounted) return;

  final plan = WebworkICalImportPlan.compute(
    import: decoded,
    target: section,
    annotations: annotations,
  );
  // Re-checked rather than carried over from the guard above: the decode's
  // failure path awaits a notice, so `context` is only provably fresh on the
  // path that did not take it.
  if (!context.mounted) return;
  // Null is cancellation; anything else is "apply, with the todos going here"
  // — including [WebworkICalTodoDeclined], which is a decision and not a
  // refusal. Two return values for one dialog would need the caller to work
  // out which combinations are reachable.
  final destination = await showWebworkICalImportReview(context, plan);
  if (destination == null || !context.mounted) return;

  // The inverse is not returned, and that is the point. The document half
  // writes through the D2 §2.3 mutation API and the annotation half through
  // the D11 §3.5 edit, and both land on the document's `WebworkUndoStack` as
  // one entry. Handing the caller a second way to reverse the same operation
  // would be two encodings of one fact.
  if (history == null) {
    // A host with no history bound to this document. Nothing the plan routed
    // to the store can be written reversibly, and the plan was computed with
    // a store only when a controller exists — which binds a history too.
    plan.applyTo(
      section,
      destination: destination,
      now: DateTime.now().toUtc(),
      author: TomIdentity.attributionOf(app.authorId),
    );
    _report(context, app, plan, destination);
    return;
  }
  await plan.apply(
    section,
    destination: destination,
    annotations: annotations,
    author: app.authorId,
    now: DateTime.now().toUtc(),
    history: history,
  );
  if (!context.mounted) return;
  _report(context, app, plan, destination);
}

/// Says where the tasks went, leaving the view where it is (woneprpd107).
///
/// The rule every section-creating action follows (D4 §6.1): an import
/// writing tasks elsewhere does not take the calendar tab away from the user
/// who is looking at it, and a section it *created* is named in the notice,
/// with an Open action, so it is one tap away instead of somewhere to go and
/// find. Nothing is said when nothing was written — a declined destination, or
/// a file with no unanchored tasks — because the review dialog already
/// reported what was not imported.
void _report(
  BuildContext context,
  WebworkAppState app,
  WebworkICalImportPlan plan,
  WebworkICalTodoDestination destination,
) {
  if (plan.unplacedTodos.isEmpty) return;
  final created = destination is WebworkICalNewTodoSection;
  final sectionId = switch (destination) {
    WebworkICalTodoDeclined() => null,
    WebworkICalTodoSection(:final sectionId) => sectionId,
    WebworkICalNewTodoSection(:final sectionId) => sectionId,
  };
  if (sectionId == null) return;
  WebworkSection? section;
  for (final document in app.workspace.documents.values) {
    section = document.sections[sectionId];
    if (section != null) break;
  }
  if (section == null) return;
  final n = plan.unplacedTodos.length;
  final tasks = '$n task${n == 1 ? '' : 's'}';
  showWebworkCreatedSectionNotice(
    context,
    app,
    section: section,
    message: created
        ? 'Imported $tasks into a new section, '
            '${webworkQuotedHeadline(section)}.'
        : 'Imported $tasks into ${webworkQuotedHeadline(section)}.',
  );
}

/// Where the `.ics` comes from: pasted text, or the host's file picker.
///
/// One dialog rather than a chooser followed by a picker, because "paste or
/// pick" is a single decision and a modal that only asks which modal comes
/// next is chrome about chrome.
Future<String?> showWebworkICalSourceDialog(
  BuildContext context, {
  Future<String?> Function()? pickFile,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _SourceDialog(pickFile: pickFile),
  );
}

class _SourceDialog extends StatefulWidget {
  final Future<String?> Function()? pickFile;

  const _SourceDialog({this.pickFile});

  @override
  State<_SourceDialog> createState() => _SourceDialogState();
}

class _SourceDialogState extends State<_SourceDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final ics = await widget.pickFile!();
    if (!mounted || ics == null) return;
    Navigator.pop(context, ics);
  }

  @override
  Widget build(BuildContext context) {
    final pasted = _text.text.trim();
    return AlertDialog(
      scrollable: true,
      title: const Text('Import iCalendar'),
      content: SizedBox(
        width: 420,
        child: TextField(
          key: const Key('webwork-ical-source-text'),
          controller: _text,
          minLines: 4,
          maxLines: 10,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Paste .ics text',
            alignLabelWithHint: true,
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-ical-source-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (widget.pickFile != null)
          TextButton(
            key: const Key('webwork-ical-source-file'),
            onPressed: _pick,
            child: const Text('Choose file…'),
          ),
        FilledButton(
          key: const Key('webwork-ical-source-continue'),
          onPressed:
              pasted.isEmpty ? null : () => Navigator.pop(context, _text.text),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

/// The review step (§6.2): what would be written, where the decoded `VTODO`s
/// should go, and everything the decode reinterpreted or discarded.
///
/// Returns the destination to apply with, or null when the user cancelled.
Future<WebworkICalTodoDestination?> showWebworkICalImportReview(
  BuildContext context,
  WebworkICalImportPlan plan,
) {
  return showDialog<WebworkICalTodoDestination>(
    context: context,
    builder: (context) => _ReviewDialog(plan: plan),
  );
}

/// Sentinel destination ids for the picker. Real entries use the section UUID,
/// which cannot collide with either: `-` and `+` are not valid UUIDs.
const _declineId = '-';
const _newSectionId = '+';

/// Headline of the section [WebworkICalNewTodoSection] creates.
///
/// Fixed rather than prompted for. The review dialog is a review; adding a name
/// field would make it an authoring surface for one field of one section. The
/// import names the section it created in its notice, with an Open action, so
/// renaming it is one tap away rather than something to go and find.
const webworkICalNewTodoSectionHeadline = 'Imported tasks';

class _ReviewDialog extends StatefulWidget {
  final WebworkICalImportPlan plan;

  const _ReviewDialog({required this.plan});

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  /// Declining is the default, so the feature never changes what an import
  /// does unless the user asks it to — and so the "not imported" report stays
  /// the thing a user sees first, rather than a state they have to get back to.
  String _destinationId = _declineId;

  /// The UUID a created section will get. Minted here rather than by the
  /// plan, because the flow names that section in its notice afterwards and
  /// can only find what it can name.
  final String _createdId = const Uuid().v4();

  WebworkICalImportPlan get plan => widget.plan;

  WebworkICalTodoDestination get _destination => switch (_destinationId) {
        _declineId => const WebworkICalTodoDeclined(),
        _newSectionId => WebworkICalNewTodoSection(
            headline: webworkICalNewTodoSectionHeadline,
            sectionId: _createdId,
          ),
        final id => WebworkICalTodoSection(id),
      };

  /// What each task line says about where it is going.
  String _fate() => switch (_destinationId) {
        _declineId => 'not imported',
        _newSectionId => 'into a new "$webworkICalNewTodoSectionHeadline"',
        final id => 'into "${_headlineOf(id)}"',
      };

  String _headlineOf(String id) => plan.todoTargets
      .firstWhere((t) => t.sectionId == id)
      .headline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byKind = plan.warningsByKind;

    return AlertDialog(
      key: const Key('webwork-ical-review'),
      scrollable: true,
      title: const Text('Review import'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_summary(plan, _destination), style: theme.textTheme.bodyMedium),
            if (plan.unplacedTodos.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Tasks this calendar section cannot hold',
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              // The report is unconditional (§6.2): a VTODO is listed whether
              // or not a destination was picked. Only its fate changes.
              for (final todo in plan.unplacedTodos)
                _Line('${todo.todo.title} — ${_fate()}'),
              const SizedBox(height: 8),
              _destinationPicker(),
            ],
            for (final entry in byKind.entries) ...[
              const SizedBox(height: 12),
              Text(webworkICalWarningKindLabel(entry.key),
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              for (final warning in entry.value)
                _Line(warning.uid == null
                    ? warning.message
                    : '${warning.uid}: ${warning.message}'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-ical-review-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-ical-review-apply'),
          // Nothing to write is not the same as nothing to say: a file of
          // nothing but VTODOs still has a report, so the dialog opens — and
          // there is an import to confirm only once those todos have somewhere
          // to go.
          onPressed: plan.wouldWrite(_destination)
              ? () => Navigator.pop(context, _destination)
              : null,
          child: const Text('Import'),
        ),
      ],
    );
  }

  Widget _destinationPicker() => Row(
        children: [
          const Text('Import tasks into: '),
          Expanded(
            child: DropdownButton<String>(
              key: const Key('webwork-ical-todo-destination'),
              isExpanded: true,
              value: _destinationId,
              onChanged: (id) =>
                  setState(() => _destinationId = id ?? _declineId),
              items: [
                const DropdownMenuItem(
                  value: _declineId,
                  child: Text('Do not import them'),
                ),
                for (final target in plan.todoTargets)
                  DropdownMenuItem(
                    value: target.sectionId,
                    child: Text(target.label),
                  ),
                const DropdownMenuItem(
                  value: _newSectionId,
                  child: Text('New "$webworkICalNewTodoSectionHeadline" section'),
                ),
              ],
            ),
          ),
        ],
      );

  static String _summary(
      WebworkICalImportPlan plan, WebworkICalTodoDestination destination) {
    final parts = <String>[
      if (plan.added.isNotEmpty) '${plan.added.length} new',
      if (plan.updated.isNotEmpty) '${plan.updated.length} replaced',
    ];
    final appointments = plan.isEmpty
        ? null
        : 'Importing ${plan.appointmentCount} appointment'
            '${plan.appointmentCount == 1 ? '' : 's'} (${parts.join(', ')}).';
    final todoCount = plan.unplacedTodos.length;
    final tasks = destination is WebworkICalTodoDeclined || todoCount == 0
        ? null
        : 'Importing $todoCount task${todoCount == 1 ? '' : 's'}.';
    final anchored = plan.anchoredCount == 0
        ? null
        : 'Returning ${plan.anchoredCount} anchored item'
            '${plan.anchoredCount == 1 ? '' : 's'} to the section'
            '${plan.anchoredCount == 1 ? '' : 's'} they name.';
    if (appointments == null && tasks == null && anchored == null) {
      return 'Nothing in this file can be imported here.';
    }
    return [?appointments, ?tasks, ?anchored].join(' ');
  }
}

class _Line extends StatelessWidget {
  final String text;

  const _Line(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text('• $text', style: Theme.of(context).textTheme.bodySmall),
      );
}

Future<void> _showNotice(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Text(message),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
