/// D4 §5 / W15 — the registered storage locations, on both Settings tabs.
///
/// **One list, two questions.** "My settings" lists the D3 §1.2 `locations`
/// group — the places this user keeps documents, which roam. "This device"
/// lists the same places for D3 §6's "Forget this repo": what *this machine*
/// kept for each — cached copies, remembered document keys, queued changes.
/// Both forget through the host's one `WebworkLocationBrowser.forgetLocation`,
/// which runs `runWebworkForgetLocation`: it asks every time and scrubs every
/// trace, so a location forgotten from either tab is gone from both, from the
/// picker and from the Explorer's LOCATIONS.
///
/// Absent when the host keeps no locations — a host that is not a
/// `WebworkLocationBrowser` has nothing truthful to list.
library;

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../shell_actions.dart';
import 'settings_scope.dart';

/// The host's location browser, or null when it keeps no locations.
WebworkLocationBrowser? _browserOf(WebworkAppState app) {
  final actions = app.actions;
  return actions is WebworkLocationBrowser
      ? actions as WebworkLocationBrowser
      : null;
}

/// "My settings" → Locations: the `locations` group, each with Forget.
class WebworkLocationsSettingsSection extends StatelessWidget {
  const WebworkLocationsSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final browser = _browserOf(app);
    if (browser == null) return const SizedBox.shrink();
    return _LocationList(
      key: const Key('webwork-settings-locations'),
      browser: browser,
      heading: 'Locations',
      explanation: 'The places you keep documents. They follow you to every '
          'device you sign in on.',
      forgetLabel: 'Forget',
      rowKeyPrefix: 'webwork-settings-location',
    );
  }
}

/// "This device" → per-location forget (D3 §6): what this machine kept.
class WebworkDeviceLocationsSettingsSection extends StatelessWidget {
  const WebworkDeviceLocationsSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final browser = _browserOf(app);
    if (browser == null) return const SizedBox.shrink();
    return _LocationList(
      key: const Key('webwork-settings-device-locations'),
      browser: browser,
      heading: 'Kept for each location',
      explanation: 'Forgetting a location removes what this device kept for '
          'it — cached copies and remembered document keys — and stops '
          'offering it. Nothing stored at the location is deleted.',
      forgetLabel: 'Forget this repo…',
      rowKeyPrefix: 'webwork-settings-device-location',
    );
  }
}

class _LocationList extends StatefulWidget {
  final WebworkLocationBrowser browser;
  final String heading;
  final String explanation;
  final String forgetLabel;
  final String rowKeyPrefix;

  const _LocationList({
    super.key,
    required this.browser,
    required this.heading,
    required this.explanation,
    required this.forgetLabel,
    required this.rowKeyPrefix,
  });

  @override
  State<_LocationList> createState() => _LocationListState();
}

class _LocationListState extends State<_LocationList> {
  Future<void> _forget(WebworkAppState app, String locator) async {
    final forgotten = await widget.browser.forgetLocation(context, locator);
    if (!forgotten) return;
    // The registry is read on every build; the shell is told so the
    // Explorer's LOCATIONS drop the row too.
    app.locationsChanged();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final app = WebworkAppState.of(context);
    final locations = widget.browser.registeredLocations;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WebworkSettingsHeading(widget.heading),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Text(widget.explanation, style: theme.textTheme.bodySmall),
        ),
        if (locations.isEmpty)
          ListTile(
            key: Key('${widget.rowKeyPrefix}s-empty'),
            dense: true,
            subtitle: const Text(
              'No location is registered yet. Opening or creating a document '
              'somewhere registers the place.',
            ),
          ),
        for (final location in locations)
          ListTile(
            key: Key('${widget.rowKeyPrefix}-${location.locator}'),
            dense: true,
            leading: Icon(
              location.locator.startsWith('github:')
                  ? Icons.cloud_outlined
                  : Icons.folder_outlined,
              size: 18,
            ),
            title: Text(
              location.displayName.isEmpty
                  ? location.locator
                  : location.displayName,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(location.locator, overflow: TextOverflow.ellipsis),
            trailing: TextButton(
              key: Key('${widget.rowKeyPrefix}-forget-${location.locator}'),
              onPressed: () => _forget(app, location.locator),
              child: Text(widget.forgetLabel),
            ),
          ),
        const Divider(height: 16),
      ],
    );
  }
}
