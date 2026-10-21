/// D4 §5 / W15 — the "This device" tab's own sections: where the device file
/// is, the device theme, and the layout reset.
///
/// The tab's other sections — the cache, the per-location forget, the log and
/// the formula backend — have their own files; these are the three that exist
/// only because the tab does.
library;

import 'package:flutter/material.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../app_state.dart';
import '../device_settings_controller.dart';
import 'settings_scope.dart';

/// The tab's first line: which file the tab edits, or that the build keeps
/// none and nothing on the tab outlives the session.
///
/// The browser root is the second case: a tab has no device file, and a tab
/// that looked like it saved would be worse than one that says it does not.
class WebworkDeviceScopeHeader extends StatelessWidget {
  const WebworkDeviceScopeHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final location = WebworkAppState.of(context).device.location;
    return Padding(
      key: const Key('webwork-settings-device-file'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: location == null
          ? Text(
              'This build keeps no settings file for this device, so nothing '
              'on this tab is remembered: what you change here lasts until '
              'the app or the tab is closed.',
              key: const Key('webwork-settings-device-none'),
              style: theme.textTheme.bodySmall,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Kept on this machine only and never synced.',
                  style: theme.textTheme.bodySmall,
                ),
                SelectableText(location, style: theme.textTheme.bodySmall),
              ],
            ),
    );
  }
}

/// D4 §5 "Appearance": this device's theme, overriding the synced one.
///
/// A device theme is a separate device key (`appearanceThemeMode`), never the
/// synced `themeMode` repeated — the two D3 §1.1 scopes hold disjoint keys. So
/// the choice is between "use my synced theme" and a theme for this machine,
/// and while the second is chosen the field carries the override badge.
///
/// Absent on a build that keeps no device file: an override nothing can keep
/// would only restate, for one session, the synced theme's own control.
class WebworkAppearanceSettingsSection extends StatefulWidget {
  const WebworkAppearanceSettingsSection({super.key});

  @override
  State<WebworkAppearanceSettingsSection> createState() =>
      _AppearanceSectionState();
}

/// The words for a theme, shared with the synced Preferences section.
String webworkThemeModeLabel(WebworkThemeMode mode) => switch (mode) {
      WebworkThemeMode.system => 'Follow the system',
      WebworkThemeMode.light => 'Light',
      WebworkThemeMode.dark => 'Dark',
    };

class _AppearanceSectionState extends State<WebworkAppearanceSettingsSection> {
  bool? _persisted;

