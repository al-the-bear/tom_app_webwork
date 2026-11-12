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
/// * **key unavailable** — desktop: the §1.4 bootstrap asked the device's
///   secret store and it could not answer (a locked or denied keychain, a
///   missing entitlement, a channel that errored), so the session runs on
///   in-memory settings. Recoverable by unlocking or restoring the store and
///   pressing "Try again", which re-runs the bootstrap (woneqrb9);
/// * **passphrase required** — the browser root: its settings container is
///   in browser storage under a passphrase typed once per session (D3 §1.4's
///   web rule, there being no platform secret store), and until it is typed
///   nothing is kept. Offers "Unlock…", which also chooses the passphrase the
///   first time, and from it a confirmed start-fresh under a new passphrase
///   for one that is forgotten;
/// * **locked** — a key exists and the file refuses it, almost always a wiped
///   or moved keychain. Recoverable by restoring the keychain; otherwise the
///   only way forward is fresh settings, which this offers, confirmed, with the
///   choice of keeping the old file beside it;
/// * **unreadable** — the file could not be read at all.
library;

import 'package:flutter/material.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import '../app_state.dart';

/// Where the settings container stands this session.
enum WebworkSettingsStorageState {
  writable,
  keyPending,
  keyUnavailable,
  passphraseRequired,
  locked,
  unreadable,
}

/// The settings container's state, as the shell shows it.
///
/// A composition root owns the container and sets [state] once it has tried
/// to open it; the shell only reads it — and, for a locked container, asks the
/// root to start fresh through the [onStartFresh] it was given, which is the
/// only path in the product that removes a settings container; and, for a
/// secret store that could not be asked, asks the root to run its bootstrap
/// again through [onRetry].
class WebworkSettingsStorageStatus extends ChangeNotifier {
  WebworkSettingsStorageStatus({
    WebworkSettingsStorageState state = WebworkSettingsStorageState.writable,
    this.location,
    Future<String?> Function({required bool keepBackup})? onStartFresh,
    Future<WebworkSettingsStorageState> Function()? onRetry,
    Future<bool> Function(String passphrase)? onUnlock,
    Future<bool> Function()? passphraseExists,
    Future<String?> Function(String passphrase, {required bool keepBackup})?
        onReplacePassphrase,
  }) : _state = state,
       _onReplacePassphrase = onReplacePassphrase,
       _onStartFresh = onStartFresh,
       _onRetry = onRetry,
       _onUnlock = onUnlock,
       _passphraseExists = passphraseExists;

  WebworkSettingsStorageState _state;

  /// Where the container is, for a reader who wants to find the file.
  final String? location;

  final Future<String?> Function({required bool keepBackup})? _onStartFresh;

  /// The root's bootstrap, run again; answers the state it left the container
  /// in. Answered rather than set by the root, so the status is the one place
  /// the state changes and the banner's listener sees every change.
  final Future<WebworkSettingsStorageState> Function()? _onRetry;

  /// The root's passphrase unlock (the browser's D3 §1.4): answers whether
  /// the passphrase opened the container — or created it, on a first visit.
  final Future<bool> Function(String passphrase)? _onUnlock;

  /// Whether the container exists yet, so the dialog asks for the passphrase
  /// rather than offering to choose one. Null where the root cannot tell.
  final Future<bool> Function()? _passphraseExists;

  /// The forgotten-passphrase way out: fresh settings under a new passphrase,
  /// the old container kept beside them when asked. Answers the backup's name.
  final Future<String?> Function(String passphrase, {required bool keepBackup})?
      _onReplacePassphrase;

  /// Whether a [retry] is in flight, so the banner can disable the button
  /// rather than queue a second bootstrap behind the first.
  bool get retrying => _retrying;
  bool _retrying = false;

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

  /// Offered only while the secret store could not be asked, and only where
  /// the root can ask it again.
  bool get canRetry =>
      _state == WebworkSettingsStorageState.keyUnavailable && _onRetry != null;

  /// Offered while the container waits for its passphrase, and only where the
  /// root takes one.
  bool get canUnlock =>
      _state == WebworkSettingsStorageState.passphraseRequired &&
      _onUnlock != null;

  /// Whether a passphrase has been chosen before — the container exists — so
  /// the dialog asks for it instead of asking to choose one. Answers true when
  /// the root cannot tell: asking for an existing passphrase is the safer
  /// mistake, since choosing one would never be refused.
  Future<bool> passphraseExists() async =>
      await _passphraseExists?.call() ?? true;

