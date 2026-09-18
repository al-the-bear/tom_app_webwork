/// The Settings activity area (shell §5 / W15).
///
/// One section per D3 §1.2 settings group, and the group's section is the only
/// place in the shell that knows the group exists — the same open-registry
/// shape the settings *container* has (seam S23). Adding a group is adding a
/// widget to [_groups], never editing this panel's plumbing.
///
/// Wave 1 ships the `sync` group (D28 §11) and the `identity` group (D3 §1.2);
/// the rest arrive with the features that own them.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../../collaboration/annotation_controller.dart';
import '../app_state.dart';

class WebworkSettingsPanel extends StatelessWidget {
  const WebworkSettingsPanel({super.key});

  static const _groups = <Widget>[
    WebworkIdentitySettingsSection(),
    WebworkSyncSettingsSection(),
  ];

  @override
  Widget build(BuildContext context) => ListView(
        key: const Key('webwork-settings-panel'),
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child:
                Text('Settings', style: Theme.of(context).textTheme.titleSmall),
          ),
          ..._groups,
        ],
      );
}

/// The D3 §1.2 `identity` group — who authored content is attributed to.
///
/// The one place in the product where a person says who they are, and the only
/// consumer of the group's `displayName`. Both fields are editable because they
/// are not interchangeable and the difference is invisible anywhere else: the
/// **id** is what travels into every D11 annotation envelope and what a §7.2
/// merge shows for *who*, so a rename must not touch it; the **display name**
/// is local prose. The section says which is which, because a user who renames
/// the wrong one will not find out until somebody reads a merge view.
///
/// Absent when the shell has no annotation controller — there is nothing to
/// attribute and nowhere to keep the answer.
class WebworkIdentitySettingsSection extends StatelessWidget {
  const WebworkIdentitySettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final annotations = WebworkAppState.of(context).annotations;
    if (annotations == null) return const SizedBox.shrink();
    return _IdentityFields(controller: annotations);
  }
}

class _IdentityFields extends StatefulWidget {
  final WebworkAnnotationController controller;

  const _IdentityFields({required this.controller});

  @override
  State<_IdentityFields> createState() => _IdentityFieldsState();
}

class _IdentityFieldsState extends State<_IdentityFields> {
  late final TextEditingController _id;
  late final TextEditingController _name;

  /// Null until a write has been attempted — the same three-state rule the
  /// sync section's warning follows, so "not saved yet" and "refused" are not
  /// one message.
  bool? _persisted;

  @override
  void initState() {
    super.initState();
    final identity = widget.controller.identity;
    _id = TextEditingController(
      text: identity.isUnknown ? '' : identity.authorId,
    );
    _name = TextEditingController(text: identity.displayName);
  }

  @override
  void dispose() {
    _id.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Commits both fields as one identity.
  ///
  /// An empty id falls back to the sentinel rather than being stored as `''`:
  /// D11 §1.2 makes `author` REQUIRED and the group's own default is a
  /// sentinel, so an empty string would be a second spelling of "unknown" for a
  /// merge to disagree about.
  Future<void> _commit() async {
    final id = _id.text.trim();
    final landed = await widget.controller.applyIdentity(WebworkIdentity(
      displayName: _name.text.trim(),
      authorId: id.isEmpty ? WebworkIdentity.unknownAuthorId : id,
    ));
    if (mounted) setState(() => _persisted = landed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: const Key('webwork-settings-identity'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text('Identity', style: theme.textTheme.labelLarge),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            key: const Key('webwork-settings-identity-id'),
            controller: _id,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Author id',
              helperText: 'Stamped on everything you write. Changing it does '
                  'not rename what you have already written.',
              helperMaxLines: 3,
            ),
            onSubmitted: (_) => _commit(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            key: const Key('webwork-settings-identity-name'),
            controller: _name,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Display name',
              helperText: 'Shown here. Annotations carry the id.',
            ),
            onSubmitted: (_) => _commit(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(
              key: const Key('webwork-settings-identity-apply'),
              onPressed: _commit,
              child: const Text('Apply'),
            ),
          ),
        ),
        // Same rule as the sync group's: shown only after a write was actually
        // refused, because D3 §1.3 permits no plaintext settings copy and there
        // is nowhere to keep this until a P8 key exists.
        if (_persisted == false)
          ListTile(
            key: const Key('webwork-settings-identity-unsaved'),
            dense: true,
            leading: Icon(Icons.warning_amber_outlined,
                color: theme.colorScheme.tertiary),
            title: const Text('Applied, but not saved'),
            subtitle: const Text(
              'The settings file needs a key. This identity is in effect now '
              'and will reset when the app restarts.',
            ),
          ),
        const Divider(height: 16),
      ],
    );
  }
}

/// The D3 §1.2 `sync` group (D28 §11).
class WebworkSyncSettingsSection extends StatelessWidget {
  const WebworkSyncSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final sync = app.sync;
    final settings = sync.settings;
    final theme = Theme.of(context);

    if (!sync.isSyncing) {
      return const ListTile(
        key: Key('webwork-settings-sync-unavailable'),
        dense: true,
        title: Text('Sync'),
        subtitle: Text('This workspace has no sync target.'),
      );
    }

