/// The annotation **envelope** and the vocabulary every annotation backend
/// shares (D11 §1.3, §3).
///
/// The envelope is provenance — who wrote this annotation, when, and against
/// which block — and it is deliberately *not* part of the annotated payload.
/// A D8 todo is the same type whether it sits in a C3 section body or in a
/// collaboration bucket; only the sidecar copy is wrapped. Pushing `author`
/// into `TomTodo` would have been the cheaper edit and would have undone
/// the swf9 unification the shared model exists for.
library;

import 'package:tom_todo_model/tom_todo_model.dart';

import 'locator.dart';

/// Canonical annotation timestamp form: UTC, second precision.
///
/// Identical to the D9 appointment time form on purpose — a collaboration file
/// holds both, and two timestamp spellings in one document would be a
/// round-trip hazard for no gain.
String webworkEncodeAnnotationTime(DateTime value) {
  final u = value.toUtc();
  String p2(int v) => v.toString().padLeft(2, '0');
  return '${u.year.toString().padLeft(4, '0')}-${p2(u.month)}-${p2(u.day)}'
      'T${p2(u.hour)}:${p2(u.minute)}:${p2(u.second)}Z';
}

final RegExp _instantRe = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$');

/// Parses a stored annotation timestamp, rejecting any other spelling.
///
/// Strict rather than lenient: a timestamp Webwork did not write means the
/// file was produced by something that does not share this contract, and
/// accepting it silently would let a non-canonical value survive a save and
/// break the byte-identical determinism the codec promises.
DateTime webworkDecodeAnnotationTime(Object value, String field) {
  final text = value.toString();
  if (!_instantRe.hasMatch(text)) {
    throw FormatException(
        'Annotation "$field" must be "yyyy-MM-ddTHH:mm:ssZ": "$text"');
  }
  return DateTime.parse(text);
}

/// Truncates to the second, so a value handed in from `DateTime.now()`
/// round-trips through [webworkEncodeAnnotationTime] unchanged.
DateTime webworkCanonicalAnnotationTime(DateTime value) {
  final u = value.toUtc();
  return DateTime.utc(u.year, u.month, u.day, u.hour, u.minute, u.second);
}

/// The D11 §1.3 annotation envelope: provenance wrapped around a payload.
class WebworkAnnotationEnvelope {
  /// When the annotation was first written.
  final DateTime created;

  /// When it was last edited; null = never. **Drives merge** (D11 §7.2).
  final DateTime? updated;

  /// Who first wrote the annotation — a display name, or the GitHub login
  /// when the GitHub backend authored it. **Never changes on an edit**: the
  /// editor goes to [editedBy] (D11 §1.3, §8.1 rule 7).
  final String author;

  /// Who made the last edit; null = never edited, or edited before anyone
  /// recorded it.
  ///
  /// A field of its own rather than an overwritten [author]: re-stamping the
  /// author made a todo somebody else ticked off read as theirs, so the person
  /// who raised it vanished from it.
  final String? editedBy;

  /// Block-level anchor (D2 §4.1); null = section-level. Opaque to the store.
  final String? blockId;

  WebworkAnnotationEnvelope({
    required DateTime created,
    DateTime? updated,
    required this.author,
    this.editedBy,
    this.blockId,
  })  : created = webworkCanonicalAnnotationTime(created),
        updated = updated == null ? null : webworkCanonicalAnnotationTime(updated);

  /// The timestamp merge compares on (D11 §7.2): `updated`, or `created` when
  /// the annotation was never edited.
  DateTime get mergeStamp => updated ?? created;

  /// The same envelope marked as edited at [at] by [editor].
  ///
  /// [author] is kept. A null [editor] **clears** [editedBy] rather than
  /// keeping it: keeping it would credit this edit to whoever made the last
  /// one, which is a wrong name rather than a missing one.
  WebworkAnnotationEnvelope editedAt(DateTime at, {required String? editor}) =>
      WebworkAnnotationEnvelope(
        created: created,
        updated: at,
        author: author,
        editedBy: editor,
        blockId: blockId,
      );

  /// The same envelope anchored at [blockId] — null for section level.
  WebworkAnnotationEnvelope anchoredAt(String? blockId) =>
      WebworkAnnotationEnvelope(
        created: created,
        updated: updated,
        author: author,
        editedBy: editedBy,
        blockId: blockId,
      );

