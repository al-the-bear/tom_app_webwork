import 'package:kdbx/kdbx.dart';

import '../storage/token_source.dart';

/// Remote credentials kept in the settings KDBX container (D3 §1.3).
///
/// A token is a secret, so it lives where secrets live: a KDBX entry with the
/// value in the `Password` field, which `package:kdbx` holds as a
/// [ProtectedValue] — encrypted in memory and encrypted at rest. Settings
/// themselves stay plaintext YAML and never learn a token exists.
///
/// One entry per host, `Title` = the host. That is deliberately the same shape
/// a password manager shows, so a user who opens the settings container in
/// TomPass sees their GitHub token as an ordinary entry rather than as opaque
/// custom data.
class WebworkKdbxTokenStore extends WebworkTokenSource {
  /// The group tokens live in, created on first write.
  static const groupName = 'tokens';

  final KdbxFile file;

  WebworkKdbxTokenStore(this.file);

  @override
  Future<WebworkToken?> tokenFor(String host) async {
    final entry = _entryFor(host);
    final secret = entry?.getString(KdbxKeyCommon.PASSWORD)?.getText();
    if (entry == null || secret == null || secret.isEmpty) return null;
    return WebworkToken(
      host: host,
      secret: secret,
      account: entry.getString(KdbxKeyCommon.USER_NAME)?.getText(),
    );
  }

  /// Stores [token], replacing any credential already held for its host.
  ///
  /// The caller still has to save the container — this only mutates the
  /// in-memory file, so a token obtained during a failed sign-in flow can be
  /// discarded by simply not saving.
  void put(WebworkToken token) {
    var entry = _entryFor(token.host);
    if (entry == null) {
      final group = _group();
      entry = KdbxEntry.create(file, group);
      group.addEntry(entry);
    }
    entry.setString(KdbxKeyCommon.TITLE, PlainValue(token.host));
    entry.setString(
      KdbxKeyCommon.USER_NAME,
      token.account == null ? null : PlainValue(token.account!),
    );
    entry.setString(
      KdbxKeyCommon.PASSWORD,
      ProtectedValue.fromString(token.secret),
    );
  }

  /// Forgets the credential for [host], if any. Sign-out.
  void remove(String host) {
    final entry = _entryFor(host);
    if (entry != null) file.deleteEntry(entry);
  }

  /// Hosts a credential is held for. Values are never returned — this is for
  /// a settings screen that lists connected accounts.
  List<String> get hosts => [
        for (final entry in _group().entries)
          entry.getString(KdbxKeyCommon.TITLE)?.getText() ?? '',
      ]..removeWhere((host) => host.isEmpty);

  // ── Internals ───────────────────────────────────────────────────────────

  KdbxEntry? _entryFor(String host) {
    for (final entry in _group().entries) {
      if (entry.getString(KdbxKeyCommon.TITLE)?.getText() == host) return entry;
    }
    return null;
  }

  KdbxGroup _group() {
    final root = file.body.rootGroup;
    for (final group in root.groups) {
      if (group.name.get() == groupName) return group;
    }
    return file.createGroup(parent: root, name: groupName);
  }
}
