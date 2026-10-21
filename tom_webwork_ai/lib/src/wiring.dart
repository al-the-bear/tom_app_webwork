/// The Agent SDK provider and the standalone transport, configured for
/// Webwork.
library;

import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';
import 'package:tom_core_llm/tom_core_llm.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The in-process MCP server Webwork's agent tools are declared on; the model
/// sees each as `mcp__webwork__<tool>`.
const webworkAiToolServerName = webworkAgentServerName;

/// The app's own environment variables the standalone server child must not
/// inherit: the GitHub session token a desktop root may have been launched
/// with.
const webworkAiScrubbedVariables = {webworkGitHubSessionTokenEnvVar};

/// The provider every Webwork request goes through: runs served from
/// [sessions] over the transport [selector] chose, Webwork's agent tools
/// declared on [webworkAiToolServerName], and tool use reported only while
/// [agentToolsEnabled] (the D35 §10 switch, read live) says so.
AgentSdkSessionProvider webworkAiProvider({
  required AgentSdkTransportSelector selector,
  required AgentSdkSessionManager sessions,
  String? systemPrompt,
  String? model,
  bool Function()? agentToolsEnabled,
  Duration stallGap = defaultAiStallTimeout,
}) => AgentSdkSessionProvider(
  selector: selector,
  sessions: sessions,
  systemPrompt: systemPrompt,
  model: model,
  agentToolsEnabled: agentToolsEnabled,
  stallGap: stallGap,
  toolServerName: webworkAiToolServerName,
);

/// The standalone transport a Webwork desktop root uses: the server installed
/// under [appDataDirectory], on the Node [node] resolves, with
/// [webworkAiScrubbedVariables] kept out of the child's environment.
StandaloneNodeAiTransport webworkStandaloneAiTransport({
  required String appDataDirectory,
  required LlmNodeResolver node,
  String? apiKey,
  void Function(String line)? onStderr,
}) => StandaloneNodeAiTransport.forApp(
  appDataDirectory: appDataDirectory,
  node: node,
  apiKey: apiKey,
  scrubbedVariables: webworkAiScrubbedVariables,
  onStderr: onStderr,
);

/// The VS Code windows whose CLI server answers right now, as the settings
/// panel's workspace-pin picker offers them.
Future<List<WebworkAiWorkspaceCandidate>>
webworkDiscoverHostedAiWorkspaces() async => [
  for (final found in await discoverHostedAiWorkspaces())
    WebworkAiWorkspaceCandidate(identity: found.identity, port: found.port),
];