  /// The envelope keys, in the D11 §1.5 order, ready to be appended to a
  /// payload map.
  Map<String, Object?> toMap() => {
        'created': webworkEncodeAnnotationTime(created),
        if (updated != null) 'updated': webworkEncodeAnnotationTime(updated!),
        'author': author,
        if (editedBy != null) 'editedBy': editedBy,
        if (blockId != null) 'blockId': blockId,
      };

  /// The keys this envelope owns — what a payload parser must not see.
  static const Set<String> fields = {
    'created',
    'updated',
    'author',
    'editedBy',
    'blockId',
  };

  static WebworkAnnotationEnvelope fromMap(Map<dynamic, dynamic> map) {
    final created = map['created'];
    final author = map['author'];
    if (created == null || author is! String) {
      throw FormatException(
          'Annotation envelope needs "created" and "author": $map');
    }
    final updated = map['updated'];
    final editedBy = map['editedBy'];
    if (editedBy != null && editedBy is! String) {
      throw FormatException(
          'Annotation envelope has a non-string "editedBy": $map');
    }
    return WebworkAnnotationEnvelope(
      created: webworkDecodeAnnotationTime(created, 'created'),
      updated: updated == null ? null : webworkDecodeAnnotationTime(updated, 'updated'),
      author: author,
      editedBy: editedBy as String?,
      blockId: map['blockId'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WebworkAnnotationEnvelope &&
      other.created == created &&
      other.updated == updated &&
      other.author == author &&
      other.editedBy == editedBy &&
      other.blockId == blockId;

  @override
  int get hashCode => Object.hash(created, updated, author, editedBy, blockId);

  @override
  String toString() =>
      'WebworkAnnotationEnvelope($author @ ${webworkEncodeAnnotationTime(mergeStamp)})';
}

/// A D8 todo anchored on a section: the shared payload **verbatim**, plus the
/// D11 §1.3 envelope.
///
/// The composition is the point. [todo] is the same `TomTodo` a C3 section
/// body holds, so `WebworkTodoIndex` aggregates both without an adapter and a
/// todo promoted from an annotation to a section loses only its envelope.
class WebworkAnnotatedTodo {
  final TomItem todo;
  final WebworkAnnotationEnvelope envelope;

  const WebworkAnnotatedTodo({required this.todo, required this.envelope});

  /// The todo's own id — the payload identity *and* the envelope's
  /// update/remove key. There is no second id (D11 §1.3).
  String get id => todo.id;

  WebworkAnnotatedTodo withTodo(TomItem replacement) =>
      WebworkAnnotatedTodo(todo: replacement, envelope: envelope);

  WebworkAnnotatedTodo withEnvelope(WebworkAnnotationEnvelope replacement) =>
      WebworkAnnotatedTodo(todo: todo, envelope: replacement);

  /// D11 §1.5 order: the whole D8 §2.1 payload, then the envelope.
  Map<String, Object?> toMap() => {...todo.toMap(), ...envelope.toMap()};

  static WebworkAnnotatedTodo fromMap(Map<dynamic, dynamic> map) {
    final payload = <dynamic, dynamic>{};
    for (final entry in map.entries) {
      if (WebworkAnnotationEnvelope.fields.contains(entry.key)) continue;
      payload[entry.key] = entry.value;
    }
    // `TomTodo.fromMap` still runs its own closed-field gate over what is
    // left, so an unknown key is rejected exactly as it is in a C3 body.
    return WebworkAnnotatedTodo(
      todo: TomItem.fromMap(payload),
      envelope: WebworkAnnotationEnvelope.fromMap(map),
    );
  }

  /// D11 §1.5 order within a bucket: **`id` alone**. A sidecar todo has no
  /// thread and no file-level display order — its ordering is decided by the
  /// index or the board that presents it (D8 §3.3) — so `id` is the whole
  /// requirement, being total, stable and already unique. Adding `created` to
  /// the key would buy nothing and make the order depend on a field the
  /// payload does not own.
  static List<WebworkAnnotatedTodo> sorted(
      Iterable<WebworkAnnotatedTodo> todos) {
    final list = List.of(todos);
    list.sort((a, b) => a.id.compareTo(b.id));
    return list;
  }

  @override
  bool operator ==(Object other) =>
      other is WebworkAnnotatedTodo &&
      other.todo == todo &&
      other.envelope == envelope;

  @override
  int get hashCode => Object.hash(todo, envelope);

  @override
  String toString() => 'WebworkAnnotatedTodo(${todo.id} by ${envelope.author})';
}

/// The three annotation kinds a bucket holds (D11 §1.1).
enum WebworkAnnotationKind { comment, todo, appointment }

/// What happened to one annotation.
enum WebworkAnnotationChangeKind { added, updated, removed }

/// One annotation mutation, as `WebworkAnnotationStore.changes` reports it.
///
/// It carries identity, never content: a consumer that wants the new value
/// reads it back through `annotationsFor`, which keeps one source of truth for
/// the current state and stops an event from going stale in a queue.
class WebworkAnnotationChange {
  final String sectionId;
  final WebworkAnnotationKind kind;
  final WebworkAnnotationChangeKind change;

  /// The annotation's id within its bucket.
  final String id;

  const WebworkAnnotationChange({
    required this.sectionId,
    required this.kind,
    required this.change,
    required this.id,
  });

  @override
  bool operator ==(Object other) =>
      other is WebworkAnnotationChange &&
      other.sectionId == sectionId &&
      other.kind == kind &&
      other.change == change &&
      other.id == id;

  @override
  int get hashCode => Object.hash(sectionId, kind, change, id);

  @override
  String toString() =>
      'WebworkAnnotationChange(${change.name} ${kind.name} $id on $sectionId)';
}

/// The folder (or repository path) one annotation store serves.
///
/// Deliberately **does not name the backend**: D11 §5 makes the choice a
/// property of the storage location, and a consumer that could read it off the
/// scope would eventually branch on it.
class WebworkAnnotationScope {
  /// The folder locator — a local directory path, or a `github:` or `git:`
  /// locator naming the repository folder the documents live in.
  final String folder;

  const WebworkAnnotationScope(this.folder);

  /// The scope serving the document at [documentLocator] (D11 §4.1).
  ///
  /// One rule covers all four container shapes, because in every one of them
  /// the *document* is the last path segment: a `.webwork.kdbx` / `.webwork.zip`
  /// file, and equally a `.webwork/` bundle **directory** — the directory is not
  /// the folder the store serves, it *is* the document, and its siblings live
  /// beside it.
  ///
  /// A trailing separator is therefore stripped before the segment is dropped;
  /// otherwise `…/handbook.webwork/` would scope to itself and a bundle would
  /// never share a store with the plain files next to it.
  ///
  /// A `git:` locator is cut inside its repository path, never inside its URL:
  /// a document at the root of `git:<url>::doc` is in the folder `git:<url>::`.
  ///
  /// A Windows path (`C:\…`, `C:/…`, `\\server\share\…`) is cut at its last
  /// `\` or `/`, both being separators there; every other locator at its last
  /// `/` alone. Cut at `/` only, a Windows document had no separator, and every
  /// folder on the machine shared the one scope `.`.
  factory WebworkAnnotationScope.forDocument(String documentLocator) {
    final windows = _windowsPath.hasMatch(documentLocator);
    bool separatorAt(String s, int i) =>
        s[i] == '/' || (windows && s[i] == r'\');
    var locator = documentLocator;
    while (locator.length > 1 &&
        separatorAt(locator, locator.length - 1) &&
        !(windows && locator.length == 3 && locator[1] == ':')) {
      locator = locator.substring(0, locator.length - 1);
    }
    final git = webworkGitLocatorParts(locator);
    if (git != null) {
      final cut = git.path.lastIndexOf('/');
      return WebworkAnnotationScope(
        '${git.repository}::${cut < 0 ? '' : git.path.substring(0, cut)}',
      );
    }
    var cut = locator.lastIndexOf('/');
    if (windows) {
      final backslash = locator.lastIndexOf(r'\');
      if (backslash > cut) cut = backslash;
    }
    // No separator at all: a bare filename in the working directory, whose
    // folder is that directory. '.' keeps it a valid key rather than ''.
    if (cut < 0) return const WebworkAnnotationScope('.');
    // A root-relative document keeps the root itself as its folder.
    if (cut == 0) return WebworkAnnotationScope(locator.substring(0, 1));
    // A document at a drive's root keeps the drive root (`C:\`), not `C:`,
    // which names the drive's current directory.
    if (windows && cut == 2 && locator[1] == ':') {
      return WebworkAnnotationScope(locator.substring(0, 3));
    }
    return WebworkAnnotationScope(locator.substring(0, cut));
  }

  /// A Windows path: a drive letter and a separator, or a UNC `\\` prefix.
  static final _windowsPath = RegExp(r'^([A-Za-z]:[\\/]|\\\\)');

  @override
  bool operator ==(Object other) =>
      other is WebworkAnnotationScope && other.folder == folder;

  @override
  int get hashCode => folder.hashCode;

  @override
  String toString() => 'WebworkAnnotationScope($folder)';
}
