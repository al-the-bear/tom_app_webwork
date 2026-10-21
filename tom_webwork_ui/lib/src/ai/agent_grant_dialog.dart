/// The D35 §5.2 grant: the explicit, per-invocation user act that lets an
/// agent run a script — and the §5.4 statement, shown where it is granted.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'ai_controller.dart';

/// Asks the user whether an agent may run scripts **for this action**, showing
/// the D35 §5.4 residual-risk statement, and answers the invocation to use:
/// one with script execution when the user allowed it, null when they did not.
///
/// A dialog every time, never a remembered answer: §5.2 makes consent a
/// per-invocation act, and a checkbox that remembered it would be the standing
/// grant D35 refuses to create. The statement is the core constant itself,
/// handed back to [AgentInvocation.withScriptExecution] as the proof it
/// was shown — so there is no second copy of it to soften.
Future<AgentInvocation?> showWebworkScriptExecutionGrant(
  BuildContext context,
  WebworkAiController ai, {
  AgentScope? scope,
}) async {
  final allowed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      key: const Key('webwork-script-execution-grant'),
      // Title, statement and both buttons scroll together: at double text
      // scale on a phone the title and the actions alone were taller than
      // the window, and a scroll view around the statement only could not
      // help (woneqrc7).
      scrollable: true,
      title: const Text('Let the agent run scripts for this action?'),
      content: Text(
        webworkAgentResidualRiskStatement,
        key: const Key('webwork-script-execution-risk'),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-script-execution-deny'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Do not allow'),
        ),
        FilledButton(
          key: const Key('webwork-script-execution-allow'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Allow for this action'),
        ),
      ],
    ),
  );
  if (allowed != true) return null;
  return webworkAgentInvocationWithScriptExecution(
    residualRiskShown: webworkAgentResidualRiskStatement,
    settings: ai.agentToolSettings,
    scope: scope,
  );
}
