/// The P8 per-file key flow, as the shell performs it (spec_app_shell §4.2,
/// D28 §9 "per-file KDBX keys").
///
/// One place, because there are now two producers of "this file will not open"
/// and they must behave identically. A lifecycle command hits it *synchronously*
/// — the user asked to open a document and is waiting — while a sync cycle hits
/// it on a timer tick, with nobody watching, and can only raise a flag. Both end
/// in the same dialog registering the same override with the same
/// [WebworkKeyController]; only the trigger differs.
///
/// Nothing here ever sees a remote. Keys are registered locally with the
/// provider and never travel with the ciphertext (D28 §9), which is why the sync
/// controller is told only *that* a key arrived, never what it was.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_credentials_ui/tom_credentials_ui.dart';

import '../shell/app_state.dart';

/// The key-file picker the host behind [context] offers, if any — the
/// composition root's [WebworkShellActions] when it can reach a local file.
/// A root that cannot reach a local file (the browser) implements nothing,
/// and a root with no KDBX codec never shows a key dialog; without a picker
/// the key-file row is not shown.
TomKeyFilePicker? webworkKeyFilePickerOf(BuildContext context) {
  final actions = WebworkAppState.maybeOf(context)?.actions;
  return actions is TomKeyFilePicker ? actions as TomKeyFilePicker : null;
}

/// Shows the W11 key prompt (`tom_credentials_ui`'s [showTomKeyDialog]) for
/// [locator] and registers what the user supplies.
///
/// Returns whether a key was provided — a cancelled prompt is a decision, not a
/// failure, and the caller has to be able to stop rather than loop.
Future<bool> promptWebworkKey(
  BuildContext context, {
  required String locator,
  required String reason,
}) async {
  final keys = WebworkAppState.of(context).keys;
  final request = await showTomKeyDialog(
    context,
    locator: locator,
    reason: reason,
    keyFiles: webworkKeyFilePickerOf(context),
  );
  if (request == null) return false;
  await keys.registerOverride(
    locator,
    request.material,
    remember: request.remember,
  );
  return true;
}

/// Runs [action], prompting for a key (W11) and retrying whenever the store
/// reports that none of the configured keys opens [locator].
///
/// Every KDBX read *and* write can raise [TomKeyRequiredException] — a new
/// encrypted document has no key until the user supplies one — so open, create
/// and save share this one loop rather than each guessing when a prompt is due.
Future<T?> withWebworkKeyFlow<T>(
  BuildContext context,
  String locator,
  Future<T> Function() action,
) async {
  while (true) {
    try {
      return await action();
    } on TomKeyRequiredException catch (e) {
      if (!context.mounted) return null;
      final granted = await promptWebworkKey(
        context,
        locator: locator,
        reason: e.reason,
      );
      if (!granted) return null;
    }
  }
}

/// Clears every sync loop that is blocked waiting for a key, prompting once per
/// container, and releases each one as soon as its key lands.
///
/// Sequential rather than one prompt for all of them: constraint 7 gives every
/// KDBX file its own key, so "the workspace needs a key" is not a thing a user
/// can answer. Passing [locator] narrows it to the one container behind a
/// per-document indicator.
///
/// A cancelled prompt stops the walk. The user declining to unlock the first
/// file is not evidence they want to be asked about the next three, and the
/// flags stay raised, so the indicator still offers the action later.
Future<void> resolveWebworkKeyBlocks(
  BuildContext context, {
  String? locator,
}) async {
  final app = WebworkAppState.of(context);
  final blocked = locator == null
      ? app.sync.keyRequiredLocators
      : [if (app.sync.keyRequiredFor(locator) != null) locator];

  for (final blockedLocator in blocked) {
    final reason = app.sync.keyRequiredFor(blockedLocator);
    if (reason == null) continue;
    if (!context.mounted) return;
    final granted = await promptWebworkKey(
      context,
      locator: blockedLocator,
      reason: reason,
    );
    if (!granted) return;
    // Releases the loop and cycles immediately: the user just did the work the
    // cycle was waiting on, and making them wait out a poll interval to see
    // whether the key was right would turn a wrong passphrase into a mystery.
    await app.sync.keySupplied(blockedLocator);
  }
}
