/// The D3 §1.2 `scripting` group: what scripts in any document may do on this
/// machine — the D32 §4.3.2 ceiling every run resolves against.
///
/// **Absent when no script host is linked**, for the reason the agent-tools
/// section is: with nothing that can run a script, a ceiling governs nothing.
///
/// Two facts shape it, and they are why this is not four checkboxes:
///
/// * **It is per profile.** `full` (a script the user runs) and `agent` (a
///   script an agent runs) resolve separately, with different built-in
///   defaults, so each has its own set.
/// * **It only withholds.** A settings layer narrows the built-in defaults and
///   can never add to them, so a capability a profile does not have by default
///   is shown, disabled, with the reason — a control that looked as if it
///   could switch it on would be untrue. For the agent profile's agent tools
///   the reason is structural rather than a preference: it is what keeps an
///   agent's script from starting another agent (D32 §4.3.1), and a settings
///   file that could turn it on would carry that to every machine it syncs to.
///
/// The wording is `webworkDocumentNarrowingSummary`'s: a layer *withholds*.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../../scripting/script_controller.dart';
import '../app_state.dart';
import 'settings_scope.dart';

class WebworkScriptingSettingsSection extends StatelessWidget {
  const WebworkScriptingSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    if (!app.scripts.isAvailable) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: app.scripts,
      builder: (context, _) => _ScriptingFields(scripts: app.scripts),
    );
  }
}

/// What each capability is called here.
const _capabilityLabels = {
  'dcliBridges': 'Shell and file commands (package:tom_dcli)',
  'agentsApi': 'Agent tools (package:webwork/agents.dart)',
  'allowSave': 'Saving the document',
};

String _profileHeading(ScriptProfile profile) => switch (profile) {
  ScriptProfile.full => 'Scripts you run',
  ScriptProfile.agent => 'Scripts an agent runs',
};

/// Why [profile] does not have [capability], for one it lacks by default.
String _unavailableReason(ScriptProfile profile, String capability) =>
    profile == ScriptProfile.agent && capability == 'agentsApi'
    ? 'Never available to an agent\'s scripts: it is what keeps an '
          'agent\'s script from starting another agent.'
    : 'Not available to ${_profileHeading(profile).toLowerCase()}, and a '
          'setting cannot add it.';

class _ScriptingFields extends StatefulWidget {
  const _ScriptingFields({required this.scripts});

  final WebworkScriptController scripts;

  @override
  State<_ScriptingFields> createState() => _ScriptingFieldsState();
}

class _ScriptingFieldsState extends State<_ScriptingFields> {
  /// Per profile, the capabilities the user has chosen to withhold.
  final Map<ScriptProfile, Set<String>> _withheld = {};
  final Map<ScriptProfile, TextEditingController> _seconds = {};
  String? _problem;

  @override
  void initState() {
    super.initState();
    for (final profile in ScriptProfile.values) {
      final narrowing = widget.scripts.settings.forProfile(profile);
      final defaults = ScriptPermissions.defaultsFor(profile);
      final effective = defaults.narrowedBy(narrowing);
      _withheld[profile] = {
        for (final name in ScriptPermissions.capabilityNames)
          if (defaults.capability(name) && !effective.capability(name)) name,
      };
      _seconds[profile] = TextEditingController(
        text: '${effective.timeout.inSeconds}',
      );
    }
  }

  @override
  void dispose() {
    for (final controller in _seconds.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _apply() {
    var set = ScriptingPermissionSet.empty;
    for (final profile in ScriptProfile.values) {
      final defaults = ScriptPermissions.defaultsFor(profile);
      final seconds = int.tryParse(_seconds[profile]!.text.trim());
      final most = defaults.timeout.inSeconds;
      if (seconds == null || seconds < 1 || seconds > most) {
        setState(
          () => _problem =
              '${_profileHeading(profile)}: the longest run is a whole number '
              'of seconds from 1 to $most. A setting can shorten a run, not '
              'lengthen it.',
        );
        return;
      }
      final withheld = _withheld[profile]!;
      set = set.withProfile(
        profile,
        WebworkScriptPermissionsNarrowing(
          dcliBridges: withheld.contains('dcliBridges') ? false : null,
          agentsApi: withheld.contains('agentsApi') ? false : null,
          allowSave: withheld.contains('allowSave') ? false : null,
          timeout: Duration(seconds: seconds),
        ),
      );
    }
    setState(() => _problem = null);
    widget.scripts.applySettings(set);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: const Key('webwork-settings-scripting'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const WebworkSettingsHeading('Scripting', padding: EdgeInsets.zero),
          const SizedBox(height: 4),
          const Text(
            'What scripts in any document may do on this machine. A document '
            'can withhold more for its own scripts; neither it nor these '
            'settings can allow more than a profile has by default.',
          ),
          for (final profile in ScriptProfile.values) _profile(profile, theme),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton(
                key: const Key('webwork-scripting-apply'),
                onPressed: _apply,
                child: const Text('Apply'),
              ),
            ],
          ),
          if (_problem != null)
            Text(
              _problem!,
              key: const Key('webwork-scripting-problem'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          if (widget.scripts.settingsPersisted == false)
            const Text(
              'Applied, but not saved: there is nowhere to keep settings on '
              'this device yet.',
              key: Key('webwork-scripting-not-saved'),
            ),
        ],
      ),
    );
  }

  Widget _profile(ScriptProfile profile, ThemeData theme) {
    final defaults = ScriptPermissions.defaultsFor(profile);
    final withheld = _withheld[profile]!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(_profileHeading(profile), style: theme.textTheme.labelLarge),
        for (final name in ScriptPermissions.capabilityNames)
          if (defaults.capability(name))
            CheckboxListTile(
              key: Key('webwork-scripting-${profile.name}-$name'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: !withheld.contains(name),
              title: Text(_capabilityLabels[name]!),
              onChanged: (allowed) => setState(() {
                if (allowed ?? false) {
                  withheld.remove(name);
                } else {
                  withheld.add(name);
                }
              }),
            )
          else
            CheckboxListTile(
              key: Key('webwork-scripting-${profile.name}-$name'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: false,
              enabled: false,
              onChanged: null,
              title: Text(_capabilityLabels[name]!),
              subtitle: Text(_unavailableReason(profile, name)),
            ),
        SizedBox(
          width: 280,
          child: TextField(
            key: Key('webwork-scripting-${profile.name}-timeout'),
            controller: _seconds[profile],
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText:
                  'Longest run, in seconds (at most '
                  '${defaults.timeout.inSeconds})',
            ),
            onSubmitted: (_) => _apply(),
          ),
        ),
      ],
    );
  }
}
