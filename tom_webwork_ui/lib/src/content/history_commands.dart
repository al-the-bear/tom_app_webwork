/// D2 §7 as a body's own keys reach it: the document's **one** undo history,
/// handed to a body so that Undo and Redo pressed inside it go where the
/// icon bar's pair and the shell's Ctrl-Z go.
///
/// A body built on an editor package usually comes with a history of its
/// own, and that history is the problem this seam removes. The shell records
/// every write of every body on one stack per document (`WebworkUndoStack`),
/// as D2 §7 requires, so an undo answered by the package's stack is an undo
/// of a different record: it rewinds the editor's derived copy out of step
/// with the model, and it cannot know what the shell grouped with the write —
/// a deleted embed block's child slot comes back without the slot (D6 §3.3).
/// So a body keeps no history. It hands its undo and redo keys to this sink,
/// which the shell binds to the document's stack, and the stack writes the
/// reversal through the D2 §2.3 mutation API; the body then reconciles with
/// the section the way it does for any write it did not make.
///
/// The shell may not name the package that implements a body (S26), so the
/// sink is the shell's side of the seam, and it is given to the body on its
/// context (`WebworkContentViewContext.history`) — only to a tab's body, since
/// a tab is the one rendering a user edits.
abstract interface class WebworkHistoryCommandSink {
  bool get canUndo;
  bool get canRedo;

  /// Undoes the newest entry of the document's history. Nothing to undo is
  /// answered by doing nothing.
  Future<void> undo();

  /// Re-applies the newest undone entry.
  Future<void> redo();
}
