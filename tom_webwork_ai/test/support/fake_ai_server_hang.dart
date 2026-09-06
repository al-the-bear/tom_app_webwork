/// A spawned fixture that accepts a query and then says nothing — the standalone
/// counterpart to driving [FakeAiServerBehaviour.hang] over a hosted socket.
///
/// **Why a second script rather than an argument.** The standalone transport
/// spawns `[serverScript]` and nothing else, deliberately: the credential rule
/// (§4) is that nothing configurable reaches the child's `argv`, and adding a
/// `serverArgs` field to production code so that a test could pass one would be
/// production surface bought entirely by a test. A second entry point costs
/// nothing and keeps the spawn line exactly as it ships.
///
/// **Why it exists at all.** `stallTimeout` is threaded through *both*
/// transports, but the shared `error mapping` group only drives the hosted one.
/// A `_buildChannel` that dropped `stallTimeout:` would leave the standalone
/// path silently on the 60-second default — and the standalone path is the one
/// where the Agent SDK's indefinite stall was actually measured, so it is the
/// last place that regression should be invisible.
library;

import 'dart:convert';
import 'dart:io';

import 'fake_ai_server.dart';

Future<void> main(List<String> args) async {
  final server = await FakeAiServer.start(
    behaviour: FakeAiServerBehaviour.hang,
  );
  stdout.writeln('$readyPrefix${jsonEncode({'port': server.port})}');
  // The same liveness contract as the real server: stdin closes, we exit.
  await stdin.drain<void>();
  await server.stop();
  exit(0);
}