  /// Offered beside [canUnlock] where the root can replace a container whose
  /// passphrase is forgotten.
  bool get canReplacePassphrase => canUnlock && _onReplacePassphrase != null;

  /// Fresh settings under [passphrase] in place of a container no passphrase
  /// typed this session opens, keeping the old one beside them when
  /// [keepBackup] is set. Answers the backup's name, or null.
  Future<String?> replacePassphrase(
    String passphrase, {
    required bool keepBackup,
  }) async {
    final run = _onReplacePassphrase;
    if (!canReplacePassphrase || run == null) {
      throw StateError('These settings do not take a passphrase.');
    }
    final kept = await run(passphrase, keepBackup: keepBackup);
    _keptAs = kept;
    state = WebworkSettingsStorageState.writable;
    notifyListeners();
    return kept;
  }

  /// Hands [passphrase] to the root; answers whether it opened the settings.
  /// The state becomes writable when it did and stays passphrase-required
  /// when it did not.
  Future<bool> unlock(String passphrase) async {
    final run = _onUnlock;
    if (!canUnlock || run == null) {
      throw StateError('These settings do not take a passphrase.');
    }
    final opened = await run(passphrase);
    state = opened
        ? WebworkSettingsStorageState.writable
        : WebworkSettingsStorageState.passphraseRequired;
    return opened;
  }

