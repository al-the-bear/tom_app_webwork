/// D4 §4.4 Save as — the W14 format conversion, as the shell runs it.
///
/// In order: W14 (target format, name, and for KDBX the key) → the host's
/// location picker → the W13 strip warning for a plaintext target that would
/// lose password sections → the conversion (D1 §9) → the converted copy
/// becomes the open document → references in the other open documents follow
/// it (D5 §3.4).
///
/// What happens to the source's open state is decided here, once:
///
/// - **What is written is the document as it is in memory**, unsaved changes
///   included. The source container stays at its last saved state — Save as
///   never writes to it.
/// - **The tabs and the undo history move** to the converted document, which
///   is the same model under a new locator. Undo after a Save as reaches what
///   was typed before it.
/// - The rewrite of the document's own relative locators for the new place,
///   and for a plaintext target the removal of its password sections, are one
///   history entry labelled "Save as". It is applied only once the write has
///   landed; a refused or declined conversion leaves the document exactly as
///   it was.
/// - Each other open document whose references followed is changed by **one
///   undo group of its own**, in its own history. A history is per document
///   (D2 §7): an Undo pressed in one document never reaches into another.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';
import '../shell/dialogs.dart';
import 'open_flow.dart';
import 'save_flow.dart';

/// The undo label of the converted document's own Save-as entry.
const webworkSaveAsLabel = 'Save as';

/// What the W14 dialog collected.
class WebworkSaveAsRequest {
  /// The new document's name; the host derives its file name from it.
  final String name;

  final WebworkDocumentFormat format;

  /// A KDBX target's own key, or null to use the default document key (P8).
  /// Always null for a plaintext target.
  final WebworkKeyRequest? key;

  const WebworkSaveAsRequest({
    required this.name,
    required this.format,
    this.key,
  });
}

/// The formats a Save as can write through [store]: every format a codec is
/// registered for. KDBX is offered only by a root that links its codec — the
/// browser root does not, because `package:kdbx` cannot run under dart2js.
Set<WebworkDocumentFormat> webworkSaveAsFormats(WebworkDocumentStore store) => {
      for (final format in WebworkDocumentFormat.values)
        if (store.codecs.any((codec) => codec.handles(format))) format,
    };

/// The name [locator]'s document goes by: its last path segment, without the
/// Webwork extension — what W14 offers as the new document's name.
String webworkDocumentNameOf(String locator) {
  var path = locator;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  final cut = path.lastIndexOf(RegExp(r'[/\\:]'));
  final last = cut < 0 ? path : path.substring(cut + 1);
  try {
    final extension = WebworkDocumentFormat.fromLocator(last).extension;
    return last.substring(0, last.length - extension.length);
  } on FormatException {
    return last;
  }
}

