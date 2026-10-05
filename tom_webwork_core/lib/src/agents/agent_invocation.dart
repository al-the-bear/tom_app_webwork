/// The D35 §5.1 invocation record, and the §5.4 residual-risk statement.
///
/// Every entry into the agent tool surface carries a [WebworkAgentInvocation].
/// Two properties are why it is a record rather than two flags on the context:
///
/// * **Consent is minted, not configured.** `allowScriptExecution` exists only
///   on an invocation, an invocation is immutable, and the one constructor that
///   sets it true takes the §5.4 statement as proof it was shown — so "default
///   false" is an invariant of the type, not a default someone can forget.
/// * **The origin is a closed set.** Wave 1 admits `local-agent` and nothing
///   else, so no wave-1 code path can construct a remote-origin invocation at
///   all (§5.2): there is no value to construct it with.
library;

import 'dart:math';

import '../settings/agent_tool_settings.dart';
import 'agent_scope.dart';

/// §5.4 — the statement a user MUST be shown where script execution is
/// granted, and that the product documentation carries.
///
/// **The one place it is written.** The grant affordance renders this
/// constant; [WebworkAgentInvocation.withScriptExecution] refuses to mint a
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

/// Where an invocation came from (D35 §5.1). **Wave 1 admits one value.**
enum WebworkAgentOrigin {
  localAgent('local-agent');

  const WebworkAgentOrigin(this.wire);

  /// The spelling on the wire and in the audit.
  final String wire;

  /// The origin named [wire], or a refusal. Anything but `local-agent` is
  /// refused rather than mapped: a wave-4 network origin must not be
  /// constructible by a typo, a configuration key or a test hook (§5.2).
  static WebworkAgentOrigin parse(String wire) {
    for (final origin in values) {
      if (origin.wire == wire) return origin;
    }
    throw ArgumentError.value(
      wire,
      'origin',
      'is not an agent origin wave 1 admits (only "local-agent")',
    );
  }
}

/// One entry into the tool surface (D35 §5.1). Immutable once minted;
/// widening requires a **new** invocation minted by a new user action.
final class WebworkAgentInvocation {
  /// For correlating the §6 audit entries of one invocation.
  final String invocationId;

  final WebworkAgentOrigin origin;

  /// §5.2. False unless minted by [withScriptExecution].
  final bool allowScriptExecution;

  /// D31 §2.1 — what this invocation may touch: `allowedIds`,
  /// `allowedTypes`, `allowWrite`. Read by the one guard
  /// ([webworkGuard]) for every target of every call, in the fixed gate order.
  final WebworkScope scope;

  /// §3.5 / §10: how many document mutations a tool-driven script run may
  /// apply, and how long it may take. Exceeding either aborts the run and
  /// rolls it back.
  final int stepBudget;
  final Duration timeBudget;

  const WebworkAgentInvocation._({
    required this.invocationId,
    required this.origin,
    required this.allowScriptExecution,
    required this.scope,
    required this.stepBudget,
    required this.timeBudget,
  });

  /// An invocation without script execution — the ordinary one.
  ///
  /// [scope], when not stated, is what `agentTools.defaultScope` says
  /// (D35 §10): its `allowWrite` and `allowedTypes`, any id.
  factory WebworkAgentInvocation.mint({
    WebworkAgentToolSettings settings = WebworkAgentToolSettings.defaults,
    WebworkScope? scope,
  }) =>
      WebworkAgentInvocation._(
        invocationId: _newId(),
        origin: WebworkAgentOrigin.localAgent,
        allowScriptExecution: false,
        scope: scope ?? webworkDefaultScopeOf(settings),
        stepBudget: settings.scriptStepBudget,
        timeBudget: settings.scriptTimeBudget,
      );

  /// An invocation **with** script execution — the explicit, per-invocation
  /// user act of §5.2.
  ///
  /// [residualRiskShown] must be [webworkAgentResidualRiskStatement], exactly:
  /// the affordance that granted consent passes the text it showed, so a grant
  /// cannot be minted by code that never put the statement in front of anyone.
  factory WebworkAgentInvocation.withScriptExecution({
    required String residualRiskShown,
    WebworkAgentToolSettings settings = WebworkAgentToolSettings.defaults,
    WebworkScope? scope,
  }) {
    if (residualRiskShown != webworkAgentResidualRiskStatement) {
      throw ArgumentError.value(
        residualRiskShown,
        'residualRiskShown',
        'script execution is granted only against the D35 §5.4 statement',
      );
    }
    return WebworkAgentInvocation._(
      invocationId: _newId(),
      origin: WebworkAgentOrigin.localAgent,
      allowScriptExecution: true,
      scope: scope ?? webworkDefaultScopeOf(settings),
      stepBudget: settings.scriptStepBudget,
      timeBudget: settings.scriptTimeBudget,
    );
  }

  static final _random = Random.secure();

  static String _newId() => [
        for (var i = 0; i < 16; i++)
          _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join();

  @override
  String toString() => 'WebworkAgentInvocation($invocationId, ${origin.wire}, '
      'scripts: $allowScriptExecution, $scope)';
}

/// The scope `agentTools.defaultScope` mints (D35 §10): its write and type
/// grants, any id — an id set names one document's sections and is the
/// invocation's to state, never a device setting's.
WebworkScope webworkDefaultScopeOf(WebworkAgentToolSettings settings) =>
    WebworkScope(
      allowWrite: settings.defaultScope.allowWrite,
      allowedTypes: settings.defaultScope.allowedTypes,
    );
