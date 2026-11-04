/// The document layer of the session: what the shell keeps for **one** open
/// document, while [WebworkAppState] is what it keeps for the session across
/// every open one (search, the explorer, categories, sync, annotations, keys,
/// settings, AI).
///
/// One per open document, created when the document's model is bound and
/// released when it closes, so the per-document services cannot outlive or
/// lag each other: the history, the search subscription, the two indexes and
/// the shell's reactions all live and die together.
library;

import 'dart:async';

import 'package:tom_webwork_core/tom_webwork_core.dart';

class WebworkDocumentState {
  WebworkDocumentState({
    required this.locator,
    required this.document,
    required this.history,
  });

  /// Where the document is open.
  final String locator;

  /// The open model. A new model under the same locator (a re-open) gets a
  /// new state; a merge does not replace the model.
  final WebworkDocument document;

  /// The D2 §7 undo history, scoped to this document: a shared stack would
  /// let Ctrl-Z in one document undo an edit in another.
  ///
  /// The history is bound to the model and lives as long as it; a merge is an
  /// entry in it. Only re-opening the locator replaces the model, and with it
  /// this state.
  final WebworkUndoStack history;

  /// The D8 §3.3 todo index, converged from the same §8.2 subscription the
  /// conflicts and the repaint ride. Held rather than built per frame because
  /// the Boards panel rebuilds on every change event and building one
  /// re-parses every C3 body.
  WebworkTodoIndex? todos;

  /// The D9 §5 event index — the **workspace** half of D9 §5 (a calendar
  /// section's editor builds its own over that body and the §6.1 sidecar).
  WebworkEventIndex? events;

  /// The D2 §5 search index's subscription. `WebworkSearch.follow` owns the
  /// initial index and the subscription together, since a listener opened
  /// after the index would miss the events in between.
  StreamSubscription<WebworkChangeEvent>? searchFeed;

  /// The shell's reactions to the document's §8.2 stream: the §8.4 conflict
  /// relay, the indexes and the repaint, on one subscription.
  StreamSubscription<WebworkChangeEvent>? reactions;

  /// Stops the subscriptions; the history stays (it moves with the document
  /// on a Save as).
  void release() {
    unawaited(searchFeed?.cancel());
    searchFeed = null;
    unawaited(reactions?.cancel());
    reactions = null;
    todos = null;
    events = null;
  }

  /// Releases everything, the history included.
  void dispose() {
    release();
    history.dispose();
  }
}
