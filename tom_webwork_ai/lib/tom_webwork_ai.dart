/// Webwork's AI adapter: **one** D13 provider over **one** transport seam with
/// **two** implementations (spec_ai_integration §2.3).
///
/// ```dart
/// final selector = WebworkAiTransportSelector([
///   HostedCliServerAiTransport(),                 // a running VS Code
///   StandaloneNodeAiTransport(                    // our own Node process,
///     node: webworkNodeResolverFor(),             // on a Node the app found
///     apiKey: token,
///   ),
/// ]);
/// await selector.initialize();                    // never throws
/// final sessions = WebworkAiSessionManager(); // one isolate per session
/// final provider =
///     AnthropicWebworkAiProvider(selector: selector, sessions: sessions);
///
/// if (provider.isAvailable) {
///   final context = WebworkAiContextAssembler().assemble(document, sectionId);
///   await for (final delta in llmAnswerText(provider.run(webworkAiRequest(
///     task: WebworkAiTask.summarize,
///     instruction: 'Summarize this section.',
///     context: context.text,
///   )))) {
///     ...
///   }
/// }
/// ```
///
/// The package deliberately holds no HTTP client and no credential store. The
/// far end owns the Anthropic key in both paths; Webwork either never sees it
/// (hosted) or hands it straight to a child process's environment and forgets
/// it (standalone).
library;

export 'src/anthropic_provider.dart';
export 'src/server_payload.dart';
export 'src/sessions/session_manager.dart';
export 'src/stall_bound.dart';
export 'src/transport/ai_transport.dart';
export 'src/transport/cli_server_channel.dart';
export 'src/transport/hosted_transport.dart';
export 'src/transport/standalone_transport.dart';
export 'src/transport_selector.dart';
