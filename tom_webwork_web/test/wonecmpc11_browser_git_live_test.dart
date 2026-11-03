/// wonecmpc11 — the browser root's git tier, live (D3 §2.5, §5).
///
/// A page reaches a git server only when the server answers with CORS
/// headers. Gitea's own `[cors]` setting does not give them on git's
/// smart-HTTP endpoints — it covers `/api` only (measured on 1.22) — so a git
/// server a page can reach is one behind a proxy that adds them, the way a
/// deployment puts nginx in front. This starts a Gitea in Docker and runs
/// `test/browser_live/` on Chrome twice, passing the address and token as
/// `--dart-define`s, since a page cannot start a server: through a CORS proxy
/// (`TomCorsProxy`), where the browser root's git tier creates, opens, saves
/// and syncs a document; and straight at Gitea, where it fails and the
/// sentence a user reads says why.
///
/// Switched on by `TOM_LIVE` (package:tom_test_support's live contract) with
/// Docker and Chrome, so `tool/run_live_tests.dart` in tom_webwork_core runs it.
@Timeout(Duration(minutes: 15))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_test_support/tom_test_support.dart';

void main() {
  final live = Platform.environment['TOM_LIVE'] != null;
  final suite = TomBrowserSuite(directory: 'test/browser_live');
  final skip = !live
      ? 'TOM_LIVE is not set: this suite starts Docker containers and Chrome'
      : suite.skipReason;

  Future<void> runAgainst(
    TomGiteaServer server,
    Uri repository,
    String cors,
  ) async {
    final result = await suite.run(
      defines: {
        'WEBWORK_GITEA_URL': '$repository',
        'WEBWORK_GITEA_USER': server.user,
        'WEBWORK_GITEA_TOKEN': server.token,
        'WEBWORK_GITEA_CORS': cors,
      },
    );
    // The sentence the CORS-off case measured, kept in the live log.
    for (final line in '${result.stdout}'.split('\n')) {
      if (line.contains('wonecmpc11 CORS-off sentence')) stdout.writeln(line);
    }
    final failure = TomBrowserSuite.failureOf(result);
    expect(failure, isNull, reason: failure);
  }

  test(
    'WONECMPC11-W1: through a proxy that allows a page, the browser git tier '
    'works against Gitea',
    () async {
      if (!await TomGiteaServer.available()) {
        markTestSkipped('docker does not answer: the Gitea suite needs it');
        return;
      }
      final server = await TomGiteaServer.start();
      addTearDown(server.stop);
      final proxy = await TomCorsProxy.start(server.repositoryUrl);
      addTearDown(proxy.stop);
      await runAgainst(server, proxy.url, 'on');
    },
    skip: skip,
  );

  test('WONECMPC11-W2: against a Gitea that sends no CORS headers, it fails '
      'saying why', () async {
    if (!await TomGiteaServer.available()) {
      markTestSkipped('docker does not answer: the Gitea suite needs it');
      return;
    }
    final server = await TomGiteaServer.start();
    addTearDown(server.stop);
    await runAgainst(server, server.repositoryUrl, 'off');
  }, skip: skip);
}
