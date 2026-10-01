/// Whether the D3 §1.2 settings this screen edits can actually be kept, said
/// where it lasts (D3 §1.3/§1.4).
///
/// A one-off notice is the right shape for "your settings were reset at
/// start-up", and the wrong one for a condition that persists all session: a
/// user who goes to the Settings area after that notice would otherwise find a
/// normal-looking screen that accepts edits it cannot save. So the state is
/// held here, for the session, and the Settings area leads with it.
///
/// The states are told apart because what follows differs:
///
/// * **no key yet** — desktop, at start-up: §1.3 forbids a plaintext copy, so
///   nothing can be kept until the §1.4 bootstrap has a key;
/// * **not kept by this build** — the browser root, permanently: the encrypted
///   format does not run in a browser;
/// * **locked** — a key exists and the file refuses it, almost always a wiped
///   or moved keychain. Recoverable by restoring the keychain; otherwise the
///   only way forward is fresh settings, which this offers, confirmed, with the
///   choice of keeping the old file beside it;
/// * **unreadable** — the file could not be read at all.
library;

import 'package:flutter/material.dart';

import '../app_state.dart';

/// Where the settings container stands this session.
enum WebworkSettingsStorageState {
  writable,
  keyPending,
  notPersisted,
  locked,
  unreadable,
}

/// The settings container's state, as the shell shows it.
///
/// A composition root owns the container and sets [state] once it has tried
/// to open it; the shell only reads it — and, for a locked container, asks the
/// root to start fresh through the [onStartFresh] it was given, which is the
/// only path in the product that removes a settings container.
class WebworkSettingsStorageStatus extends ChangeNotifier {
  WebworkSettingsStorageStatus({
    WebworkSettingsStorageState state = WebworkSettingsStorageState.writable,
    this.location,
    Future<String?> Function({required bool keepBackup})? onStartFresh,
  }) : _state = state,
       _onStartFresh = onStartFresh;

  WebworkSettingsStorageState _state;

  /// Where the container is, for a reader who wants to find the file.
  final String? location;

  final Future<String?> Function({required bool keepBackup})? _onStartFresh;

  /// The old file's new name after a start-fresh that kept it, so the banner
  /// can say where it went.
  String? _keptAs;

  WebworkSettingsStorageState get state => _state;
  String? get keptAs => _keptAs;

  set state(WebworkSettingsStorageState value) {
    if (value == _state) return;
    _state = value;
    notifyListeners();
  }

  /// Offered only for a locked container, and only where the root can do it.
  bool get canStartFresh =>
      _state == WebworkSettingsStorageState.locked && _onStartFresh != null;

  /// Replaces the locked container with fresh settings, keeping the old file
  /// beside it when [keepBackup] is set. Answers the backup's name, or null.
  Future<String?> startFresh({required bool keepBackup}) async {
    final run = _onStartFresh;
    if (!canStartFresh || run == null) {
      throw StateError('Only a locked settings container can be replaced.');
    }
    final kept = await run(keepBackup: keepBackup);
    _keptAs = kept;
    _state = WebworkSettingsStorageState.writable;
    notifyListeners();
    return kept;
  }
}

