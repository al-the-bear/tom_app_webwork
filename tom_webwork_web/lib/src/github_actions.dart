/// The web root's [WebworkShellActions]: every locator is a GitHub locator.
///
/// The desktop host picks filesystem paths with a native picker; a browser has
/// neither. D3 §5 gives web **GitHub only**, so "pick a document" here means
/// naming `owner/repo[@branch]/path` — which is why this is a separate
/// composition root rather than a flag on the desktop one. Everything
/// distinctive about `WebworkLocalFileActions` is the filesystem.
///
/// Like its desktop counterpart this class performs no IO of its own: it picks
/// locators, runs the dialogs, and hands the work to the lifecycle controller,
/// so a save is one compare-and-swap commit here exactly as it is anywhere
/// else.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'browser_output.dart';
import 'download.dart';

/// The formats a browser build can actually read and write.
///
/// KDBX is absent, and not as a policy choice: `package:kdbx` **links** under
/// dart2js but throws `Unsupported operation: Uint64 accessor not supported by
/// dart2js` the moment it touches a container, in both directions — the KDBX4
/// header's variant dictionary is written with `ByteData.setUint64` and read
/// with `getUint64`, and JavaScript has no 64-bit integer for either to use.
/// See this package's README and the D3 §5 amendment.
const webSupportedFormats = <WebworkDocumentFormat>{
  WebworkDocumentFormat.folderBundle,
  WebworkDocumentFormat.zipBundle,
};

class WebworkGitHubActions implements WebworkShellActions {
  final WebworkAppState app;

  /// Mints root section ids for new documents. A parameter so a test can make
  /// a created document reproducible.
  final String Function() newId;

  /// The D3 §1.2 `locations` group.
  ///
  /// **In-session on this root**, and that is the honest answer rather than a
  /// shortfall: D3 §5 leaves a browser build no settings container, so a
  /// registry that claimed to persist would be claiming something the platform
  /// cannot do. Opening a second document from the same repository in one
  /// sitting is the case it serves, and it is the same decision already made
  /// for P8 keys here.
  final WebworkLocationRegistry locations;

  WebworkGitHubActions(
    this.app, {
    String Function()? newId,
    WebworkLocationRegistry? locations,
  })  : newId = newId ?? _timeOrderedId,
        locations = locations ?? InMemoryWebworkLocationRegistry();

  WebworkWorkspaceController get _ws => app.workspace;
  WebworkLifecycleController get _lifecycle => app.lifecycle;

  @override
  Future<void> newDocument(BuildContext context) async {
    final request = await showWebworkCreateDialog(context);
    if (request == null || !context.mounted) return;
    if (!await _formatIsUsable(context, request.format)) return;
    if (!context.mounted) return;

    // A registered repository if the user picks one, so the only part they
    // type is the document's own name. `github:owner/repo` is the least
    // memorable and most typo-prone address in wave 1, and a typo'd locator is
    // indistinguishable from an unrecognised one.
    final prefix = await _pickPrefix(context);
    if (prefix == null || !context.mounted) return;
    final locator = await _askForLocator(
      context,
      title: 'New document on GitHub',
      // The suffix the chosen format requires, pre-filled so the one part the
      // user cannot get wrong is the one the format layer cares about.
      initial: '${prefix.isEmpty ? 'github:owner/repo' : prefix}'
          '/${_slug(request.title)}${request.format.extension}',
    );
    if (locator == null || !context.mounted) return;

    final document = _lifecycle.newDocument(
      title: request.title,
      rootId: newId(),
      // D1 §5.1 — the roaming `preferences` group's default categories. The
      // canonical form, because that group treats them as a set. Session-only
      // here, like every preference on this root.
      categories: app.preferences.preferences.canonicalCategories,
    );
    final open = await _guard(
      context,
      () => _lifecycle.create(locator, document),
    );
    if (open == null) return;
    // Registered only once the document actually landed: a locator the user
    // typed and the write then refused is not a place they keep documents.
    await _remember(locator);
    if (context.mounted) _ws.openDocument(open);
  }

