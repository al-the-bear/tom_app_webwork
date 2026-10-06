import 'storage.dart';

/// One stored credential for a remote host.
class WebworkToken {
  /// The host the token authenticates against, e.g. `github.com`.
  final String host;

  /// The account the token belongs to, when known. Purely informational —
  /// nothing authenticates on it.
  final String? account;

  final String secret;

  const WebworkToken({
    required this.host,
    required this.secret,
    this.account,
  });

  /// Deliberately does not include [secret]: tokens end up in log lines and
  /// exception messages, and a secret that is never stringified cannot leak
  /// that way.
  @override
  String toString() => 'WebworkToken($host${account == null ? '' : '/$account'})';
}

/// A held credential described without its secret — what a settings surface
/// lists (D4 §5: tokens are shown masked and never displayed).
///
/// A type of its own rather than a [WebworkToken] with the secret left out,
/// so a list of these cannot carry a secret by construction.
class WebworkTokenListing {
  final String host;
  final String? account;

  const WebworkTokenListing({required this.host, this.account});

  @override
  bool operator ==(Object other) =>
      other is WebworkTokenListing &&
      other.host == host &&
      other.account == account;

  @override
  int get hashCode => Object.hash(host, account);

  @override
  String toString() =>
      'WebworkTokenListing($host${account == null ? '' : '/$account'})';
}

/// Where a remote backend's credential comes from (D3 §1.3).
///
/// This is an interface rather than a lookup so the secret store can stay on
/// the far side of it: the real implementation reads the encrypted settings
/// KDBX, and nothing that talks to the network ever knows that. Secrets are
/// **never** in plaintext settings.
abstract class WebworkTokenSource {
  const WebworkTokenSource();

  /// The token for [host], or null when none is configured.
  Future<WebworkToken?> tokenFor(String host);
}

/// A token source holding values supplied directly.
///
/// For tests and for a session in which the user pasted a token without
/// choosing to persist it. It is **not** a settings store: nothing here is
/// written anywhere.
class WebworkInMemoryTokenSource extends WebworkTokenSource {
  final Map<String, WebworkToken> _tokens;

  WebworkInMemoryTokenSource([Iterable<WebworkToken> tokens = const []])
      : _tokens = {for (final token in tokens) token.host: token};

  void put(WebworkToken token) => _tokens[token.host] = token;

  void remove(String host) => _tokens.remove(host);

  /// The credentials held, by host and account; never a secret.
  List<WebworkTokenListing> get listings => [
        for (final token in _tokens.values)
          WebworkTokenListing(host: token.host, account: token.account),
      ];

  @override
  Future<WebworkToken?> tokenFor(String host) async => _tokens[host];
}

/// The environment variable a desktop root reads a **session** GitHub token
/// from (woneqrb8). The token is held in memory for the process and never
/// written to the settings container — the same terms as the Anthropic key the
/// standalone AI transport inherits — and the transport scrubs it from the AI
/// server child's environment. One name here, in the default entry point, so
/// the root that reads it and the transport that scrubs it agree without
/// either naming the GitHub tier.
const webworkGitHubSessionTokenEnvVar = 'WEBWORK_GITHUB_TOKEN';

/// No credential is configured for [host].
class WebworkTokenRequiredException implements Exception {
  final String host;

  const WebworkTokenRequiredException(this.host);

  @override
  String toString() =>
      'WebworkTokenRequiredException($host): no token is configured — the '
      'shell asks for one when a command needs it.';
}

/// The credential configured for [host] was refused by the service.
///
/// Its own type, beside [WebworkTokenRequiredException], because the answer is
/// the same — ask for a token — and a plain storage failure would only be
/// reported, leaving the user no way to replace a token that has expired or
/// been revoked. A storage exception as well, so a caller that does not know
/// about tokens still reports it as a refusal with the locator it was about.
class WebworkTokenRejectedException extends WebworkStorageException {
  final String host;

  const WebworkTokenRejectedException(
    super.locator,
    this.host,
    super.message, {
    super.cause,
  });
}
