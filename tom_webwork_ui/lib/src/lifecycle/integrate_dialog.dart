/// W12 — the integrate-on-save dialog (D4 §4.3 step 1, D5 §4.1).
///
/// Lists every external document the saving document references, each with a
/// checkbox, a deep/shallow choice and one checkbox per referenced section.
/// **Nothing is selected by default**: integration copies content in and
/// severs the live link to its source, which is a decision, not a default.
///
/// Two kinds of row carry no checkbox. A password section in a plaintext
/// document is listed as "kept external: passwords cannot be integrated into
/// a plaintext document" (D10 §3.4), and a source that could not be read is
/// listed with the reason — there is nothing to copy from it. A password the
/// selection would reach only through another section (a deep integration)
/// is listed below the sources, from the same preview the save then runs.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Shows the W12 dialog and returns the integrations the user chose.
///
/// An empty list is **Keep references** — save without integrating. Null is
/// a dismissal, which cancels the save.
///
/// [unavailable] maps a source locator to why it could not be read.
Future<List<WebworkIntegration>?> showWebworkIntegrateDialog(
  BuildContext context, {
  required WebworkDocument host,
  required List<WebworkIntegrationSource> sources,
  required WebworkDocumentResolver resolver,
  required bool hostEncrypted,
  Map<String, String> unavailable = const {},
}) =>
    showDialog<List<WebworkIntegration>>(
      context: context,
      builder: (context) => WebworkIntegrateDialog(
        host: host,
        sources: sources,
        resolver: resolver,
        hostEncrypted: hostEncrypted,
        unavailable: unavailable,
      ),
    );

/// The W12 dialog body. Pops a `List<WebworkIntegration>`.
class WebworkIntegrateDialog extends StatefulWidget {
  final WebworkDocument host;
  final List<WebworkIntegrationSource> sources;
  final WebworkDocumentResolver resolver;
  final bool hostEncrypted;
  final Map<String, String> unavailable;

  const WebworkIntegrateDialog({
    super.key,
    required this.host,
    required this.sources,
    required this.resolver,
    required this.hostEncrypted,
    this.unavailable = const {},
  });

  @override
  State<WebworkIntegrateDialog> createState() => _WebworkIntegrateDialogState();
}

class _WebworkIntegrateDialogState extends State<WebworkIntegrateDialog> {
  /// Source locator → the selected section ids. Empty by default.
  final Map<String, Set<String>> _selected = {};

  /// Source locator → mode. Shallow until changed: it copies exactly what is
  /// ticked, which is what a reader of the list expects a tick to mean.
  final Map<String, WebworkIntegrationMode> _modes = {};

  WebworkIntegrationMode _mode(String locator) =>
      _modes[locator] ?? WebworkIntegrationMode.shallow;

  /// The sections of [source] that a tick can select.
  List<String> _selectable(WebworkIntegrationSource source) {
    final document = source.document;
    if (document == null) return const [];
    return [
      for (final id in source.sectionIds)
        if (_keptExternal(document, id) == null &&
            document.sections.containsKey(id))
          id,
    ];
  }

  /// Why [id] of [document] can never be integrated here, or null.
  String? _keptExternal(WebworkDocument document, String id) {
    final section = document.sections[id];
    if (section == null) return null;
    if (section.type == WebworkSectionType.password && !widget.hostEncrypted) {
      return webworkPasswordKeptExternalReason;
    }
    return null;
  }

  List<WebworkIntegration> get _integrations => [
        for (final source in widget.sources)
          if (_selected[source.locator]?.isNotEmpty ?? false)
            WebworkIntegration(
              sourceLocator: source.locator,
              mode: _mode(source.locator),
              sectionIds: Set.unmodifiable(_selected[source.locator]!),
            ),
      ];

  /// Password sections the current selection reaches only transitively.
  List<WebworkKeptExternal> _reachedPasswords() {
    final integrations = _integrations;
    if (integrations.isEmpty) return const [];
    try {
      final preview = webworkPreviewIntegration(
        host: widget.host,
        integrations: integrations,
        resolver: widget.resolver,
        hostEncrypted: widget.hostEncrypted,
      );
      final listed = {
        for (final source in widget.sources)
          for (final id in source.sectionIds) '${source.locator}#$id',
      };
      return [
        for (final kept in preview.keptExternal)
          if (!listed.contains('${kept.sourceLocator}#${kept.sectionId}'))
            kept,
      ];
    } on Object {
      // The save runs the same plan and reports a refusal itself.
      return const [];
    }
  }

  void _toggleDocument(WebworkIntegrationSource source, bool? value) {
    setState(() {
      final selectable = _selectable(source);
      final selected = _selected[source.locator] ??= {};
      if (selected.length == selectable.length) {
        selected.clear();
      } else {
        selected
          ..clear()
          ..addAll(selectable);
      }
    });
  }