/// Runs Save as for the open document at [locator] — the active tab's when
/// null.
///
/// [pickLocator] is the host's: given the name and format W14 chose, it says
/// where the converted copy goes, or null to stop. [onSaved] runs once the
/// copy has landed; a root registers its location there, as after a create.
///
/// Returns the conversion, or null when nothing was converted — the user
/// stopped at a dialog, the target was refused, or the backend refused the
/// write (reported as an open or a save is, through
/// [runWebworkStorageStep]).
Future<WebworkConversionResult?> runWebworkSaveAs(
  BuildContext context, {
  String? locator,
  required Future<String?> Function(
    BuildContext context,
    WebworkCreateRequest request,
  ) pickLocator,
  Future<void> Function(String locator)? onSaved,
  WebworkFailureExplainer? explain,
}) async {
  // Read before the first `await`: a dialog's context sits above the scope.
  final app = WebworkAppState.of(context);
  final from = locator ?? app.workspace.activeTab?.documentLocator;
  if (from == null) return null;
  final open = app.workspace.handleFor(from);
  if (open == null) return null;

  final stripped = webworkStripPasswordSections(open.document).warnings;
  final request = await showWebworkSaveAsDialog(
    context,
    source: from,
    formats: webworkSaveAsFormats(app.lifecycle.store),
    passwordSections: stripped.length,
    hasDefaultKey: app.keys.provider.hasDefault,
  );
  if (request == null || !context.mounted) return null;
  final target = await pickLocator(
    context,
    WebworkCreateRequest(title: request.name, format: request.format),
  );
  if (target == null || !context.mounted) return null;

  final refusal = webworkSaveAsRefusal(
    from: from,
    target: target,
    isOpen: (locator) => app.workspace.handleFor(locator) != null,
  );
  if (refusal != null) {
    await showWebworkSaveAsRefused(context, refusal);
    return null;
  }
  final targetFormat = WebworkDocumentFormat.fromLocator(target);

  // W13 (D10 §4): asked before anything is written, and what was asked is
  // held so the post-write report does not repeat it.
  var reported = const <String>[];
  if (!targetFormat.isEncrypted && stripped.isNotEmpty) {
    final proceed =
        await showWebworkStripWarning(context, stripped, target: target);
    if (!proceed || !context.mounted) return null;
    reported = stripped;
  }

  // The P8 key step. Registered for this session only until the write lands:
  // a key remembered for a file that never came to exist would be a stored
  // secret for nothing.
  final key = targetFormat.isEncrypted ? request.key : null;
  if (key != null) {
    await app.keys.registerOverride(target, key.material, remember: false);
  }
  if (!context.mounted) return null;

  final document = open.document;
  final result = await document.runProvisionalGroup<WebworkConversionResult>(
    webworkSaveAsLabel,
    prepare: () =>
        webworkRelocateReferences(document, from: from, to: target),
    settle: () => runWebworkStorageStep<WebworkConversionResult>(
      context,
      step: WebworkStorageStep.convert,
      locator: target,
      explain: explain,
      action: () async {
        try {
          return await app.lifecycle.convert(
            open,
            target,
            onProgress: (progress) =>
                app.sync.reportCommitProgress(target, progress),
          );
        } finally {
          app.sync.reportCommitProgress(target, null);
        }
      },
    ),
    conclude: webworkConcludeConversion,
  );
  if (result == null) {
    if (key != null) app.keys.provider.removeKeyFor(target);
    return null;
  }
  if (key != null && key.remember) {
    await app.keys.registerOverride(target, key.material);
  }

  // The converted copy becomes the open document; its tabs and history go
  // with it.
  app.relocateDocument(from, result.handle);

  // D5 §3.4: the other open documents follow it, each as one undo group of
  // its own.
  final followed = <String>[];
  for (final entry in app.workspace.openDocuments.entries) {
    if (entry.key == target) continue;
    final changed = webworkRetargetReferences(
      entry.value.document,
      holderLocator: entry.key,
      from: from,
      to: target,
    );
    if (changed.isNotEmpty) followed.add(entry.key);
  }
  await onSaved?.call(target);

  final unreported = webworkUnreportedSaveWarnings(
    reported: reported,
    produced: result.warnings,
  );
  if (unreported.isNotEmpty && context.mounted) {
    await showWebworkSaveWarnings(context, unreported);
  }
  if (followed.isNotEmpty && context.mounted) {
    final count = followed.length;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      key: const Key('webwork-save-as-followed'),
      content: Text(
        '${count == 1 ? 'One other open document refers' : '$count other '
            'open documents refer'} to "${webworkDocumentNameOf(target)}" '
        'now, and ${count == 1 ? 'is' : 'are'} unsaved. Undo in '
        '${count == 1 ? 'it' : 'each'} reverts the change.',
      ),
    ));
  }
  return result;
}

/// Why [target] cannot take a Save as of the document at [from], or null when
/// it can. Checked before anything is asked or written; the store refuses an
/// occupied container on its own (D1 §9.2 "the target MUST be empty").
String? webworkSaveAsRefusal({
  required String from,
  required String target,
  required bool Function(String locator) isOpen,
}) {
  if (target == from) {
    return 'This is where the document already is. Save as writes a copy in '
        'another format or place.';
  }
  try {
    WebworkDocumentFormat.fromLocator(target);
  } on FormatException catch (e) {
    return e.message;
  }
  if (isOpen(target)) {
    return 'A document is already open at "$target". Save as writes a new '
        'document and does not replace one.';
  }
  return null;
}

/// Says why a Save as target was refused.
Future<void> showWebworkSaveAsRefused(BuildContext context, String reason) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('webwork-save-as-refused'),
        scrollable: true,
        title: const Text('Cannot save there'),
        content: Text(reason),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );

/// The W14 dialog: target format, name, and for a KDBX target the key.
///
/// [formats] are the ones this build can write ([webworkSaveAsFormats]).
/// [passwordSections] is how many a plaintext target would strip; the line
/// that says so is the W14 half of the warning, and W13 asks for the
/// confirmation once the place is known. [hasDefaultKey] decides whether the
/// P8 default document key can be chosen.
Future<WebworkSaveAsRequest?> showWebworkSaveAsDialog(
  BuildContext context, {
  required String source,
  required Set<WebworkDocumentFormat> formats,
  required int passwordSections,
  required bool hasDefaultKey,
}) =>
    showDialog<WebworkSaveAsRequest>(
      context: context,
      builder: (context) => _SaveAsDialog(
        source: source,
        formats: formats,
        passwordSections: passwordSections,
        hasDefaultKey: hasDefaultKey,
      ),
    );

class _SaveAsDialog extends StatefulWidget {
  final String source;
  final Set<WebworkDocumentFormat> formats;
  final int passwordSections;
  final bool hasDefaultKey;

  const _SaveAsDialog({
    required this.source,
    required this.formats,
    required this.passwordSections,
    required this.hasDefaultKey,
  });

  @override
  State<_SaveAsDialog> createState() => _SaveAsDialogState();
}

