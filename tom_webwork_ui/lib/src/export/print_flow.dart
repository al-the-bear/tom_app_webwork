/// The D5 §8 print & export flow: pick the cut, pick the target, render once,
/// hand the rendering to the host.
///
/// **The dialog decides nothing about content.** It collects a scope, a target
/// and three chrome switches and gives them to `webworkRenderPrint`; every
/// question about *what* is in the output — which children travel with the
/// page, how a sheet projects, whether a password section appears — is already
/// answered by the §7 visitor, and answering any of it a second time here
/// would be the divergence §7 exists to prevent. In particular the password
/// exclusion is **not** filtered here (S9): a dialog that dropped password
/// sections itself would be a second exclusion rule, and the day the two
/// disagreed the visitor's would be the one nobody checked.
library;

import 'package:flutter/material.dart';
import 'package:tom_host_ui/tom_host_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';
import '../shell/host_io.dart';
import 'reference_loading.dart';

/// The human-readable label for a §8 cut, and the one definition of it.
String webworkPrintScopeLabel(WebworkSerializeScope scope) => switch (scope) {
      WebworkSerializeScope.subtree =>
        'This section and everything under it (deep)',
      WebworkSerializeScope.thisPage =>
        'This page only — its embedded sections, not its children',
    };

/// Runs the §8 flow for [sectionId] of the tab's document, or for the active
/// tab's own section when [sectionId] is omitted.
///
/// The explicit id is what makes printing reachable "at any node of the tree"
/// (§8): the Explorer's context menu prints the row that was right-clicked,
/// which is routinely not the section the active tab is showing.
Future<void> runWebworkPrint(
  BuildContext context, {
  String? sectionId,
  TomPrintHtml? printHtml,
  WebworkSaveFile? saveFile,
}) async {
  // Read before the first await, for the reason every flow here documents: a
  // dialog mounts above the scope the shell installs, so a lookup from a later
  // context finds nothing.
  final app = WebworkAppState.of(context);
  final tab = app.workspace.activeTab;
  final document = tab == null ? null : app.workspace.documentFor(tab);
  final rootId = sectionId ?? tab?.sectionId;
  final section = document == null || rootId == null
      ? null
      : document.sections[rootId];

  if (document == null || section == null) {
    await _notice(
      context,
      title: 'Nothing to print',
      message: 'Open a section first, then print or export it.',
    );
    return;
  }

  // Which targets this build can reach — read from core's S22 report rather
  // than decided here: the dialog offers what the host can do instead of
  // offering everything and failing later, and the reasons it shows are the
  // report's own.
  final availability = WebworkExportBackendAvailability.forPrint(
    canPrint: printHtml != null,
    canWriteFiles: saveFile != null,
  );
  if (!availability.anyAvailable) {
    final reasons = [
      for (final line in availability.targets.values) ?line.reason,
    ];
    await _notice(
      context,
      title: 'Cannot print or export',
      message: 'Nothing can be printed or exported here: '
          '${reasons.join('; ')}. Open the document in the desktop app to '
          'print it.',
    );
    return;
  }
  final available = availability.available;

  final request = await showWebworkPrintDialog(
    context,
    sectionHeadline: section.headline,
    available: available,
  );
  if (request == null || !context.mounted) return;

  // Before rendering for real: grow a resolver until the walk stops asking for
  // documents. A transitive cross-document embed (A embeds B, B embeds C) needs
  // C, and nothing here could have known that without walking the tree it is
  // about to hand to the visitor.
  final references = await webworkLoadReferencedDocuments(
    context,
    probe: (resolver) => webworkRenderPrint(
      document: document,
      rootId: rootId!,
      request: request,
      resolver: resolver,
    ).unloadedDocuments,
  );
  if (!context.mounted) return;

  final rendering = webworkRenderPrint(
    document: document,
    rootId: rootId!,
    request: request,
    resolver: references.resolver,
    sectionPath: [
      for (final rung in app.treeBuilder
          .pathTo(document, rootId, resolver: references.resolver))
        rung.headline,
    ],
  );

  final where = switch (request.target) {
    WebworkPrintTarget.printer =>
      await printHtml!(section.headline, rendering.html),
    WebworkPrintTarget.htmlFile =>
      await saveFile!(rendering.suggestedFileName, rendering.html),
  };
  if (where == null || !context.mounted) return;

  // §7 warnings are the caller's to surface and this is the caller. They are
  // appended to the confirmation rather than raised as their own dialog: an
  // excluded password or a truncated embed is a fact about output that was
  // produced, not a failure to produce it.
  final produced = '${rendering.pageCount} '
      'section${rendering.pageCount == 1 ? '' : 's'}';
  final notes = [
    ...rendering.warnings,
    // Said once, with the locators, rather than once per reference: a chapter
    // embedding six sections of an unreachable document is one fact.
    if (references.unavailable.isNotEmpty)
      'Could not open ${references.unavailable.join(', ')}; '
          'content referenced from there was left out.',
  ];
  tomShowNotice(
    ScaffoldMessenger.of(context),
    kind: 'export',
    textKey: const Key('webwork-print-done'),
    message: ['$produced sent to $where.', ...notes].join('\n'),
    duration: notes.isEmpty
        ? const Duration(seconds: 4)
        : const Duration(seconds: 8),
  );
}

