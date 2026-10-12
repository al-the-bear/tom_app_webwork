/// The one rule for a section an action creates (woneprpd107, D4 §6.1).
///
/// **The view stays where it is, and a notice says what was created.** A
/// section can come into being as the result of four actions — a D13 §5.5
/// summary inserted as a section, a D9 §6.2 import writing tasks into a new
/// section, a D5 §2 extraction, a D8 §3.4 promotion — and they used to answer
/// "what happens to the view" three different ways, which a user experiences
/// as one of them being broken. They now answer it once, here.
///
/// The notice carries an **Open** action, so the section is one tap away
/// without being forced on anyone: stealing the active tab after an import is
/// startling, and doing nothing leaves a document that looks unchanged.
///
/// The one exception is D5 §2 rule 1 and is the spec's, not this file's: an
/// extraction whose result is not yet what the user will want (text into a
/// script) opens its editor at once, because the next act is to finish it.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'app_state.dart';

/// Shows the notice for [section], which an action has just created or
/// written into.
///
/// [message] is the sentence — the caller knows what happened ("Created",
/// "Imported 3 tasks into"); this owns the shape and the Open action.
/// Returns without showing anything when there is no messenger (a host with
/// no scaffold), which is the absence of a surface, not a failure. With no
/// [app] — a body hosted outside the shell — the sentence is still said, and
/// only the Open action, which needs the shell's tabs, is absent.
void showWebworkCreatedSectionNotice(
  BuildContext context,
  WebworkAppState? app, {
  required WebworkSection section,
  required String message,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final locator = app == null ? null : _locatorOf(app, section);
  messenger.showSnackBar(SnackBar(
    key: const Key('webwork-created-section-notice'),
    content: Text(message),
    // A notice with an action would otherwise stay until it is pressed,
    // covering the status line — which forces the action on the user after
    // all. It times out like every other notice.
    persist: false,
    action: locator == null
        ? null
        : SnackBarAction(
            key: const Key('webwork-created-section-open'),
            label: 'Open',
            onPressed: () => app!.workspace
                .openSection(locator: locator, sectionId: section.id),
          ),
  ));
}

/// `"<headline>"`, or a description when the section has none.
String webworkQuotedHeadline(WebworkSection section) =>
    section.headline.trim().isEmpty
        ? 'a new ${section.type.name} section'
        : '"${section.headline.trim()}"';

String? _locatorOf(WebworkAppState app, WebworkSection section) {
  final owner = section.document;
  if (owner == null) return null;
  for (final entry in app.workspace.documents.entries) {
    if (identical(entry.value, owner)) return entry.key;
  }
  return null;
}
