/// The D9 §6.2 iCalendar export flow: scope → encode → hand to the host.
///
/// **It has no review step, and the asymmetry with the import is the point.**
/// `decode` reinterprets a foreign file and therefore has something to report;
/// `encode` is a lossless writer of our own model and has nothing. A review
/// dialog here would be a modal that says "yes" — chrome about chrome, and the
/// kind that teaches a user to dismiss the *import's* report unread.
///
/// What is left is the one decision an export genuinely has: how much of the
/// calendar to write. A calendar section's §5.3 body is not the whole of what a
/// user sees on the calendar — the §6.1 sidecar contributes section-anchored
/// appointments to the same view — so "export this calendar" is ambiguous until
/// asked.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';
import '../shell/host_io.dart';

/// How much of the calendar an export writes.
enum WebworkICalExportScope {
  /// The active calendar section's own §5.3 appointments.
  ///
  /// This is the scope that round-trips: re-importing the result into the same
  /// section is a fixed point, because every component came out of that body
  /// and goes back into it.
  section,

  /// Everything `WebworkEventIndex` aggregates for this document — every
  /// calendar section in it, plus the folder's §6.1 sidecar appointments.
  ///
  /// The sidecar half is anchored on sections that are not calendars, so this
  /// is an export **of the view**, not of one body, and re-importing it into a
  /// calendar section would move those appointments into it. That is a real
  /// operation and not a mistake — but it is not the identity, which is why
  /// the two scopes are offered rather than one being picked for the user.
  aggregate,
}

/// The human-readable label for one scope, and the one definition of it.
///
/// Public for the same reason the warning-kind label is: a test that asserts
/// the choice is on screen must name it the way the dialog does.
String webworkICalExportScopeLabel(WebworkICalExportScope scope) =>
    switch (scope) {
      WebworkICalExportScope.section => 'This calendar section only',
      WebworkICalExportScope.aggregate =>
        'Everything on this calendar (includes shared appointments)',
    };

/// Runs the export against the section the active tab is showing.
///
/// [saveFile] is the host's writer; when omitted the action reports that this
/// build cannot write files rather than silently doing nothing — a shell with
/// no host is a real configuration (the tests use one) and an action that
/// appears and then does nothing is worse than one that explains itself.
Future<void> runWebworkICalendarExport(
  BuildContext context, {
  WebworkSaveFile? saveFile,
}) async {
  // Read before the first `await`, for the reason the import documents: a
  // dialog mounts above the scope the shell installs, so a lookup from a later
  // context finds nothing.
  final app = WebworkAppState.of(context);
  final tab = app.workspace.activeTab;
  final section = tab == null ? null : app.workspace.sectionFor(tab);

  if (section == null || section.type != WebworkSectionType.calendar) {
    await _showNotice(
      context,
      title: 'No calendar section open',
      message: 'Open the calendar section you want to export, then try again.',
    );
    return;
  }
  if (saveFile == null) {
    await _showNotice(
      context,
      title: 'Cannot write files',
      message: 'This build has no way to save a file. Open the document in the '
          'desktop app to export it.',
    );
    return;
  }

  final scope = await showWebworkICalExportScopeDialog(context);
  if (scope == null || !context.mounted) return;

  final document = app.workspace.documentFor(tab!)!;
  final index = _indexFor(app, tab.documentLocator, document, section, scope);
  final ics = const WebworkICalendarCodec().encode(
    events: index.toICalEvents(),
    // Real interchange, so a real stamp: the codec's epoch default exists to
    // make test output comparable, and a file handed to a third-party client
    // claiming it was written in 1970 is a file that sorts wrong everywhere.
    dtStamp: DateTime.now().toUtc(),
  );

  final written = await saveFile(_fileNameFor(section, scope), ics);
  if (written == null || !context.mounted) return;

  // A snack bar, not a dialog. The two refusals above are dialogs because they
  // are failures the user has to do something else about; this is a
  // confirmation of something that already succeeded, and demanding an
  // acknowledgement for it is how a second export becomes two extra taps.
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(
      key: const Key('webwork-ical-export-done'),
      '${index.events.length} appointment'
      '${index.events.length == 1 ? '' : 's'} exported to $written.',
    ),
  ));
}

/// The event set [scope] names.
///
/// Both scopes go through `WebworkEventIndex`, including the one-section case
/// that a bare `WebworkCalendarCodec` call would also answer. One path, so the
/// two scopes cannot disagree about what an event *is* — the anchors the
/// exported `X-WEBWORK-SECTION` carries come from the index in both.
WebworkEventIndex _indexFor(
  WebworkAppState app,
  String locator,
  WebworkDocument document,
  WebworkSection section,
  WebworkICalExportScope scope,
) =>
    switch (scope) {
      WebworkICalExportScope.section =>
        WebworkEventIndex.build(sections: [section]),
      // The shell's **converged** index when it has one. This scope is the
      // document-wide D9 §5 view, which is precisely what the shell holds, so
      // building a second one here would be a second place deciding what the
      // aggregate scope *is*. The fallback is for a host with no held index —
      // and it drops the pre-filter the old form carried, because the index
      // keeps the calendars itself (`woneprpc64`): a filter repeated at every
      // call site is a filter one call site will omit.
      WebworkICalExportScope.aggregate => app.eventIndexFor(locator) ??
          WebworkEventIndex.build(
            sections: document.sections.values.toList(),
            annotations: app.annotationsFor(locator),
          ),
    };

/// `<headline-slug>.ics`, or `<headline-slug>-calendar.ics` for the aggregate.
///
/// Derived from the section rather than from the document because the export is
/// a calendar-section action, and a user who exported two calendars from one
/// document would otherwise get two files with the same name.
String _fileNameFor(WebworkSection section, WebworkICalExportScope scope) {
  final slug = section.headline.trim().isEmpty
      ? 'calendar'
      : section.headline.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
  return scope == WebworkICalExportScope.aggregate ? '$slug-all.ics' : '$slug.ics';
}

/// Asks how much to export. Returns null when the user cancelled.
Future<WebworkICalExportScope?> showWebworkICalExportScopeDialog(
  BuildContext context,
) {
  return showDialog<WebworkICalExportScope>(
    context: context,
    builder: (context) => const _ScopeDialog(),
  );
}

class _ScopeDialog extends StatefulWidget {
  const _ScopeDialog();

  @override
  State<_ScopeDialog> createState() => _ScopeDialogState();
}

class _ScopeDialogState extends State<_ScopeDialog> {
  /// The narrower scope is the default, and it is the one that round-trips.
  /// An export that quietly included a colleague's shared appointments would
  /// be a disclosure the user did not ask for.
  WebworkICalExportScope _scope = WebworkICalExportScope.section;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('webwork-ical-export'),
      scrollable: true,
      title: const Text('Export iCalendar'),
      content: SizedBox(
        width: 420,
        child: RadioGroup<WebworkICalExportScope>(
          groupValue: _scope,
          onChanged: (chosen) => setState(() => _scope = chosen ?? _scope),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final scope in WebworkICalExportScope.values)
                RadioListTile<WebworkICalExportScope>(
                  key: Key('webwork-ical-export-scope-${scope.name}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: scope,
                  title: Text(webworkICalExportScopeLabel(scope)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-ical-export-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-ical-export-confirm'),
          onPressed: () => Navigator.pop(context, _scope),
          child: const Text('Export'),
        ),
      ],
    );
  }
}

Future<void> _showNotice(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('webwork-ical-export-notice'),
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
