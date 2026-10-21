/// The dialogs of the D4 §2.4 Structure group.
///
/// They ask; they do not decide. What may be selected, what it may become and
/// why a combination is withheld all come from core, so a dialog cannot offer
/// something the operation would then refuse on principle.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// A message with nothing to choose: a refusal, or an action that does not
/// apply. [items] names what the message is about.
Future<void> showWebworkStructureNotice(
  BuildContext context, {
  required String title,
  required String message,
  List<String> items = const [],
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    key: const Key('webwork-structure-notice'),
    // Eight affected items on a phone are taller than the window; the
    // dialog scrolls rather than overflows (woneqrc7).
    scrollable: true,
    title: Text(title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message),
        if (items.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Affected: ${items.join(', ')}'),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('OK'),
      ),
    ],
  ),
);

/// How a section type reads in a sentence.
String webworkSectionTypeLabel(WebworkSectionType type) => switch (type) {
  WebworkSectionType.text => 'Text',
  WebworkSectionType.spreadsheet => 'Spreadsheet',
  WebworkSectionType.todo => 'Task list',
  WebworkSectionType.kanban => 'Board',
  WebworkSectionType.calendar => 'Calendar',
  WebworkSectionType.password => 'Password',
  WebworkSectionType.container => 'Container',
  WebworkSectionType.dataset => 'Dataset',
  WebworkSectionType.script => 'Script',
  WebworkSectionType.unknown => 'Unsupported type',
};

// ---------------------------------------------------------------------------
// Extract
// ---------------------------------------------------------------------------

/// What the extract dialog was asked for.
class WebworkExtractRequest {
  final WebworkSelection selection;
  final WebworkSectionType target;

  const WebworkExtractRequest(this.selection, this.target);
}

/// One selectable unit of a section, in body order.
class _Unit {
  final String id;
  final String label;

  const _Unit(this.id, this.label);
}

String _short(String text) {
  final line = text.trim().split('\n').first;
  if (line.isEmpty) return '(empty)';
  return line.length <= 60 ? line : '${line.substring(0, 60)}…';
}

/// The units of [section] the dialog lists, or null for a type selected by
/// range (a sheet) or by line (a script).
List<_Unit>? _unitsOf(WebworkSection section) {
  switch (section.type) {
    case WebworkSectionType.text:
      final blocks = section.content['blocks'];
      const codec = WebworkRichTextCodec();
      return [
        for (final (index, block)
            in (blocks is List ? blocks : const []).indexed)
          if (block is Map)
            _Unit(
              (block['id'] as String?) ?? '$index',
              '${index + 1}. '
              '${block['type'] == webworkEmbedBlockType ? '(embedded section)' : _short(codec.textLines({
                      'blocks': [block],
                    }).join(' '))}',
            ),
      ];
    case WebworkSectionType.todo:
      return [
        for (final item
            in const WebworkTodoCodec().listFromSection(section).items)
          _Unit(item.id, _short(item.title)),
      ];
    case WebworkSectionType.calendar:
      return [
        for (final a in WebworkCalendarCodec.sortedAppointments(
          const WebworkCalendarCodec().appointmentsFromSection(section),
        ))
          _Unit(
            a.id,
            '${CalendarAppointment.encodeDate(a.start)} — ${_short(a.title)}',
          ),
      ];
    case WebworkSectionType.container:
      final document = section.document;
      return [
        for (final (index, child) in section.children.indexed)
          _Unit(
            '$index',
            '${index + 1}. '
                '${_short(document?.resolveRef(child.ref)?.headline ?? child.ref.encode())}',
          ),
      ];
    default:
      return null;
  }
}

/// Asks what to extract out of [section] and what it should become.
///
/// [anchor] is the block, item, appointment or cell the section's editor last
/// reported; it is what the dialog opens with selected.
Future<WebworkExtractRequest?> showWebworkExtractDialog(
  BuildContext context, {
  required WebworkSection section,
  String? anchor,
}) => showDialog<WebworkExtractRequest>(
  context: context,
  builder: (context) => _ExtractDialog(section: section, anchor: anchor),
);

class _ExtractDialog extends StatefulWidget {
  const _ExtractDialog({required this.section, this.anchor});

  final WebworkSection section;
  final String? anchor;

  @override
  State<_ExtractDialog> createState() => _ExtractDialogState();
}

