/// A fixture that speaks the CLI-server wire, used two ways.
///
/// **In-process** it backs the hosted-transport tests: it binds a loopback
/// port, answers `workspace.getInfoVce` so the real discovery scan can identify
/// it, and answers `agentSdk.queryVce` with scripted chunks.
///
/// **Spawned** (`dart test/support/fake_ai_server.dart`) it backs the
/// standalone-transport tests, standing in for `webwork_ai_server.js` — it
/// prints the same `WEBWORK_AI_SERVER_READY` line and exits when stdin closes,
/// so the Dart side's process lifecycle is exercised for real without needing
/// Node or a credential.
///
/// It records **every raw byte it receives**. That is what makes the privacy
/// conformance test evidence rather than assertion: the test does not inspect
/// what the provider intended to send, it inspects what actually crossed the
/// socket.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The ready line the standalone transport waits for.
const readyPrefix = 'WEBWORK_AI_SERVER_READY ';

/// How a scripted server should answer a query.
enum FakeAiServerBehaviour {
  /// Stream [FakeAiServer.replies] as assistant text blocks, then `done`.
  succeed,

  /// Answer with the prompt that was received, as one assistant text block.
  ///
  /// Lets a *spawned* fixture report what crossed the socket, which is the
  /// only way the standalone path's privacy test can inspect the wire: the
  /// child's own buffers are in another process.
  echoPrompt,

  /// Send a terminal `error` chunk.
  failWithError,

  /// Accept the query and never answer, so cancellation can be observed.
  hang,
}

class FakeAiServer {
  final ServerSocket _server;

  /// Text deltas returned for each query.
  final List<String> replies;

  /// How queries are answered.
  final FakeAiServerBehaviour behaviour;

  /// The workspace identity reported to the discovery scan.
  final String workspaceName;

  /// Every byte received, in order.
  final BytesBuilder receivedBytes = BytesBuilder();

  /// Every decoded request, in order.
  final List<Map<String, dynamic>> requests = [];

  /// Stream ids that received an `agentSdk.cancelVce`.
  final List<String> cancelled = [];

  FakeAiServer._(
    this._server, {
    required this.replies,
    required this.behaviour,
    required this.workspaceName,
  });

  int get port => _server.port;

  /// Everything received, decoded as UTF-8 — the surface the privacy test
  /// searches for secrets.
  String get receivedText => utf8.decode(receivedBytes.toBytes(), allowMalformed: true);

  static Future<FakeAiServer> start({
    List<String> replies = const ['Hello from the fixture.'],
    FakeAiServerBehaviour behaviour = FakeAiServerBehaviour.succeed,
    String workspaceName = 'webwork-fixture',
    int port = 0,
  }) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    final server = FakeAiServer._(
      socket,
      replies: replies,
      behaviour: behaviour,
      workspaceName: workspaceName,
    );
    socket.listen(server._handle);
    return server;
  }

  Future<void> stop() => _server.close();

  void _handle(Socket socket) {
    var buffer = <int>[];
    socket.listen((chunk) {
      receivedBytes.add(chunk);
      buffer.addAll(chunk);
      while (buffer.length >= 4) {
        final length = (buffer[0] << 24) |
            (buffer[1] << 16) |
            (buffer[2] << 8) |
            buffer[3];
        if (buffer.length < 4 + length) return;
        final payload = buffer.sublist(4, 4 + length);
        buffer = buffer.sublist(4 + length);
        final message =
            jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
        requests.add(message);
        _dispatch(socket, message);
      }
    }, onError: (_) {}, cancelOnError: false);
  }

  void _dispatch(Socket socket, Map<String, dynamic> message) {
    final id = message['id'];
    final method = message['method'] as String?;
    final params = (message['params'] as Map?)?.cast<String, dynamic>() ?? {};

    switch (method) {
      case 'workspace.getInfoVce':
        _reply(socket, id, {
          'name': workspaceName,
          'rootPath': '/fixture/$workspaceName',
          'folders': <dynamic>[],
        });
      case 'agentSdk.queryVce':
        final streamId = params['streamId'] as String;
        _reply(socket, id, {'success': true, 'streamId': streamId});
        switch (behaviour) {
          case FakeAiServerBehaviour.succeed:
            for (final reply in replies) {
              _notify(socket, {
                'streamId': streamId,
                'message': {
                  'type': 'assistant',
                  'message': {
                    'content': [
                      {'type': 'text', 'text': reply},
                    ],
                  },
                },
              });
            }
            _notify(socket, {'streamId': streamId, 'done': true});
          case FakeAiServerBehaviour.echoPrompt:
            _notify(socket, {
              'streamId': streamId,
              'message': {
                'type': 'assistant',
                'message': {
                  'content': [
                    {'type': 'text', 'text': params['prompt']},
                  ],
                },
              },
            });
            _notify(socket, {'streamId': streamId, 'done': true});
          case FakeAiServerBehaviour.failWithError:
            _notify(socket, {
              'streamId': streamId,
              'error': 'the fixture was told to fail',
            });
          case FakeAiServerBehaviour.hang:
            break;
        }
      case 'agentSdk.cancelVce':
        cancelled.add(params['streamId'] as String);
        _reply(socket, id, {'success': true});
      default:
        _replyError(socket, id, 'Method not found: $method');
    }
  }

  void _reply(Socket socket, Object? id, Object? result) =>
      _write(socket, {'jsonrpc': '2.0', 'id': id, 'result': result});

  void _replyError(Socket socket, Object? id, String message) => _write(socket, {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': -32601, 'message': message},
      });

  void _notify(Socket socket, Map<String, Object?> params) => _write(socket, {
        'jsonrpc': '2.0',
        'method': 'agentSdk.chunk',
        'params': params,
      });

  void _write(Socket socket, Map<String, Object?> message) {
    final payload = utf8.encode(jsonEncode(message));
    final header = [
      (payload.length >> 24) & 0xff,
      (payload.length >> 16) & 0xff,
      (payload.length >> 8) & 0xff,
      payload.length & 0xff,
    ];
    socket.add(header);
    socket.add(payload);
  }
}

/// Spawned entry point — the stand-in for `webwork_ai_server.js`.
Future<void> main(List<String> args) async {
  // More than one reply on purpose: the contract test asserts that a
  // completion arrives as a stream of deltas rather than one buffered answer,
  // and a spawned fixture that sent a single block would let that assertion
  // pass vacuously on the standalone path.
  final server = await FakeAiServer.start(
    replies: const ['Hello from the ', 'spawned fixture.'],
  );
  stdout.writeln('$readyPrefix${jsonEncode({'port': server.port})}');
  // The same liveness contract as the real server: stdin closes, we exit.
  await stdin.drain<void>();
  await server.stop();
  exit(0);
}