/// The explanation the Settings area leads with when its edits cannot be kept.
///
/// Absent when there is no status (a build that says nothing) and when the
/// container is writable — except straight after a start-fresh that kept the
/// old file, when it says where that went.
class WebworkSettingsStorageBanner extends StatelessWidget {
  const WebworkSettingsStorageBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final status = WebworkAppState.of(context).settingsStorage;
    if (status == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: status,
      builder: (context, _) => _banner(context, status),
    );
  }

  Widget _banner(BuildContext context, WebworkSettingsStorageStatus status) {
    final theme = Theme.of(context);
    final (String title, String body, bool warning) = switch (status.state) {
      WebworkSettingsStorageState.writable =>
        status.keptAs == null
            ? ('', '', false)
            : (
                'Started with fresh settings',
                'The settings file this device could not open was kept as '
                    '${status.keptAs}. If the keychain comes back, that file '
                    'opens again.',
                false,
              ),
      WebworkSettingsStorageState.keyPending => (
        'Settings are not being saved yet',
        'This device has no settings key yet, and settings are only ever '
            'stored encrypted. Changes you make apply now and last until '
            'Webwork closes. This normally lasts only a moment while Webwork '
            'starts; if it stays, the system keychain could not provide a '
            'key.',
        true,
      ),
      WebworkSettingsStorageState.notPersisted => (
        'This browser version does not save settings',
        'Settings are stored only in an encrypted file, and that format '
            'cannot run in a browser. Changes you make apply until this tab '
            'is closed. The desktop app saves them.',
        false,
      ),
      WebworkSettingsStorageState.locked => (
        'Your settings could not be opened',
        'This device\'s settings key no longer matches your settings file — '
            'usually because the system keychain was reset or the profile '
            'moved to another machine. Webwork is running on its defaults, '
            'and changes here cannot be saved. Your documents are '
            'unaffected: they have their own keys.\n\n'
            'To get your settings back, restore the keychain (for example '
            'from a backup) and restart Webwork. If that is not possible, '
            'you can start with fresh settings.',
        true,
      ),
      WebworkSettingsStorageState.unreadable => (
        'Your settings could not be read',
        'The settings file on this device could not be read, so Webwork is '
            'running on its defaults and changes here cannot be saved. Your '
            'documents are unaffected.',
        true,
      ),
    };
    if (title.isEmpty) return const SizedBox.shrink();
    final colour = warning
        ? theme.colorScheme.errorContainer
        : theme.colorScheme.surfaceContainerHighest;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: DecoratedBox(
        key: Key('webwork-settings-storage-${status.state.name}'),
        decoration: BoxDecoration(
          color: colour,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    warning ? Icons.warning_amber_outlined : Icons.info_outline,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(title, style: theme.textTheme.labelLarge),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(body, style: theme.textTheme.bodySmall),
              if (status.location != null &&
                  status.state != WebworkSettingsStorageState.notPersisted) ...[
                const SizedBox(height: 6),
                SelectableText(
                  status.location!,
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (status.canStartFresh) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  key: const Key('webwork-settings-start-fresh'),
                  onPressed: () => _confirmStartFresh(context, status),
                  child: const Text('Start with fresh settings…'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The confirmation, which is also where the backup is chosen. Keeping it is
/// the default: the file can open again the day the keychain comes back.
Future<void> _confirmStartFresh(
  BuildContext context,
  WebworkSettingsStorageStatus status,
) async {
  final keep = await showDialog<bool>(
    context: context,
    builder: (context) => const _StartFreshDialog(),
  );
  if (keep == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await status.startFresh(keepBackup: keep);
  } on Object catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text('Fresh settings could not be started: $error')),
    );
  }
}

class _StartFreshDialog extends StatefulWidget {
  const _StartFreshDialog();

  @override
  State<_StartFreshDialog> createState() => _StartFreshDialogState();
}

class _StartFreshDialogState extends State<_StartFreshDialog> {
  bool _keep = true;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('webwork-settings-start-fresh-dialog'),
    title: const Text('Start with fresh settings?'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'The settings file that cannot be opened is replaced by a new, '
          'empty one. Nothing in the old file is carried over: your '
          'storage locations, sign-in tokens, document keys and '
          'preferences start again from their defaults. Your documents '
          'are not touched.',
        ),
        CheckboxListTile(
          key: const Key('webwork-settings-start-fresh-keep'),
          contentPadding: EdgeInsets.zero,
          value: _keep,
          onChanged: (v) => setState(() => _keep = v ?? false),
          title: const Text('Keep a copy of the old settings file'),
          subtitle: const Text(
            'Renamed beside the new one, so it can still be opened if the '
            'keychain is restored. Without it, the old settings are gone '
            'for good.',
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        key: const Key('webwork-settings-start-fresh-cancel'),
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('webwork-settings-start-fresh-confirm'),
        onPressed: () => Navigator.pop(context, _keep),
        child: const Text('Start fresh'),
      ),
    ],
  );
}