class _ExtractDialogState extends State<_ExtractDialog> {
  late final List<_Unit>? _units = _unitsOf(widget.section);
  late final Set<String> _chosen = {
    if (_units != null)
      if (_units.any((u) => u.id == widget.anchor))
        widget.anchor!
      else if (_units.isNotEmpty)
        _units.first.id,
  };
  late final TextEditingController _range = TextEditingController(
    text: widget.section.type == WebworkSectionType.spreadsheet
        ? (widget.anchor ?? 'A1')
        : '',
  );
  late final TextEditingController _from = TextEditingController(text: '1');
  late final TextEditingController _to = TextEditingController(
    text: widget.section.type == WebworkSectionType.script
        ? '${((widget.section.content['source'] as String?) ?? '').split('\n').length}'
        : '1',
  );
  late WebworkSectionType _target =
      webworkExtractionTargets(
        widget.section.type,
      ).contains(widget.section.type)
      ? widget.section.type
      : webworkExtractionTargets(widget.section.type).first;
  String? _problem;

  /// Whether the type is selected as one contiguous run.
  bool get _contiguous =>
      widget.section.type == WebworkSectionType.text ||
      widget.section.type == WebworkSectionType.container;

  @override
  void dispose() {
    _range.dispose();
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  WebworkSelection? _selection() {
    final units = _units;
    switch (widget.section.type) {
      case WebworkSectionType.spreadsheet:
        try {
          return WebworkCellRange(CellRect.parse(_range.text));
        } on FormatException {
          _problem = 'Enter a range such as B2:C4.';
          return null;
        }
      case WebworkSectionType.script:
        final from = int.tryParse(_from.text.trim());
        final to = int.tryParse(_to.text.trim());
        if (from == null || to == null || from < 1 || to < from) {
          _problem =
              'Enter a first and a last line, the last not before the '
              'first.';
          return null;
        }
        return WebworkLineRange(from, to - from + 1);
      default:
        if (units == null || _chosen.isEmpty) {
          _problem = 'Select at least one.';
          return null;
        }
        final picked = [
          for (final (index, unit) in units.indexed)
            if (_chosen.contains(unit.id)) index,
        ];
        if (_contiguous) {
          if (picked.last - picked.first + 1 != picked.length) {
            _problem =
                'The selection must be one unbroken run: nothing '
                'unselected between the first and the last.';
            return null;
          }
          return widget.section.type == WebworkSectionType.text
              ? WebworkBlockRange(picked.first, picked.length)
              : WebworkChildRange(picked.first, picked.length);
        }
        final ids = [for (final index in picked) units[index].id];
        return widget.section.type == WebworkSectionType.todo
            ? WebworkItemSelection(ids)
            : WebworkAppointmentSelection(ids);
    }
  }

  @override
  Widget build(BuildContext context) {
    final units = _units;
    final targets = webworkExtractionTargets(widget.section.type);
    return AlertDialog(
      key: const Key('webwork-extract-dialog'),
      title: const Text('Extract to section'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (units != null)
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final unit in units)
                      CheckboxListTile(
                        key: Key('webwork-extract-unit-${unit.id}'),
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _chosen.contains(unit.id),
                        title: Text(unit.label),
                        onChanged: (on) => setState(() {
                          _problem = null;
                          on == true
                              ? _chosen.add(unit.id)
                              : _chosen.remove(unit.id);
                        }),
                      ),
                  ],
                ),
              )
            else if (widget.section.type == WebworkSectionType.spreadsheet)
              TextField(
                key: const Key('webwork-extract-range'),
                controller: _range,
                decoration: const InputDecoration(labelText: 'Cell range'),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('webwork-extract-from-line'),
                      controller: _from,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'First line',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const Key('webwork-extract-to-line'),
                      controller: _to,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Last line'),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<WebworkSectionType>(
              key: const Key('webwork-extract-target'),
              initialValue: _target,
              // The field's width, not its widest option's: at double text
              // scale on a phone the option was wider than the dialog
              // (woneqrc7).
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Becomes'),
              items: [
                for (final target in targets)
                  DropdownMenuItem(
                    key: Key('webwork-extract-target-${target.name}'),
                    value: target,
                    child: Text(
                      webworkSectionTypeLabel(target),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() => _target = value ?? _target),
            ),
            if (_problem != null) ...[
              const SizedBox(height: 8),
              Text(
                _problem!,
                key: const Key('webwork-extract-problem'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-extract-confirm'),
          onPressed: () {
            _problem = null;
            final selection = _selection();
            if (selection == null) {
              setState(() {});
              return;
            }
            Navigator.of(
              context,
            ).pop(WebworkExtractRequest(selection, _target));
          },
          child: const Text('Extract'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Inline
// ---------------------------------------------------------------------------

/// One reference the active section holds, and what inlining it would mean.
class WebworkInlineCandidate {
  final WebworkRef ref;

  /// The section it resolves to, or null when it does not resolve.
  final WebworkSection? part;

  /// Why it cannot be inlined, or null when it can.
  final String? refusal;

  /// The other places that reference the part, among the open documents.
  final List<WebworkReferenceSite> sharedWith;

  /// Whether this section itself holds the reference more than once.
  final bool heldTwice;

  const WebworkInlineCandidate({
    required this.ref,
    required this.part,
    required this.refusal,
    required this.sharedWith,
    this.heldTwice = false,
  });

  bool get shared => sharedWith.isNotEmpty || heldTwice;

  String get label {
    final part = this.part;
    if (part == null) return ref.encode();
    return part.headline.isEmpty ? ref.encode() : part.headline;
  }
}

/// What the inline dialog was asked for.
class WebworkInlineChoice {
  final WebworkInlineCandidate candidate;
  final WebworkInlineMode mode;
  final bool deletePart;

  const WebworkInlineChoice(
    this.candidate,
    this.mode, {
    this.deletePart = false,
  });
}

/// The §3.1 sentence every inline shows: what cannot be seen from here.
const String webworkUnloadedReferencesCaveat =
    'Documents that are not open may still reference this section, and that '
    'cannot be checked from here.';

/// Asks which reference of [host] to inline, and how.
Future<WebworkInlineChoice?> showWebworkInlineDialog(
  BuildContext context, {
  required WebworkSection host,
  required List<WebworkInlineCandidate> candidates,
}) => showDialog<WebworkInlineChoice>(
  context: context,
  builder: (context) => _InlineDialog(host: host, candidates: candidates),
);

class _InlineDialog extends StatefulWidget {
  const _InlineDialog({required this.host, required this.candidates});

  final WebworkSection host;
  final List<WebworkInlineCandidate> candidates;

  @override
  State<_InlineDialog> createState() => _InlineDialogState();
}

class _InlineDialogState extends State<_InlineDialog> {
  late WebworkInlineCandidate _chosen = widget.candidates.firstWhere(
    (c) => c.refusal == null,
    orElse: () => widget.candidates.first,
  );

  @override
  Widget build(BuildContext context) {
    final chosen = _chosen;
    final external = !chosen.ref.isInternal;
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('webwork-inline-dialog'),
      // The candidates, their refusal and their other sites are taller than a
      // phone; the dialog scrolls as a whole, and the list is laid out in
      // full inside it rather than scrolling on its own (woneqrc7).
      scrollable: true,
      title: const Text('Inline section'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RadioGroup<WebworkInlineCandidate>(
              groupValue: chosen,
              onChanged: (value) => setState(() => _chosen = value ?? _chosen),
              // A column, not a shrink-wrapped list: a scrollable dialog
              // measures its content's intrinsic height, which a viewport
              // refuses to report, and the candidates are a handful.
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final candidate in widget.candidates)
                    RadioListTile<WebworkInlineCandidate>(
                      key: Key(
                        'webwork-inline-candidate-${candidate.ref.sectionId}',
                      ),
                      dense: true,
                      value: candidate,
                      title: Text(candidate.label),
                      subtitle: candidate.part == null
                          ? null
                          : Text(webworkSectionTypeLabel(candidate.part!.type)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (chosen.refusal != null)
              Text(
                'Cannot be inlined: ${chosen.refusal}',
                key: const Key('webwork-inline-refusal'),
                style: TextStyle(color: theme.colorScheme.error),
              )
            else ...[
              if (chosen.shared)
                Text(
                  'This section is shared. It is also referenced from: '
                  '${[if (chosen.heldTwice) 'this section, a second time', for (final site in chosen.sharedWith) '${site.headline.isEmpty ? site.sectionId : site.headline}'
                        '${site.documentLocator == null ? '' : ' (${site.documentLocator})'}'].join('; ')}. '
                  'Inlining a copy leaves it in place for them.',
                  key: const Key('webwork-inline-shared-warning'),
                ),
              if (external)
                const Text(
                  'This section lives in another document, so it stays there; '
                  'its content is copied in.',
                  key: Key('webwork-inline-external'),
                ),
              const SizedBox(height: 8),
              const Text(
                webworkUnloadedReferencesCaveat,
                key: Key('webwork-inline-unloaded-caveat'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (chosen.refusal == null)
          TextButton(
            key: const Key('webwork-inline-copy'),
            onPressed: () => Navigator.of(
              context,
            ).pop(WebworkInlineChoice(chosen, WebworkInlineMode.copy)),
            child: const Text('Inline a copy'),
          ),
        // Moving out a shared part would leave its other sites reading
        // content that now also lives here, under the same identities — so a
        // shared part is copied or left alone (§3.1).
        if (chosen.refusal == null && !chosen.shared && !external)
          FilledButton(
            key: const Key('webwork-inline-move'),
            onPressed: () => Navigator.of(context).pop(
              WebworkInlineChoice(
                chosen,
                WebworkInlineMode.move,
                deletePart: true,
              ),
            ),
            child: const Text('Inline and delete the section'),
          ),
      ],
    );
  }
}
