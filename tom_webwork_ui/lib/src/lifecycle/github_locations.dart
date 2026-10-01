/// The GitHub half of a lifecycle command, shared by every root that reaches
/// the tier (D3 §2.3): naming a `github:` locator, and the repository folder a
/// document there registers in the D3 §1.2 `locations` group.
///
/// In the shell because both the desktop and the browser root ask the same
/// question the same way, and two copies of a dialog that validates a locator
/// are two grammars waiting to disagree. The validation is the locator parser
/// itself, so the dialog accepts exactly what the backend accepts.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Asks for a `github:owner/repo[@branch]/path` locator; null when cancelled.
///
/// [note] is the host's one line about what it can carry there — the browser
/// says plaintext bundles only.
Future<String?> showWebworkGitHubLocatorDialog(
  BuildContext context, {
  required String title,
  required String initial,
  String? note,
}) =>
    showDialog<String>(
      context: context,
      builder: (context) =>
          _LocatorDialog(title: title, initial: initial, note: note),
    );

/// The location [locator]'s document registers: the folder it sits in inside
/// its repository, or the repository itself for a document at its root. Null
/// for a locator that does not parse — the group is a convenience, and the
/// command already succeeded or failed on its own terms.
WebworkStorageLocation? webworkGitHubFolderLocation(String locator) {
  final WebworkGitHubLocator parsed;
  try {
    parsed = WebworkGitHubLocator.parse(locator);
  } on FormatException {
    return null;
  }
  final segments = parsed.path.split('/');
  final folder = segments.length <= 1
      ? ''
      : segments.sublist(0, segments.length - 1).join('/');
  final repo = '${parsed.owner}/${parsed.repo}';
  return WebworkStorageLocation(
    displayName: folder.isEmpty ? repo : '$repo/$folder',
    locator: 'github:$repo${folder.isEmpty ? '' : '/$folder'}',
  );
}

/// A document title as a file name — what a new document is called where it
/// is stored, before the format's extension.
String webworkDocumentSlug(String title) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) return 'untitled';
  return trimmed.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
}

class _LocatorDialog extends StatefulWidget {
  final String title;
  final String initial;
  final String? note;

  const _LocatorDialog({required this.title, required this.initial, this.note});

  @override
  State<_LocatorDialog> createState() => _LocatorDialogState();
}

class _LocatorDialogState extends State<_LocatorDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    try {
      WebworkGitHubLocator.parse(value);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const Key('webwork-github-locator-dialog'),
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('webwork-github-locator'),
              controller: _controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'GitHub locator',
                hintText: 'github:owner/repo@branch/path/doc.webwork',
                errorText: _error,
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (widget.note != null) ...[
              const SizedBox(height: 8),
              Text(widget.note!, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-github-locator-confirm'),
            onPressed: _submit,
            child: const Text('OK'),
          ),
        ],
      );
}
