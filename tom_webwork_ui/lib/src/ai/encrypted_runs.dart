/// D13 §12.7 rule 2: whether an AI request draws on an encrypted document.
///
/// A run that does is kept in memory: its trail is shown and written to no
/// file, unless the user switches persistence on for its session. The request
/// sites ask this before they build a request, because they are the ones that
/// know what the request draws on.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';

/// Whether a request about [locator] draws on an encrypted document: the
/// focus document is one, a section of its context ([metadata]) lies in one,
/// or — for an agent run, whose [toolScope] is every open document — any open
/// document is one.
///
/// The tool scope is judged by what is open, not by what the run went on to
/// read: the trail starts before the first tool call, and a run that might
/// reach an encrypted document is decided before it can.
bool webworkDrawsOnEncryptedDocument(
  WebworkAppState app, {
  required String locator,
  WebworkAiContextMetadata metadata = WebworkAiContextMetadata.none,
  bool toolScope = false,
}) {
  final workspace = app.workspace;
  bool encrypted(String l) => workspace.handleFor(l)?.format.isEncrypted ?? false;
  if (encrypted(locator)) return true;
  for (final entry in workspace.documents.entries) {
    if (!encrypted(entry.key)) continue;
    if (toolScope) return true;
    final sections = entry.value.sections;
    if (metadata.includedSectionIds.any(sections.containsKey)) return true;
  }
  return false;
}
