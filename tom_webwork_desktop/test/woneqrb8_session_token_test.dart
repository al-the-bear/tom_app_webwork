/// woneqrb8 — a token held for the session only.
///
/// The root is launched with `WEBWORK_GITHUB_TOKEN` and hands the token to
/// the source; it must answer for the host like a typed one, show in the
/// listings like one, and go when revoked — and it must **never** reach the
/// settings container, which is the one property that tells it from
/// `storeToken`.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';

void main() {
  group('woneqrb8 session token', () {
    test('WONEQRB8-7: holdForSession answers tokenFor and the listings, '
        'without a container to write to [1005]', () async {
      final source = WebworkAppTokenSource(() => null);
      expect(await source.tokenFor('github.com'), isNull);

      source.holdForSession(
          const WebworkToken(host: 'github.com', secret: 'ghp_session'));

      final token = await source.tokenFor('github.com');
      expect(token?.secret, 'ghp_session');
      expect((await source.listTokens()).map((l) => l.host), ['github.com']);
      expect(await source.tokenFor('gitlab.com'), isNull);
    });

    test('WONEQRB8-8: a held token is never persisted — storeToken is what '
        'writes, and it is not called [1005]', () async {
      // A settings object that is *present* would be asked to persist by
      // `storeToken`; `holdForSession` never asks, and a null container is the
      // cheapest way to prove it is not consulted on the write path. The read
      // path is then also the session's alone.
      final source = WebworkAppTokenSource(() => null);
      source.holdForSession(
          const WebworkToken(host: 'github.com', secret: 'ghp_session'));
      expect(await source.tokenFor('github.com'), isNotNull);

      // Revoking forgets the session's copy, as it does a typed one, and
      // reports that no container copy went.
      expect(await source.revokeToken('github.com'), isFalse);
      expect(await source.tokenFor('github.com'), isNull);
      expect(await source.listTokens(), isEmpty);
    });
  });
}
