/// D36 §9.1: any text file in a tab — the source editor and nothing more.
///
/// The text editor's job is to change bytes faithfully: the encoding and the
/// line endings the file had are written back (D36 §6.1), so the header says
/// what they are, and a file over the §6.5 limit opens read-only with the
/// reason. No highlighting is invented for an extension the editor does not
/// know.
library;

import 'package:tom_basics/utilities.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_forge_files/tom_forge_files.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import '../file_tab_view.dart';
import '../workspace_host.dart';
import 'text_source.dart';

/// The line endings [text] uses, as the header names them.
String webworkLineEndingsOf(String text) {
  final crlf = '\r\n'.allMatches(text).length;
  final lf = '\n'.allMatches(text).length - crlf;
  if (crlf == 0 && lf == 0) return 'No line breaks';
  if (crlf == 0) return 'LF';
  if (lf == 0) return 'CRLF';
  return 'Mixed LF and CRLF';
}

/// The encoding as the header names it.
String webworkEncodingLabel(TomTextEncoding encoding) => switch (encoding) {
  TomTextEncoding.utf8 => 'UTF-8',
  TomTextEncoding.utf8Bom => 'UTF-8 with BOM',
  TomTextEncoding.utf16le => 'UTF-16 LE',
  TomTextEncoding.utf16be => 'UTF-16 BE',
  TomTextEncoding.latin1 => 'Latin-1 (read-only)',
};

/// A text file's editor, inside its file tab.
class WebworkTextFileEditor extends StatefulWidget {
  const WebworkTextFileEditor({
    super.key,
    required this.host,
    required this.tab,
  });

  final WebworkLocalWorkspaceHost host;
  final WebworkFileTab tab;

  @override
  State<WebworkTextFileEditor> createState() => _TextFileEditorState();
}

class _TextFileEditorState extends State<WebworkTextFileEditor> {
  final GlobalKey<WebworkTextSourceState> _source = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final ForgeFileSession session = WebworkFileSessionScope.of(context);
    final theme = Theme.of(context);
    final readOnly = session.readOnlyReason;
    return Column(
      key: const Key('webwork-text-editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
          child: Row(
            children: [
              Text(
                '${webworkEncodingLabel(session.encoding)} · '
                '${webworkLineEndingsOf(session.text)}',
                key: const Key('webwork-text-format'),
                style: theme.textTheme.labelSmall,
              ),
              if (readOnly != null) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    readOnly,
                    style: theme.textTheme.labelSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ] else
                const Spacer(),
              IconButton(
                key: const Key('webwork-text-find'),
                tooltip: 'Find in file',
                onPressed: () => _source.currentState?.openSearch(),
                icon: const Icon(Icons.search, size: 18),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: WebworkTextSource(
            key: _source,
            text: session.text,
            readOnly: readOnly != null,
            onChanged: (text) =>
                session.edit(text, 'Edit ${widget.tab.name}', group: 'typing'),
            onUndo: () => unawaited(widget.host.undo(context, widget.tab)),
            onRedo: () => unawaited(widget.host.redo(context, widget.tab)),
          ),
        ),
      ],
    );
  }
}
