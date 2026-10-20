import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:flutter/material.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../keys/key_controller.dart';
import '../keys/key_prompt.dart';
import '../shell/app_state.dart';
import '../shell/dialogs.dart';

/// Explains a failure only the host can explain, or returns null to leave it
/// to the storage layer's own sentence.
typedef WebworkFailureExplainer = String? Function(Object error);

/// Opens a document the host has located.
///
/// The host supplies the one thing it alone can do — reach a picker or a
/// locator field — and the shell does the rest, so both composition roots
/// open a document the same way and a refusal is reported the same way.
///
/// [onOpened] runs once the document has landed and before it is shown; a root
/// registers the location there.
Future<void> runWebworkOpen(
  BuildContext context, {
  required Future<String?> Function(BuildContext context) pickLocator,
  Future<void> Function(String locator)? onOpened,
  WebworkFailureExplainer? explain,
}) async {
  final app = WebworkAppState.of(context);
  final locator = await pickLocator(context);
  if (locator == null || !context.mounted) return;

  final open = await runWebworkStorageStep(
    context,
    step: WebworkStorageStep.open,
    locator: locator,
    action: () => app.lifecycle.open(locator),
    explain: explain,
  );
  if (open == null) return;
  await onOpened?.call(locator);
  app.workspace.openDocument(open);
}

/// Creates a document: the W10 dialog (D4 §4.1) — name, format, location and,
/// for KDBX, the key — then writes it and opens it.
///
/// [pickLocator] is the host's location picker, opened from the dialog's
/// Location field with the name and format chosen so far, because where a
/// document goes depends on both. Returning null leaves the field empty, which
/// is also how a host declines a format it cannot carry. The dialog offers the
/// formats a codec is registered for ([webworkWritableFormats]).
///
/// A key chosen for the file alone is registered for this session before the
/// write and **remembered only once the document has landed**, as Save as
/// does: a key kept for a file that never came to exist would be a stored
/// secret for nothing.
Future<void> runWebworkCreate(
  BuildContext context, {
  required Future<String?> Function(
    BuildContext context,
    WebworkCreateRequest request,
  )
  pickLocator,
  required String Function() newId,
  Future<void> Function(String locator)? onCreated,
  WebworkFailureExplainer? explain,
}) async {
  final app = WebworkAppState.of(context);
  final choice = await showWebworkCreateDialog(
    context,
    formats: webworkWritableFormats(app.lifecycle.store),
    hasDefaultKey: app.keys.provider.hasDefault,
    pickLocation: (request) => pickLocator(context, request),
  );
  if (choice == null || !context.mounted) return;
  final locator = choice.locator;

  final key = choice.key;
  if (key != null) {
    await app.keys.registerOverride(locator, key.material, remember: false);
  }
  if (!context.mounted) return;

  final document = app.lifecycle.newDocument(
    title: choice.title,
    rootId: newId(),
    // D1 §5.1 — the roaming `preferences` group's default categories. The
    // canonical form, because that group treats them as a set.
    categories: app.preferences.preferences.canonicalCategories,
  );
  final open = await runWebworkStorageStep(
    context,
    step: WebworkStorageStep.create,
    locator: locator,
    action: () => app.lifecycle.create(locator, document),
    explain: explain,
  );
  if (open == null) {
    if (key != null) webworkForgetSessionKey(app.keys, locator);
    return;
  }
  if (key != null && key.remember) {
    await app.keys.registerOverride(locator, key.material);
  }
  // Only once the document has landed. A locator that was picked and then
  // refused is not a place anybody keeps documents.
  await onCreated?.call(locator);
  app.workspace.openDocument(open);
}

/// Drops a key registered for [locator] for this session only, from both
/// registries, leaving any persisted override alone — what a create or a Save
/// as that did not land undoes.
void webworkForgetSessionKey(WebworkKeyController keys, String locator) {
  keys.provider.removeKeyFor(locator);
  keys.collaborationProvider.removeKeyFor(locator);
}

/// The formats a document can be written in through [store]: every format a
/// codec is registered for. KDBX is offered only by a root that links its
/// codec — the browser root does not, because `package:kdbx` cannot run under
/// dart2js. The W10 create dialog and the W14 Save-as dialog both offer these.
Set<WebworkDocumentFormat> webworkWritableFormats(WebworkDocumentStore store) =>
    {
      for (final format in WebworkDocumentFormat.values)
        if (store.codecs.any((codec) => codec.handles(format))) format,
    };

/// Runs [action] through the P8 key flow and reports whatever else it meets.
///
/// Returns null when there is no result: the user declined the key prompt,
/// or the step failed and was reported. Open, create and save all run through
/// it, so a refusal is reported the same way whichever command met it.
///
/// **A dialog, not a notice.** The user asked for a document and there is
/// none; a snack bar is for something that happened beside what they were
/// doing. The annotation controller draws the same line: a dialog for a
/// backend that could not be opened, a notice for a warning where it was.
///
/// **"Try again" only where it can help** — see
/// [webworkStorageFailureIsRetryable]. It repeats [action], so a rate limit
/// that has passed or a network that has returned ends in the document.
///
/// Shown and logged from one [TomDiagnosticNotice]. An exception that is a
/// defect and not an outcome — anything that is not an [Exception] or a
/// [StateError] — is not caught.
Future<T?> runWebworkStorageStep<T>(
  BuildContext context, {
  required WebworkStorageStep step,
  required String locator,
  required Future<T> Function() action,
  WebworkFailureExplainer? explain,
}) async {
  final app = WebworkAppState.of(context);
  while (true) {
    final Object error;
    try {
      // The key flow outside the token flow: a remote container needs a
      // token to be fetched before it can be found to need a key.
      return await withWebworkKeyFlow<T?>(
        context,
        locator,
        () => withTomTokenFlow<T>(
          context,
          keeper: app.tokens,
          action: action,
        ),
      );
    } on Exception catch (e) {
      error = e;
    } on StateError catch (e) {
      // What a codec raises for a container whose parts disagree.
      error = e;
    }
    final notice = webworkStorageFailureNotice(
      step: step,
      locator: locator,
      error: error,
      explained: explain?.call(error),
    );
    app.diagnostics.log(notice.event);
    if (!context.mounted) return null;
    final again = await showWebworkStorageFailure(
      context,
      notice: notice,
      locator: locator,
      step: step,
      retryable: webworkStorageFailureIsRetryable(error),
    );
    if (!again || !context.mounted) return null;
  }
}

/// The report for a document that could not be opened, created or saved. Answers
/// whether the user asked to try again.
Future<bool> showWebworkStorageFailure(
  BuildContext context, {
  required TomDiagnosticNotice notice,
  required String locator,
  required WebworkStorageStep step,
  required bool retryable,
}) async {
  final again = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('webwork-storage-failure'),
      scrollable: true,
      title: Text('The document could not be ${step.done}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(notice.message, key: const Key('webwork-storage-failure-why')),
          const SizedBox(height: 12),
          Text(
            locator,
            key: const Key('webwork-storage-failure-where'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        if (retryable)
          TextButton(
            key: const Key('webwork-storage-failure-retry'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Try again'),
          ),
        FilledButton(
          key: const Key('webwork-storage-failure-close'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Close'),
        ),
      ],
    ),
  );
  return again ?? false;
}
