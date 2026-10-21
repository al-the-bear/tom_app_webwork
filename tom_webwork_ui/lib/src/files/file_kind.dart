/// D36 §5.1: what kind of file a name is, decided **by the name**.
///
/// Content is consulted for one question only — text or binary — and only
/// for a name no row below claims (`webworkFileKindOf`'s `head`). Everything
/// else follows from the name, so a `*.todo.yaml` always reaches the todo
/// editor and a file never changes kind because of what someone typed into
/// it.
library;

import 'package:tom_forge_core/files.dart' show forgeLooksLikeText;

/// The D36 §5.1 kinds, in classification order.
enum WebworkFileKind {
  /// A Webwork document — `*.webwork.zip`, `*.webwork.kdbx`, or a `.webwork`
  /// folder. Opened through the D4 §4.2 lifecycle, never as a file.
  document,

  /// `*.todo.yaml`.
  todoFile,

  /// `*.md`, `*.markdown`.
  markdown,

  /// `.env`, `*.env`, `.env.*`.
  env,

  /// `*.yaml`, `*.yml` that is not a todo file.
  yaml,

  /// Anything else whose first bytes read as text.
  text,

  /// Anything else.
  binary,
}

/// The D36 §5.1 kind of the file called [name].
///
/// [isDirectory] says the name is a folder: only a `.webwork` folder is a
/// document, and any other folder has no kind (null). [head] is the first
/// bytes of the file, consulted only to tell [WebworkFileKind.text] from
/// [WebworkFileKind.binary] for a name no other row claims; without it such a
/// file is taken to be text, the answer a tree row needs before anything is
/// read.
WebworkFileKind? webworkFileKindOf(
  String name, {
  bool isDirectory = false,
  List<int>? head,
}) {
  final lower = name.toLowerCase();
  if (isDirectory) {
    return lower.endsWith('.webwork') ? WebworkFileKind.document : null;
  }
  if (lower.endsWith('.webwork.zip') || lower.endsWith('.webwork.kdbx')) {
    return WebworkFileKind.document;
  }
  if (lower.endsWith('.todo.yaml')) return WebworkFileKind.todoFile;
  if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
    return WebworkFileKind.markdown;
  }
  if (lower == '.env' || lower.endsWith('.env') || lower.startsWith('.env.')) {
    return WebworkFileKind.env;
  }
  if (lower.endsWith('.yaml') || lower.endsWith('.yml')) {
    return WebworkFileKind.yaml;
  }
  if (head == null) return WebworkFileKind.text;
  return forgeLooksLikeText(head)
      ? WebworkFileKind.text
      : WebworkFileKind.binary;
}