    void apply(WebworkSyncSettings next) => sync.applySettings(next);

    return Column(
      key: const Key('webwork-settings-sync'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text('Sync', style: theme.textTheme.labelLarge),
        ),
        SwitchListTile(
          key: const Key('webwork-settings-sync-enabled'),
          dense: true,
          title: const Text('Sync in the background'),
          subtitle: Text(
            settings.enabled
                ? 'Polling every ${settings.pollInterval.inSeconds}s'
                : 'Manual "Sync now" only',
          ),
          value: settings.enabled,
          onChanged: (value) => apply(settings.copyWith(enabled: value)),
        ),
        _PollIntervalField(settings: settings, onChanged: apply),
        _TargetsField(settings: settings, onChanged: apply),
        _DirectionList(settings: settings, onChanged: apply),
        // Shown only after a write was actually refused. D3 §1.2 keeps settings
        // in an encrypted container and §1.3 permits no plaintext copy, so
        // before any P8 key exists there is nowhere to put them — the edit is
        // live and will not survive a restart, which the user is entitled to
        // know rather than discover next launch.
        if (sync.settingsPersisted == false)
          ListTile(
            key: const Key('webwork-settings-sync-unsaved'),
            dense: true,
            leading: Icon(Icons.warning_amber_outlined,
                color: theme.colorScheme.tertiary),
            title: const Text('Applied, but not saved'),
            subtitle: const Text(
              'The settings file needs a key. These values are in effect now '
              'and will reset when the app restarts.',
            ),
          ),
        if (settings.relayAccount != null)
          ListTile(
            dense: true,
            title: const Text('Relay account'),
            // Read-only on purpose: the content-blind relay is D28 §7, a wave-3
            // feature. The value is round-tripped rather than stripped so a
            // file configured by a later build is not quietly downgraded by
            // this one, but this build has nothing to point it at.
            subtitle: Text('${settings.relayAccount} (configured elsewhere)'),
          ),
      ],
    );
  }
}

class _PollIntervalField extends StatefulWidget {
  final WebworkSyncSettings settings;
  final ValueChanged<WebworkSyncSettings> onChanged;

  const _PollIntervalField({required this.settings, required this.onChanged});

  @override
  State<_PollIntervalField> createState() => _PollIntervalFieldState();
}

class _PollIntervalFieldState extends State<_PollIntervalField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.settings.requestedPollInterval.inSeconds.toString(),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final seconds = int.tryParse(raw.trim());
    if (seconds == null) return;
    widget.onChanged(
      widget.settings.copyWith(pollInterval: Duration(seconds: seconds)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final clamped = widget.settings.pollIntervalWasClamped;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        key: const Key('webwork-settings-sync-poll'),
        controller: _controller,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          isDense: true,
          labelText: 'Poll interval (seconds)',
          // The floor is applied silently by the model, so the only place a
          // user can find out it happened is here.
          helperText: clamped
              ? 'Below the ${WebworkSyncSettings.minPollInterval.inSeconds}s '
                  'floor — polling every '
                  '${widget.settings.pollInterval.inSeconds}s'
              : null,
        ),
        onSubmitted: _submit,
      ),
    );
  }
}

class _TargetsField extends StatefulWidget {
  final WebworkSyncSettings settings;
  final ValueChanged<WebworkSyncSettings> onChanged;

  const _TargetsField({required this.settings, required this.onChanged});

  @override
  State<_TargetsField> createState() => _TargetsFieldState();
}

class _TargetsFieldState extends State<_TargetsField> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.settings.targets.join(', '));

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final targets = raw
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toSet();
    widget.onChanged(widget.settings.copyWith(targets: targets));
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: TextField(
          key: const Key('webwork-settings-sync-targets'),
          controller: _controller,
          decoration: const InputDecoration(
            isDense: true,
            labelText: 'Enabled targets (locator prefixes)',
            helperText: 'Empty means every location',
          ),
          onSubmitted: _submit,
        ),
      );
}

/// Per-document direction (D28 §11), one row per open document.
///
/// Only open documents are listed: a direction is a per-locator override and a
/// locator the user cannot currently see is one they cannot meaningfully judge.
/// Overrides for closed documents survive untouched — [_apply] edits one key.
class _DirectionList extends StatelessWidget {
  final WebworkSyncSettings settings;
  final ValueChanged<WebworkSyncSettings> onChanged;

  const _DirectionList({required this.settings, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final locators = app.workspace.documents.keys.toList()..sort();
    if (locators.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            'Direction',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
        for (final locator in locators)
          ListTile(
            key: Key('webwork-settings-sync-direction-$locator'),
            dense: true,
            title: Text(locator, overflow: TextOverflow.ellipsis),
            trailing: DropdownButton<WebworkSyncDirection>(
              value: settings.directionFor(locator),
              items: [
                for (final direction in WebworkSyncDirection.values)
                  DropdownMenuItem(
                    value: direction,
                    child: Text(direction.name),
                  ),
              ],
              onChanged: (direction) => direction == null
                  ? null
                  : onChanged(settings.withDirection(locator, direction)),
            ),
          ),
      ],
    );
  }
}
