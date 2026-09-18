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

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';

/// The human-readable heading for one warning kind.
///
/// Public because the label *is* the report — a test that asserts the three
/// classes are on screen must name them the way the dialog does, and a second
/// copy of these strings in a test file is a second place for them to drift.
String webworkICalWarningKindLabel(WebworkICalWarningKind kind) =>
    switch (kind) {
      WebworkICalWarningKind.mintedUid => 'Missing UID — one was generated',
      WebworkICalWarningKind.assumedUtc => 'Local time taken as UTC',
      WebworkICalWarningKind.unsupportedRecurrence =>
        'Recurrence rule not supported',
      WebworkICalWarningKind.droppedProperty => 'Property not stored',
      WebworkICalWarningKind.skippedComponent => 'Component skipped',
    };

/// Runs the import against the section the active tab is showing.
///
/// Returns the inverse of the applied write, or `null` when the user cancelled
/// at either step. The inverse is *returned* rather than pushed onto an undo
/// stack because the D2 §2.3 mutation API does not exist yet (woneprpb27) —
/// when it lands, this operation already has its per-step inverse to hand and
/// pushing it is a one-line change, not a redesign.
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

  final plan =
      WebworkICalImportPlan.compute(import: decoded, target: section);
  // Re-checked rather than carried over from the guard above: the decode's
  // failure path awaits a notice, so `context` is only provably fresh on the
  // path that did not take it.
  if (!context.mounted) return;
  final proceed = await showWebworkICalImportReview(context, plan);
  if (!proceed || !context.mounted) return;

  // The inverse is not returned, and that is the point. `applyTo` writes
  // through the D2 §2.3 mutation API, so the document's recorder — the shell's
  // `WebworkUndoStack` — already holds this as one entry. Handing the caller a
  // second way to reverse the same operation would be two encodings of one
  // fact, and the one nobody wires up is the one that rots (it did: every call
  // site dropped it).
  plan.applyTo(section);
  app.workspace.markDirty(tab!.documentLocator);
  app.reindexDocument(tab.documentLocator);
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

/// The review step (§6.2): what would be written, and everything the decode
/// reinterpreted or discarded. Returns true to apply.
Future<bool> showWebworkICalImportReview(
  BuildContext context,
  WebworkICalImportPlan plan,
) async {
  final proceed = await showDialog<bool>(
    context: context,
    builder: (context) => _ReviewDialog(plan: plan),
  );
  return proceed ?? false;
}

class _ReviewDialog extends StatelessWidget {
  final WebworkICalImportPlan plan;

  const _ReviewDialog({required this.plan});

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
            Text(_summary(plan), style: theme.textTheme.bodyMedium),
            if (plan.unplacedTodos.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Tasks this calendar section cannot hold',
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              // Surfaced rather than dropped: §6.3 decodes VTODOs, but a
              // calendar body holds appointments. Discarding them unannounced
              // would reinstate the same silence one layer down.
              for (final todo in plan.unplacedTodos)
                _Line('${todo.todo.title} — not imported'),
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
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-ical-review-apply'),
          // Nothing to write is not the same as nothing to say: a file of
          // nothing but VTODOs still has a report, so the dialog opens — but
          // there is no import to confirm.
          onPressed: plan.isEmpty ? null : () => Navigator.pop(context, true),
          child: const Text('Import'),
        ),
      ],
    );
  }

  static String _summary(WebworkICalImportPlan plan) {
    if (plan.isEmpty) return 'Nothing in this file can be imported here.';
    final parts = <String>[
      if (plan.added.isNotEmpty) '${plan.added.length} new',
      if (plan.updated.isNotEmpty) '${plan.updated.length} replaced',
    ];
    return 'Importing ${plan.appointmentCount} appointment'
        '${plan.appointmentCount == 1 ? '' : 's'} (${parts.join(', ')}).';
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
