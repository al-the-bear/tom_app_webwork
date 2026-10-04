/// The D11 §1.2 comment — the one annotation kind that is *not* a shared type.
///
/// Todos and appointments are payload + envelope, because the payload already
/// exists elsewhere in the model (D8 §2.1, D9 §2.2). A comment has no life
/// outside an annotation, so it is a single flat type: the envelope fields are
/// its own fields, not a nested object. Wrapping it the way
/// [WebworkAnnotatedTodo] wraps a todo would have added a level of indirection
/// that no other consumer could ever unwrap.
library;

import 'annotation.dart';
import 'ref.dart';

/// A section- (or block-) anchored comment.
///
/// The body is **plain multi-line text**, deliberately not rich text (D11
/// §1.2). That is what keeps the GitHub-Issues mapping lossless in both
/// directions: a GitHub issue comment is markdown-flavoured plain text, and
/// anything richer would have to survive a round trip through a representation
/// GitHub does not share.
class WebworkComment {
  /// UUID. Durable identity, never reused; the store's update/remove key.
  final String id;

  /// When the comment was first written.
  final DateTime created;

  /// Last body edit; null = never edited. **Drives merge** (D11 §7.2).
  final DateTime? updated;

  /// Who first wrote the comment — a display name, or the GitHub login when
  /// the GitHub backend authored it. **Never changes on an edit**: an edit
  /// records its editor in [editedBy] instead (D11 §1.2, §8.1 rule 7).
  final String author;

  /// Who made the last edit; null = never edited, or edited before anyone
  /// recorded it. The same field, with the same meaning, as
  /// [WebworkAnnotationEnvelope.editedBy] on a todo.
  final String? editedBy;

  /// Block-level anchor (D2 §4.1); null = section-level. Opaque to the store.
  final String? blockId;

  /// Plain multi-line text.
  final String body;

  /// The id of another comment in the **same bucket** — a flat, one-level
  /// thread. A `replyTo` that no longer resolves degrades to a top-level
  /// comment; it is never a reason to drop the comment (D11 §1.2).
  final String? replyTo;

  /// A resolved comment is retained and rendered collapsed. Resolution never
  /// deletes.
  final bool resolved;

  WebworkComment({
    required this.id,
    required DateTime created,
    DateTime? updated,
    required this.author,
    this.editedBy,
    this.blockId,
    required this.body,
    this.replyTo,
    this.resolved = false,
  })  : created = webworkCanonicalAnnotationTime(created),
        updated = updated == null ? null : webworkCanonicalAnnotationTime(updated) {
    if (id.isEmpty) {
      throw const FormatException('Comment "id" must not be empty');
    }
    if (replyTo == id) {
      throw FormatException('Comment "$id" replies to itself');
    }
  }

  /// The timestamp merge compares on (D11 §7.2).
  DateTime get mergeStamp => updated ?? created;

  /// The annotation envelope this comment carries inline — so a caller that
  /// merges the three kinds uniformly does not need a per-kind branch.
  WebworkAnnotationEnvelope get envelope => WebworkAnnotationEnvelope(
        created: created,
        updated: updated,
        author: author,
        editedBy: editedBy,
        blockId: blockId,
      );

  /// The same comment marked as edited at [at] by [editor].
  ///
  /// [author] is kept: the person who wrote a comment is not replaced by the
  /// person who last touched it. A null [editor] clears [editedBy]. Mirrors
  /// [WebworkAnnotationEnvelope.editedAt], so a comment and a todo record an
  /// edit the same way.
  WebworkComment editedAt(DateTime at, {required String? editor}) =>
      WebworkComment(
        id: id,
        created: created,
        updated: at,
        author: author,
        editedBy: editor,
        blockId: blockId,
        body: body,
        replyTo: replyTo,
        resolved: resolved,
      );

  /// The same comment anchored at [blockId] — null for section level.
  ///
  /// Separate from [copyWith] because that cannot express "no anchor": a null
  /// there means "keep this one".
  WebworkComment anchoredAt(String? blockId) => WebworkComment(
        id: id,
        created: created,
        updated: updated,
        author: author,
        editedBy: editedBy,
        blockId: blockId,
        body: body,
        replyTo: replyTo,
        resolved: resolved,
      );