  void _toggleSection(String locator, String id) {
    setState(() {
      final selected = _selected[locator] ??= {};
      if (!selected.remove(id)) selected.add(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final count = widget.sources.length;
    final integrations = _integrations;
    final reached = _reachedPasswords();
    return AlertDialog(
      key: const Key('webwork-integrate-dialog'),
      scrollable: true,
      title: const Text('Save — external references'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('This document references $count external '
                'document${count == 1 ? '' : 's'}.'),
            const Text('Integrate copies sections in (UUIDs retained).'),
            const SizedBox(height: 12),
            for (final (index, source) in widget.sources.indexed)
              ..._sourceRows(context, index, source),
            if (reached.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Reached through the selection:', style: small),
              for (final kept in reached)
                Padding(
                  key: Key('webwork-integrate-reached-${kept.sectionId}'),
                  padding: const EdgeInsets.only(left: 8, top: 2),
                  child: Text(
                    '§ ${kept.headline}  ${_shortId(kept.sectionId)} — '
                    '${kept.message}',
                    style: small,
                  ),
                ),
            ],
            const SizedBox(height: 12),
            Text(
              'deep = include transitive tree; shallow = only these sections, '
              'onward refs stay external',
              style: small,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-integrate-keep'),
          onPressed: () =>
              Navigator.pop(context, const <WebworkIntegration>[]),
          child: const Text('Keep references'),
        ),
        FilledButton(
          key: const Key('webwork-integrate-apply'),
          onPressed: integrations.isEmpty
              ? null
              : () => Navigator.pop(context, integrations),
          child: const Text('Integrate + Save'),
        ),
      ],
    );
  }

  List<Widget> _sourceRows(
    BuildContext context,
    int index,
    WebworkIntegrationSource source,
  ) {
    final small = Theme.of(context).textTheme.bodySmall;
    final label = source.written.first;
    final document = source.document;
    final failure = widget.unavailable[source.locator];
    if (document == null) {
      return [
        Padding(
          key: Key('webwork-integrate-unavailable-$index'),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            '$label — unavailable: ${failure ?? 'the document could not be '
                'read'}; its references are kept',
          ),
        ),
      ];
    }
    final selectable = _selectable(source);
    final selected = _selected[source.locator] ?? const <String>{};
    final bool? state = selected.isEmpty
        ? false
        : selected.length == selectable.length
            ? true
            : null;
    return [
      Row(
        children: [
          Checkbox(
            key: Key('webwork-integrate-doc-$index'),
            tristate: true,
            value: state,
            onChanged:
                selectable.isEmpty ? null : (v) => _toggleDocument(source, v),
          ),
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
          DropdownButton<WebworkIntegrationMode>(
            key: Key('webwork-integrate-mode-$index'),
            value: _mode(source.locator),
            items: [
              for (final mode in WebworkIntegrationMode.values)
                DropdownMenuItem(value: mode, child: Text(mode.name)),
            ],
            onChanged: (mode) => setState(() {
              if (mode != null) _modes[source.locator] = mode;
            }),
          ),
        ],
      ),
      for (final id in source.sectionIds)
        Padding(
          padding: const EdgeInsets.only(left: 24),
          child: _sectionRow(context, source, document, id, selected, small),
        ),
    ];
  }

  Widget _sectionRow(
    BuildContext context,
    WebworkIntegrationSource source,
    WebworkDocument document,
    String id,
    Set<String> selected,
    TextStyle? small,
  ) {
    final section = document.sections[id];
    if (section == null) {
      return Padding(
        key: Key('webwork-integrate-missing-$id'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text('${_shortId(id)} — not in this document; the reference '
            'is broken and stays as it is', style: small),
      );
    }
    final kept = _keptExternal(document, id);
    final name = '§ ${section.headline}  ${_shortId(id)}';
    if (kept != null) {
      return Padding(
        key: Key('webwork-integrate-kept-$id'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text('$name — kept external: $kept', style: small),
      );
    }
    return Row(
      children: [
        Checkbox(
          key: Key('webwork-integrate-section-$id'),
          value: selected.contains(id),
          onChanged: (_) => _toggleSection(source.locator, id),
        ),
        Expanded(child: Text(name, overflow: TextOverflow.ellipsis)),
      ],
    );
  }
}

/// The W12 short id: the UUID's last eight characters.
String _shortId(String id) =>
    id.length > 8 ? '…--${id.substring(id.length - 8)}' : id;

/// The notice a save that did not complete after an integration shows: the
/// integration is kept, and the user is told so (D5 §4.2: a failed save
/// leaves the integrated in-memory state intact and dirty).
Future<void> showWebworkIntegratedNotSaved(BuildContext context) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('webwork-integrated-not-saved'),
        scrollable: true,
        title: const Text('Integrated, not saved'),
        content: const Text(
          'The references were integrated, but the document was not saved. '
          'The integrated sections stay in the document, which is still '
          'unsaved; Undo takes the whole integration back in one step.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );

/// The notice an integration the core refused shows. Nothing was written.
Future<void> showWebworkIntegrationRefused(
  BuildContext context,
  String reason,
) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('webwork-integration-refused'),
        scrollable: true,
        title: const Text('Nothing was integrated'),
        content: Text('$reason The document was not changed and not saved.'),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
