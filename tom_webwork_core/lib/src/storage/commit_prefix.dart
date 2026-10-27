/// How the commits Webwork makes in a repository say where they came from:
/// the message prefix every remote tier writes, and who a git commit is by.
library;

import 'package:tom_core_storage/settings.dart';

/// What Webwork puts before the commit messages a storage backend writes for
/// it (`webwork: save notes.webwork`), so a repository's history says which
/// application made a commit. Every composition root that builds a GitHub or
/// git backend passes it, which is why it is one constant.
const webworkCommitMessagePrefix = 'webwork: ';

/// Who a commit Webwork makes in a git repository is by (D3 §2.5): the D3
/// §1.2 identity's display name, else its author id, else "Webwork" before
/// an identity exists.
///
/// The email is left empty: Webwork knows none, and an address made up from
/// a name would attribute the commit to whoever owns that address. A GitHub
/// tier commit needs no such rule — GitHub records the token's account.
({String name, String email}) webworkGitCommitter(TomIdentity? identity) {
  final name = switch (identity) {
    TomIdentity(:final displayName) when displayName.trim().isNotEmpty =>
      displayName.trim(),
    TomIdentity(:final authorId) when authorId != TomIdentity.unknownAuthorId =>
      authorId,
    _ => 'Webwork',
  };
  return (name: name, email: '');
}
