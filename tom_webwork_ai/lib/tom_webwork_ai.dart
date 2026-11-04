/// Webwork's AI, wired: the Agent SDK provider and the standalone transport
/// with what is Webwork's own.
///
/// The provider, the transports, the sessions and the server install are
/// `tom_core_agentic`'s `agent_sdk.dart`. What this package adds is the two things that make
/// them Webwork's (D13 §2.3, D35 §7.3):
///
/// - Webwork's agent tools are declared on the in-process MCP server
///   [webworkAiToolServerName], so the model sees them as
///   `mcp__webwork__<tool>`;
/// - the standalone server child never inherits the GitHub session token a
///   desktop root may have been launched with
///   (`webworkGitHubSessionTokenEnvVar`), because the child runs a
///   tool-running SDK and a credential in its environment is one a tool can
///   read.
///
/// ```dart
/// final selector = AgentSdkTransportSelector([
///   HostedCliServerAiTransport(),
///   webworkStandaloneAiTransport(
///     appDataDirectory: dataDir,
///     node: llmNodeResolverFor(),
///   ),
/// ]);
/// await selector.initialize();
/// final provider =
///     webworkAiProvider(selector: selector, sessions: AgentSdkSessionManager());
/// ```
library;

export 'src/desktop_ai.dart';
export 'src/wiring.dart';