  WebworkComment copyWith({
    String? body,
    DateTime? updated,
    String? author,
    String? editedBy,
    bool? resolved,
    String? blockId,
    String? replyTo,
  }) =>
      WebworkComment(
        id: id,
        created: created,
        updated: updated ?? this.updated,
        author: author ?? this.author,
        editedBy: editedBy ?? this.editedBy,
        blockId: blockId ?? this.blockId,
        body: body ?? this.body,
        replyTo: replyTo ?? this.replyTo,
        resolved: resolved ?? this.resolved,
      );

  /// D11 §1.5 field order: `id, created, updated?, author, editedBy?,
  /// blockId?, body, replyTo?, resolved?`. Absent optionals omitted; `resolved` is omitted
  /// when false, since false is the default and emitting it would make two
  /// equal comments serialize differently.
  Map<String, Object?> toMap() => {
        'id': id,
        'created': webworkEncodeAnnotationTime(created),
        if (updated != null) 'updated': webworkEncodeAnnotationTime(updated!),
        'author': author,
        if (editedBy != null) 'editedBy': editedBy,
        if (blockId != null) 'blockId': blockId,
        'body': body,
        if (replyTo != null) 'replyTo': replyTo,
        if (resolved) 'resolved': true,
      };

  static const Set<String> _fields = {
    'id',
    'created',
    'updated',
    'author',
    'editedBy',
    'blockId',
    'body',
    'replyTo',
    'resolved',
  };

  /// Reads a stored comment, refusing any shape Webwork does not write.
  ///
  /// An `id` that is not a UUID is refused here, on read (D11 §1.2): a
  /// comment's id is its durable identity across hosts and backends, and
  /// minting never produces anything else, so a non-UUID came from a writer
  /// that does not share the contract. The id is lower-cased, as a section id
  /// is (format spec §2.3), so case is never an identity difference.
  static WebworkComment fromMap(Map<dynamic, dynamic> map) {
    for (final key in map.keys) {
      if (!_fields.contains(key)) {
        throw FormatException('Unknown comment field "$key"');
      }
    }
    final id = map['id'];
    final author = map['author'];
    final body = map['body'];
    if (id is! String || author is! String || body is! String) {
      throw FormatException(
          'Comment needs string "id", "author" and "body": $map');
    }
    if (!webworkIsUuid(id)) {
      throw FormatException('Comment id "$id" is not a UUID (D11 §1.2)');
    }
    final editedBy = map['editedBy'];
    if (editedBy != null && editedBy is! String) {
      throw FormatException('Comment "$id" has a non-string "editedBy"');
    }
    final created = map['created'];
    if (created == null) {
      throw FormatException('Comment "$id" has no "created"');
    }
    final updated = map['updated'];
    final resolved = map['resolved'];
    if (resolved != null && resolved is! bool) {
      throw FormatException('Comment "$id" has a non-boolean "resolved"');
    }
    return WebworkComment(
      id: id.toLowerCase(),
      created: webworkDecodeAnnotationTime(created, 'created'),
      updated: updated == null ? null : webworkDecodeAnnotationTime(updated, 'updated'),
      author: author,
      editedBy: editedBy as String?,
      blockId: map['blockId'] as String?,
      body: body,
      replyTo: map['replyTo'] as String?,
      resolved: resolved as bool? ?? false,
    );
  }

  /// D11 §1.5 order within a bucket: `(created, id)` — a comment list *is* a
  /// thread and reads chronologically.
  static List<WebworkComment> sorted(Iterable<WebworkComment> comments) {
    final list = List.of(comments);
    list.sort((a, b) {
      final byTime = a.created.compareTo(b.created);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
    return list;
  }

  @override
  bool operator ==(Object other) =>
      other is WebworkComment &&
      other.id == id &&
      other.created == created &&
      other.updated == updated &&
      other.author == author &&
      other.editedBy == editedBy &&
      other.blockId == blockId &&
      other.body == body &&
      other.replyTo == replyTo &&
      other.resolved == resolved;

  @override
  int get hashCode => Object.hash(
      id, created, updated, author, editedBy, blockId, body, replyTo, resolved);

  @override
  String toString() => 'WebworkComment($id by $author)';
}
