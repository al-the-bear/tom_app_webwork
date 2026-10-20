/// D4 §5 / W15 — the "My settings" tab's secret-holding groups: Tokens and
/// Keys (D3 §1.2 `tokens`, `keys`).
///
/// **No value is ever displayed.** Both groups hold secrets (D3 §1.3), so the
/// sections list *that* something is held and for what — a host and account,
/// a key scope, a file — and offer set, replace and revoke. A replacement is
/// typed into an empty field; nothing here reads a secret back.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../../keys/key_controller.dart';
import '../../keys/key_fields.dart';
import '../../keys/token_keeper.dart';
import '../../keys/token_prompt.dart';
import '../app_state.dart';
import 'settings_scope.dart';

/// What a held secret is shown as: the fact of it, never its length.
const String webworkMaskedSecret = '••••••••';

/// Asks before a destructive removal; Cancel is the default action.
Future<bool> _confirm(
  BuildContext context, {
  required Key key,
  required String title,
  required String body,
  required String action,
}) async {
  final answer = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: key,
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          key: const Key('webwork-settings-confirm-cancel'),
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('webwork-settings-confirm'),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return answer ?? false;
}

// ── Tokens ───────────────────────────────────────────────────────────────────

/// "My settings" → Tokens: every host a credential is held for, masked, with
/// Replace and Revoke, and a way to add one before a command asks for it.
///
/// Absent when the build binds no token keeper.
class WebworkTokensSettingsSection extends StatelessWidget {
  const WebworkTokensSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final keeper = WebworkAppState.of(context).tokens;
    if (keeper == null) return const SizedBox.shrink();
    return _TokenList(keeper: keeper);
  }
}

class _TokenList extends StatefulWidget {
  final WebworkTokenKeeper keeper;

  const _TokenList({required this.keeper});

  @override
  State<_TokenList> createState() => _TokenListState();
}

class _TokenListState extends State<_TokenList> {
  late Future<List<TomTokenListing>> _listings =
      widget.keeper.listTokens();

  /// Null until a write ran; false when the last one was not recorded.
  bool? _persisted;

  void _reload(bool landed) {
    setState(() {
      _persisted = landed;
      _listings = widget.keeper.listTokens();
    });
  }

  Future<void> _set({String? host}) async {
    final token = await showWebworkTokenDialog(context, host: host);
    if (token == null) return;
    final landed = await widget.keeper.storeToken(token);
    if (!mounted) return;
    _reload(landed);
  }

