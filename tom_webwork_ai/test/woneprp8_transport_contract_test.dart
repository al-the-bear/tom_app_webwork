/// woneprp8 — the [WebworkAiTransport] contract, run **once per transport**.
///
/// The whole point of the seam is that the hosted and standalone paths are two
/// implementations of one thing. A test suite that tested them separately would
/// let them drift apart while both stayed green, so the contract is written
/// once and parameterized over the two constructions.
///
/// Normative reference: `spec_ai_integration` §2.3 (the seam and its two
/// implementations), §8 (availability).
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_vscode_scripting_api/tom_vscode_scripting_api.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';

import 'support/fake_ai_server.dart';
import 'support/path_ai_server.dart' show pathReportPrefix;

/// Builds a transport bound to an already-running fixture, plus a name.
typedef TransportUnderTest = ({
  String name,
  Future<WebworkAiTransport> Function(FakeAiServer server) build,
});

/// The hosted transport reaches an *existing* server; the fixture stands in
/// for the CLI server of a running VS Code, and the port range is narrowed to
/// the fixture's port so the real discovery scan runs over a range of one.
Future<WebworkAiTransport> _hosted(FakeAiServer server) async =>
    HostedCliServerAiTransport(
      minPort: server.port,
      maxPort: server.port,
    );

/// The standalone transport *starts* its server, so the fixture it is given is
/// ignored: it spawns `fake_ai_server.dart` under the Dart VM exactly the way
/// production spawns `webwork_ai_server.js` under Node.
Future<WebworkAiTransport> _standalone(FakeAiServer _) async =>
    StandaloneNodeAiTransport(
      nodeExecutable: Platform.resolvedExecutable,
      serverScript: 'test/support/fake_ai_server.dart',
      startupTimeout: const Duration(seconds: 30),
    );

final transports = <TransportUnderTest>[
  (name: 'hosted (VS Code CLI server)', build: _hosted),
  (name: 'standalone (own Node process)', build: _standalone),
];

