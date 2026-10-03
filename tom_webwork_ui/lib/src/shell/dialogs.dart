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

import 'app_state.dart';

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

///
/// [target] names the plaintext container a Save as is writing (D4 §4.4); the
/// dialog then says where, that the encrypted original keeps the sections,
/// and that converting back does not restore them (D10 §4).
Future<bool> showWebworkStripWarning(
  BuildContext context,
  List<String> warnings, {
  String? target,
}) async {
  final proceed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('webwork-strip-warning'),
      scrollable: true,
      title: const Text('Password sections will be stripped'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              target == null
                  ? 'This format cannot store passwords. The following '
                      'sections will be removed from the saved copy:'
                  : 'Passwords cannot be saved in plaintext. Saving to '
                      '$target will remove these password sections:',
            ),
            const SizedBox(height: 8),
            for (final w in warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('• $w',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            if (target != null) ...[
              const SizedBox(height: 8),
              const Text(
                'The encrypted original keeps them. A warning entry is '
                'recorded in the manifest. Converting back does not restore '
                'them.',
                key: Key('webwork-strip-warning-original'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-strip-cancel'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-strip-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(target == null ? 'Save anyway' : 'Save without them'),
        ),
      ],
    ),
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
            key: Key(resolved
                ? 'webwork-dirty-with-resolution'
                : 'webwork-dirty-plain'),
          ),
          const SizedBox(height: 8),
          if (unsavedSections.isEmpty)
            const Text('The changes are to the document\'s properties.')
          else ...[
            Text(unsavedSections.length == 1
                ? 'Changed section:'
                : 'Changed sections:'),
            for (final name in unsavedSections)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 2),
                child: Text('• $name',
                    key: const Key('webwork-dirty-section'),
                    style: Theme.of(context).textTheme.bodySmall),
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
  required List<WebworkStorageLocation> locations,
  required Future<bool> Function(BuildContext context, String locator)
      onForget,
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
  final List<WebworkStorageLocation> locations;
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
  late List<WebworkStorageLocation> _locations = widget.locations;

  Future<void> _forget(String locator) async {
    // Dropped once the user has agreed and the scrub has run — not when a
    // settings write comes back, which on a build that persists nothing never
    // reports anything at all.
    final forgotten = await widget.onForget(context, locator);
    if (!mounted || !forgotten) return;
    setState(() => _locations = [
          for (final location in _locations)
            if (location.locator != locator) location,
        ]);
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