  @override
  Future<void> openDocument(BuildContext context) async {
    final prefix = await _pickPrefix(context);
    if (prefix == null || !context.mounted) return;
    final locator = await _askForLocator(
      context,
      title: 'Open a document from GitHub',
      initial: prefix.isEmpty ? 'github:' : '$prefix/',
    );
    if (locator == null || !context.mounted) return;
    if (!await _formatIsUsable(
      context,
      WebworkDocumentFormat.fromLocator(locator),
    )) {
      return;
    }
    if (!context.mounted) return;

    final open = await _guard(context, () => _lifecycle.open(locator));
    if (open == null) return;
    await _remember(locator);
    if (context.mounted) _ws.openDocument(open);
  }

  /// Offers the registered repositories, or goes straight through when none is.
  ///
  /// Null is the dismissal and the empty string is "somewhere else"; see
  /// `showWebworkLocationPicker`. With nothing registered there is no sheet at
  /// all — a dialog offering an empty list teaches the user that the step is
  /// noise, which is the lesson they then apply to the useful one.
  Future<String?> _pickPrefix(BuildContext context) async {
    final registered = locations.locations;
    if (registered.isEmpty) return '';
    return showWebworkLocationPicker(
      context,
      locations: registered,
      onForget: locations.forget,
    );
  }

  /// Registers the repository folder [locator] sits in.
  ///
  /// The **containing folder inside the repository**, not the document: the
  /// group is a list of places to look. A document at the repository root
  /// registers `github:owner/repo`, which is the address a user would
  /// otherwise retype.
  Future<void> _remember(String locator) async {
    final WebworkGitHubLocator parsed;
    try {
      parsed = WebworkGitHubLocator.parse(locator);
    } on FormatException {
      // Unparseable locators are not registered and not reported: the open
      // itself already failed or succeeded on its own terms, and this group is
      // a convenience registry.
      return;
    }
    final segments = parsed.path.split('/');
    final folder = segments.length <= 1 ? '' : segments
        .sublist(0, segments.length - 1)
        .join('/');
    final prefix = 'github:${parsed.owner}/${parsed.repo}'
        '${folder.isEmpty ? '' : '/$folder'}';
    await locations.register(WebworkStorageLocation(
      displayName: folder.isEmpty
          ? '${parsed.owner}/${parsed.repo}'
          : '${parsed.owner}/${parsed.repo}/$folder',
      locator: prefix,
    ));
  }

  @override
  Future<void> switchDocument(BuildContext context) async {
    final locators = _ws.documents.keys.toList();
    if (locators.isEmpty) return;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final locator in locators)
              ListTile(
                title: Text(locator, overflow: TextOverflow.ellipsis),
                trailing: _ws.isDirty(locator)
                    ? const Icon(Icons.circle, size: 8)
                    : null,
                onTap: () => Navigator.pop(context, locator),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    final doc = _ws.documents[chosen];
    if (doc != null) _ws.openSection(locator: chosen, sectionId: doc.rootId);
  }

  @override
  Future<void> importICalendar(BuildContext context) async {
    // The review-before-apply flow lives in the shell; the only part that needs
    // a host is reaching the source. A browser cannot hand us a file path, so
    // the host's contribution is a paste box — which the shell's own flow
    // already accommodates, since it asks for the `.ics` *text*.
    await runWebworkICalendarImport(context, pickFile: () => _pasteIcs(context));
  }

