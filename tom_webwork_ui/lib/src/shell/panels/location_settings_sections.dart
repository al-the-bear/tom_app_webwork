/// D4 §5 / W15 — the registered storage locations, on both Settings tabs.
///
/// **One list, two questions.** "My settings" lists the D3 §1.2 `locations`
/// group — the places this user keeps documents, which roam — and is where
/// the group is **edited**: W15's add (⊕), rename (✎) and forget (×). "This
/// device" lists the same places for D3 §6's "Forget this repo": what *this
/// machine* kept for each — cached copies, remembered document keys, queued
/// changes. Both forget through the host's one
/// `WebworkLocationBrowser.forgetLocation`, which runs
/// `runWebworkForgetLocation`: it asks every time and scrubs every trace, so
/// a location forgotten from either tab is gone from both, from the picker
/// and from the Explorer's LOCATIONS.
///
/// **Adding goes through the host's place picker** (`WebworkLocationPicker`)
/// — the same choosing New and Open run, stopped at the place — and is
/// offered only where the bound actions are one. The display name is the
/// user's to type, in a small dialog prefilled with the name the host would
/// give the place; renaming a row is the same dialog. Both write through
/// `WebworkLocationBrowser.registerLocation`, so the Explorer's LOCATIONS and
/// the picker show the new name at once.
///
/// Absent when the host keeps no locations — a host that is not a
/// `WebworkLocationBrowser` has nothing truthful to list.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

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

/// The host's place picker, or null when it cannot choose one.
WebworkLocationPicker? _pickerOf(WebworkAppState app) {
  final actions = app.actions;
  return actions is WebworkLocationPicker
      ? actions as WebworkLocationPicker
      : null;
}

/// "My settings" → Locations: the `locations` group, each with Rename and
/// Forget, and Add where the host can choose a place.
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
      picker: _pickerOf(app),
      renames: true,
      heading: 'Locations',
      explanation:
          'The places you keep documents. They follow you to every '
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
      explanation:
          'Forgetting a location removes what this device kept for '
          'it — cached copies and remembered document keys — and stops '
          'offering it. Nothing stored at the location is deleted.',
      forgetLabel: 'Forget this repo…',
      rowKeyPrefix: 'webwork-settings-device-location',
    );
  }
}

class _LocationList extends StatefulWidget {
  final WebworkLocationBrowser browser;

  /// The host's place picker; Add is offered only with one.
  final WebworkLocationPicker? picker;

  /// Whether a row's display name can be edited here — the group's own
  /// tab, not the device tab that lists what this machine kept.
  final bool renames;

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
    this.picker,
    this.renames = false,
  });

  @override
  State<_LocationList> createState() => _LocationListState();
}

class _LocationListState extends State<_LocationList> {
  /// Null until a write ran; false when the last one was not recorded.
  bool? _persisted;

  Future<void> _forget(WebworkAppState app, String locator) async {
    final forgotten = await widget.browser.forgetLocation(context, locator);
    if (!forgotten) return;
    // The registry is read on every build; the shell is told so the
    // Explorer's LOCATIONS drop the row too.
    app.locationsChanged();
    if (mounted) setState(() {});
  }

  Future<void> _add(WebworkAppState app) async {
    final picker = widget.picker;
    if (picker == null) return;
    final place = await picker.pickLocation(context);
    if (place == null || !mounted) return;
    final name = await showWebworkLocationNameDialog(
      context,
      title: 'Add location',
      locator: place.locator,
      initial: place.displayName,
      action: 'Add',
    );
    if (name == null || !mounted) return;
    await _write(app, place.copyWith(displayName: name));
  }

  Future<void> _rename(
    WebworkAppState app,
    WebworkStorageLocation location,
  ) async {
    final name = await showWebworkLocationNameDialog(
      context,
      title: 'Rename location',
      locator: location.locator,
      initial: location.displayName,
      action: 'Rename',
    );
    if (name == null || name == location.displayName || !mounted) return;
    await _write(app, location.copyWith(displayName: name));
  }

