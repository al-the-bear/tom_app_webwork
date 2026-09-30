/// The D35 §10 `agentTools` group: the budgets a script an agent runs is held
/// to, and what allowing an agent to run one means.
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
import '../app_state.dart';

class WebworkAgentToolsSettingsSection extends StatelessWidget {
  const WebworkAgentToolsSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    if (!app.scripts.isAvailable) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: app.ai,
      builder: (context, _) => _AgentToolFields(ai: app.ai),
    );
  }
}

class _AgentToolFields extends StatefulWidget {
  const _AgentToolFields({required this.ai});

  final WebworkAiController ai;

  @override
  State<_AgentToolFields> createState() => _AgentToolFieldsState();
}

class _AgentToolFieldsState extends State<_AgentToolFields> {
  late final TextEditingController _steps;
  late final TextEditingController _seconds;
  String? _problem;

  WebworkAgentToolSettings get _settings => widget.ai.agentToolSettings;

  @override
  void initState() {
    super.initState();
    _steps = TextEditingController(text: '${_settings.scriptStepBudget}');
    _seconds =
        TextEditingController(text: '${_settings.scriptTimeBudget.inSeconds}');
  }

  @override
  void dispose() {
    _steps.dispose();
    _seconds.dispose();
    super.dispose();
  }

  void _apply() {
    final steps = int.tryParse(_steps.text.trim());
    final seconds = int.tryParse(_seconds.text.trim());
    if (steps == null || steps < 1 || seconds == null || seconds < 1) {
      setState(() => _problem = 'Both budgets are whole numbers above zero.');
      return;
    }
    setState(() => _problem = null);
    widget.ai.applyAgentToolSettings(_settings.copyWith(
      scriptStepBudget: steps,
      scriptTimeBudget: Duration(seconds: seconds),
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
          Text('Agent tools', style: theme.textTheme.titleSmall),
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