  @override
  Future<void> exportICalendar(BuildContext context) async {
    // The browser's answer to "pick a destination" is a download: the user
    // chooses where it lands afterwards, in their own chrome. So unlike the
    // import — where the missing file API cost us a paste box — the export
    // needs no substitute affordance at all.
    await runWebworkICalendarExport(
      context,
      saveFile: (fileName, ics) async => downloadTextFile(
        fileName: fileName,
        content: ics,
        mimeType: 'text/calendar;charset=utf-8',
      ),
    );
  }

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {
    // Both targets exist in a browser and neither is the desktop's: printing
    // is the engine's own dialog, and "write a file" is a download.
    await runWebworkPrint(
      context,
      sectionId: sectionId,
      printHtml: printHtmlInBrowser,
      saveFile: (fileName, html) async => downloadTextFile(
        fileName: fileName,
        content: html,
        mimeType: 'text/html;charset=utf-8',
      ),
    );
  }

  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) async {
    await runWebworkCopyWithFormatting(
      context,
      sectionId: sectionId,
      placeOnClipboard: ({required String html, required String text}) async =>
          await placeBothFlavorsInBrowser(html: html, text: text)
              ? WebworkClipboardPlacement.both
              : WebworkClipboardPlacement.failed,
    );
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  /// Whether this build can actually carry [format], reporting why when not.
  ///
  /// Refused here, in front of the dialog, rather than left to fail at the
  /// codec: an unregistered codec reports that the locator names no known
  /// format, which reads as a typo. The real reason is worth a sentence.
  Future<bool> _formatIsUsable(
    BuildContext context,
    WebworkDocumentFormat format,
  ) async {
    if (webSupportedFormats.contains(format)) return true;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('webwork-web-format-unsupported'),
        title: const Text('Not available in the browser'),
        content: Text(
          'Encrypted ${format.extension} documents cannot be opened in the '
          'browser build: the KDBX container format uses 64-bit integer fields '
          'that JavaScript cannot represent.\n\n'
          'Open this document in the desktop app, or use a plaintext '
          '.webwork or .webwork.zip bundle here.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return false;
  }

  /// Runs [action], reporting a storage failure as a dialog.
  ///
  /// The desktop host wraps its lifecycle calls in the P8 key flow; there is
  /// nothing to wrap here, because the only format this build opens is
  /// plaintext and a plaintext bundle has no key. What it does need is the
  /// other half the desktop gets for free from a file picker: a locator typed
  /// by hand can name a repository that does not exist, and a browser build
  /// always needs a token it may not have yet.
  Future<T?> _guard<T>(
    BuildContext context,
    Future<T> Function() action,
  ) async {
    try {
      return await action();
    } on WebworkTokenRequiredException {
      if (context.mounted) {
        await _report(context, 'No GitHub token for this session. Use '
            '"Sign in" in the status line and try again.');
      }
      return null;
    } on WebworkStorageException catch (e) {
      if (context.mounted) await _report(context, e.message);
      return null;
    }
  }

  Future<void> _report(BuildContext context, String message) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('webwork-web-storage-error'),
          title: const Text('Could not reach the document'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );

  /// Asks for a `github:owner/repo[@branch]/path` locator.
  ///
  /// Validated with the locator parser itself rather than a regular expression
  /// of its own, so the dialog accepts exactly what the backend accepts — a
  /// second grammar here would drift from the one that matters.
  Future<String?> _askForLocator(
    BuildContext context, {
    required String title,
    required String initial,
  }) =>
      showDialog<String>(
        context: context,
        builder: (context) => _LocatorDialog(title: title, initial: initial),
      );

  Future<String?> _pasteIcs(BuildContext context) => showDialog<String>(
        context: context,
        builder: (context) => const _PasteDialog(),
      );

  static String _slug(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return 'untitled';
    return trimmed.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
  }

  /// A root section id with no `uuid` dependency.
  ///
  /// Format-valid (§3.1 wants a canonical UUID) and unique per document within
  /// a session, which is all a root id has to be: it names a section inside one
  /// container, never a row in a shared table.
  static String _timeOrderedId() {
    final micros = DateTime.now().microsecondsSinceEpoch.toRadixString(16)
        .padLeft(12, '0');
    final tail = micros.substring(micros.length - 12);
    return '${tail.substring(0, 8)}-${tail.substring(8, 12)}-4000-8000-'
        '${DateTime.now().millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0').substring(0, 12)}';
  }
}

class _LocatorDialog extends StatefulWidget {
  final String title;
  final String initial;

  const _LocatorDialog({required this.title, required this.initial});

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
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('webwork-web-locator'),
              controller: _controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'GitHub locator',
                hintText: 'github:owner/repo@branch/path/doc.webwork',
                errorText: _error,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 8),
            Text(
              'The browser build reads and writes plaintext bundles '
              '(.webwork, .webwork.zip) on GitHub.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-web-locator-confirm'),
            onPressed: _submit,
            child: const Text('OK'),
          ),
        ],
      );
}

/// The browser's stand-in for a file picker: paste the `.ics` text.
class _PasteDialog extends StatefulWidget {
  const _PasteDialog();

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Paste an iCalendar (.ics)'),
        content: SizedBox(
          width: 520,
          child: TextField(
            key: const Key('webwork-web-ics'),
            controller: _controller,
            autofocus: true,
            maxLines: 12,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'BEGIN:VCALENDAR…',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-web-ics-confirm'),
            onPressed: () {
              final text = _controller.text.trim();
              Navigator.pop(context, text.isEmpty ? null : text);
            },
            child: const Text('Import'),
          ),
        ],
      );
}
