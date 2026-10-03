import 'package:kdbx/kdbx.dart';

import '../storage/token_source.dart';
import 'kdbx_settings_store.dart';

/// Remote credentials kept in the settings KDBX container (D3 §1.2, group
/// `tokens`).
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
///
/// Structurally this class is **just a consumer** of
/// [WebworkKdbxSettingsStore]: `tokens` is one row of the §1.2 registry and
/// gets no privileged access to the container.
class WebworkKdbxTokenStore extends WebworkTokenSource {
  /// The group tokens live in, created on first write.
  static const groupName = 'tokens';

  final WebworkKdbxSettingsStore settings;

  WebworkKdbxTokenStore(this.settings);

  /// Convenience for callers that hold a raw [KdbxFile].
  WebworkKdbxTokenStore.forFile(KdbxFile file)
      : settings = WebworkKdbxSettingsStore(file);

  @override
  Future<WebworkToken?> tokenFor(String host) async {
    final entry = settings.entryByTitle(groupName, host);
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
    final entry = settings.requireEntryByTitle(groupName, token.host);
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
  void remove(String host) => settings.removeEntryByTitle(groupName, host);

  /// The credentials held, by host and account. Secrets are never returned —
  /// this is for a settings screen that lists connected accounts.
  List<WebworkTokenListing> get listings => [
        for (final entry in settings.entries(groupName))
          if (entry.getString(KdbxKeyCommon.TITLE)?.getText() case final host?
              when host.isNotEmpty)
            WebworkTokenListing(
              host: host,
              account: entry.getString(KdbxKeyCommon.USER_NAME)?.getText(),
            ),
      ];
}
