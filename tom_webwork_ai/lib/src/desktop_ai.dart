/// D13 on a desktop host: the transports, their selector, the session
/// isolates and the re-pinning a settings change asks for — one object both
/// desktop composition roots hold (the standalone app and the Forge module),
/// so the two cannot drift into two AI wirings.
library;

import 'dart:async';

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_llm/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'wiring.dart';

/// The transports a desktop root runs for the D13 §9 `ai` settings.
///
/// A function of the settings rather than a list, because two of its inputs
/// are settings: the hosted transport is pinned to the workspace
/// `ai.hostedWorkspace` names (§9), the standalone one runs on the Node
/// `ai.nodePath` names or the search finds, and a list built before the
/// settings container is read could only ever be unpinned and undirected.
typedef WebworkAiTransportsFor =
    List<AgentSdkServerTransport> Function(WebworkAiSettings settings);

/// The Node search a desktop root hands its standalone transport and its
/// settings section (D13 §2.3, §9): the machine as this process sees it,
/// honouring `ai.nodePath`, with what it found written to the D3 §7 log —
/// the one place a Finder-launched app can be asked what `PATH` it got and
/// which Node it chose.
LlmNodeResolver webworkDesktopNodeResolver(
  WebworkAiSettings settings, {
  required TomDiagnostics diagnostics,
}) {
  final search = llmNodeResolverFor(nodePath: settings.nodePath);
  return () async {
    final resolution = await search();
    diagnostics.log(
      TomDiagnosticEvent(
        operation: 'ai.node.resolved',
        level: resolution.found
            ? TomDiagnosticLevel.info
            : TomDiagnosticLevel.warn,
        fields: {
          'executable': resolution.executable,
          'version': resolution.version,
          'setting': resolution.setting,
          'path': resolution.pathEntries,
          'looked': [
            for (final c in resolution.looked)
              '${c.source.name}: ${c.path} → ${c.outcome.name}'
                  '${c.version == null ? '' : ' ${c.version}'}',
          ],
          'report': resolution.report,
        },
      ),
    );
    return resolution;
  };
}

/// The production pair a desktop root runs: the hosted VS Code CLI server
/// first (it costs nothing and holds the credential itself), the standalone
/// Node child second, run from `<dataDirectory>/ai` where the user's Install
/// put the server, on the Node [webworkDesktopNodeResolver] finds.
WebworkAiTransportsFor webworkDesktopAiTransports({
  required String dataDirectory,
  required TomDiagnostics diagnostics,
}) => (settings) => [
  HostedCliServerAiTransport(workspaceName: settings.hostedWorkspace),
  webworkStandaloneAiTransport(
    appDataDirectory: dataDirectory,
    node: webworkDesktopNodeResolver(settings, diagnostics: diagnostics),
  ),
];

/// A desktop root's D13 wiring: the [selector] over [transportsFor]'s
/// transports, the [sessions] (one isolate per session, §12.4), the notices
/// as plain sentences, and the provider handed to the shell.
///
/// The selector is built unpinned — the pin is a setting, read after the
/// first frame — and [repin] rebuilds it when `ai.hostedWorkspace` or
/// `ai.nodePath` changes. Every selector step runs after the ones already
/// asked for, then calls [onChanged], because the §8 gate reads the provider
/// live and the affordances only re-enable when something notifies.
class WebworkDesktopAi {
  WebworkDesktopAi({
    required this.transportsFor,
    required TomDiagnostics diagnostics,
    AgentSdkSessionManager? sessions,
  }) : sessions = sessions ?? AgentSdkSessionManager(diagnostics: diagnostics) {
    _selector = _selectorFor(WebworkAiSettings.defaults);
  }

  /// The transports for a settings value.
  final WebworkAiTransportsFor transportsFor;

  /// The session isolates; a session's isolate is spawned by its first run.
  final AgentSdkSessionManager sessions;

