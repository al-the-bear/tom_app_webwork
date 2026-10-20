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
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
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
}) => showDialog<String>(
  context: context,
  builder: (context) => _LocatorDialog(
    title: title,
    initial: initial,
    note: note,
    hint: 'github:owner/repo@branch/path/doc.webwork',
    problem: (value) {
      try {
        TomGitHubLocator.parse(value);
      } on FormatException catch (e) {
        return e.message;
      }
      return null;
    },
  ),
);

/// Asks for a **place** on GitHub — `github:owner/repo[@branch][/folder]`,
/// no document — for the Settings area's Add (D4 §5); null when cancelled.
///
/// The same dialog as [showWebworkGitHubLocatorDialog] with the grammar of
/// [webworkGitHubPlaceLocation] behind it, and one refusal of its own: text
/// ending in a document extension names a document, which is the one thing
/// a location is not — the folder it sits in is.
Future<TomStorageLocation?> showWebworkGitHubPlaceDialog(
  BuildContext context, {
  required String title,
  String? note,
}) async {
  final value = await showDialog<String>(
    context: context,
    builder: (context) => _LocatorDialog(
      title: title,
      initial: 'github:',
      note: note,
      hint: 'github:owner/repo/folder',
      problem: (value) {
        if (webworkGitHubPlaceLocation(value) == null) {
          return 'A place on GitHub is "github:owner/repo", optionally with '
              'a branch ("@main") and a folder inside the repository.';
        }
        if (_namesDocument(value)) {
          return 'That names a document. A location is the repository or '
              'the folder it is in.';
        }
        return null;
      },
    ),
  );
  return value == null ? null : webworkGitHubPlaceLocation(value);
}

bool _namesDocument(String value) {
  try {
    WebworkDocumentFormat.fromLocator(value.trim());
  } on FormatException {
    return false;
  }
  return true;
}

/// The location a place `github:owner/repo[@branch][/folder]` registers,
/// on the terms [webworkGitHubFolderLocation] registers a document's folder:
/// the locator without the branch, named `owner/repo[/folder]`. Null when
/// the text names no place — no owner, no repository, an empty segment.
///
/// A branch is accepted and dropped, as it is for a document's folder: the
/// group names places, and the branch is the storage backend's business.
TomStorageLocation? webworkGitHubPlaceLocation(String place) {
  var text = place.trim();
  if (!text.startsWith(TomGitHubLocator.scheme)) return null;
  text = text.substring(TomGitHubLocator.scheme.length);
  while (text.endsWith('/')) {
    text = text.substring(0, text.length - 1);
  }
  final segments = text.split('/');
  if (segments.length < 2 || segments.any((s) => s.isEmpty)) return null;
  final owner = segments[0];
  final repoAndBranch = segments[1];
  final at = repoAndBranch.indexOf('@');
  final repo = at < 0 ? repoAndBranch : repoAndBranch.substring(0, at);
  if (repo.isEmpty || (at >= 0 && at == repoAndBranch.length - 1)) {
    return null;
  }
  final folder = segments.sublist(2).join('/');
  final repository = '$owner/$repo';
  return TomStorageLocation(
    displayName: folder.isEmpty ? repository : '$repository/$folder',
    locator: 'github:$repository${folder.isEmpty ? '' : '/$folder'}',
  );
}

/// The location [locator]'s document registers: the folder it sits in inside
/// its repository, or the repository itself for a document at its root. Null
/// for a locator that does not parse — the group is a convenience, and the
/// command already succeeded or failed on its own terms.
TomStorageLocation? webworkGitHubFolderLocation(String locator) {
  final TomGitHubLocator parsed;
  try {
    parsed = TomGitHubLocator.parse(locator);
  } on FormatException {
    return null;
  }
  final segments = parsed.path.split('/');
  final folder = segments.length <= 1
      ? ''
      : segments.sublist(0, segments.length - 1).join('/');
  final repo = '${parsed.owner}/${parsed.repo}';
  return TomStorageLocation(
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
  final String hint;

  /// Why [initial]-style text is refused, or null to accept it.
  final String? Function(String value) problem;

  const _LocatorDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.problem,
    this.note,
  });

  @override
  State<_LocatorDialog> createState() => _LocatorDialogState();
}

class _LocatorDialogState extends State<_LocatorDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    final problem = widget.problem(value);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('webwork-github-locator-dialog'),
    // A phone in landscape is shorter than the field and its note; the
    // dialog scrolls rather than overflows (woneqrc7).
    scrollable: true,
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
            hintText: widget.hint,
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
