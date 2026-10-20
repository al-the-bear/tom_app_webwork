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
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../keys/key_fields.dart';
import 'app_state.dart';
import 'status_line.dart';

/// What a host's location picker is asked to place: the name and format the
/// W10 create dialog or the W14 Save-as dialog has so far (D4 §4.1, §4.4).
class WebworkCreateRequest {
  final String title;
  final WebworkDocumentFormat format;

  const WebworkCreateRequest({required this.title, required this.format});
}

/// What the W10 create dialog collected, in the §4.1 order: name, format,
/// location, and for KDBX the key.
class WebworkCreateChoice {
  final String title;
  final WebworkDocumentFormat format;

  /// Where the document goes, as the host's picker answered it.
  final String locator;

  /// A KDBX document's own key, or null for the P8 default document key.
  /// Always null for a plaintext format.
  final WebworkKeyRequest? key;

  const WebworkCreateChoice({
    required this.title,
    required this.format,
    required this.locator,
    this.key,
  });
}

/// How the user resolved a close/quit with unsaved changes.
enum WebworkDirtyChoice { save, discard, cancel }

/// What a format means for what the document can hold — the consequence W10
/// states beside each choice (D4 §4.1).
String webworkFormatConsequence(WebworkDocumentFormat format) =>
    format.isEncrypted
    ? 'Encrypted with a key; can hold password sections'
    : 'Readable files; no password sections';

/// The create-document dialog (W10, D4 §4.1): name, format, location and, for
/// KDBX, the key.
///
/// [formats] are the ones this build can write (`webworkWritableFormats`).
/// [pickLocation] is the host's location picker, opened from the Location
/// field with the name and format chosen so far; the place it answers is shown
/// in the field, and Create waits for one. Changing the format afterwards
/// clears it — a place carries its format's extension. [hasDefaultKey] decides
/// whether the P8 default document key can be chosen; [keyFiles] is the host's
/// key-file picker.
Future<WebworkCreateChoice?> showWebworkCreateDialog(
  BuildContext context, {
  required Set<WebworkDocumentFormat> formats,
  required Future<String?> Function(WebworkCreateRequest request) pickLocation,
  bool hasDefaultKey = false,
  WebworkKeyFilePicker? keyFiles,
}) {
  final pickers = keyFiles ?? webworkKeyFilePickerOf(context);
  return showDialog<WebworkCreateChoice>(
    context: context,
    builder: (_) => _CreateDialog(
      formats: formats,
      pickLocation: pickLocation,
      hasDefaultKey: hasDefaultKey,
      keyFiles: pickers,
      pickerContext: context,
    ),
  );
}

class _CreateDialog extends StatefulWidget {
  final Set<WebworkDocumentFormat> formats;
  final Future<String?> Function(WebworkCreateRequest request) pickLocation;
  final bool hasDefaultKey;
  final WebworkKeyFilePicker? keyFiles;
  final BuildContext pickerContext;

  const _CreateDialog({
    required this.formats,
    required this.pickLocation,
    required this.hasDefaultKey,
    required this.keyFiles,
    required this.pickerContext,
  });

  @override
  State<_CreateDialog> createState() => _CreateDialogState();
}

class _CreateDialogState extends State<_CreateDialog> {
  final _title = TextEditingController(text: 'Untitled');
  late final _key = WebworkKeyStepController(
    hasDefaultKey: widget.hasDefaultKey,
  )..addListener(_changed);
  late WebworkDocumentFormat _format = _offered.first;
  String? _locator;
  bool _picking = false;

  List<WebworkDocumentFormat> get _offered => [
    for (final f in WebworkDocumentFormat.values)
      if (widget.formats.contains(f)) f,
  ];

  void _changed() => setState(() {});

  @override
  void dispose() {
    _title.dispose();
    _key.dispose();
    super.dispose();
  }

  String get _name =>
      _title.text.trim().isEmpty ? 'Untitled' : _title.text.trim();

  bool get _ready =>
      _locator != null && !_picking && (!_format.isEncrypted || _key.ready);

