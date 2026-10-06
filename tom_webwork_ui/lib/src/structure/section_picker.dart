/// The section picker (D5 §3.2, D6 §3.2): the sections of every open
/// document, a filter, and a locator entry for a document that is not open.
///
/// It returns a reference that **resolves** and has been checked: a pick that
/// would make a section embed itself is shown as unavailable with the cycle
/// named, a section of a document on another storage backend is shown as
/// unavailable with the backend named (D3 §2.2), and a document that is not
/// open is opened before its section can be chosen — a target that cannot be
/// read cannot be checked.
///
/// A password section of a KDBX document is offered to every document,
/// plaintext ones included (D10 §3.4): a reference moves no content.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';
import 'structure_dialogs.dart';
import 'structure_flow.dart';

/// What the picker returned.
class WebworkPickedReference {
  final WebworkRef ref;

  /// Whether the reference is an embedded section rather than a sub-section.
  final bool embedded;

  const WebworkPickedReference(this.ref, {this.embedded = true});
}

/// The reference from the document at [fromLocator] to [sectionId] of the
/// document at [toLocator]: bare `#<uuid>` inside one document, and otherwise
/// [toLocator] written **relative to** [fromLocator] (format spec §4.1,
/// [webworkRelativeLocator]) — so the pair keeps resolving wherever the two
/// are opened from together, and the reference does not record the folder
/// this workspace happened to open them in.
WebworkRef webworkReferenceBetween({
  required String fromLocator,
  required String toLocator,
  required String sectionId,
}) => fromLocator == toLocator
    ? WebworkRef.section(sectionId)
    : WebworkRef.section(
        sectionId,
      ).toExternal(webworkRelativeLocator(from: fromLocator, to: toLocator));

/// Asks for a section to reference from [host], a section of the document
/// open at [fromLocator].
///
/// A dialog is built above the shell's scope, so the workspace is handed in
/// rather than looked up, and [opener] is the context the key prompt of a
/// document being opened is raised from.
///
/// [sheetsOnly] is the D7 §2.3 formula-reference pick: only spreadsheet
/// sections are listed, and none is refused for a cycle — a formula reads a
/// value, it does not transclude, so two sheets reading each other is §4.3's
/// `#CYCLE!` rather than a section embedding itself (D7 §5.3).
Future<WebworkPickedReference?> showWebworkSectionPicker(
  BuildContext context, {
  required WebworkAppState app,
  required String fromLocator,
  required WebworkSection host,
  bool embedOnly = false,
  bool sheetsOnly = false,
}) => showDialog<WebworkPickedReference>(
  context: context,
  builder: (_) => _SectionPicker(
    app: app,
    opener: context,
    fromLocator: fromLocator,
    host: host,
    embedOnly: embedOnly,
    sheetsOnly: sheetsOnly,
  ),
);

class _SectionPicker extends StatefulWidget {
  const _SectionPicker({
    required this.app,
    required this.opener,
    required this.fromLocator,
    required this.host,
    required this.embedOnly,
    required this.sheetsOnly,
  });

  /// Whether the pick is a sheet a formula reads (D7 §2.3).
  final bool sheetsOnly;

  /// Whether the pick is always an embedded section: the question the
  /// editor's "Embed section…" asks has one answer, so it is not put.
  final bool embedOnly;

  final WebworkAppState app;
  final BuildContext opener;
  final String fromLocator;
  final WebworkSection host;

  @override
  State<_SectionPicker> createState() => _SectionPickerState();
}

class _SectionPickerState extends State<_SectionPicker> {
  final TextEditingController _filter = TextEditingController();
  final TextEditingController _locator = TextEditingController();
  bool _embedded = true;
  String? _problem;
  bool _opening = false;

