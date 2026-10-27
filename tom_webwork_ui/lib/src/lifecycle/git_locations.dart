/// The git half of a lifecycle command, shared by every root that reaches the
/// tier (D3 §2.5): naming a `git:` locator, and the folder a document there
/// registers in the D3 §1.2 `locations` group.
///
/// A git locator is `git:<repository>[#<branch>]::<path>`, which nobody
/// should have to type: the dialog asks for its three parts and builds it,
/// and the validation is the locator parser itself, so the dialog accepts
/// exactly what the backend accepts.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// What [showWebworkGitLocatorDialog] asks for: a document, or a place.
enum WebworkGitLocatorKind {
  /// A document — the path must name one.
  document,

  /// A place: the repository, or a folder in it.
  place,
}

/// Asks for a document in a git repository and answers its `git:` locator;
/// null when cancelled.
///
/// [initial] fills the fields: a `git:` locator, complete or a prefix of one
/// (`git:<repository>[#<branch>]::[folder/]`). With [fixedRepository] the
/// repository is shown and not edited — a folder the host's directory dialog
/// already chose. [remoteProblem] lets a host refuse a repository it cannot
/// reach (the browser and `github.com`); [note] is the host's one line about
/// what it can carry there.
Future<String?> showWebworkGitLocatorDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  bool fixedRepository = false,
  WebworkGitLocatorKind kind = WebworkGitLocatorKind.document,
  String? Function(Uri repository)? remoteProblem,
  String? note,
}) => showDialog<String>(
  context: context,
  builder: (context) => _GitLocatorDialog(
    title: title,
    initial: initial,
    fixedRepository: fixedRepository,
    kind: kind,
    remoteProblem: remoteProblem,
    note: note,
  ),
);

/// Asks for a **place** in a git repository — the repository, or a folder in
/// it — for the Settings area's Add (D4 §5); null when cancelled.
Future<TomStorageLocation?> showWebworkGitPlaceDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  bool fixedRepository = false,
  String? Function(Uri repository)? remoteProblem,
  String? note,
}) async {
  final locator = await showWebworkGitLocatorDialog(
    context,
    title: title,
    initial: initial,
    fixedRepository: fixedRepository,
    kind: WebworkGitLocatorKind.place,
    remoteProblem: remoteProblem,
    note: note,
  );
  return locator == null ? null : webworkGitPlaceLocation(locator);
}

/// The location the place [locator] names — a repository, or a folder in
/// one — named the way a person says it: the repository's host and path (a
/// server's) or folder name (one on this device), then the branch and the
/// folder. Null when [locator] is not a git locator.
///
/// The branch is **kept**, unlike a GitHub location's: in a repository on
/// this device the branch `HEAD` names is the one checked out, which Webwork
/// reads and never writes, so the branch a person chose to save to is part
/// of where their documents are.
TomStorageLocation? webworkGitPlaceLocation(String locator) {
  final TomGitLocator parsed;
  try {
    parsed = TomGitLocator.parse(locator);
  } on FormatException {
    return null;
  }
  final folder = _trimmed(parsed.path);
  final place = TomGitLocator(
    remote: parsed.remote,
    branch: parsed.branch,
    path: folder,
  );
  final name = [
    webworkGitRepositoryName(parsed.remote),
    if (parsed.branch != null) '(${parsed.branch})',
  ].join(' ');
  return TomStorageLocation(
    displayName: folder.isEmpty ? name : '$name/$folder',
    locator: place.toString(),
  );
}

/// The location [locator]'s document registers: the folder it sits in inside
/// its repository, on its branch. Null for a locator that does not parse.
TomStorageLocation? webworkGitFolderLocation(String locator) {
  final parts = webworkGitLocatorParts(locator);
  if (parts == null) return null;
  final cut = parts.path.lastIndexOf('/');
  return webworkGitPlaceLocation(
    '${parts.repository}::${cut < 0 ? '' : parts.path.substring(0, cut)}',
  );
}

String _trimmed(String path) {
  var text = path;
  while (text.endsWith('/')) {
    text = text.substring(0, text.length - 1);
  }
  while (text.startsWith('/')) {
    text = text.substring(1);
  }
  return text;
}

/// The three parts of [initial], as far as it has them.
({String repository, String branch, String path}) _partsOf(String initial) {
  final parts = webworkGitLocatorParts(initial);
  final text =
      parts?.repository ??
      (initial.startsWith(TomGitLocator.scheme) ? initial : '');
  var repository = text.startsWith(TomGitLocator.scheme)
      ? text.substring(TomGitLocator.scheme.length)
      : text;
  var branch = '';
  final hash = repository.indexOf('#');
  if (hash >= 0) {
    branch = repository.substring(hash + 1);
    repository = repository.substring(0, hash);
  }
  return (repository: repository, branch: branch, path: parts?.path ?? '');
}