  Future<void> _pick() async {
    setState(() => _picking = true);
    final locator = await widget.pickLocation(
      WebworkCreateRequest(title: _name, format: _format),
    );
    if (!mounted) return;
    setState(() {
      _picking = false;
      if (locator == null) return;
      _locator = locator;
      // The place decides: a locator the user edited to another format's
      // extension creates that format, so the key step follows it.
      try {
        final named = WebworkDocumentFormat.fromLocator(locator);
        if (widget.formats.contains(named)) _format = named;
      } on FormatException {
        // Left to the create step, which names what is wrong with it.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return AlertDialog(
      key: const Key('webwork-create-dialog'),
      scrollable: true,
      title: const Text('Create document'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('webwork-create-title'),
              controller: _title,
              decoration: const InputDecoration(labelText: 'Name'),
              autofocus: true,
            ),
            const SizedBox(height: 12),
            Text('Format', style: theme.textTheme.labelMedium),
            RadioGroup<WebworkDocumentFormat>(
              groupValue: _format,
              onChanged: (f) => setState(() {
                if (f == _format) return;
                _format = f!;
                _locator = null;
              }),
              child: Column(
                children: [
                  for (final f in _offered)
                    RadioListTile<WebworkDocumentFormat>(
                      key: Key('webwork-create-format-${f.name}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: f,
                      title: Text(_label(f)),
                      subtitle: Text(
                        webworkFormatConsequence(f),
                        key: Key('webwork-create-consequence-${f.name}'),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text('Location', style: theme.textTheme.labelMedium),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _locator ?? 'Not chosen yet',
                    key: const Key('webwork-create-location-value'),
                    style: small,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  key: const Key('webwork-create-location'),
                  onPressed: _picking ? null : _pick,
                  child: Text(_locator == null ? 'Choose…' : 'Change…'),
                ),
              ],
            ),
            if (_format.isEncrypted)
              WebworkKeyStep(
                controller: _key,
                keyPrefix: 'webwork-create',
                keyFiles: widget.keyFiles,
                pickerContext: widget.pickerContext,
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-create-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-create-confirm'),
          onPressed: _ready
              ? () => Navigator.pop(
                  context,
                  WebworkCreateChoice(
                    title: _name,
                    format: _format,
                    locator: _locator!,
                    key: _format.isEncrypted ? _key.request : null,
                  ),
                )
              : null,
          child: const Text('Create'),
        ),
      ],
    );
  }

  static String _label(WebworkDocumentFormat f) => switch (f) {
    WebworkDocumentFormat.folderBundle => 'Folder bundle (.webwork/)',
    WebworkDocumentFormat.zipBundle => 'ZIP bundle (.webwork.zip)',
    WebworkDocumentFormat.kdbx => 'Encrypted KDBX (.webwork.kdbx)',
  };
}

/// The last path segment of [locator] — the file a key prompt names.
String webworkLocatorFileName(String locator) {
  var path = locator;
  while (path.endsWith('/') || path.endsWith(r'\')) {
    path = path.substring(0, path.length - 1);
  }
  final cut = path.lastIndexOf(RegExp(r'[/\\:]'));
  return cut < 0 ? path : path.substring(cut + 1);
}

/// The key-prompt dialog (W11, D4 §4.2): names the file and where it is, says
/// why no configured key opened it, and takes a passphrase and/or a key file
/// with "remember for this file".
///
/// [keyFiles] is the host's key-file picker, found from [context] when not
/// given; without one the key-file row is not shown. Only a root with a KDBX
/// codec ever reaches this dialog, so the browser root has no row to offer.
Future<WebworkKeyRequest?> showWebworkKeyDialog(
  BuildContext context, {
  required String locator,
  required String reason,
  WebworkKeyFilePicker? keyFiles,
}) {
  final pickers = keyFiles ?? webworkKeyFilePickerOf(context);
  return showDialog<WebworkKeyRequest>(
    context: context,
    builder: (_) => _KeyDialog(
      locator: locator,
      reason: reason,
      keyFiles: pickers,
      pickerContext: context,
    ),
  );
}

class _KeyDialog extends StatefulWidget {
  final String locator;
  final String reason;
  final WebworkKeyFilePicker? keyFiles;
  final BuildContext pickerContext;

  const _KeyDialog({
    required this.locator,
    required this.reason,
    required this.keyFiles,
    required this.pickerContext,
  });

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _key = WebworkKeyStepController();

  @override
  void initState() {
    super.initState();
    _key.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return AlertDialog(
      key: const Key('webwork-key-dialog'),
      scrollable: true,
      title: const Text('Key required'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              webworkLocatorFileName(widget.locator),
              key: const Key('webwork-key-document'),
              style: theme.textTheme.titleSmall,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              widget.locator,
              key: const Key('webwork-key-locator'),
              style: small,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.close, size: 16, color: theme.colorScheme.error),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    widget.reason,
                    key: const Key('webwork-key-reason'),
                    style: small,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            WebworkKeyFields(
              controller: _key,
              keyPrefix: 'webwork-key',
              keyFiles: widget.keyFiles,
              pickerContext: widget.pickerContext,
              autofocus: true,
              onSubmitted: () => _submit(context),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-key-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-key-confirm'),
          // Always pressable, as Enter in the passphrase field is: nothing
          // incomplete is submitted, and a disabled button would say less.
          onPressed: () => _submit(context),
          child: const Text('Unlock'),
        ),
      ],
    );
  }

  void _submit(BuildContext context) {
    final request = _key.request;
    if (request == null || !_key.ready) return;
    Navigator.pop(context, request);
  }
}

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
) => showDialog<void>(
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
              child: Text('• $w', style: Theme.of(context).textTheme.bodySmall),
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

/// A password section a plaintext write would drop — what W13 lists.
class WebworkStrippedSection {
  final String id;
  final String headline;

  const WebworkStrippedSection({required this.id, required this.headline});
}

/// The sections of [document] a plaintext write strips (D1 §9.3), in the
/// document's order — by the one predicate the serializer strips by.
List<WebworkStrippedSection> webworkStrippedSections(
  WebworkDocument document,
) => [
  for (final section in document.sections.values)
    if (webworkWithholdsPasswordContent(section))
      WebworkStrippedSection(id: section.id, headline: section.headline),
];

/// The password-strip warning (W13, D4 §4.3, D10 §4), shown before a write to
/// a plaintext [target] that drops password sections. Answers whether to go
/// on; anything but the primary action — Cancel, Escape, a tap outside — is
/// no.
///
/// It lists every section by headline and short id, says they and every
/// reference to them will be absent from the plaintext copy, that the manifest
/// records a warning, and that converting back does not restore them.
/// [originalKeepsThem] is true when the document is being written from a KDBX
/// container that stays as it is (a Save as); the dialog then says that the
/// original keeps them.
///
/// **Cancel is the default action**: it has the focus, so Enter cancels. The
/// primary action reads "Export without passwords".
Future<bool> showWebworkStripWarning(
  BuildContext context,
  List<WebworkStrippedSection> sections, {
  required String target,
  bool originalKeepsThem = false,
}) async {
  final proceed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      final small = theme.textTheme.bodySmall;
      return AlertDialog(
        key: const Key('webwork-strip-warning'),
        scrollable: true,
        title: const Text('Passwords cannot be saved in plaintext'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Saving to $target will remove '
                '${sections.length == 1 ? 'this password section' : 'these '
                          '${sections.length} password sections'}:',
              ),
              const SizedBox(height: 8),
              for (final section in sections)
                Padding(
                  key: Key('webwork-strip-section-${section.id}'),
                  padding: const EdgeInsets.only(left: 8, bottom: 4),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text(
                          '• ${section.headline.isEmpty ? '(untitled)' : section.headline}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Flexible, a quarter of the row at most: at double
                      // text scale on a phone the id alone was wider than
                      // the dialog (woneqrc7). The headline is what the
                      // user recognises; the id is the tie-breaker.
                      Flexible(
                        child: Text(
                          webworkStatusShortId(section.id),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: small?.copyWith(fontFamily: 'monospace'),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              const Text(
                'They and every reference to them will be absent from the '
                'plaintext copy.',
              ),
              if (originalKeepsThem) ...[
                const SizedBox(height: 4),
                const Text(
                  'The KDBX original keeps them.',
                  key: Key('webwork-strip-warning-original'),
                ),
              ],
              const SizedBox(height: 4),
              const Text(
                'A warning entry is recorded in the manifest.',
                key: Key('webwork-strip-warning-manifest'),
              ),
              const SizedBox(height: 4),
              const Text(
                'This cannot be undone by converting back: converting the '
                'copy to KDBX does not recover them.',
                key: Key('webwork-strip-warning-irreversible'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('webwork-strip-cancel'),
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-strip-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Export without passwords'),
          ),
        ],
      );
    },
  );
  return proceed ?? false;
}

/// The close-with-unsaved-changes dialog.
///
/// Given the document's [history] it says when a **conflict resolution** is
/// among the unsaved changes, because discarding one is not like discarding
/// typing. A conflicting save stores the merge's own answer, and resolving
/// retires the conflict's record. So what a discard leaves stored is a
/// version the user overrode, which nothing will ever ask about again.
///
/// Discard keeps the weight it has for any other change, on purpose. A dialog
/// that makes one kind of discard harder teaches that the other kind is safe.
/// The sentence is what differs.
///
/// [unsavedSections] are the display names of the sections with unsaved
/// changes (D4 §4.5 "listing its dirty sections"); see
/// `webworkUnsavedSectionNames`. Empty for a document whose only unsaved
/// change is to its properties, which the dialog then says.
Future<WebworkDirtyChoice> showWebworkDirtyDialog(
  BuildContext context,
  String locator, {
  WebworkUndoStack? history,
  List<String> unsavedSections = const [],
}) async {
  final resolved = history?.hasUnsaved(webworkResolveConflictLabel) ?? false;
  final choice = await showDialog<WebworkDirtyChoice>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Unsaved changes'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            resolved
                ? '"$locator" has unsaved changes, including a conflict you '
                      'resolved. If you discard them, the stored document keeps '
                      'the merged version and not the one you chose, and the '
                      'conflict will not be shown again.'
                : '"$locator" has unsaved changes.',
            key: Key(
              resolved
                  ? 'webwork-dirty-with-resolution'
                  : 'webwork-dirty-plain',
            ),
          ),
          const SizedBox(height: 8),
          if (unsavedSections.isEmpty)
            const Text('The changes are to the document\'s properties.')
          else ...[
            Text(
              unsavedSections.length == 1
                  ? 'Changed section:'
                  : 'Changed sections:',
            ),
            for (final name in unsavedSections)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 2),
                child: Text(
                  '• $name',
                  key: const Key('webwork-dirty-section'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
          const SizedBox(height: 8),
          const Text(
            'Discarding closes the document without saving; the version last '
            'saved is what opens next time.',
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('webwork-dirty-cancel'),
          onPressed: () => Navigator.pop(context, WebworkDirtyChoice.cancel),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('webwork-dirty-discard'),
          onPressed: () => Navigator.pop(context, WebworkDirtyChoice.discard),
          child: const Text('Discard'),
        ),
        FilledButton(
          key: const Key('webwork-dirty-save'),
          onPressed: () => Navigator.pop(context, WebworkDirtyChoice.save),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  return choice ?? WebworkDirtyChoice.cancel;
}

/// The D4 §4.5 question for a file tab (D36 §6.2): the same three answers
/// as a document's, worded for a file, with the file's own history as the
/// list of what changed.
Future<WebworkDirtyChoice> showWebworkDirtyFileDialog(
  BuildContext context,
  String name, {
  List<String> changes = const [],
}) async {
  final choice = await showDialog<WebworkDirtyChoice>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('webwork-dirty-file'),
      scrollable: true,
      title: const Text('Unsaved changes'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('"$name" has unsaved changes.'),
          if (changes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(changes.length == 1 ? 'Change:' : 'Changes:'),
            for (final change in changes)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 2),
                child: Text(
                  '• $change',
                  key: const Key('webwork-dirty-file-change'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
          const SizedBox(height: 8),
          const Text(
            'Discarding closes the file without saving; the file on disk is '
            'left as it is.',
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('webwork-dirty-cancel'),
          onPressed: () => Navigator.pop(context, WebworkDirtyChoice.cancel),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('webwork-dirty-discard'),
          onPressed: () => Navigator.pop(context, WebworkDirtyChoice.discard),
          child: const Text('Discard'),
        ),
        FilledButton(
          key: const Key('webwork-dirty-save'),
          onPressed: () => Navigator.pop(context, WebworkDirtyChoice.save),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  return choice ?? WebworkDirtyChoice.cancel;
}

/// The exit warning for work that is saved but not yet delivered (D4 §4.5).
///
/// Deliberately not [showWebworkDirtyDialog]: nothing here is lost. The D3 §4
/// commit journal and the D11 §7.3 annotation queue both survive a restart and
/// are delivered by the next session's sync, so the user MAY leave and the
/// dialog says so — "this will finish later", where the dirty prompt says
/// "you will lose this". Returns whether to exit; dismissing it stays.
Future<bool> showWebworkPendingOnExitDialog(
  BuildContext context, {
  required int pendingCommits,
  required int undeliveredAnnotations,
}) async {
  String plural(int n, String one, String many) => n == 1 ? one : '$n $many';
  final lines = [
    if (pendingCommits > 0)
      '${plural(pendingCommits, 'One saved change', 'saved changes')} '
          'not yet sent to the remote.',
    if (undeliveredAnnotations > 0)
      '${plural(undeliveredAnnotations, 'One section', 'sections')} with '
          'comments or tasks not yet delivered.',
  ];
  final leave = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('webwork-pending-on-exit'),
      scrollable: true,
      title: const Text('Not everything has been sent yet'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines) Text(line),
          const SizedBox(height: 8),
          const Text(
            'Nothing is lost if you quit now: it is kept on this device and '
            'sent the next time Webwork runs with a connection.',
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('webwork-pending-stay'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Stay'),
        ),
        FilledButton(
          key: const Key('webwork-pending-quit'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Quit anyway'),
        ),
      ],
    ),
  );
  return leave ?? false;
}

/// The storage tiers a document can live in (D3 §2).
///
/// A host offers the ones it can reach: the desktop root both, the browser
/// root GitHub alone (D3 §5).
enum WebworkStorageTier {
  localFolder,
  gitHub;

  /// The tier [locator] belongs to.
  static WebworkStorageTier of(String locator) =>
      locator.startsWith('github:') ? gitHub : localFolder;
}

/// What the `locations` picker answered — never confused with a dismissal,
/// which is null.
sealed class WebworkLocationPick {
  const WebworkLocationPick();
}

/// A registered location: start there.
final class WebworkPickedLocation extends WebworkLocationPick {
  final String locator;

  const WebworkPickedLocation(this.locator);

  WebworkStorageTier get tier => WebworkStorageTier.of(locator);
}

/// Somewhere not registered, in [tier]: the host's own way of choosing a
/// place there — a native dialog for a folder, a locator for a repository.
final class WebworkPickElsewhere extends WebworkLocationPick {
  final WebworkStorageTier tier;

  const WebworkPickElsewhere(this.tier);
}

/// The D3 §1.2 `locations` picker — "where do you keep this?".
///
/// Raised by a composition root's lifecycle commands and never by the shell:
/// the registry is reached through the settings container, which is exactly
/// what `WebworkShellActions`' membership rule puts on the host side. The
/// widget is here because both roots need it and it is ordinary shell chrome.
///
/// The registered locations of every tier are **one list**, which is what the
/// group is for; below them is one row per tier in [tiers] for "somewhere
/// else". So on a desktop that reaches both a folder and a repository, the
/// choice between them is made here, once, rather than by a second question.
///
/// Null is the dismissal: the command stops, and Escape never opens a dialog
/// the user did not ask for.
///
/// [onForget] is D3 §6's "Forget this repo/location": the host runs
/// `runWebworkForgetLocation`, which asks first and scrubs what this device
/// kept for the location, and answers whether it was forgotten. The row goes
/// only on true. Forgetting touches **nothing stored at** the location — the
/// group is a list of places the shell offers, not a list of places the user
/// is allowed to open — which is why the row says "Forget" and not "Delete".
///
/// A location forgotten here leaves the Explorer's LOCATIONS at once: the
/// shell is told through [WebworkAppState.locationsChanged], found from the
/// calling [context] — the sheet's own route sits above the app scope, so it
/// is looked up before the sheet opens.
Future<WebworkLocationPick?> showWebworkLocationPicker(
  BuildContext context, {
  required List<TomStorageLocation> locations,
  required Future<bool> Function(BuildContext context, String locator) onForget,
  required List<WebworkStorageTier> tiers,
}) {
  final app = WebworkAppState.maybeOf(context);
  return showModalBottomSheet<WebworkLocationPick>(
    context: context,
    builder: (context) => _LocationPicker(
      locations: locations,
      onForget: (context, locator) async {
        final forgotten = await onForget(context, locator);
        if (forgotten) app?.locationsChanged();
        return forgotten;
      },
      tiers: tiers,
    ),
  );
}

class _LocationPicker extends StatefulWidget {
  final List<TomStorageLocation> locations;
  final Future<bool> Function(BuildContext context, String locator) onForget;
  final List<WebworkStorageTier> tiers;

  const _LocationPicker({
    required this.locations,
    required this.onForget,
    required this.tiers,
  });

  @override
  State<_LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends State<_LocationPicker> {
  late List<TomStorageLocation> _locations = widget.locations;

  Future<void> _forget(String locator) async {
    // Dropped once the user has agreed and the scrub has run — not when a
    // settings write comes back, which on a build that persists nothing never
    // reports anything at all.
    final forgotten = await widget.onForget(context, locator);
    if (!mounted || !forgotten) return;
    setState(
      () => _locations = [
        for (final location in _locations)
          if (location.locator != locator) location,
      ],
    );
  }

  static IconData _icon(WebworkStorageTier tier) => switch (tier) {
    WebworkStorageTier.localFolder => Icons.folder_outlined,
    WebworkStorageTier.gitHub => Icons.cloud_outlined,
  };

  static String _elsewhere(WebworkStorageTier tier) => switch (tier) {
    WebworkStorageTier.localFolder => 'A folder on this computer…',
    WebworkStorageTier.gitHub => 'A GitHub repository…',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ListView(
        key: const Key('webwork-location-picker'),
        shrinkWrap: true,
        children: [
          if (_locations.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Locations', style: theme.textTheme.titleSmall),
            ),
          for (final location in _locations)
            ListTile(
              key: Key('webwork-location-${location.locator}'),
              leading: Icon(_icon(WebworkStorageTier.of(location.locator))),
              title: Text(
                location.displayName.isEmpty
                    ? location.locator
                    : location.displayName,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(location.locator, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                key: Key('webwork-location-forget-${location.locator}'),
                tooltip: 'Forget this location',
                icon: const Icon(Icons.close),
                onPressed: () => _forget(location.locator),
              ),
              onTap: () => Navigator.pop(
                context,
                WebworkPickedLocation(location.locator),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              _locations.isEmpty ? 'Where is it?' : 'Somewhere else',
              style: theme.textTheme.titleSmall,
            ),
          ),
          for (final tier in widget.tiers)
            ListTile(
              key: Key('webwork-location-elsewhere-${tier.name}'),
              leading: Icon(_icon(tier)),
              title: Text(_elsewhere(tier)),
              onTap: () => Navigator.pop(context, WebworkPickElsewhere(tier)),
            ),
        ],
      ),
    );
  }
}
