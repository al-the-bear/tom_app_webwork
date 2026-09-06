/// The **hosted** transport: the CLI server that a running VS Code already
/// operates (spec_ai_integration §2.3, "Hosted").
///
/// Three questions define this path.
///
/// **Discovery.** The CLI server binds the first free port in 19900–19909, so
/// there is no fixed address to connect to. The scan-and-identify procedure
/// that resolves it already exists in `tom_vscode_scripting_api`
/// (`scanBridgePorts` / `findBridgePortForWorkspace`) and is used verbatim; a
/// second copy here would drift the moment the port range moved. When
/// [workspaceName] is given the scan matches that workspace, which is what a
/// user with several VS Code windows open needs. When it is null, the
/// lowest-numbered responding server wins — the right default for a
/// single-window machine and an honest one for a multi-window machine, because
/// every such server reaches the same Anthropic account.
///
/// The name a window answers with is the basename of its open `.code-workspace`
/// file with the extension removed, falling back to the workspace's reported
/// name and then to the root folder's basename. It is therefore frequently
/// *not* the folder name a user would guess, and two windows on the same
/// workspace answer identically — a pin distinguishes windows by what they have
/// open, not by which window they are.
///
/// **Lifecycle.** This transport **never starts anything**. If VS Code is not
/// running there is no server, [probe] answers false, and the provider is
/// unavailable — which is the correct outcome, not a failure to paper over.
/// Launching an editor to answer a completion would be a startling side effect
/// of pressing a button in a document editor. The no-VS-Code case is the
/// standalone transport's job, and that division is exactly why there are two.
///
/// **Security.** The socket is loopback-only on both ends: the CLI server binds
/// `InternetAddress.loopbackIPv4`, and this client connects to `127.0.0.1`.
/// That is the entire boundary, and it is worth stating plainly rather than
/// implying more: any local process running as this user can reach the server.
/// The posture Webwork adds is **what it does not send** — the API credential
/// stays with the transport (Webwork never reads or copies it, and never
/// writes it to the settings KDBX), and no password material can reach the
/// wire because a [WebworkAiCompletionRequest] carries text, not sections.
/// [host] is settable only so a test can point at a loopback fixture; it is
/// validated to stay on loopback, so a misconfiguration cannot silently turn a
/// local socket into a network one.
library;

import 'package:tom_vscode_scripting_api/tom_vscode_scripting_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'ai_transport.dart';
import 'cli_server_channel.dart';

/// Loopback addresses this transport is permitted to connect to.
const _loopbackHosts = {'127.0.0.1', '::1', 'localhost'};

/// Reaches Anthropic through the CLI server of a running VS Code.
class HostedCliServerAiTransport implements WebworkAiTransport {
  /// The loopback host the CLI server is expected on.
  final String host;

  /// The workspace whose VS Code window to use, or null to take the
  /// lowest-numbered responding server.
  final String? workspaceName;

  /// The inclusive port range the CLI server binds within.
  final int minPort;
  final int maxPort;

  /// The silence a completion may contain before it is abandoned — see
  /// [CliServerAiChannel.stallTimeout].
  final Duration stallTimeout;

  /// Builds the channel for a resolved port. Injected so a test can drive the
  /// discovery-and-connect logic against a fixture server; null means the
  /// ordinary channel, which is built at the use site so it can carry
  /// [stallTimeout] (an initializer list cannot reach `this`).
  final CliServerAiChannel Function(String host, int port)? _channelFactory;

  /// Resolves a port, or null when no server matches. Injected for the same
  /// reason as [_channelFactory].
  final Future<int?> Function(String host, int minPort, int maxPort,
      String? workspaceName) _resolvePort;

  CliServerAiChannel? _channel;
  String? _unavailableReason;

  HostedCliServerAiTransport({
    this.host = '127.0.0.1',
    this.workspaceName,
    this.minPort = defaultVSCodeBridgePort,
    this.maxPort = maxVSCodeBridgePort,
    this.stallTimeout = defaultAiStallTimeout,
    CliServerAiChannel Function(String host, int port)? channelFactory,
    Future<int?> Function(
      String host,
      int minPort,
      int maxPort,
      String? workspaceName,
    )? resolvePort,
  })  : _channelFactory = channelFactory,
        _resolvePort = resolvePort ?? _defaultResolvePort {
    if (!_loopbackHosts.contains(host)) {
      throw ArgumentError.value(
        host,
        'host',
        'The hosted AI transport only connects to loopback: the CLI server '
            'binds loopback and a non-loopback host would mean a different '
            'server entirely.',
      );
    }
  }

