/// The access-token half of a storage command: ask for a token when the
/// backend has none, or when it refused the one it had (D3 §1.2 `tokens`).
///
/// The P8 key flow's twin. A command that reaches a remote — opening a
/// document on GitHub, creating one there, saving to it — meets
/// [WebworkTokenRequiredException] when no token is held for the host and
/// [WebworkTokenRejectedException] when the service refused the one held. Both
/// have the same answer, which is to ask, keep the answer, and try again; a
/// failure report would only tell the user that something they cannot fix
/// from the report went wrong.
///
/// Where the token is kept is the composition root's business
/// ([WebworkAppState.storeToken]): the desktop root writes it into the
/// settings container and keeps it for the session either way, the browser
/// root keeps it for the session only. A root that binds no store gets no
/// prompt, and the command reports the missing token as a refusal.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';

/// Runs [action], asking for a token and retrying while the backend needs one.
///
/// Null when the user declined the prompt.
Future<T?> withWebworkTokenFlow<T>(
  BuildContext context,
  Future<T> Function() action,
) async {
  final app = WebworkAppState.of(context);
  while (true) {
    final String host;
    final bool rejected;
    try {
      return await action();
    } on WebworkTokenRequiredException catch (e) {
      if (app.storeToken == null) rethrow;
      host = e.host;
      rejected = false;
    } on WebworkTokenRejectedException catch (e) {
      if (app.storeToken == null) rethrow;
      host = e.host;
      rejected = true;
    }
    if (!context.mounted) return null;
    final token = await showDialog<WebworkToken>(
      context: context,
      builder: (context) => _TokenPrompt(host: host, rejected: rejected),
    );
    if (token == null) return null;
    await app.storeToken!(token);
  }
}

class _TokenPrompt extends StatefulWidget {
  const _TokenPrompt({required this.host, required this.rejected});

  final String host;
  final bool rejected;

  @override
  State<_TokenPrompt> createState() => _TokenPromptState();
}

class _TokenPromptState extends State<_TokenPrompt> {
  final _secret = TextEditingController();
  final _account = TextEditingController();

  @override
  void dispose() {
    _secret.dispose();
    _account.dispose();
    super.dispose();
  }

  void _submit() {
    final secret = _secret.text.trim();
    if (secret.isEmpty) return;
    final account = _account.text.trim();
    Navigator.pop(
      context,
      WebworkToken(
        host: widget.host,
        secret: secret,
        account: account.isEmpty ? null : account,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const Key('webwork-token-prompt'),
        title: Text(widget.rejected
            ? '${widget.host} refused the access token'
            : 'Access token for ${widget.host}'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.rejected
                  ? 'The token held for ${widget.host} was refused — it may '
                      'have expired or been revoked. Enter a new one to try '
                      'again.'
                  : 'Documents on ${widget.host} are read and written with a '
                      'personal access token that can read and write the '
                      'repository\'s contents.'),
              const SizedBox(height: 12),
              TextField(
                key: const Key('webwork-token-secret'),
                controller: _secret,
                autofocus: true,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Token'),
                onSubmitted: (_) => _submit(),
              ),
              TextField(
                key: const Key('webwork-token-account'),
                controller: _account,
                decoration: const InputDecoration(
                  labelText: 'Account (optional)',
                ),
                onSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('webwork-token-cancel'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-token-confirm'),
            onPressed: _submit,
            child: const Text('Use this token'),
          ),
        ],
      );
}
