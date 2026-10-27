/// The D35 §5.4 residual-risk statement, and the D35 §5.1 invocations Webwork
/// mints.
///
/// The invocation record is `tom_core_agentic`'s `agent_tools.dart` [AgentInvocation]: consent
/// is minted, not configured, and its one origin is `local-agent`. What is
/// Webwork's is the statement a grant is checked against
/// ([webworkAgentExecutionGrant]) and where an invocation's scope and budgets
/// come from — the D35 §10 `agentTools` settings.
library;

import 'package:tom_core_agentic/agent_tools.dart';

import '../settings/agent_tool_settings.dart';
import 'agent_scope.dart';

/// §5.4 — the statement a user MUST be shown where script execution is
/// granted, and that the product documentation carries.
///
/// **The one place it is written.** The grant affordance renders this
/// constant; [webworkAgentInvocationWithScriptExecution] refuses to mint a
/// grant unless handed exactly this text. §5.4 forbids rewording it to imply
/// a guarantee, and the D32 §4.3.2 framing audit, which elsewhere forbids the
/// words it has to use, names this file as the one place those words are the
/// honest ones — and fails if they stop being said.
const String webworkAgentResidualRiskStatement =
    'Residual risk. With script execution enabled for this action, an '
    'agent-authored script is unsandboxed code running with your full '
    'privileges. It can read and write any file your account can, including '
    "this document's container. The exclusion of password sections from the "
    "agent's view is an authorization boundary that is not backed by "
    'containment: it governs what the agent\'s documented tools can reach, and '
    'it is deliberately not a guarantee about what executed code can reach. '
    'Enable this only for scripts you are willing to run yourself, and review '
    'the script before enabling it.';

/// The grant script execution is checked against: [AgentInvocation.withExecution]
/// mints only when handed exactly [webworkAgentResidualRiskStatement].
const webworkAgentExecutionGrant = AgentExecutionGrant(
  webworkAgentResidualRiskStatement,
);

/// An invocation without script execution — the ordinary one.
///
/// [scope], when not stated, is what `agentTools.defaultScope` says
/// (D35 §10): its `allowWrite` and `allowedTypes`, any id. The budgets are the
/// settings' script step and time budgets.
AgentInvocation webworkAgentInvocation({
  WebworkAgentToolSettings settings = WebworkAgentToolSettings.defaults,
  AgentScope? scope,
}) => AgentInvocation.mint(
  scope: scope ?? webworkDefaultScopeOf(settings),
  stepBudget: settings.scriptStepBudget,
  timeBudget: settings.scriptTimeBudget,
);

/// An invocation **with** script execution — the explicit, per-invocation user
/// act of D35 §5.2.
///
/// [residualRiskShown] must be [webworkAgentResidualRiskStatement], exactly:
/// the affordance that granted consent passes the text it showed.
AgentInvocation webworkAgentInvocationWithScriptExecution({
  required String residualRiskShown,
  WebworkAgentToolSettings settings = WebworkAgentToolSettings.defaults,
  AgentScope? scope,
}) => AgentInvocation.withExecution(
  grant: webworkAgentExecutionGrant,
  residualRiskShown: residualRiskShown,
  scope: scope ?? webworkDefaultScopeOf(settings),
  stepBudget: settings.scriptStepBudget,
  timeBudget: settings.scriptTimeBudget,
);

/// The scope `agentTools.defaultScope` mints (D35 §10): its write and type
/// grants, any id — an id set names one document's sections and is the
/// invocation's to state, never a device setting's.
AgentScope webworkDefaultScopeOf(WebworkAgentToolSettings settings) =>
    webworkScope(
      allowWrite: settings.defaultScope.allowWrite,
      allowedTypes: settings.defaultScope.allowedTypes,
    );