class _GitLocatorDialog extends StatefulWidget {
  final String title;
  final String initial;
  final bool fixedRepository;
  final WebworkGitLocatorKind kind;
  final String? Function(Uri repository)? remoteProblem;
  final String? note;

  const _GitLocatorDialog({
    required this.title,
    required this.initial,
    required this.fixedRepository,
    required this.kind,
    required this.remoteProblem,
    required this.note,
  });

  @override
  State<_GitLocatorDialog> createState() => _GitLocatorDialogState();
}

class _GitLocatorDialogState extends State<_GitLocatorDialog> {
  late final ({String repository, String branch, String path}) _initial =
      _partsOf(widget.initial);
  late final TextEditingController _repository = TextEditingController(
    text: _initial.repository,
  );
  late final TextEditingController _branch = TextEditingController(
    text: _initial.branch,
  );
  late final TextEditingController _path = TextEditingController(
    text: _initial.path,
  );
  String? _repositoryError;
  String? _pathError;

  bool get _local =>
      Uri.tryParse(_repository.text.trim())?.isScheme('file') ?? false;

  @override
  void dispose() {
    _repository.dispose();
    _branch.dispose();
    _path.dispose();
    super.dispose();
  }

  void _submit() {
    final repository = _repository.text.trim();
    final branch = _branch.text.trim();
    final path = _trimmed(_path.text.trim());
    final locator =
        '${TomGitLocator.scheme}$repository'
        '${branch.isEmpty ? '' : '#$branch'}::$path';
    String? repositoryError;
    String? pathError;
    try {
      final parsed = TomGitLocator.parse(locator);
      repositoryError = widget.remoteProblem?.call(parsed.remote);
    } on FormatException catch (e) {
      repositoryError = e.message;
    }
    if (repositoryError == null) {
      pathError = switch (widget.kind) {
        WebworkGitLocatorKind.document => _documentProblem(path),
        WebworkGitLocatorKind.place =>
          _namesDocument(path)
              ? 'That names a document. A location is the repository or a '
                    'folder in it.'
              : null,
      };
    }
    if (repositoryError != null || pathError != null) {
      setState(() {
        _repositoryError = repositoryError;
        _pathError = pathError;
      });
      return;
    }
    Navigator.pop(context, locator);
  }

  static String? _documentProblem(String path) {
    if (path.isEmpty) return 'Name the document inside the repository.';
    if (!_namesDocument(path)) {
      return 'A Webwork document ends in .webwork, .webwork.zip or '
          '.webwork.kdbx.';
    }
    return null;
  }

  static bool _namesDocument(String path) {
    if (path.isEmpty) return false;
    try {
      WebworkDocumentFormat.fromLocator(path);
    } on FormatException {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('webwork-git-locator-dialog'),
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('webwork-git-repository'),
            controller: _repository,
            readOnly: widget.fixedRepository,
            autofocus: !widget.fixedRepository,
            decoration: InputDecoration(
              labelText: 'Repository',
              hintText: 'https://git.example.org/team/notes.git',
              errorText: _repositoryError,
            ),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: const Key('webwork-git-branch'),
            controller: _branch,
            decoration: InputDecoration(
              labelText: 'Branch',
              hintText: _local
                  ? 'empty: the branch checked out (read only)'
                  : 'empty: the default branch',
            ),
          ),
          TextField(
            key: const Key('webwork-git-path'),
            controller: _path,
            autofocus: widget.fixedRepository,
            decoration: InputDecoration(
              labelText: switch (widget.kind) {
                WebworkGitLocatorKind.document => 'Document',
                WebworkGitLocatorKind.place => 'Folder (optional)',
              },
              hintText: switch (widget.kind) {
                WebworkGitLocatorKind.document => 'plans/q1.webwork.zip',
                WebworkGitLocatorKind.place => 'plans',
              },
              errorText: _pathError,
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (_local) ...[
            const SizedBox(height: 8),
            Text(
              'Webwork commits to the branch you name and never changes the '
              'files you have checked out. The branch checked out in this '
              'folder can be opened, but not saved to — name another branch '
              'to save.',
              key: const Key('webwork-git-local-note'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (widget.note != null) ...[
            const SizedBox(height: 8),
            Text(widget.note!, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-git-locator-confirm'),
          onPressed: _submit,
          child: const Text('OK'),
        ),
      ],
    );
  }
}