  Future<void> _select(
    WebworkDeviceSettingsController device,
    WebworkThemeMode? mode,
  ) async {
    final landed = await device.applyThemeOverride(mode);
    if (mounted) setState(() => _persisted = landed);
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final device = app.device;
    if (device.persistThemeOverride == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([device, app.preferences]),
      builder: (context, _) {
        final synced = app.preferences.preferences.themeMode;
        final override = device.themeOverride;
        return Column(
          key: const Key('webwork-settings-appearance'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WebworkSettingsHeading(
              'Appearance',
              trailing: override == null
                  ? null
                  : WebworkSettingsOverrideBadge(
                      key: const Key('webwork-settings-appearance-override'),
                      explanation: 'This device uses '
                          '${webworkThemeModeLabel(override)}; your synced '
                          'theme is ${webworkThemeModeLabel(synced)}.',
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: DropdownButtonFormField<WebworkThemeMode?>(
                key: const Key('webwork-settings-device-theme'),
                initialValue: override,
                isExpanded: true,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Theme on this device',
                ),
                items: [
                  DropdownMenuItem<WebworkThemeMode?>(
                    value: null,
                    child: Text(
                      'My synced theme (${webworkThemeModeLabel(synced)})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  for (final mode in WebworkThemeMode.values)
                    DropdownMenuItem<WebworkThemeMode?>(
                      value: mode,
                      child: Text(webworkThemeModeLabel(mode)),
                    ),
                ],
                onChanged: (mode) => _select(device, mode),
              ),
            ),
            if (override != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: Text(
                  'Overrides your synced theme on this device only.',
                  key: const Key('webwork-settings-appearance-overrides'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (_persisted == false)
              ListTile(
                key: const Key('webwork-settings-appearance-unsaved'),
                dense: true,
                leading: Icon(
                  Icons.warning_amber_outlined,
                  color: theme.colorScheme.tertiary,
                ),
                title: const Text('Applied, but not saved'),
                subtitle: const Text(
                  'The device settings file could not be written. This theme '
                  'is in effect now and will reset when the app restarts.',
                ),
              ),
            const Divider(height: 16),
          ],
        );
      },
    );
  }
}

/// D4 §5 "Layout": the reset that puts the panes, the side panel, the AI trail
/// panel and the phone overlay cluster back where a first start puts them.
///
/// Through `WebworkLayoutPersistence.reset`, which resets the live
/// arrangement and removes the five layout keys from the device file —
/// `workspaceLayout`, `sidePanelWidth`, `overlayClusterCorner`,
/// `overlayClusterArrangement`, `aiTrailPanel` — so the next start agrees.
/// Nothing is closed.
class WebworkLayoutSettingsSection extends StatefulWidget {
  const WebworkLayoutSettingsSection({super.key});

  @override
  State<WebworkLayoutSettingsSection> createState() =>
      _LayoutSectionState();
}

class _LayoutSectionState extends State<WebworkLayoutSettingsSection> {
  /// What the last reset did; null until one ran.
  String? _outcome;

  Future<void> _reset(WebworkAppState app) async {
    final keeps = app.layoutPersistence.clear != null;
    app.aiTrail.resetLayout();
    final cleared = await app.layoutPersistence.reset();
    if (!mounted) return;
    setState(() => _outcome = !keeps
        ? 'Reset for this session. This build keeps no layout to clear.'
        : cleared
            ? 'Reset. The next start uses the default layout too.'
            : 'Reset for this session, but the device settings file could '
                'not be written: the next start restores the old layout.');
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final theme = Theme.of(context);
    return Column(
      key: const Key('webwork-settings-layout'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const WebworkSettingsHeading('Layout'),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Text(
            'Puts the panes back into one, the side panel back to its width, '
            'closes the AI trail panel at its default height and puts the '
            'phone buttons back in the lower right. Open documents stay open.',
            style: theme.textTheme.bodySmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('webwork-settings-layout-reset'),
              onPressed: () => _reset(app),
              icon: const Icon(Icons.view_compact_outlined, size: 16),
              label: const Text('Reset pane layout'),
            ),
          ),
        ),
        if (_outcome != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Text(
              _outcome!,
              key: const Key('webwork-settings-layout-outcome'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        const Divider(height: 16),
      ],
    );
  }
}

/// D13 §12.5 "AI trail": whether a starting run opens the trail panel on this
/// device (`aiTrailAutoOpen`). Absent on a root with no AI transport, where
/// there is no panel to open.
class WebworkAiTrailSettingsSection extends StatefulWidget {
  const WebworkAiTrailSettingsSection({super.key});

  @override
  State<WebworkAiTrailSettingsSection> createState() =>
      _AiTrailSectionState();
}

class _AiTrailSectionState extends State<WebworkAiTrailSettingsSection> {
  bool? _persisted;
  bool? _directoryPersisted;
  final TextEditingController _directory = TextEditingController();
  bool _seeded = false;

  @override
  void dispose() {
    _directory.dispose();
    super.dispose();
  }

  Future<void> _applyDirectory(
    TomAiTrailController trail,
    String? path,
  ) async {
    final apply = trail.applyDirectory;
    if (apply == null) return;
    final landed =
        await apply(path == null || path.trim().isEmpty ? null : path.trim());
    if (!mounted) return;
    setState(() => _directoryPersisted = landed);
  }

  @override
  Widget build(BuildContext context) {
    final trail = WebworkAppState.of(context).aiTrail;
    if (!trail.isAvailable) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: trail,
      builder: (context, _) {
        final directory = trail.directory;
        if (!_seeded && directory != null) {
          _seeded = true;
          _directory.text = directory.setting ?? '';
        }
        return Column(
          key: const Key('webwork-settings-ai-trail'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const WebworkSettingsHeading('AI trail'),
            SwitchListTile(
              key: const Key('webwork-settings-ai-trail-auto-open'),
              dense: true,
              title: const Text('Open the trail when an AI run starts'),
              subtitle: const Text(
                'The trail shows each run as it happens: its thinking, tool '
                'calls and results, and the answer.',
              ),
              value: trail.autoOpen,
              onChanged: (value) async {
                final landed = await trail.applyAutoOpen(value);
                if (mounted) setState(() => _persisted = landed);
              },
            ),
            if (_persisted == false)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text(
                  'Applied, but not saved: the device settings file could not '
                  'be written, so the next start uses the old choice.',
                  key: const Key('webwork-settings-ai-trail-unsaved'),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.tertiary),
                ),
              ),
            if (directory != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  'Each session keeps a rolling live-trail.<session>.md — the '
                  'newest five runs — in:',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
                child: SelectableText(
                  '${directory.path} (${directory.reason})',
                  key: const Key('webwork-settings-ai-trail-directory'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              if (trail.applyDirectory != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: TextField(
                    key: const Key('webwork-settings-ai-trail-directory-field'),
                    controller: _directory,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Trail directory on this device',
                      hintText: 'Empty: the folder the app was opened from',
                    ),
                    onSubmitted: (value) => _applyDirectory(trail, value),
                  ),
                ),
              if (trail.applyDirectory != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        key: const Key(
                            'webwork-settings-ai-trail-directory-apply'),
                        onPressed: () =>
                            _applyDirectory(trail, _directory.text),
                        child: const Text('Use this directory'),
                      ),
                      if (directory.setting != null)
                        TextButton(
                          key: const Key(
                              'webwork-settings-ai-trail-directory-default'),
                          onPressed: () async {
                            _directory.clear();
                            await _applyDirectory(trail, null);
                          },
                          child: const Text('Use the default'),
                        ),
                    ],
                  ),
                ),
              if (_directoryPersisted == false)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(
                    'Applied, but not saved: the next start uses the old '
                    'directory.',
                    key: const Key(
                        'webwork-settings-ai-trail-directory-unsaved'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.tertiary),
                  ),
                ),
            ],
            const Divider(height: 16),
          ],
        );
      },
    );
  }
}