  @override
  void dispose() {
    _filter.dispose();
    _locator.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final locator = _locator.text.trim();
    if (locator.isEmpty) return;
    setState(() {
      _opening = true;
      _problem = null;
    });
    final document = await webworkOpenForReference(widget.opener, locator);
    if (!mounted) return;
    setState(() {
      _opening = false;
      _problem = document == null
          ? 'That document could not be opened, so none of its sections can '
                'be referenced.'
          : null;
      if (document != null) _locator.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final resolver = app.resolver;
    final needle = _filter.text.trim().toLowerCase();
    final theme = Theme.of(context);

    final rows = <Widget>[];
    for (final entry in app.workspace.documents.entries) {
      final matching = [
        for (final section in entry.value.sections.values)
          // D10 §3.4: a password section is a reference target like any
          // other — a plaintext document MAY `$ref` one in a KDBX document,
          // and the content stays where it is. The frame draws it as its
          // projection, the headline alone (`WebworkSectionView`).
          if ((!widget.sheetsOnly ||
                  section.type == WebworkSectionType.spreadsheet) &&
              !identical(section, widget.host) &&
              (needle.isEmpty ||
                  section.headline.toLowerCase().contains(needle)))
            section,
      ];
      if (matching.isEmpty) continue;
      // D3 §2.2: a document on another storage backend is listed — it is open,
      // and hiding it would read as a bug — but none of its sections can be
      // picked, and the header says why.
      final crossing = webworkCrossBackendReference(
        holder: widget.fromLocator,
        written: entry.key,
      );
      rows.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
          child: Text(entry.key, style: theme.textTheme.labelSmall),
        ),
      );
      if (crossing != null) {
        rows.add(
          Padding(
            key: Key('webwork-pick-cross-backend-${entry.key}'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              crossing.message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        );
      }
      for (final section in matching) {
        final ref = webworkReferenceBetween(
          fromLocator: widget.fromLocator,
          toLocator: entry.key,
          sectionId: section.id,
        );
        final cycle = crossing != null || widget.sheetsOnly
            ? null
            : webworkReferenceCycle(
                host: widget.host,
                ref: ref,
                resolver: resolver,
              );
        final available = crossing == null && cycle == null;
        rows.add(
          ListTile(
            key: Key('webwork-pick-${section.id}'),
            dense: true,
            enabled: available,
            title: Text(
              section.headline.isEmpty ? section.id : section.headline,
            ),
            subtitle: Text(switch ((crossing, cycle)) {
              (final crossing?, _) =>
                'On the ${crossing.targetBackend} storage backend',
              (_, final cycle?) =>
                'Would embed itself: ${[for (final s in cycle) s.headline.isEmpty ? s.id : s.headline].join(' → ')}',
              _ => webworkSectionTypeLabel(section.type),
            }),
            onTap: !available
                ? null
                : () => Navigator.of(
                    context,
                  ).pop(WebworkPickedReference(ref, embedded: _embedded)),
          ),
        );
      }
    }

    return AlertDialog(
      key: const Key('webwork-section-picker'),
      title: Text(
        widget.sheetsOnly
            ? 'Reference a sheet'
            : widget.embedOnly
            ? 'Embed section'
            : 'Insert reference',
      ),
      // Fills 420 px where there are 420 px, so the list takes the room; where
      // there are not — a phone in landscape, or double text scale — the
      // filter, the locator row and the checkbox alone are taller than the
      // window, so the whole content scrolls and the list is a bounded slice
      // of it (woneqrc7). The old fixed height overflowed by the difference.
      content: SizedBox(
        width: 460,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The floor scales with the text: the filter, the locator row
            // and the checkbox are text-sized, so what they need at 2.0 is
            // twice what they need at 1.0.
            final fills =
                constraints.maxHeight >=
                MediaQuery.textScalerOf(context).scale(_minFillHeight);
            final column = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: fills ? MainAxisSize.max : MainAxisSize.min,
              children: [
                TextField(
                  key: const Key('webwork-pick-filter'),
                  controller: _filter,
                  decoration: const InputDecoration(
                    labelText: 'Filter by headline',
                    prefixIcon: Icon(Icons.search, size: 18),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                if (fills)
                  Expanded(
                    child: rows.isEmpty
                        ? const Center(child: Text('No section matches.'))
                        : ListView(children: rows),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: _sliceHeight),
                    child: rows.isEmpty
                        ? const SizedBox(
                            height: 48,
                            child: Center(child: Text('No section matches.')),
                          )
                        : ListView(shrinkWrap: true, children: rows),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('webwork-pick-locator'),
                        controller: _locator,
                        decoration: const InputDecoration(
                          labelText: 'Open another document (locator)',
                        ),
                        onSubmitted: (_) => _open(),
                      ),
                    ),
                    TextButton(
                      key: const Key('webwork-pick-open'),
                      onPressed: _opening ? null : _open,
                      child: const Text('Open'),
                    ),
                  ],
                ),
                if (_problem != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      _problem!,
                      key: const Key('webwork-pick-problem'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                if (!widget.embedOnly && !widget.sheetsOnly)
                  CheckboxListTile(
                    key: const Key('webwork-pick-embedded'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _embedded,
                    title: const Text('Embedded (shown in place)'),
                    onChanged: (on) => setState(() => _embedded = on ?? true),
                  ),
              ],
            );
            return fills
                ? SizedBox(
                    height: math.min(_fillHeight, constraints.maxHeight),
                    child: column,
                  )
                : SingleChildScrollView(child: column);
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

/// The content height the picker fills when the window allows it.
const double _fillHeight = 420;

/// The least height the picker fills: the filter, the locator row and the
/// checkbox, plus a few rows of list. Below it the content scrolls.
const double _minFillHeight = 280;

/// The most of a shorter window the section list takes, so the filter, the
/// locator row and the checkbox stay reachable by scrolling the dialog.
const double _sliceHeight = 160;
