/// The status line's sign-in (D4 §2.3, D3 §5): the host a root signs its
/// session into, and whether it is signed in.
///
/// A root that keeps its credential for the session — the browser root, which
/// has no settings container to record one in — needs a way in that is not a
/// storage command: without one the only path to a token is to try to open
/// something and be asked, and the status line has nothing to say about the
/// session until then. This is that capability, bound by the composition root
/// as [WebworkAppState.signIn]. A root that binds none has no sign-in item,
/// which is the desktop roots' case: their tokens live in the settings
/// container and are listed, replaced and revoked in the Settings area's
/// Tokens section, and a storage command still prompts for a missing one.
///
/// It **is** the root's [WebworkTokenKeeper] as well — [WebworkAppState] binds
/// it as `tokens` when the root passes no other — so the token prompt a
/// storage command raises, the Settings area's Tokens section and the status
/// line all keep a token through the same object and the item is never out of
/// step with the credential the backend holds.
///
/// No operation returns a secret: what is signed in is a
/// [WebworkTokenListing], host and account.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'token_keeper.dart';

class WebworkSignIn extends ChangeNotifier implements WebworkTokenKeeper {
  /// The host the item signs into — `github.com` on the browser root.
  final String host;

  /// What the status line says about how long the credential lasts, shown
  /// beside the signed-in host and in the sign-in tooltip — the browser
  /// root's "kept for this tab only; a reload signs you out". Null when there
  /// is nothing to warn about.
  final String? sessionNote;

  final WebworkTokenKeeper _keeper;

  WebworkTokenListing? _signedIn;

  /// Wraps [keeper], the store the root keeps tokens in, and reads from it
  /// whether [host] is signed in already — a root may start with a credential.
  WebworkSignIn({
    required this.host,
    required WebworkTokenKeeper keeper,
    this.sessionNote,
  }) : _keeper = keeper {
    unawaited(_refresh());
  }

  /// The credential held for [host] — host and account, never a secret — or
  /// null while signed out.
  WebworkTokenListing? get signedIn => _signedIn;

  bool get isSignedIn => _signedIn != null;

  @override
  bool get keepsBeyondSession => _keeper.keepsBeyondSession;

  @override
  Future<List<WebworkTokenListing>> listTokens() => _keeper.listTokens();

  /// Keeps [token] through the root's keeper and, when it is for [host],
  /// shows it as signed in.
  @override
  Future<bool> storeToken(WebworkToken token) async {
    final landed = await _keeper.storeToken(token);
    await _refresh();
    return landed;
  }

  /// Forgets the credential for [host] — the item's sign-out — or any other.
  @override
  Future<bool> revokeToken(String host) async {
    final landed = await _keeper.revokeToken(host);
    await _refresh();
    return landed;
  }

  /// Signs out of [host]: the backend's next request asks for a token again.
  Future<void> signOut() => revokeToken(host);

  Future<void> _refresh() async {
    final listings = await _keeper.listTokens();
    final held = [for (final l in listings) if (l.host == host) l].firstOrNull;
    if (held == _signedIn) return;
    _signedIn = held;
    notifyListeners();
  }
}
