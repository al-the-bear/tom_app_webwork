/// The D35 §10 `agentTools` group: the master switch for the agent surface,
/// the default scope an invocation is minted with, the budgets a script an
/// agent runs is held to, how long the §6 audit trail is kept, the way into
/// its viewer, and what allowing an agent to run a script means.
///
/// **The budgets are absent when no script host is linked** — with nothing
/// that can run a script, a budget for one governs nothing. The rest is always
/// here: the switch is how the agent surface is turned back on, so it cannot
/// disappear with it.
///
/// There is no switch here that lets agents run scripts, by design: consent is
/// asked for each time (D35 §5.2), so this section can only say what that
/// consent would cost — the §5.4 statement, the same constant the grant dialog
/// shows.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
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
    return ListenableBuilder(
      listenable: app.ai,
      builder: (context, _) => _AgentToolFields(
        ai: app.ai,
        audit: app.audit,
        scripts: app.scripts.isAvailable,
      ),
    );
  }
}

class _AgentToolFields extends StatefulWidget {
  const _AgentToolFields({
    required this.ai,
    required this.audit,
    required this.scripts,
  });

  final WebworkAiController ai;
  final AgentAuditLog audit;

  /// Whether a script host is linked, and the budgets govern anything.
  final bool scripts;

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
    _seconds = TextEditingController(
      text: '${_settings.scriptTimeBudget.inSeconds}',
    );
    _days = TextEditingController(text: '${_settings.auditRetention.inDays}');
  }

  @override
  void dispose() {
    _steps.dispose();
    _seconds.dispose();
    _days.dispose();
    super.dispose();
  }

  void _setEnabled(bool enabled) =>
      widget.ai.applyAgentToolSettings(_settings.copyWith(enabled: enabled));

  void _setAllowWrite(bool allowWrite) => widget.ai.applyAgentToolSettings(
    _settings.copyWith(
      defaultScope: WebworkAgentDefaultScope(
        allowWrite: allowWrite,
        allowedTypes: _settings.defaultScope.allowedTypes,
      ),
    ),
  );

  /// The types a minted invocation may touch (D31 gate 3), as the chips show
  /// them: every nameable type when the setting does not narrow it.
  Set<WebworkSectionType> get _shownTypes =>
      _settings.defaultScope.allowedTypes ??
      WebworkAgentDefaultScope.nameableTypes.toSet();

  /// Toggles [type]. Ticking every type stores no restriction at all — which
  /// also admits a section of a type this build does not know — rather than a
  /// list that happens to name them all.
  void _toggleType(WebworkSectionType type, bool on) {
    final types = {..._shownTypes};
    on ? types.add(type) : types.remove(type);
    final every = WebworkAgentDefaultScope.nameableTypes.every(types.contains);
    widget.ai.applyAgentToolSettings(
      _settings.copyWith(
        defaultScope: WebworkAgentDefaultScope(
          allowWrite: _settings.defaultScope.allowWrite,
          allowedTypes: every ? null : types,
        ),
      ),
    );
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
    widget.ai.applyAgentToolSettings(
      _settings.copyWith(
        scriptStepBudget: steps,
        scriptTimeBudget: Duration(seconds: seconds),
        auditRetention: Duration(days: days),
      ),
    );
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
          SwitchListTile(
            key: const Key('webwork-agent-tools-enabled'),
            contentPadding: EdgeInsets.zero,
            value: _settings.enabled,
            onChanged: _setEnabled,
            title: const Text('Let an agent work on documents'),
            subtitle: const Text(
              'Off, the agent action is not offered and no AI request carries '
              'document tools.',
            ),
          ),
          SwitchListTile(
            key: const Key('webwork-agent-tools-allow-write'),
            contentPadding: EdgeInsets.zero,
            value: _settings.defaultScope.allowWrite,
            onChanged: _settings.enabled ? _setAllowWrite : null,
            title: const Text('Agents may change documents'),
            subtitle: const Text(
              'Off, an agent can read and search but every change it asks '
              'for is refused.',
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Kinds of section an agent may work on',
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 4),
          Wrap(
            key: const Key('webwork-agent-scope-types'),
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final type in WebworkAgentDefaultScope.nameableTypes)
                FilterChip(
                  key: Key('webwork-agent-scope-type-${type.name}'),
                  label: Text(type.name),
                  selected: _shownTypes.contains(type),
                  // The last kind left stays: a scope that admits nothing
                  // would refuse every call the agent makes.
                  onSelected:
                      _settings.enabled &&
                          !(_shownTypes.length == 1 &&
                              _shownTypes.contains(type))
                      ? (on) => _toggleType(type, on)
                      : null,
                ),
            ],
          ),
          if (widget.scripts) ...[
            const SizedBox(height: 8),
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
          ],
          const SizedBox(height: 8),
          // A Wrap, not a Row: the section is always shown now, and the
          // settings panel is narrow on every layout.
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.end,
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
              TextButton.icon(
                key: const Key('webwork-agent-audit-open'),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('View the audit trail'),
                onPressed: () => showWebworkAuditViewer(context, widget.audit),
              ),
            ],
          ),
          if (_problem != null)
            Text(_problem!, style: TextStyle(color: theme.colorScheme.error)),
          if (persisted == false)
            const Text(
              'Applied, but not saved: there is nowhere to keep '
              'settings on this device yet.',
            ),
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