  /// Told after every selector step, so the shell re-reads the gate.
  void Function()? onChanged;

  late AgentSdkTransportSelector _selector;
  (String?, String?)? _pin;
  StreamSubscription<AgentSdkNotice>? _forward;
  final StreamController<String> _notices = StreamController.broadcast();
  Future<void> _queue = Future.value();
  bool _closed = false;

  /// The selector now in use.
  AgentSdkTransportSelector get selector => _selector;

  /// The notices as the sentences the user is shown (D13 §8).
  Stream<String> get notices => _notices.stream;

  /// Whether the build configured any transport; a root without one has no
  /// trail panel (D4 §2.2).
  bool get configured => _selector.candidates.isNotEmpty;

  /// The sessions' trails, or null when no transport is configured.
  LlmTrails? get trails => configured ? sessions.trails : null;

  /// The D13 provider over the current selector, holding the D35 §10
  /// `agentTools` switch, read live.
  AgentSdkSessionProvider provider({
    required bool Function() agentToolsEnabled,
  }) => webworkAiProvider(
    selector: _selector,
    sessions: sessions,
    agentToolsEnabled: agentToolsEnabled,
  );

  /// Probes the transports. Never throws: an unreachable transport is the
  /// ordinary offline case and reports itself through [notices].
  Future<void> initialize() => _enqueue(() => _selector.initialize());

  /// D13 §8's explicit retry; whether a transport now answers.
  Future<bool> retry() => _selector.retry();

  /// Whether the gate is shut because the AI server is not installed.
  bool get needsInstall => _selector.needsInstall;

  /// Installs the server and retries; the failure, or null.
  Future<String?> install({void Function(String line)? onProgress}) async {
    final outcome = await _selector.install(onProgress: onProgress);
    onChanged?.call();
    return outcome.failure;
  }

  /// A changed `ai.hostedWorkspace` pin or `ai.nodePath` rebuilds the
  /// selector over the pinned transport and the newly resolved Node, then
  /// probes it; answers the provider over the new selector, or null when the
  /// pin is unchanged.
  ///
  /// Rebuilt rather than re-pinned: the hosted transport resolves its port
  /// when it connects, and the standalone transport keeps the Node it
  /// resolved for its lifetime, so a new pin is a new transport. The replaced
  /// selector is disposed before the new one probes.
  AgentSdkSessionProvider? repin(
    WebworkAiSettings settings, {
    required bool Function() agentToolsEnabled,
  }) {
    if (_closed) return null;
    if ((settings.hostedWorkspace, settings.nodePath) == _pin) return null;
    final previous = _selector;
    final next = _selectorFor(settings);
    _selector = next;
    unawaited(
      _enqueue(() async {
        await previous.dispose();
        await next.initialize();
      }),
    );
    return provider(agentToolsEnabled: agentToolsEnabled);
  }

  /// Releases the sessions, then the selector, after the work already asked
  /// for. [before] runs first — a trail writer flushing what the runs left.
  Future<void> dispose({Future<void> Function()? before}) {
    _closed = true;
    final forward = _forward;
    if (forward != null) unawaited(forward.cancel());
    return _queue = _queue.then((_) async {
      if (before != null) await before();
      await sessions.dispose();
      await _selector.dispose();
      await _notices.close();
    });
  }

  AgentSdkTransportSelector _selectorFor(WebworkAiSettings settings) {
    final selector = AgentSdkTransportSelector(transportsFor(settings));
    _pin = (settings.hostedWorkspace, settings.nodePath);
    unawaited(_forward?.cancel());
    _forward = selector.notices.listen((notice) {
      if (!_notices.isClosed) _notices.add(notice.message);
    });
    return selector;
  }

  Future<void> _enqueue(Future<void> Function() step) =>
      _queue = _queue.then((_) async {
        if (_closed) return;
        await step();
        if (!_closed) onChanged?.call();
      });
}
