/// The D5 §7 "copy with formatting" action.
///
/// One rendering, two flavors, one handoff. The flavors are produced together
/// by `webworkRenderClipboard` and placed together by the host, because a
/// clipboard is last-writer-wins: two placements are a race in which the
/// second flavor erases the first, and the loser is always the one nobody
/// tested — the paste target that prefers the *other* flavor.
///
/// There is no dialog. The §8 print flow asks three questions because printing
/// has three answers; a copy has one, and the scope it copies is the one the
/// user is looking at.
library;

import 'package:flutter/material.dart';
import 'package:tom_host_ui/tom_host_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';
import 'reference_loading.dart';

/// Copies [sectionId] (default: the active tab's section) as rich text.
///
/// [scope] defaults to the deep cut, matching the §8 dialog's default and the
/// plain reading of "copy this section": a section's children are part of it.
Future<void> runWebworkCopyWithFormatting(
  BuildContext context, {
  String? sectionId,
  WebworkSerializeScope scope = WebworkSerializeScope.subtree,
  TomPlaceOnClipboard? placeOnClipboard,
}) async {
  final app = WebworkAppState.of(context);
  final tab = app.workspace.activeTab;
  final document = tab == null ? null : app.workspace.documentFor(tab);
  final rootId = sectionId ?? tab?.sectionId;
  final section = document == null || rootId == null
      ? null
      : document.sections[rootId];

  if (document == null || section == null) {
    _report(context, 'Open a section first, then copy it.');
    return;
  }
  if (placeOnClipboard == null) {
    // A build with no clipboard host says so rather than appearing to copy.
    // The shell could place the plain flavor itself through `Clipboard`, and
    // that is exactly the shortcut §7 forbids: it would satisfy the gesture
    // while dropping the half the action is named for.
    _report(context, 'This build cannot copy with formatting.');
    return;
  }

  // The same pre-load the §8 print flow runs, and for the same reason: a copy
  // of a section that transcludes another document's content should carry that
  // content, not a marker where it was.
  final references = await webworkLoadReferencedDocuments(
    context,
    probe: (resolver) => webworkRenderClipboard(
      document: document,
      rootId: rootId!,
      scope: scope,
      resolver: resolver,
    ).unloadedDocuments,
  );
  if (!context.mounted) return;

  final rendering = webworkRenderClipboard(
    document: document,
    rootId: rootId!,
    scope: scope,
    resolver: references.resolver,
  );
  final placement = await placeOnClipboard(
    html: rendering.html,
    text: rendering.text,
  );
  if (!context.mounted) return;

  _report(
    context,
    switch (placement) {
      TomClipboardPlacement.both => 'Copied with formatting.',
      // Named, not hidden: a paste that arrives unformatted is otherwise
      // indistinguishable from the feature being broken.
      TomClipboardPlacement.plainTextOnly =>
        'Copied as plain text — this platform offers no rich-text clipboard.',
      TomClipboardPlacement.failed => 'Could not copy to the clipboard.',
    },
    warnings: [
      ...rendering.warnings,
      if (references.unavailable.isNotEmpty)
        'Could not open ${references.unavailable.join(', ')}; '
            'content referenced from there was left out.',
    ],
  );
}

void _report(
  BuildContext context,
  String message, {
  List<String> warnings = const [],
}) {
  tomShowNotice(
    ScaffoldMessenger.of(context),
    kind: 'export',
    textKey: const Key('webwork-copy-formatted-done'),
    message: [message, ...warnings].join('\n'),
    duration: warnings.isEmpty
        ? const Duration(seconds: 3)
        : const Duration(seconds: 8),
  );
}