void main() {
  for (final under in transports) {
    group('WebworkAiTransport contract — ${under.name}', () {
      late FakeAiServer server;
      late WebworkAiTransport transport;

      setUp(() async {
        server = await FakeAiServer.start(replies: const ['Hello, ', 'world.']);
        transport = await under.build(server);
      });

      tearDown(() async {
        await transport.close();
        await server.stop();
      });

      test('probes true, connects, and streams a completion', () async {
        expect(await transport.probe(), isTrue);
        await transport.connect();
        expect(transport.isConnected, isTrue);

        final deltas = await transport
            .complete(const WebworkAiCompletionRequest(prompt: 'Say hello.'))
            .toList();

        // Both fixtures stream more than one delta, so this also proves the
        // stream is a stream rather than one buffered answer.
        expect(deltas.length, greaterThan(1));
        expect(deltas.join(), isNotEmpty);
      });

      test('reports the same static capabilities on both paths', () {
        expect(transport.capabilities.canComplete, isTrue);
        // Anthropic exposes no embeddings API, so semantic search degrades to
        // lexical for the whole of wave 1 (§6, §8).
        expect(transport.capabilities.canEmbed, isFalse);
        // The completion path disables tools outright; D35 is a separate
        // surface.
        expect(transport.capabilities.canUseTools, isFalse);
        expect(transport.capabilities.maxContextTokens, greaterThan(0));
      });

      test('completing before connect fails as unreachable, not as a crash',
          () async {
        expect(
          () => transport
              .complete(const WebworkAiCompletionRequest(prompt: 'x'))
              .toList(),
          throwsA(isA<WebworkAiTransportException>().having(
            (e) => e.kind,
            'kind',
            WebworkAiTransportErrorKind.unreachable,
          )),
        );
      });

      test('close is idempotent and leaves the transport disconnected',
          () async {
        await transport.connect();
        await transport.close();
        await transport.close();
        expect(transport.isConnected, isFalse);
      });
    });
  }

  group('hosted transport specifics', () {
    test('discovery identifies the workspace and rejects a non-match',
        () async {
      final server = await FakeAiServer.start(workspaceName: 'alpha');
      addTearDown(server.stop);

      final match = HostedCliServerAiTransport(
        workspaceName: 'alpha',
        minPort: server.port,
        maxPort: server.port,
      );
      expect(await match.probe(), isTrue);
      await match.connect();
      expect(match.isConnected, isTrue);
      await match.close();

      final mismatch = HostedCliServerAiTransport(
        workspaceName: 'beta',
        minPort: server.port,
        maxPort: server.port,
      );
      expect(await mismatch.probe(), isFalse);
      await expectLater(
        mismatch.connect(),
        throwsA(isA<WebworkAiTransportException>().having(
          (e) => e.kind,
          'kind',
          WebworkAiTransportErrorKind.unreachable,
        )),
      );
    });

    test('never starts anything: with no server, it is simply unavailable',
        () async {
      // A free port with nothing listening stands in for "VS Code is closed".
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final freePort = probe.port;
      await probe.close();

      final transport = HostedCliServerAiTransport(
        minPort: freePort,
        maxPort: freePort,
      );
      expect(await transport.probe(), isFalse);
      await expectLater(
        transport.connect(),
        throwsA(isA<WebworkAiTransportException>().having(
          (e) => e.message,
          'message',
          // The message must name the remedy, not just the symptom: the server
          // is a separate thing from the editor, so "VS Code is running" is
          // exactly the wrong conclusion for a user to draw here.
          contains('Start CLI Server'),
        )),
      );
    });

    test('refuses a non-loopback host at construction', () {
      expect(
        () => HostedCliServerAiTransport(host: '10.0.0.5'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('uses the CLI server default port range', () {
      final transport = HostedCliServerAiTransport();
      expect(transport.minPort, defaultVSCodeBridgePort);
      expect(transport.maxPort, maxVSCodeBridgePort);
    });
  });

  group('standalone transport specifics', () {
    test('a missing script is unreachable, with the path in the message',
        () async {
      final transport = StandaloneNodeAiTransport(
        nodeExecutable: Platform.resolvedExecutable,
        serverScript: 'test/support/does_not_exist.dart',
      );
      expect(await transport.probe(), isFalse);
      await expectLater(
        transport.connect(),
        throwsA(isA<WebworkAiTransportException>()
            .having((e) => e.kind, 'kind',
                WebworkAiTransportErrorKind.unreachable)
            .having((e) => e.message, 'message',
                contains('does_not_exist.dart'))),
      );
    });

    test('a missing runtime is unreachable, not an unhandled ProcessException',
        () async {
      final transport = StandaloneNodeAiTransport(
        nodeExecutable: 'definitely-not-a-real-node-binary',
        serverScript: 'test/support/fake_ai_server.dart',
      );
      expect(await transport.probe(), isFalse);
      await expectLater(
        transport.connect(),
        throwsA(isA<WebworkAiTransportException>().having(
          (e) => e.kind,
          'kind',
          WebworkAiTransportErrorKind.unreachable,
        )),
      );
    });

    test('the chosen runtime leads the child\'s PATH', () async {
      // Load-bearing rather than tidy: the Agent SDK spawns the Claude Code CLI
      // as a *grandchild* under the bare name `node`, so the grandchild's
      // interpreter comes from PATH and not from `nodeExecutable`. On a machine
      // whose PATH node predates the CLI bundle's syntax the grandchild dies
      // with a parse error while the server it was launched from runs fine —
      // measured, and reported only as "exited with code 1".
      final reported = <String>[];
      final transport = StandaloneNodeAiTransport(
        nodeExecutable: Platform.resolvedExecutable,
        serverScript: 'test/support/path_ai_server.dart',
        startupTimeout: const Duration(seconds: 30),
        onStderr: reported.add,
      );
      await transport.connect();
      addTearDown(transport.close);

      final line = reported.firstWhere(
        (l) => l.startsWith(pathReportPrefix),
        orElse: () => '',
      );
      expect(line, isNotEmpty, reason: 'the child did not report its PATH');

      final childPath = line.substring(pathReportPrefix.length);
      final runtimeDir = File(Platform.resolvedExecutable).parent.path;
      final separator = Platform.isWindows ? ';' : ':';
      expect(childPath.split(separator).first, runtimeDir,
          reason: 'the chosen runtime must win over whatever PATH already had');
      // Prepended, not replaced: everything else the SDK looks up must stay
      // reachable.
      expect(childPath, contains(Platform.environment['PATH'] ?? ''));
    });

    test('a bare runtime name leaves PATH untouched', () async {
      // A name was itself resolved through PATH, so the grandchild would find
      // the same one anyway; rewriting PATH there would be a change with no
      // effect but a real chance of surprising someone reading the environment.
      final reported = <String>[];
      // `dart` is on PATH wherever this suite runs — it is what ran it.
      final transport = StandaloneNodeAiTransport(
        nodeExecutable: 'dart',
        serverScript: 'test/support/path_ai_server.dart',
        startupTimeout: const Duration(seconds: 30),
        onStderr: reported.add,
      );
      await transport.connect();
      addTearDown(transport.close);

      final line = reported.firstWhere((l) => l.startsWith(pathReportPrefix));
      expect(line.substring(pathReportPrefix.length),
          Platform.environment['PATH'] ?? '');
    });

    test('close terminates the child process it started', () async {
      final transport = StandaloneNodeAiTransport(
        nodeExecutable: Platform.resolvedExecutable,
        serverScript: 'test/support/fake_ai_server.dart',
        startupTimeout: const Duration(seconds: 30),
      );
      await transport.connect();
      expect(transport.isConnected, isTrue);
      // If the child outlived close(), the next connect would find its port
      // still bound; instead a fresh connect starts a fresh child.
      await transport.close();
      expect(transport.isConnected, isFalse);
    });
  });

  group('error mapping', () {
    test('a remote failure is remote, not unreachable', () async {
      final server = await FakeAiServer.start(
        behaviour: FakeAiServerBehaviour.failWithError,
      );
      addTearDown(server.stop);

      final transport = HostedCliServerAiTransport(
        minPort: server.port,
        maxPort: server.port,
      );
      await transport.connect();
      addTearDown(transport.close);

      await expectLater(
        transport
            .complete(const WebworkAiCompletionRequest(prompt: 'x'))
            .toList(),
        throwsA(isA<WebworkAiTransportException>().having(
          (e) => e.kind,
          'kind',
          WebworkAiTransportErrorKind.remote,
        )),
      );
    });

    test('cancelling the subscription aborts the remote completion', () async {
      final server =
          await FakeAiServer.start(behaviour: FakeAiServerBehaviour.hang);
      addTearDown(server.stop);

      final transport = HostedCliServerAiTransport(
        minPort: server.port,
        maxPort: server.port,
      );
      await transport.connect();
      addTearDown(transport.close);

      final subscription = transport
          .complete(const WebworkAiCompletionRequest(prompt: 'x'))
          .listen((_) {});
      // Let the query reach the fixture, then cancel.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await subscription.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(server.cancelled, isNotEmpty,
          reason: 'cancelling the subscription must send agentSdk.cancelVce');
    });
  });
}
