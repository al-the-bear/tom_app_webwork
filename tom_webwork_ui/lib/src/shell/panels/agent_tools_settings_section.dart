/// The D35 §10 `agentTools` group: the budgets a script an agent runs is held
/// to, how long the §6 audit trail is kept, the way into its viewer, and what
/// allowing an agent to run a script means.
///
/// **Absent when no script host is linked** — with nothing that can run a
/// script, a budget for one governs nothing.
///
/// There is no switch here that lets agents run scripts, by design: consent is
/// asked for each time (D35 §5.2), so this section can only say what that
/// consent would cost — the §5.4 statement, the same constant the grant dialog
/// shows.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../../ai/ai_controller.dart';
import '../../ai/audit_viewer.dart';
import '../app_state.dart';
import 'settings_scope.dart';

class WebworkAgentToolsSettingsSection extends StatelessWidget {
  const WebworkAgentToolsSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    if (!app.scripts.isAvailable) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: app.ai,
      builder: (context, _) => _AgentToolFields(ai: app.ai, audit: app.audit),
    );
  }
}

class _AgentToolFields extends StatefulWidget {
  const _AgentToolFields({required this.ai, required this.audit});

  final WebworkAiController ai;
  final WebworkAuditLog audit;

  @override
  State<_AgentToolFields> createState() => _AgentToolFieldsState();
}

class _AgentToolFieldsState extends State<_AgentToolFields> {
  late final TextEditingController _steps;
  late final TextEditingController _seconds;
  late final TextEditingController _days;
  String? _problem;

  WebworkAgentToolSettings get _settings => widget.ai.agentToolSettings;

  @override
  void initState() {
    super.initState();
    _steps = TextEditingController(text: '${_settings.scriptStepBudget}');
    _seconds =
        TextEditingController(text: '${_settings.scriptTimeBudget.inSeconds}');
    _days = TextEditingController(text: '${_settings.auditRetention.inDays}');
  }

  @override
  void dispose() {
    _steps.dispose();
    _seconds.dispose();
    _days.dispose();
    super.dispose();
  }

  void _apply() {
    final steps = int.tryParse(_steps.text.trim());
    final seconds = int.tryParse(_seconds.text.trim());
    final days = int.tryParse(_days.text.trim());
    if (steps == null ||
        steps < 1 ||
        seconds == null ||
        seconds < 1 ||
        days == null ||
        days < 1) {
      setState(() => _problem = 'Each value is a whole number above zero.');
      return;
    }
    setState(() => _problem = null);
    widget.ai.applyAgentToolSettings(_settings.copyWith(
      scriptStepBudget: steps,
      scriptTimeBudget: Duration(seconds: seconds),
      auditRetention: Duration(days: days),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final persisted = widget.ai.agentToolSettingsPersisted;
    return Padding(
      key: const Key('webwork-settings-agent-tools'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const WebworkSettingsHeading('Agent tools', padding: EdgeInsets.zero),
          const SizedBox(height: 4),
          const Text(
            'When you allow an agent to run a script for an action, the run is '
            'stopped and undone once it makes more changes, or takes longer, '
            'than these budgets.',
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('webwork-agent-step-budget'),
                  controller: _steps,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Most changes per run',
                  ),
                  onSubmitted: (_) => _apply(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const Key('webwork-agent-time-budget'),
                  controller: _seconds,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Longest run, in seconds',
                  ),
                  onSubmitted: (_) => _apply(),
                ),
              ),
              const SizedBox(width: 12),
              TextButton(
                key: const Key('webwork-agent-budgets-apply'),
                onPressed: _apply,
                child: const Text('Apply'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 240,
                child: TextField(
                  key: const Key('webwork-agent-audit-retention'),
                  controller: _days,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Keep the audit trail for (days)',
                  ),
                  onSubmitted: (_) => _apply(),
                ),
              ),
              const SizedBox(width: 12),
              TextButton.icon(
                key: const Key('webwork-agent-audit-open'),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('View the audit trail'),
                onPressed: () => showWebworkAuditViewer(context, widget.audit),
              ),
            ],
          ),
          if (_problem != null)
            Text(_problem!,
                style: TextStyle(color: theme.colorScheme.error)),
          if (persisted == false)
            const Text('Applied, but not saved: there is nowhere to keep '
                'settings on this device yet.'),
          const SizedBox(height: 12),
          Text('What allowing it means', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          const Text(
            webworkAgentResidualRiskStatement,
            key: Key('webwork-agent-residual-risk'),
          ),
        ],
      ),
    );
  }
}
