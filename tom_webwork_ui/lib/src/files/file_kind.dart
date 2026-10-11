/// D36 §5.1: what kind of file a name is, decided **by the name**.
///
/// Content is consulted for one question only — text or binary — and only
/// for a name no row below claims (`webworkFileKindOf`'s `head`). Everything
/// else follows from the name, so a `*.todo.yaml` always reaches the todo
/// editor and a file never changes kind because of what someone typed into
/// it.
library;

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

/// D36 §5.1: which family a todo file belongs to.
enum WebworkTodoFileFamily {
  /// `todos<sibling>.<quest>.todo.yaml`.
  quest,

  /// `session-todo<sibling>.<host>.<quest>.todo.yaml`.
  session,

  /// Any other `*.todo.yaml` — a document-processing todo file, say.
  other,
}

/// D36 §5.1: a todo file's place among its siblings.
enum WebworkTodoFileSibling { live, archived, deleted }

/// A todo file's family, sibling state and quest, read off its name.
class WebworkTodoFileName {
  final WebworkTodoFileFamily family;
  final WebworkTodoFileSibling sibling;

  /// The `<quest>` segment, or null for [WebworkTodoFileFamily.other].
  final String? quest;

  /// The `<host>` segment of a session todo file, or null.
  final String? host;

  const WebworkTodoFileName({
    required this.family,
    required this.sibling,
    this.quest,
    this.host,
  });

  /// Parses [name], or answers null when it is not `*.todo.yaml`.
  ///
  /// The sibling suffix sits at the end of the **first dot-segment**, as the
  /// workspace's tooling writes it: `todos-archived.q.todo.yaml`,
  /// `session-todo-deleted.host.q.todo.yaml`.
  static WebworkTodoFileName? parse(String name) {
    const suffix = '.todo.yaml';
    if (!name.endsWith(suffix) || name.length == suffix.length) return null;
    final segments = name.substring(0, name.length - suffix.length).split('.');
    var first = segments.first;
    var sibling = WebworkTodoFileSibling.live;
    for (final (tail, state) in const [
      ('-archived', WebworkTodoFileSibling.archived),
      ('-deleted', WebworkTodoFileSibling.deleted),
    ]) {
      if (first.endsWith(tail)) {
        first = first.substring(0, first.length - tail.length);
        sibling = state;
      }
    }
    if (first == 'todos' && segments.length == 2) {
      return WebworkTodoFileName(
        family: WebworkTodoFileFamily.quest,
        sibling: sibling,
        quest: segments[1],
      );
    }
    if (first == 'session-todo' && segments.length == 3) {
      return WebworkTodoFileName(
        family: WebworkTodoFileFamily.session,
        sibling: sibling,
        host: segments[1],
        quest: segments[2],
      );
    }
    return WebworkTodoFileName(
      family: WebworkTodoFileFamily.other,
      sibling: sibling,
    );
  }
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
  return webworkLooksLikeText(head)
      ? WebworkFileKind.text
      : WebworkFileKind.binary;
}

/// D36 §5.1's text test over a file's first bytes: a UTF-16 byte-order mark,
/// or no NUL byte in the first 8 KiB and a valid UTF-8 prefix.
bool webworkLooksLikeText(List<int> head) {
  if (head.length >= 2 &&
      ((head[0] == 0xFF && head[1] == 0xFE) ||
          (head[0] == 0xFE && head[1] == 0xFF))) {
    return true;
  }
  final prefix = head.length > 8192 ? head.sublist(0, 8192) : head;
  if (prefix.contains(0)) return false;
  return _validUtf8Prefix(prefix);
}

/// Whether [bytes] are valid UTF-8, allowing a sequence cut off at the end
/// (a prefix may end inside a character).
bool _validUtf8Prefix(List<int> bytes) {
  var i = 0;
  while (i < bytes.length) {
    final b = bytes[i];
    final int extra;
    if (b < 0x80) {
      extra = 0;
    } else if (b >= 0xC2 && b <= 0xDF) {
      extra = 1;
    } else if (b >= 0xE0 && b <= 0xEF) {
      extra = 2;
    } else if (b >= 0xF0 && b <= 0xF4) {
      extra = 3;
    } else {
      return false;
    }
    for (var k = 1; k <= extra; k++) {
      if (i + k >= bytes.length) return true;
      if (bytes[i + k] & 0xC0 != 0x80) return false;
    }
    i += extra + 1;
  }
  return true;
}