/// Asks for the §8 cut, the target and the chrome. Null when cancelled.
Future<WebworkPrintRequest?> showWebworkPrintDialog(
  BuildContext context, {
  required String sectionHeadline,
  required Set<WebworkPrintTarget> available,
}) {
  return showDialog<WebworkPrintRequest>(
    context: context,
    builder: (context) => _PrintDialog(
      sectionHeadline: sectionHeadline,
      available: available,
    ),
  );
}

class _PrintDialog extends StatefulWidget {
  final String sectionHeadline;
  final Set<WebworkPrintTarget> available;

  const _PrintDialog({
    required this.sectionHeadline,
    required this.available,
  });

  @override
  State<_PrintDialog> createState() => _PrintDialogState();
}

class _PrintDialogState extends State<_PrintDialog> {
  /// Deep is the default: §8 calls the tree a hierarchy of pages, and a user
  /// who reached for "print" on a chapter means the chapter.
  WebworkSerializeScope _scope = WebworkSerializeScope.subtree;
  late WebworkPrintTarget _target = widget.available.first;
  WebworkPrintChrome _chrome = const WebworkPrintChrome();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('webwork-print'),
      scrollable: true,
      title: const Text('Print or export'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.sectionHeadline.trim().isEmpty
                  ? '(untitled section)'
                  : widget.sectionHeadline,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            _label(context, 'How much'),
            RadioGroup<WebworkSerializeScope>(
              groupValue: _scope,
              onChanged: (chosen) => setState(() => _scope = chosen ?? _scope),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final scope in WebworkSerializeScope.values)
                    RadioListTile<WebworkSerializeScope>(
                      key: Key('webwork-print-scope-${scope.name}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: scope,
                      title: Text(webworkPrintScopeLabel(scope)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            _label(context, 'Where'),
            RadioGroup<WebworkPrintTarget>(
              groupValue: _target,
              onChanged: (chosen) =>
                  setState(() => _target = chosen ?? _target),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Only what this host can reach. An option that is present
                  // and permanently dead teaches nothing about when it would
                  // work; the two that remain are the two that do.
                  for (final target in WebworkPrintTarget.values)
                    if (widget.available.contains(target))
                      RadioListTile<WebworkPrintTarget>(
                        key: Key('webwork-print-target-${target.name}'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: target,
                        title: Text(webworkPrintTargetLabel(target)),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            _label(context, 'Headers and footers'),
            _check(
              'webwork-print-chrome-title',
              'Document title and section path',
              _chrome.titleAndPath,
              (v) => setState(() => _chrome = _chrome.copyWith(titleAndPath: v)),
            ),
            _check(
              'webwork-print-chrome-pages',
              'Page numbers',
              _chrome.pageNumbers,
              (v) => setState(() => _chrome = _chrome.copyWith(pageNumbers: v)),
            ),
            _check(
              'webwork-print-chrome-date',
              'Print date',
              _chrome.printDate,
              (v) => setState(() => _chrome = _chrome.copyWith(printDate: v)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-print-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-print-confirm'),
          onPressed: () => Navigator.pop(
            context,
            WebworkPrintRequest(
              scope: _scope,
              target: _target,
              chrome: _chrome,
            ),
          ),
          child: const Text('Print'),
        ),
      ],
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text(text, style: Theme.of(context).textTheme.labelLarge),
      );

  Widget _check(
    String key,
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) =>
      CheckboxListTile(
        key: Key(key),
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: value,
        title: Text(label),
        onChanged: (v) => onChanged(v ?? value),
      );
}

Future<void> _notice(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('webwork-print-notice'),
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