  Future<void> _write(
    WebworkAppState app,
    WebworkStorageLocation location,
  ) async {
    final landed = await widget.browser.registerLocation(location);
    // The Explorer's LOCATIONS and the picker read the registry on build;
    // they are told so the new name is on them at once.
    app.locationsChanged();
    if (mounted) setState(() => _persisted = landed);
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
            subtitle: Text(
              widget.picker == null
                  ? 'No location is registered yet. Opening or creating a '
                        'document somewhere registers the place.'
                  : 'No location is registered yet. Add one, or open or '
                        'create a document somewhere to register the place.',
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
            trailing: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.renames)
                  IconButton(
                    key: Key(
                      '${widget.rowKeyPrefix}-rename-${location.locator}',
                    ),
                    tooltip: 'Rename',
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    onPressed: () => _rename(app, location),
                  ),
                // An icon, like Rename beside it: as a labelled button the
                // pair took the whole 320 px tile at double text scale,
                // which `ListTile` refuses (woneqrc7). The label is the
                // tooltip and the confirmation dialog's own title.
                IconButton(
                  key: Key('${widget.rowKeyPrefix}-forget-${location.locator}'),
                  tooltip: widget.forgetLabel,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => _forget(app, location.locator),
                ),
              ],
            ),
          ),
        if (widget.picker != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: Key('${widget.rowKeyPrefix}-add'),
                onPressed: () => _add(app),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add…'),
              ),
            ),
          ),
        // Same rule as the other synced groups': shown only after a write
        // was actually refused.
        if (_persisted == false)
          ListTile(
            key: Key('${widget.rowKeyPrefix}s-unsaved'),
            dense: true,
            leading: Icon(
              Icons.warning_amber_outlined,
              color: theme.colorScheme.tertiary,
            ),
            title: const Text('Applied, but not saved'),
            subtitle: const Text(
              'There is nowhere to keep settings yet. The location is offered '
              'now and will be gone when the app restarts.',
            ),
          ),
        const Divider(height: 16),
      ],
    );
  }
}

/// Asks what a location is called — on Add, prefilled with the name the host
/// gave the place; on Rename, with the current one. Null when cancelled; an
/// empty name is refused where it was typed, since a row with no name shows
/// its locator and that is what the user came here to replace.
///
/// Widget keys: `webwork-location-name-dialog`, `webwork-location-name`,
/// `webwork-location-name-cancel`, `webwork-location-name-confirm`.
Future<String?> showWebworkLocationNameDialog(
  BuildContext context, {
  required String title,
  required String locator,
  required String initial,
  required String action,
}) => showDialog<String>(
  context: context,
  builder: (context) => _LocationNameDialog(
    title: title,
    locator: locator,
    initial: initial,
    action: action,
  ),
);

class _LocationNameDialog extends StatefulWidget {
  final String title;
  final String locator;
  final String initial;
  final String action;

  const _LocationNameDialog({
    required this.title,
    required this.locator,
    required this.initial,
    required this.action,
  });

  @override
  State<_LocationNameDialog> createState() => _LocationNameDialogState();
}

class _LocationNameDialogState extends State<_LocationNameDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial,
  );
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _problem = 'Enter a name.');
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('webwork-location-name-dialog'),
    scrollable: true,
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.locator,
          key: const Key('webwork-location-name-locator'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        TextField(
          key: const Key('webwork-location-name'),
          controller: _name,
          autofocus: true,
          decoration: InputDecoration(labelText: 'Name', errorText: _problem),
          onSubmitted: (_) => _submit(),
        ),
      ],
    ),
    actions: [
      TextButton(
        key: const Key('webwork-location-name-cancel'),
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('webwork-location-name-confirm'),
        onPressed: _submit,
        child: Text(widget.action),
      ),
    ],
  );
}
