/// What a file editor asks of the application that shows it.
///
/// The editors in this package edit one file through its
/// [ForgeFileSession] — the session carries the bytes, the save and the
/// history — and reach the rest of the application only through a host:
/// the undo and redo that the application routes (so its own shortcuts and
/// the editor's agree), a place to say something to the user, the protected
/// clipboard, and, for the Markdown editor, the view mode, links and the
/// rich editing the application may offer.
library;

import 'package:flutter/widgets.dart';
import 'package:tom_file_session/tom_file_session.dart';

import 'schema_cache.dart';

/// The host of a file editor: one file, shown in one place.
abstract interface class TomFileEditorHost {
  /// The editing session of the file shown.
  ForgeFileSession get session;

  /// The file's name, as history entries name it (`Edit notes.md`).
  String get name;

  /// The file's absolute path — what a schema reference in it is resolved
  /// against.
  String get filePath;

  /// Undoes the file's last entry, saying why when it cannot.
  Future<void> undo(BuildContext context);

  /// Redoes the file's last undone entry, saying why when it cannot.
  Future<void> redo(BuildContext context);

  /// Tells the user [message]; [kind] groups notices so a newer one replaces
  /// an older one of the same kind.
  void notice(BuildContext context, String message, {required String kind});

  /// Puts a secret on the clipboard so that it is cleared again after the
  /// configured timeout.
  Future<void> copyProtected(String value);
}

/// The host of the YAML editor: a file host that also finds the schema a
/// file names.
abstract interface class TomYamlEditorHost implements TomFileEditorHost {
  /// The schemas the files it opens name.
  TomSchemaCache get schemas;
}

/// The views of a Markdown file.
enum TomMarkdownViewMode {
  /// The file as it reads.
  rendered,

  /// The file's text.
  source,

  /// Both, side by side, the rendered pane following the source.
  split,
}

/// What the rich-editing check found about a Markdown text: whether it comes
/// back from the rich editor byte for byte, and if not, the first construct
/// that would change and its line.
class TomMarkdownRoundTripVerdict {
  const TomMarkdownRoundTripVerdict.identical()
      : identical = true,
        construct = '',
        line = 0;

  const TomMarkdownRoundTripVerdict.changes(this.construct, this.line)
      : identical = false;

  final bool identical;

  /// The construct the rich editor would rewrite (`a table`).
  final String construct;

  /// The 1-based line it starts on.
  final int line;
}

/// Lets the Markdown editor move a rich editor it did not build.
class TomMarkdownRichController {
  /// Set by the rich editor while it is shown: scrolls to the heading at
  /// [index] of the outline.
  void Function(int index)? jumpToHeading;
}

/// Rich (rendered, editable) Markdown editing an application may offer.
///
/// The Markdown editor shows it in the rendered view only for a text the
/// [check] says comes back unchanged; any other text is shown by the reader,
/// which names what would change.
abstract interface class TomMarkdownRichEditing {
  /// Whether [markdown] survives the rich editor byte for byte.
  TomMarkdownRoundTripVerdict check(String markdown);

  /// The rich editor over [markdown]. [onChanged] receives the whole new
  /// text; [onOpenLink] a link the user followed. The rich editor keeps no
  /// history of its own: its undo and redo keys call [onUndo] and [onRedo],
  /// the file's history, and what they change comes back as a new
  /// [markdown].
  Widget build({
    required String markdown,
    required ValueChanged<String> onChanged,
    required ValueChanged<String> onOpenLink,
    required VoidCallback onUndo,
    required VoidCallback onRedo,
    required TomMarkdownRichController controller,
  });
}

/// The host of the Markdown editor.
abstract interface class TomMarkdownEditorHost implements TomFileEditorHost {
  /// The view the file is shown in.
  TomMarkdownViewMode get viewMode;

  /// Shows the file in [mode].
  void setViewMode(TomMarkdownViewMode mode);

  /// Rich editing in the rendered view, or null for a reader only.
  TomMarkdownRichEditing? get richEditing;

  /// A heading anchor the editor should scroll to once it is drawn; taken
  /// once.
  String? takeAnchor();

  /// Follows a link the editor does not resolve itself — another file, a
  /// folder, a web address. [href] is as the file writes it, relative to the
  /// file. Answers a sentence for the user when the link leads nowhere.
  Future<String?> openLink(String href);
}
