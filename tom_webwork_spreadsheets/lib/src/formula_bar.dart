import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The headlines of the sheets [formula] reads through D7 §2.3 references,
/// each as `'<reference>' → <headline>`, in source order and without repeats.
///
/// What the editor shows beside a cross-section reference (§2.3: "display
/// uses the target's headline as a tooltip; the stored form is always the UUID
/// reference"). [resolve] is the render scope's resolver; a reference it
/// cannot place says so rather than vanishing from the list.
List<String> webworkFormulaReferenceHeadlines(
  String formula,
  WebworkSection? Function(WebworkRef ref) resolve,
) {
  if (!formula.startsWith('=')) return const [];
  final out = <String>[];
  final seen = <String>{};
  for (final node in formulaReferences(formula)) {
    final sheet = switch (node) {
      CellReference(:final sheet) => sheet,
      RangeReference(:final sheet) => sheet,
      _ => null,
    };
    if (sheet == null || !seen.add(sheet)) continue;
    WebworkSection? target;
    try {
      target = resolve(WebworkRef.parse(sheet));
    } on FormatException {
      target = null;
    }
    final name = target == null
        ? 'not found'
        : target.headline.isEmpty
            ? target.id
            : target.headline;
    out.add("'$sheet' → $name");
  }
  return out;
}

/// D7 §5.1's formula bar: the active cell's address and its **raw form** — a
/// literal, the `=` source, or a section cell's reference, which is read-only
/// (§5.2) and comes with an *Open section* affordance instead.
///
/// Typing here is the same edit as typing in the cell: [onCommit] receives the
/// text, and the grid applies it through `SheetEngine.setRaw`. It commits on
/// Enter, so each commit is one edit and one undo entry.
class WebworkFormulaBar extends StatefulWidget {
  /// The active cell, or null before one is chosen.
  final CellAddress? address;

  /// The active cell's raw form.
  final String raw;

  /// Whether the active cell holds an embedded section.
  final bool isSection;

  /// Whether the grid takes edits at all.
  final bool editable;

  final ValueChanged<String> onCommit;

  /// Opens the active section cell's section, or null where nothing can.
  final VoidCallback? onOpenSection;

  /// The D7 §2.3 picker, answering the quoted reference to insert, or null
  /// where there is no shell to pick from.
  final Future<WebworkRef?> Function()? onPickReference;

  /// [webworkFormulaReferenceHeadlines] over the text being edited.
  final List<String> Function(String formula) headlinesOf;

  const WebworkFormulaBar({
    super.key,
    required this.address,
    required this.raw,
    required this.isSection,
    required this.editable,
    required this.onCommit,
    required this.headlinesOf,
    this.onOpenSection,
    this.onPickReference,
  });

  @override
  State<WebworkFormulaBar> createState() => _WebworkFormulaBarState();
}

class _WebworkFormulaBarState extends State<WebworkFormulaBar> {
  late final TextEditingController _text =
      TextEditingController(text: widget.raw);
  final FocusNode _focus = FocusNode();

  @override
  void didUpdateWidget(WebworkFormulaBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.address != oldWidget.address || widget.raw != oldWidget.raw) {
      _text.text = widget.raw;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    if (widget.address == null || widget.isSection) return;
    if (_text.text == widget.raw) return;
    widget.onCommit(_text.text);
  }

  /// Inserts the picked reference at the cursor as `'<ref>'!A1`, and selects
  /// the `A1` so the address is the next thing typed.
  Future<void> _pickReference() async {
    final pick = widget.onPickReference;
    if (pick == null) return;
    final ref = await pick();
    if (ref == null || !mounted) return;
    var text = _text.text;
    var selection = _text.selection;
    if (!text.startsWith('=')) {
      text = '=$text';
      selection = TextSelection.collapsed(offset: text.length);
    }
    // Never before the `=`, never past the end.
    int place(int offset) => offset < 1 ? 1 : (offset > text.length ? text.length : offset);
    final from = selection.isValid ? place(selection.start) : text.length;
    final to = selection.isValid ? place(selection.end) : text.length;
    final quoted = "'${ref.encode()}'!";
    final a1 = from + quoted.length;
    _text.value = TextEditingValue(
      text: text.replaceRange(from, to, '${quoted}A1'),
      selection: TextSelection(baseOffset: a1, extentOffset: a1 + 2),
    );
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final address = widget.address;
    final editing = widget.editable && address != null && !widget.isSection;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        children: [
          Container(
            width: 64,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              border: Border.all(color: theme.dividerColor),
            ),
            child: Text(
              address?.encode() ?? '',
              key: const Key('webwork-sheet-address'),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: TextField(
              key: const Key('webwork-formula-bar'),
              controller: _text,
              focusNode: _focus,
              readOnly: !editing,
              enabled: address != null,
              style: widget.isSection
                  ? theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.hintColor)
                  : null,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _commit(),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: _text,
            builder: (context, value, _) {
              final headlines = widget.isSection
                  ? const <String>[]
                  : widget.headlinesOf(value.text);
              if (headlines.isEmpty) return const SizedBox.shrink();
              return Tooltip(
                key: const Key('webwork-formula-ref-tooltip'),
                message: 'Reads ${headlines.join('\n')}',
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.link, size: 18),
                ),
              );
            },
          ),
          if (editing && widget.onPickReference != null)
            IconButton(
              key: const Key('webwork-formula-insert-reference'),
              tooltip: 'Insert a reference to another sheet',
              icon: const Icon(Icons.add_link, size: 18),
              onPressed: _pickReference,
            ),
          if (widget.isSection && widget.onOpenSection != null)
            IconButton(
              key: const Key('webwork-formula-open-section'),
              tooltip: 'Open section',
              icon: const Icon(Icons.open_in_new, size: 18),
              onPressed: widget.onOpenSection,
            ),
        ],
      ),
    );
  }
}
