/// The D3 §1.2 `tokens` group as the shell reaches it.
///
/// Where a token is kept is the composition root's decision: the desktop root
/// writes it into the settings container and holds it for the session either
/// way, the browser root holds it for the session only. Two surfaces use it —
/// the token prompt a storage command raises (`withWebworkTokenFlow`) and the
/// Settings area's Tokens section (D4 §5) — so it is one port with three
/// operations rather than a store callback plus a second way in.
///
/// **No operation returns a secret.** The section lists hosts and accounts and
/// replaces a token without showing the one it replaces; the type of
/// [listTokens] cannot carry one.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

abstract interface class WebworkTokenKeeper {
  /// Whether a token kept here outlives the session. False on a build with no
  /// settings container — the Tokens section then says so.
  bool get keepsBeyondSession;

  /// The credentials held, by host and account.
  Future<List<WebworkTokenListing>> listTokens();

  /// Keeps [token], replacing any held for its host, and answers whether it
  /// was recorded beyond this session. Usable at once either way.
  Future<bool> storeToken(WebworkToken token);

  /// Forgets the credential for [host] — in the session and wherever it was
  /// recorded — and answers whether the removal was recorded.
  Future<bool> revokeToken(String host);
}

/// A keeper that holds tokens for the session only — the browser root's, where
/// there is no settings container to record one in (D3 §5).
///
/// Every write answers false, because nothing was recorded beyond the
/// session; the token is usable at once all the same.
class WebworkSessionTokenKeeper implements WebworkTokenKeeper {
  final WebworkInMemoryTokenSource source;

  const WebworkSessionTokenKeeper(this.source);

  @override
  bool get keepsBeyondSession => false;

  @override
  Future<List<WebworkTokenListing>> listTokens() async =>
      source.listings..sort((a, b) => a.host.compareTo(b.host));

  @override
  Future<bool> storeToken(WebworkToken token) async {
    source.put(token);
    return false;
  }

  @override
  Future<bool> revokeToken(String host) async {
    source.remove(host);
    return false;
  }
}