  @override
  String get id => 'vscode-cli-server';

  /// Both wave-1 transports reach the same models through the same Agent SDK,
  /// so this is a constant rather than a handshake (see [WebworkAiTransport]).
  ///
  /// `canEmbed` is false and stays false: Anthropic exposes no embeddings API,
  /// so §6 semantic search degrades to lexical for the whole of wave 1.
  /// `canUseTools` is false because this transport disables tools outright —
  /// it is the completion path; D35's tool surface is a separate one.
  @override
  WebworkAiCapabilities get capabilities => const WebworkAiCapabilities(
        canComplete: true,
        canEmbed: false,
        canUseTools: false,
        maxContextTokens: 180000,
      );

  @override
  bool get isConnected => _channel?.isConnected ?? false;

  /// Why the last [probe] answered false — the same remedy text [connect]
  /// raises, so a user sees it in the ordinary "the server is off" case and
  /// not only in the race where it disappears between the scan and the
  /// handshake.
  @override
  String? get unavailableReason => _unavailableReason;

  @override
  Future<bool> probe() async {
    try {
      final reachable =
          await _resolvePort(host, minPort, maxPort, workspaceName) != null;
      _unavailableReason = reachable ? null : _noServerMessage;
      return reachable;
    } on Object {
      // A probe answers a question; it does not raise one.
      _unavailableReason = _noServerMessage;
      return false;
    }
  }

  /// The one explanation of "no server answered", shared by [probe] and
  /// [connect] so the two can never drift into telling the user different
  /// things about the same situation.
  String get _noServerMessage => workspaceName == null
      ? 'No VS Code CLI server is listening on $host:$minPort–$maxPort. '
          'The server does not start with the editor: run the Tom '
          'extension\'s "Start CLI Server" command in the window you '
          'want to use.'
      : 'No VS Code CLI server on $host:$minPort–$maxPort reports the '
          'workspace "$workspaceName". A window reports the name of its '
          '.code-workspace file without the extension, which is often '
          'not the name of its folder.';

  @override
  Future<void> connect() async {
    if (isConnected) return;
    final port = await _resolvePort(host, minPort, maxPort, workspaceName);
    if (port == null) {
      throw WebworkAiTransportException(
        WebworkAiTransportErrorKind.unreachable,
        _noServerMessage,
        transportId: id,
      );
    }
    final channel = _channelFactory?.call(host, port) ?? _buildChannel(port);
    await channel.connect();
    _channel = channel;
  }

  /// Returns the channel's stream **directly**, rather than re-yielding it from
  /// a generator: a wrapping `async*` would swallow cancellation exactly when
  /// the completion is still in flight, which is the only time cancelling is
  /// worth anything.
  @override
  Stream<String> complete(WebworkAiCompletionRequest request) {
    final channel = _channel;
    if (channel == null) {
      return Stream.error(WebworkAiTransportException(
        WebworkAiTransportErrorKind.unreachable,
        'The hosted AI transport is not connected.',
        transportId: id,
      ));
    }
    return channel.complete(request);
  }

  @override
  Future<void> close() async {
    await _channel?.close();
    _channel = null;
  }

  CliServerAiChannel _buildChannel(int port) => CliServerAiChannel(
        transportId: id,
        client: VSCodeBridgeClient(host: host, port: port),
        stallTimeout: stallTimeout,
      );

  /// The default resolver: the upstream discovery scan, reduced to "a port or
  /// nothing" so the seam does not leak `BridgeWorkspaceNotFoundException`.
  static Future<int?> _defaultResolvePort(
    String host,
    int minPort,
    int maxPort,
    String? workspaceName,
  ) async {
    if (workspaceName != null) {
      try {
        return await findBridgePortForWorkspace(
          workspaceName,
          host: host,
          minPort: minPort,
          maxPort: maxPort,
        );
      } on BridgeWorkspaceNotFoundException {
        return null;
      }
    }
    final ports = await scanBridgePorts(
      host: host,
      minPort: minPort,
      maxPort: maxPort,
    );
    if (ports.isEmpty) return null;
    return (ports.keys.toList()..sort()).first;
  }
}
