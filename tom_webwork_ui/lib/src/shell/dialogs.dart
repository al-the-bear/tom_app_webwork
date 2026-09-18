/// Every dialog here is built [AlertDialog.scrollable].
///
/// D4 §2.4 makes a phone a supported configuration, and a phone in landscape
/// gives a dialog about 260 px of content height. None of these contents is
/// bounded by anything the dialog controls — a locator is as long as the user's
/// repository path, the strip warning lists one line per password section, a
/// text field grows with the platform's text scale. `scrollable` is what makes
/// "taller than the viewport" a scroll instead of an overflow, and it is set on
/// all of them rather than on the ones that happened to fail, because which one
/// overflows next is a property of the user's data, not of this file.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// `WebworkKeyMaterial` is a kdbx-side type: the W11 prompt's whole output is
// something that becomes `Credentials`.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

/// Result of the create-document dialog (spec_app_shell §4.1, W10).
class WebworkCreateRequest {
  final String title;
  final WebworkDocumentFormat format;

  const WebworkCreateRequest({required this.title, required this.format});
}

/// Result of the key-prompt dialog (spec_app_shell §4.2, W11).
class WebworkKeyRequest {
  final WebworkKeyMaterial material;

  /// The "remember for this file" checkbox — persist the override (P8).
  final bool remember;

  const WebworkKeyRequest({required this.material, required this.remember});
}

/// How the user resolved a close/quit with unsaved changes.
enum WebworkDirtyChoice { save, discard, cancel }

/// The create-document dialog (W10): title + serialization format.
Future<WebworkCreateRequest?> showWebworkCreateDialog(BuildContext context) {
  return showDialog<WebworkCreateRequest>(
    context: context,
    builder: (context) => const _CreateDialog(),
  );
}

class _CreateDialog extends StatefulWidget {
  const _CreateDialog();

  @override
  State<_CreateDialog> createState() => _CreateDialogState();
}

class _CreateDialogState extends State<_CreateDialog> {
  final _title = TextEditingController(text: 'Untitled');
  WebworkDocumentFormat _format = WebworkDocumentFormat.folderBundle;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('New document'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('webwork-create-title'),
            controller: _title,
            decoration: const InputDecoration(labelText: 'Title'),
            autofocus: true,
          ),
          const SizedBox(height: 12),
          DropdownButton<WebworkDocumentFormat>(
            key: const Key('webwork-create-format'),
            isExpanded: true,
            value: _format,
            items: [
              for (final f in WebworkDocumentFormat.values)
                DropdownMenuItem(
                  value: f,
                  child: Text(_label(f)),
                ),
            ],
            onChanged: (v) => setState(() => _format = v!),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-create-confirm'),
          onPressed: () => Navigator.pop(
            context,
            WebworkCreateRequest(
              title: _title.text.trim().isEmpty ? 'Untitled' : _title.text.trim(),
              format: _format,
            ),
          ),
          child: const Text('Create'),
        ),
      ],
    );
  }

  static String _label(WebworkDocumentFormat f) => switch (f) {
        WebworkDocumentFormat.folderBundle =>
          'Folder bundle (.webwork/) — plaintext',
        WebworkDocumentFormat.zipBundle =>
          'ZIP bundle (.webwork.zip) — plaintext',
        WebworkDocumentFormat.kdbx =>
          'Encrypted KDBX (.webwork.kdbx) — passwords',
      };
}

/// The key-prompt dialog (W11): passphrase and/or key file, remember checkbox.
Future<WebworkKeyRequest?> showWebworkKeyDialog(
  BuildContext context, {
  required String locator,
  required String reason,
}) {
  return showDialog<WebworkKeyRequest>(
    context: context,
    builder: (context) => _KeyDialog(locator: locator, reason: reason),
  );
}

class _KeyDialog extends StatefulWidget {
  final String locator;
  final String reason;

  const _KeyDialog({required this.locator, required this.reason});

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _passphrase = TextEditingController();
  bool _remember = true;
  bool _obscure = true;

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Enter key'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.locator,
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text(widget.reason,
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          TextField(
            key: const Key('webwork-key-passphrase'),
            controller: _passphrase,
            obscureText: _obscure,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Passphrase',
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            onSubmitted: (_) => _submit(context),
          ),
          CheckboxListTile(
            key: const Key('webwork-key-remember'),
            contentPadding: EdgeInsets.zero,
            value: _remember,
            onChanged: (v) => setState(() => _remember = v ?? false),
            title: const Text('Remember for this file'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-key-confirm'),
          onPressed: () => _submit(context),
          child: const Text('Unlock'),
        ),
      ],
    );
  }

  void _submit(BuildContext context) {
    final material = WebworkKeyMaterial(passphrase: _passphrase.text);
    if (material.isEmpty) return;
    Navigator.pop(
      context,
      WebworkKeyRequest(material: material, remember: _remember),
    );
  }
}

/// The password-strip warning dialog (W13): shown before a plaintext save that
/// drops password sections. Returns true to proceed.
/// Lists what the serializer reported **after** a save that has already
/// happened (`woneprpc50`).
///
/// Not a choice, unlike [showWebworkStripWarning] — the write is done, so the
/// only honest actions are "I have read this". It is still a dialog rather than
/// a snack bar: what it reports is data the saved copy does not contain, and a
/// transient the user may not be looking at is the wrong weight for that.
///
/// It is shown only for warnings the pre-save dialog did NOT already make — see
/// `webworkUnreportedSaveWarnings`. Repeating a list the user has just agreed
/// to is how a dialog becomes one that is dismissed unread, which would cost
/// exactly the warning this exists to deliver.
Future<void> showWebworkSaveWarnings(
  BuildContext context,
  List<String> warnings,
) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('webwork-save-warnings'),
        scrollable: true,
        title: const Text('Saved, with changes to the saved copy'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'The document was written, but the serializer could not take '
                'everything it was given:',
              ),
              const SizedBox(height: 8),
              for (final w in warnings)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('• $w',
                      style: Theme.of(context).textTheme.bodySmall),
                ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            key: const Key('webwork-save-warnings-ok'),
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );

Future<bool> showWebworkStripWarning(
  BuildContext context,
  List<String> warnings,
) async {
  final proceed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Password sections will be stripped'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This format cannot store passwords. The following sections will '
              'be removed from the saved copy:',
            ),
            const SizedBox(height: 8),
            for (final w in warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('• $w',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Save anyway'),
        ),
      ],
    ),
  );
  return proceed ?? false;
}

/// The close-with-unsaved-changes dialog.
Future<WebworkDirtyChoice> showWebworkDirtyDialog(
  BuildContext context,
  String locator,
) async {
  final choice = await showDialog<WebworkDirtyChoice>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Unsaved changes'),
      content: Text('"$locator" has unsaved changes.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, WebworkDirtyChoice.cancel),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, WebworkDirtyChoice.discard),
          child: const Text('Discard'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, WebworkDirtyChoice.save),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  return choice ?? WebworkDirtyChoice.cancel;
}
