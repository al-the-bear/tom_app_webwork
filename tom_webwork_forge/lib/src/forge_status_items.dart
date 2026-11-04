/// The Webwork status line's background-condition indicators as Forge
/// status-bar items (D37 §2.3): the D28 §8 sync state, the D11 §7.3
/// undelivered annotations and the D13 §8 reason AI is unavailable — in
/// whichever Forge application is shown, in the words the status line uses.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// The three indicators' texts, kept current by [update]; empty while an
/// indicator has nothing to say, which hides its item.
class WebworkForgeStatus {
  /// The workspace's sync state, as the status line's rollup says it.
  final ValueNotifier<String> sync = ValueNotifier('');

  /// The annotation writes not yet delivered.
  final ValueNotifier<String> annotations = ValueNotifier('');

  /// Why AI is unavailable.
  final ValueNotifier<String> ai = ValueNotifier('');

  WebworkAppState? _app;

  /// Re-reads [app]'s indicators; null empties them.
  void update(WebworkAppState? app) {
    _app = app;
    sync.value = app == null ? '' : webworkForgeSyncText(app);
    final annotations = app?.annotations;
    final count = annotations?.offlineFailureCount ?? 0;
    this.annotations.value = annotations == null || count == 0
        ? ''
        : webworkAnnotationIndicatorText(
            count: count,
            pause: annotations.pause,
          ).label;
    final reason = app?.ai.statusReason;
    ai.value = reason == null ? '' : 'AI: $reason';
  }

  /// The items: each shown while its text says something, and selecting it
  /// does what selecting its status-line indicator does where that needs no
  /// dialog — sync now, retry the annotations, retry AI.
  List<StatusBarItem> get items => [
    StatusBarItem(
      text: sync,
      icon: Icons.sync,
      tooltip: 'Webwork sync — select to sync now',
      onTap: () {
        final app = _app;
        if (app != null) unawaited(app.sync.syncNow());
      },
      isActive: (_) => sync.value.isNotEmpty,
    ),
    StatusBarItem(
      text: annotations,
      icon: Icons.comment_outlined,
      tooltip:
          'Annotation changes saved locally and not yet delivered — select '
          'to try again',
      onTap: () {
        final app = _app;
        if (app?.annotations case final annotations?) {
          unawaited(annotations.retryUndelivered());
        }
      },
      isActive: (_) => annotations.value.isNotEmpty,
    ),
    StatusBarItem(
      text: ai,
      icon: Icons.auto_awesome_outlined,
      tooltip: 'Why Webwork AI is unavailable — select to try again',
      onTap: () {
        final app = _app;
        if (app != null) unawaited(app.ai.retry());
      },
      isActive: (_) => ai.value.isNotEmpty,
    ),
  ];

  void dispose() {
    sync.dispose();
    annotations.dispose();
    ai.dispose();
  }
}

/// The workspace sync line's words, or empty when it has nothing to say —
/// the status line's rule ([WebworkSyncIndicator]).
String webworkForgeSyncText(WebworkAppState app) {
  final sync = app.sync;
  if (!sync.isSyncing &&
      !sync.hasConflicts &&
      !sync.needsKey &&
      !sync.hasCommitInFlight) {
    return '';
  }
  final aggregate = sync.aggregate;
  if (aggregate.documentCount == 0) return '';
  return webworkSyncPresentationForWorkspace(aggregate).label;
}