  Future<void> _revoke(String host) async {
    final confirmed = await _confirm(
      context,
      key: const Key('webwork-settings-token-revoke-dialog'),
      title: 'Revoke the token for $host?',
      body: 'Webwork forgets it on this device and in your settings. '
          'Documents on $host will ask for a token again. The token itself '
          'stays valid at $host until you revoke it there.',
      action: 'Revoke',
    );
    if (!confirmed) return;
    final landed = await widget.keeper.revokeToken(host);
    if (!mounted) return;
    _reload(landed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: const Key('webwork-settings-tokens'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const WebworkSettingsHeading('Tokens'),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Text(
            widget.keeper.keepsBeyondSession
                ? 'Access tokens for remote hosts, kept encrypted in your '
                    'settings. A token is never shown again once it is set.'
                : 'Access tokens for remote hosts. This build has nowhere to '
                    'keep them, so they last until the tab is closed.',
            style: theme.textTheme.bodySmall,
          ),
        ),
        FutureBuilder<List<TomTokenListing>>(
          future: _listings,
          builder: (context, snapshot) {
            final listings = snapshot.data;
            if (listings == null) return const SizedBox(height: 8);
            if (listings.isEmpty) {
              return const ListTile(
                key: Key('webwork-settings-tokens-empty'),
                dense: true,
                subtitle: Text('No token is held.'),
              );
            }
            return Column(
              children: [
                for (final listing in listings)
                  ListTile(
                    key: Key('webwork-settings-token-${listing.host}'),
                    dense: true,
                    leading: const Icon(Icons.key_outlined, size: 18),
                    title: Text(listing.host, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      listing.account == null
                          ? webworkMaskedSecret
                          : '${listing.account}  $webworkMaskedSecret',
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Wrap(
                      children: [
                        IconButton(
                          key: Key(
                              'webwork-settings-token-replace-${listing.host}'),
                          tooltip: 'Replace',
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () => _set(host: listing.host),
                        ),
                        IconButton(
                          key: Key(
                              'webwork-settings-token-revoke-${listing.host}'),
                          tooltip: 'Revoke',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => _revoke(listing.host),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('webwork-settings-token-add'),
              onPressed: () => _set(),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add a token…'),
            ),
          ),
        ),
        if (_persisted == false && widget.keeper.keepsBeyondSession)
          ListTile(
            key: const Key('webwork-settings-tokens-unsaved'),
            dense: true,
            leading: Icon(
              Icons.warning_amber_outlined,
              color: theme.colorScheme.tertiary,
            ),
            title: const Text('Applied, but not saved'),
            subtitle: const Text(
              'The settings file needs a key. The change is in effect now and '
              'will be lost when the app restarts.',
            ),
          ),
        const Divider(height: 16),
      ],
    );
  }
}

// ── Keys ─────────────────────────────────────────────────────────────────────

/// "My settings" → Keys: the P8 default document key, the D11 §2.3
/// collaboration default key — a separate setting, so a folder's
/// collaboration file can use another key than the documents it annotates —
/// and the files with a key of their own.
///
/// Every editor here is `WebworkKeyFields`, the fields the W10/W11/W14 key
/// dialogs share: a key may be a passphrase, a key file, or both, and the
/// key file comes through the host's `WebworkKeyFilePicker` — where none is
/// bound, only the passphrase is offered. What is stored for a key file is
/// its path (D3 §1.3), which is also the one thing a row says about a held
/// key beside the fact of it.
///
/// Absent on a build that opens no encrypted document: a key it holds would
/// unlock nothing (the browser root registers no KDBX codec).
class WebworkKeysSettingsSection extends StatelessWidget {
  const WebworkKeysSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final opensEncrypted = app.lifecycle.store.codecs
        .any((codec) => codec.handles(WebworkDocumentFormat.kdbx));
    if (!opensEncrypted) return const SizedBox.shrink();
    return _KeyList(keys: app.keys);
  }
}

class _KeyList extends StatefulWidget {
  final WebworkKeyController keys;

  const _KeyList({required this.keys});

  @override
  State<_KeyList> createState() => _KeyListState();
}

class _KeyListState extends State<_KeyList> {
  late Future<WebworkKeyInventory> _inventory = widget.keys.inventory();

  void _reload() {
    setState(() {
      _inventory = widget.keys.inventory();
    });
  }

  Future<void> _setDocumentDefault() async {
    final material = await _showKeyDialog(
      context,
      title: 'Default document key',
      explanation: 'New encrypted documents are offered this key, and any '
          'encrypted document it opens opens without asking.',
    );
    if (material == null) return;
    await widget.keys.setDefaultKey(material);
    if (!mounted) return;
    _reload();
  }

  Future<void> _setCollaborationDefault() async {
    final material = await _showKeyDialog(
      context,
      title: 'Default collaboration key',
      explanation: 'Encrypted collaboration files — the comments and '
          'annotations beside your documents — open with this key instead '
          'of your document key.',
    );
    if (material == null) return;
    await widget.keys.setCollaborationDefaultKey(material);
    if (!mounted) return;
    _reload();
  }

  /// The per-file override editor: the same fields, kept by definition — the
  /// row is on the list of remembered keys.
  Future<void> _changeOverride(String locator) async {
    final material = await _showKeyDialog(
      context,
      title: 'Key for ${_fileName(locator)}',
      explanation: '$locator opens with this key instead of your default.',
    );
    if (material == null) return;
    await widget.keys.registerOverride(locator, material, remember: true);
    if (!mounted) return;
    _reload();
  }

  static String _fileName(String locator) {
    final cut = locator.lastIndexOf(RegExp(r'[/\\]'));
    return cut < 0 ? locator : locator.substring(cut + 1);
  }

  /// What a row says about a held key: that it is held, and the key file it
  /// names, if any (D3 §1.3 stores the path, so the path is not the secret).
  static String _describe(WebworkKeyShape shape) {
    final file = shape.keyFileName;
    if (file == null) return webworkMaskedSecret;
    return shape.hasPassphrase
        ? '$webworkMaskedSecret · key file $file'
        : 'Key file $file';
  }

  Future<void> _removeDocumentDefault() async {
    final confirmed = await _confirm(
      context,
      key: const Key('webwork-settings-key-remove-dialog'),
      title: 'Remove the default document key?',
      body: 'Encrypted documents it opened will ask for their key. The '
          'documents are unchanged.',
      action: 'Remove',
    );
    if (!confirmed) return;
    await widget.keys.clearDefaultKey();
    if (!mounted) return;
    _reload();
  }

  Future<void> _removeCollaborationDefault() async {
    final confirmed = await _confirm(
      context,
      key: const Key('webwork-settings-key-remove-dialog'),
      title: 'Remove the default collaboration key?',
      body: 'Collaboration files go back to opening with your document key.',
      action: 'Remove',
    );
    if (!confirmed) return;
    await widget.keys.clearCollaborationDefaultKey();
    if (!mounted) return;
    _reload();
  }

  Future<void> _removeOverride(String locator) async {
    final confirmed = await _confirm(
      context,
      key: const Key('webwork-settings-key-remove-dialog'),
      title: 'Remove the key for this file?',
      body: '$locator will ask for its key the next time it is opened.',
      action: 'Remove',
    );
    if (!confirmed) return;
    await widget.keys.forgetOverride(locator);
    if (!mounted) return;
    _reload();
  }

  Widget _defaultRow({
    required Key key,
    required String title,
    required WebworkKeyShape? shape,
    required String unsetText,
    required VoidCallback onSet,
    required VoidCallback onRemove,
    required String keyName,
  }) {
    final isSet = shape != null;
    return ListTile(
        key: key,
        dense: true,
        title: Text(title),
        subtitle: Text(
          isSet ? _describe(shape) : unsetText,
          key: Key('webwork-settings-key-$keyName-shape'),
        ),
        trailing: Wrap(
          children: [
            TextButton(
              key: Key('webwork-settings-key-set-$keyName'),
              onPressed: onSet,
              child: Text(isSet ? 'Change' : 'Set'),
            ),
            if (isSet)
              IconButton(
                key: Key('webwork-settings-key-remove-$keyName'),
                tooltip: 'Remove',
                icon: const Icon(Icons.close, size: 18),
                onPressed: onRemove,
              ),
          ],
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<WebworkKeyInventory>(
      future: _inventory,
      builder: (context, snapshot) {
        final inventory = snapshot.data;
        return Column(
          key: const Key('webwork-settings-keys'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const WebworkSettingsHeading('Keys'),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Text(
                'Keys for encrypted documents, kept encrypted in your '
                'settings. A key is never shown again once it is set.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            if (inventory != null) ...[
              _defaultRow(
                key: const Key('webwork-settings-key-documents'),
                title: 'Default document key',
                shape: inventory.documentDefault,
                unsetText: 'Not set',
                onSet: _setDocumentDefault,
                onRemove: _removeDocumentDefault,
                keyName: 'documents',
              ),
              _defaultRow(
                key: const Key('webwork-settings-key-collaboration'),
                title: 'Default collaboration key',
                shape: inventory.collaborationDefault,
                unsetText: 'Not set — collaboration files use your document '
                    'key',
                onSet: _setCollaborationDefault,
                onRemove: _removeCollaborationDefault,
                keyName: 'collaboration',
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text('Files with their own key',
                    style: theme.textTheme.labelMedium),
              ),
              if (inventory.overriddenLocators.isEmpty)
                const ListTile(
                  key: Key('webwork-settings-key-overrides-empty'),
                  dense: true,
                  subtitle: Text(
                    'None. A key you ask to remember when opening a file is '
                    'listed here.',
                  ),
                ),
              for (final MapEntry(key: locator, value: shape)
                  in inventory.overrides.entries)
                ListTile(
                  key: Key('webwork-settings-key-override-$locator'),
                  dense: true,
                  title: Text(locator, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    _describe(shape),
                    key: Key('webwork-settings-key-override-$locator-shape'),
                  ),
                  trailing: Wrap(
                    children: [
                      TextButton(
                        key: Key(
                            'webwork-settings-key-override-change-$locator'),
                        onPressed: () => _changeOverride(locator),
                        child: const Text('Change'),
                      ),
                      IconButton(
                        key: Key(
                            'webwork-settings-key-override-remove-$locator'),
                        tooltip: 'Remove',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => _removeOverride(locator),
                      ),
                    ],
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

/// Asks for a key — a passphrase, a key file through the host's picker, or
/// both — with the passphrase typed twice: what is set here is the key a
/// document is encrypted with or opened by, and a typo in it is a document
/// nobody can open.
///
/// The picker is the one the host behind [context] offers; the dialog's own
/// route sits above the app scope, so it is found here and handed down with
/// the context it was opened from.
Future<TomKeyMaterial?> _showKeyDialog(
  BuildContext context, {
  required String title,
  required String explanation,
}) {
  final keyFiles = webworkKeyFilePickerOf(context);
  return showDialog<TomKeyMaterial>(
    context: context,
    builder: (_) => _KeyDialog(
      title: title,
      explanation: explanation,
      keyFiles: keyFiles,
      pickerContext: context,
    ),
  );
}

class _KeyDialog extends StatefulWidget {
  final String title;
  final String explanation;
  final WebworkKeyFilePicker? keyFiles;
  final BuildContext pickerContext;

  const _KeyDialog({
    required this.title,
    required this.explanation,
    required this.keyFiles,
    required this.pickerContext,
  });

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _fields = WebworkKeyStepController();
  final _repeat = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _fields.dispose();
    _repeat.dispose();
    super.dispose();
  }

  void _submit() {
    // The repeat is checked by the fields controller against what was typed,
    // so this shell surface never reads the material's secret accessor (S15,
    // WONEQR58-3e).
    if (!_fields.repeatMatches(_repeat.text)) {
      setState(() => _problem = 'The two passphrases differ.');
      return;
    }
    final material = _fields.material;
    if (!material.isResolvable) {
      setState(() => _problem = widget.keyFiles == null
          ? 'Enter a passphrase.'
          : 'Enter a passphrase or choose a key file.');
      return;
    }
    Navigator.pop(context, material);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('webwork-settings-key-dialog'),
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.explanation),
          WebworkKeyFields(
            controller: _fields,
            keyPrefix: 'webwork-settings-key',
            keyFiles: widget.keyFiles,
            pickerContext: widget.pickerContext,
            offersRemember: false,
            autofocus: true,
            onSubmitted: _submit,
          ),
          TextField(
            key: const Key('webwork-settings-key-repeat'),
            controller: _repeat,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Passphrase again'),
            onSubmitted: (_) => _submit(),
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _problem!,
                key: const Key('webwork-settings-key-problem'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('webwork-settings-key-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-settings-key-confirm'),
          onPressed: _submit,
          child: const Text('Set key'),
        ),
      ],
    );
  }
}
