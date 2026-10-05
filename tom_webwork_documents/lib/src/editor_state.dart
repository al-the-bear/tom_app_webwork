import 'package:appflowy_editor/appflowy_editor.dart';

/// The editor's state with **no history of its own** (D2 §7, D6 §4).
///
/// `EditorState` records every transaction it applies on its `UndoManager`,
/// and that manager is a second history beside the document's one stack: the
/// shell records every write of every body on `WebworkUndoStack`, with what
/// it grouped with the write — a deleted embed block's child slot (D6 §3.3) —
/// and an undo answered from the editor's own record cannot know any of it.
/// It would bring the block back without the slot, and generally rewind the
/// editor's derived copy out of step with the model.
///
/// So this state records nothing. Every [apply] runs with recording off,
/// whatever options the caller passed — typing, a formatting command, a
/// package shortcut and the package's own `undoManager.undo()` all come
/// through here, so the manager's stacks stay empty by construction rather
/// than by every caller remembering. The undo and redo keys are answered
/// elsewhere: `WebworkDocumentEditor` binds them to the shell's
/// `WebworkHistoryCommandSink`, and the editor reconciles with what the stack
/// wrote. No fork change is needed for this, which is why it is a subclass
/// and not a carried commit (D6 §8).
class WebworkEditorState extends EditorState {
  WebworkEditorState({
    required super.document,
    super.minHistoryItemDuration,
  });

  @override
  Future<void> apply(
    Transaction transaction, {
    bool isRemote = false,
    ApplyOptions options = const ApplyOptions(recordUndo: true),
    bool withUpdateSelection = true,
    bool skipHistoryDebounce = false,
  }) =>
      super.apply(
        transaction,
        isRemote: isRemote,
        options: ApplyOptions(
          recordUndo: false,
          recordRedo: false,
          inMemoryUpdate: options.inMemoryUpdate,
        ),
        withUpdateSelection: withUpdateSelection,
        skipHistoryDebounce: skipHistoryDebounce,
      );
}