  /// Runs the root's bootstrap again and adopts the state it reports —
  /// writable when the store now answers and the key opens the file, locked or
  /// unreadable when the store answers but the container does not, and
  /// unchanged when the store still cannot be asked. Answers the new state.
  Future<WebworkSettingsStorageState> retry() async {
    final run = _onRetry;
    if (!canRetry || run == null) {
      throw StateError(
        'Only a settings key the secret store could not provide can be '
        'asked for again.',
      );
    }
    _retrying = true;
    notifyListeners();
    try {
      _state = await run();
    } finally {
      _retrying = false;
      notifyListeners();
    }
    return _state;
  }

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
      WebworkSettingsStorageState.keyUnavailable => (
        'Settings are not being saved',
        'This device\'s secret store — the system keychain — could not be '
            'reached, so Webwork has no key for your settings file. Settings '
            'you change in this session apply now but are not saved, and a '
            'key you ask Webwork to remember is kept only until it closes. '
            'Your documents are unaffected: they have their own keys.\n\n'
            'Unlock or restore the keychain, then try again.',
        true,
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
      WebworkSettingsStorageState.passphraseRequired => (
        'Settings are locked for this session',
        'Your settings are kept in this browser, encrypted under a '
            'passphrase you type once per session; it is never stored. Until '
            'you unlock them, changes you make apply until this tab is closed '
            'and a token or key you enter is kept only for the tab. The first '
            'time, unlocking chooses the passphrase.',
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
              if (status.location != null) ...[
                const SizedBox(height: 6),
                SelectableText(
                  status.location!,
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (status.canUnlock) ...[
                const SizedBox(height: 8),
                FilledButton.tonal(
                  key: const Key('webwork-settings-unlock'),
                  onPressed: () => webworkUnlockSettings(context, status),
                  child: const Text('Unlock…'),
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
              if (status.canRetry) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  key: const Key('webwork-settings-retry-key'),
                  onPressed:
                      status.retrying ? null : () => _retry(context, status),
                  child: const Text('Try again'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks for the settings passphrase — or, on a first visit, has one chosen and
/// typed twice — and hands it to [status]. A refused passphrase keeps the
/// dialog open with the reason, so a mistyped one costs one more try and not
/// a trip back to the banner. Answers whether the settings opened.
Future<bool> webworkUnlockSettings(
  BuildContext context,
  WebworkSettingsStorageStatus status,
) async {
  final exists = await status.passphraseExists();
  if (!context.mounted) return false;
  final opened = await showDialog<bool>(
    context: context,
    builder: (context) =>
        _PassphraseDialog(status: status, choosing: !exists),
  );
  return opened ?? false;
}

class _PassphraseDialog extends StatefulWidget {
  final WebworkSettingsStorageStatus status;

  /// True on a first visit: the passphrase is being chosen, so it is typed
  /// twice and never refused.
  final bool choosing;

  const _PassphraseDialog({required this.status, required this.choosing});

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _passphrase = TextEditingController();
  final _again = TextEditingController();
  String? _error;
  bool _busy = false;

  /// Set once the user confirmed starting fresh: the dialog then chooses a
  /// new passphrase, and [_keepBackup] is what they chose for the old file.
  bool _replacing = false;
  bool _keepBackup = true;

  bool get _choosing => widget.choosing || _replacing;

  Future<void> _startFresh() async {
    final keep = await showDialog<bool>(
      context: context,
      builder: (context) => const _StartFreshDialog(forgottenPassphrase: true),
    );
    if (keep == null || !mounted) return;
    setState(() {
      _replacing = true;
      _keepBackup = keep;
      _error = null;
      _passphrase.clear();
      _again.clear();
    });
  }

  @override
  void dispose() {
    _passphrase.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final passphrase = _passphrase.text;
    if (passphrase.isEmpty) {
      setState(() => _error = 'Type a passphrase.');
      return;
    }
    if (_choosing && passphrase != _again.text) {
      setState(() => _error = 'The two passphrases differ.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final bool opened;
    try {
      if (_replacing) {
        await widget.status
            .replacePassphrase(passphrase, keepBackup: _keepBackup);
        opened = true;
      } else {
        opened = await widget.status.unlock(passphrase);
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Your settings could not be opened: $error';
      });
      return;
    }
    if (!mounted) return;
    if (opened) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _busy = false;
      _error = 'That passphrase does not open your settings.';
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('webwork-settings-passphrase-dialog'),
    title: Text(_replacing
        ? 'Choose a new settings passphrase'
        : _choosing
            ? 'Choose a settings passphrase'
            : 'Unlock your settings'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _replacing
              ? 'Fresh settings will be kept in this browser under this '
                  'passphrase. It is asked for once per session and never '
                  'stored.'
              : _choosing
              ? 'Your settings — sign-in tokens, document keys, locations, '
                  'preferences — will be kept in this browser, encrypted '
                  'under this passphrase. It is asked for once per session '
                  'and never stored; without it the settings cannot be '
                  'opened again.'
              : 'Type the passphrase your settings in this browser are '
                  'encrypted under. It is kept only until this tab closes.',
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('webwork-settings-passphrase'),
          controller: _passphrase,
          obscureText: true,
          autofocus: true,
          enabled: !_busy,
          decoration: const InputDecoration(labelText: 'Passphrase'),
          onSubmitted: _choosing ? null : (_) => _submit(),
        ),
        if (_choosing)
          TextField(
            key: const Key('webwork-settings-passphrase-again'),
            controller: _again,
            obscureText: true,
            enabled: !_busy,
            decoration:
                const InputDecoration(labelText: 'The same passphrase again'),
            onSubmitted: (_) => _submit(),
          ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            key: const Key('webwork-settings-passphrase-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    ),
    actions: [
      if (!_choosing && widget.status.canReplacePassphrase)
        TextButton(
          key: const Key('webwork-settings-passphrase-forgotten'),
          onPressed: _busy ? null : _startFresh,
          child: const Text('Forgotten it? Start fresh…'),
        ),
      TextButton(
        key: const Key('webwork-settings-passphrase-cancel'),
        onPressed: _busy ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('webwork-settings-passphrase-submit'),
        onPressed: _busy ? null : _submit,
        child: Text(_choosing ? 'Choose' : 'Unlock'),
      ),
    ],
  );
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
    tomShowNotice(
      messenger,
      kind: 'settings-storage',
      message: 'Fresh settings could not be started: $error',
    );
  }
}

/// The banner's "Try again". A store that still cannot be asked leaves the
/// banner as it is, and that is said in a snack bar so the press is seen to
/// have done something; a store that answers changes the banner itself.
Future<void> _retry(
  BuildContext context,
  WebworkSettingsStorageStatus status,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final state = await status.retry();
    if (state == WebworkSettingsStorageState.keyUnavailable) {
      tomShowNotice(
        messenger,
        kind: 'settings-storage',
        key: const Key('webwork-settings-retry-key-still-unavailable'),
        message: 'The device\'s secret store still could not be reached. '
            'Settings are not being saved.',
      );
    }
  } on Object catch (error) {
    tomShowNotice(
      messenger,
      kind: 'settings-storage',
      message: 'The settings key could not be asked for: $error',
    );
  }
}

class _StartFreshDialog extends StatefulWidget {
  /// The browser's case: the old file is locked by a forgotten passphrase,
  /// not by a reset keychain, and only that passphrase could open a copy.
  final bool forgottenPassphrase;

  const _StartFreshDialog({this.forgottenPassphrase = false});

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
          subtitle: Text(
            widget.forgottenPassphrase
                ? 'Kept beside the new one, so it can still be opened if the '
                    'old passphrase comes back to you. Without it, the old '
                    'settings are gone for good.'
                : 'Renamed beside the new one, so it can still be opened if '
                    'the keychain is restored. Without it, the old settings '
                    'are gone for good.',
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