class _SaveAsDialogState extends State<_SaveAsDialog> {
  late final _name =
      TextEditingController(text: webworkDocumentNameOf(widget.source));
  final _passphrase = TextEditingController();
  late WebworkDocumentFormat _format;
  late bool _defaultKey = widget.hasDefaultKey;
  bool _remember = true;

  WebworkDocumentFormat? get _sourceFormat {
    try {
      return WebworkDocumentFormat.fromLocator(widget.source);
    } on FormatException {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    final offered = _offered;
    // Another format than the source's when there is one: a format
    // conversion is what the command is for.
    _format = offered.firstWhere(
      (f) => f != _sourceFormat,
      orElse: () => offered.first,
    );
  }

  List<WebworkDocumentFormat> get _offered => [
        for (final f in WebworkDocumentFormat.values)
          if (widget.formats.contains(f)) f,
      ];

  @override
  void dispose() {
    _name.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  bool get _ready =>
      _name.text.trim().isNotEmpty &&
      (!_format.isEncrypted || _defaultKey || _passphrase.text.isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final source = _sourceFormat;
    final keepsHistory = source != null &&
        !source.isEncrypted &&
        !_format.isEncrypted;
    return AlertDialog(
      key: const Key('webwork-save-as-dialog'),
      scrollable: true,
      title: const Text('Save as…'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Source  ${widget.source}',
              key: const Key('webwork-save-as-source'),
              style: small,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('webwork-save-as-name'),
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Text('Target', style: Theme.of(context).textTheme.labelMedium),
            RadioGroup<WebworkDocumentFormat>(
              groupValue: _format,
              onChanged: (f) => setState(() => _format = f!),
              child: Column(
                children: [
                  for (final f in _offered)
                    RadioListTile<WebworkDocumentFormat>(
                      key: Key('webwork-save-as-format-${f.name}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: f,
                      title: Text(_label(f)),
                    ),
                ],
              ),
            ),
            if (!_format.isEncrypted && widget.passwordSections > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '⚠ ${widget.passwordSections == 1 ? 'One password section '
                      'will' : '${widget.passwordSections} password sections '
                      'will'} be stripped — you will be asked to confirm. The '
                  'original keeps ${widget.passwordSections == 1 ? 'it' : 'them'}'
                  '; converting back does not restore '
                  '${widget.passwordSections == 1 ? 'it' : 'them'}.',
                  key: const Key('webwork-save-as-strip'),
                  style: small,
                ),
              ),
            if (_format.isEncrypted) ..._keyStep(context),
            const SizedBox(height: 8),
            Text(
              'Same sections, same UUIDs; references unchanged. '
              '${keepsHistory ? 'History carried over. ' : 'The new '
                  'document\'s history starts here. '}'
              'The original stays where it is, as last saved; the copy holds '
              'your unsaved changes and replaces it in the editor.',
              key: const Key('webwork-save-as-info'),
              style: small,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-save-as-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-save-as-confirm'),
          onPressed: _ready ? () => _submit(context) : null,
          child: const Text('Convert'),
        ),
      ],
    );
  }

  List<Widget> _keyStep(BuildContext context) => [
        const SizedBox(height: 4),
        Text('Key', style: Theme.of(context).textTheme.labelMedium),
        RadioGroup<bool>(
          groupValue: _defaultKey,
          onChanged: (v) => setState(() => _defaultKey = v!),
          child: Column(
            children: [
              RadioListTile<bool>(
                key: const Key('webwork-save-as-key-default'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: true,
                enabled: widget.hasDefaultKey,
                title: const Text('My default document key'),
                subtitle: widget.hasDefaultKey
                    ? null
                    : const Text('No default document key is set.'),
              ),
              RadioListTile<bool>(
                key: const Key('webwork-save-as-key-own'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: false,
                title: const Text('A key for this file only'),
              ),
            ],
          ),
        ),
        if (!_defaultKey) ...[
          TextField(
            key: const Key('webwork-save-as-passphrase'),
            controller: _passphrase,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Passphrase'),
            onChanged: (_) => setState(() {}),
          ),
          CheckboxListTile(
            key: const Key('webwork-save-as-remember'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _remember,
            onChanged: (v) => setState(() => _remember = v ?? false),
            title: const Text('Remember for this file'),
          ),
        ],
      ];

  void _submit(BuildContext context) {
    Navigator.pop(
      context,
      WebworkSaveAsRequest(
        name: _name.text.trim(),
        format: _format,
        key: _format.isEncrypted && !_defaultKey
            ? WebworkKeyRequest(
                material: WebworkKeyMaterial(passphrase: _passphrase.text),
                remember: _remember,
              )
            : null,
      ),
    );
  }

  static String _label(WebworkDocumentFormat f) => switch (f) {
        WebworkDocumentFormat.folderBundle =>
          'Folder bundle (.webwork/) — plaintext',
        WebworkDocumentFormat.zipBundle =>
          'ZIP bundle (.webwork.zip) — plaintext',
        WebworkDocumentFormat.kdbx =>
          'Encrypted KDBX (.webwork.kdbx) — holds passwords',
      };
}
