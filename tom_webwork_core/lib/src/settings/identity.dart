/// The D3 §1.2 `identity` settings group: who this user is when they write
/// something another person will read.
///
/// Plain Dart with no `kdbx` import, like every other group payload: the
/// meaning of `identity` is the same whether it was read from an encrypted
/// settings container or from somewhere a later build invents. Only the binding
/// (`WebworkKdbxIdentityStore`) knows about KDBX entries.
///
/// This is a *settings* identity, not an account: nothing authenticates it and
/// nothing checks it. It exists because D11 annotations carry an author and the
/// alternative to asking is stamping every comment `unknown`.
library;

/// The display name and stable author id used to attribute authored content.
class WebworkIdentity {
  /// The D3 §1.2 group name. Named here rather than in the store, which is the
  /// whole point of the open registry (seam S23).
  static const groupName = 'identity';

  /// The author id used when the group states nothing.
  ///
  /// A sentinel rather than an empty string or a null, because it travels: it
  /// is written into D11 annotations and merged between devices, and a field
  /// that is sometimes absent and sometimes `''` gives two spellings of one
  /// fact for a merge to disagree about.
  static const unknownAuthorId = 'unknown';

  /// What the user is called — shown beside their annotations.
  final String displayName;

  /// The stable key their authored content is attributed to.
  ///
  /// Separate from [displayName] because a rename must not orphan everything
  /// the user has already written.
  final String authorId;

  const WebworkIdentity({
    required this.displayName,
    required this.authorId,
  });

  /// What a workspace with no settings container attributes content to.
  static const unknown = WebworkIdentity(
    displayName: '',
    authorId: unknownAuthorId,
  );

  bool get isUnknown => this == unknown;

  /// The author id to record on content a user makes, or null when [authorId]
  /// is the [unknownAuthorId] sentinel.
  ///
  /// D11 annotations require an author and carry the sentinel; a todo's
  /// `author` and `completed_by` are optional workspace fields (D8 §2.1),
  /// where `unknown` would be a placeholder written into a shared file.
  static String? attributionOf(String authorId) =>
      authorId == unknownAuthorId ? null : authorId;

  WebworkIdentity copyWith({String? displayName, String? authorId}) =>
      WebworkIdentity(
        displayName: displayName ?? this.displayName,
        authorId: authorId ?? this.authorId,
      );

  @override
  bool operator ==(Object other) =>
      other is WebworkIdentity &&
      other.displayName == displayName &&
      other.authorId == authorId;

  @override
  int get hashCode => Object.hash(displayName, authorId);

  @override
  String toString() => 'WebworkIdentity($authorId'
      '${displayName.isEmpty ? '' : ' "$displayName"'})';
}
