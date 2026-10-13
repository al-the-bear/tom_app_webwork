import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'page_break_block.dart';

/// The `text` content type's registered body (D6): the stored
/// `content.blocks` drawn as widgets.
///
/// **It lives here, and the §3.7 frame does not.** The frame dispatches over
/// every section type and so belongs to none of them; this renders one type's
/// blocks and belongs to exactly the package that owns that type. Until
/// woneprpc55 the two were the same file in `tom_webwork_ui`, which is how the
/// shell came to hold a second, partial type switch beside its registry.
///
/// Read-only by nature. `WebworkContentViewContext.readOnly` is not consulted
/// because there is nothing here to withhold — this draws blocks and offers no
/// affordance to change one. The editing surface for a `text` section is the
/// `appflowy_editor` instance the D6 editor stands up, in the section's own
/// tab; this is what a section embedded inside a host shows (D6 §3.3: an
/// embed is a view).
///
/// **It never calls `data.onBlockSelected`.** The blocks it draws have ids
/// the section resolves, so a report *would* anchor — on a section that is
/// not the tab's subject, since this body is only ever built at depth ≥ 1,
/// inside a host. D2 §4.1 says an embed keeps the discarding default; this
/// body keeps it by having no selection to report at all, so the rule does
/// not depend on which context a host happened to hand in.
class WebworkTextSectionBody extends StatelessWidget {
  const WebworkTextSectionBody({super.key, required this.data});

  final WebworkContentViewContext data;

  @override
  Widget build(BuildContext context) {
    // Core's one walk of the body (D5 §7). It is total over the D6 §2.2 block
    // set, and what it hands over is a sealed set of blocks, so the `switch`
    // below is total too: a block added to either does not compile here.
    final blocks = const WebworkRichTextCodec().project(data.section.content);
    final rows = <Widget>[];
    var ordinal = 0;
    for (final block in blocks) {
      ordinal = block is WebworkListItemBlock && block.ordered
          ? ordinal + 1
          : 0;
      // Keyed by position: the rows below carry keys that name their kind
      // (`webwork-block-code`, `webwork-block-quote`, …), and a Column
      // refuses two children with one key — so two code blocks, or two
      // quotes, in one body would not build. The position is the sibling
      // key; the kind stays on the row, where a test finds it.
      rows.add(
        KeyedSubtree(
          key: ValueKey(rows.length),
          child: _render(context, block, ordinal),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }

  static const double _indentStep = 16;

  Widget _indented(int indent, Widget child) => indent <= 0
      ? child
      : Padding(
          padding: EdgeInsets.only(left: indent * _indentStep),
          child: child,
        );

  Widget _render(
    BuildContext context,
    WebworkSerializedBlock block,
    int ordinal,
  ) => switch (block) {
    // The projection's level counts the section headline as 1; the
    // stored level is one less, and §3.7 rebases that into the host.
    WebworkHeadingBlock(:final level, :final text) => WebworkHeadline(
      heading: WebworkRebasedHeading.under(data.depth, level - 1),
      text: text,
    ),
    WebworkParagraphBlock(:final indent, :final quote) => _indented(
      indent,
      quote
          ? Container(
              key: const Key('webwork-block-quote'),
              padding: const EdgeInsets.only(left: 8),
              // The quote bar is the scheme's primary, as in the editor
              // (wonetestb4): a bare BorderSide is black, invisible on the
              // dark surface.
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    width: 3,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              child: _text(block.runs),
            )
          : _text(block.runs),
    ),
    WebworkListItemBlock(:final indent, :final checked, :final ordered) =>
      _indented(
        indent,
        checked != null
            ? _TodoBlockRow(checked: checked, text: block.text)
            : _text(block.runs, prefix: ordered ? '$ordinal. ' : '• '),
      ),
    // Plain rendering (D6 §2.2): the source, monospaced, and the
    // language as a label when there is one. No highlighting, nothing
    // that runs.
    WebworkCodeBlock(:final source, :final language) => Container(
      key: const Key('webwork-block-code'),
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Theme.of(
          context,
        ).colorScheme.surfaceContainerHighest.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (language.isNotEmpty)
            Text(
              language,
              key: const Key('webwork-block-code-language'),
              style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic),
            ),
          Text(source, style: const TextStyle(fontFamily: 'monospace')),
        ],
      ),
    ),
    WebworkTableBlock() => _table(block),
    WebworkDividerBlock() => const Divider(),
    WebworkPageBreakBlock() => WebworkPageBreakRule(
      key: const Key('webwork-block-page-break'),
      style: const TextStyle(fontSize: 11),
    ),
    WebworkImageBlock(:final alt) => Text(
      alt.isEmpty ? '[image]' : '[image: $alt]',
    ),
    WebworkMarkerBlock(:final text) => Text(
      text,
      style: const TextStyle(fontStyle: FontStyle.italic),
    ),
    // D29 §9.4: the app is not an HTML target, and wave 1 draws no live
    // embed. The degrade form — caption, link, "view online" — is the
    // same blocks every non-HTML target gets.
    WebworkWebEmbedBlock(:final degraded) => Column(
      key: const Key('webwork-block-web-embed'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [for (final part in degraded) _render(context, part, 0)],
    ),
    // A missing or malformed `ref` never gets here: the projection made
    // it a marker block, drawn by the arm above (D6 §3.1).
    // At the list depth of the position it sits at: the embedded
    // section's own indents then compose onto it (D5 §6), and its frame
    // adds the one step that says it is a section of its own.
    WebworkEmbedBlock(:final ref, :final indent) => _indented(
      indent,
      WebworkEmbedView(
        refString: ref.encode(),
        scope: data.scope,
        // The nested section renders one level below this one. At
        // depth 0 that is level 1, the first level a host can offer.
        depth: data.depth + 1,
        // Forwarded, not reconstructed: the frame put this section
        // into the path before calling here, so the D5 §6 cycle
        // guard survives the hop out of the frame and back into it.
        ancestors: data.ancestors,
        // D6 §5: the embed renders under this host path's categories.
        inheritedCategories: data.categories,
      ),
    ),
  };

  Widget _table(WebworkTableBlock table) {
    if (table.rows.isEmpty) return const SizedBox.shrink();
    final width = table.rows
        .map((row) => row.length)
        .fold<int>(0, (a, b) => b > a ? b : a);
    return Table(
      key: const Key('webwork-block-table'),
      border: TableBorder.all(width: 0.5),
      defaultColumnWidth: const IntrinsicColumnWidth(),
      children: [
        for (var row = 0; row < table.rows.length; row++)
          TableRow(
            children: [
              for (var column = 0; column < width; column++)
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: _text(table.runsAt(row, column)),
                ),
            ],
          ),
      ],
    );
  }

  /// Runs of text with their D6 §2.3 marks.
  static Widget _text(List<WebworkInlineSpan> runs, {String prefix = ''}) =>
      Text.rich(
        TextSpan(
          children: [
            if (prefix.isNotEmpty) TextSpan(text: prefix),
            for (final run in runs)
              TextSpan(
                text: run.text,
                style: TextStyle(
                  fontWeight: run.bold ? FontWeight.bold : null,
                  fontStyle: run.italic ? FontStyle.italic : null,
                  fontFamily: run.code ? 'monospace' : null,
                  decoration: TextDecoration.combine([
                    if (run.underline || run.href != null)
                      TextDecoration.underline,
                    if (run.strikethrough) TextDecoration.lineThrough,
                  ]),
                ),
              ),
          ],
        ),
      );
}

/// A `todo_list` **block** inside a rich-text body.
///
/// Not a C3 todo and deliberately not drawn by the C3 checklist: this is one
/// D6 block with a delta and a boolean, whereas a C3 item carries a status
/// enum, a priority and a due date. Rendering it through the checklist would
/// claim a shared model the format does not have.
class _TodoBlockRow extends StatelessWidget {
  const _TodoBlockRow({required this.checked, required this.text});

  final bool checked;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          checked ? Icons.check_box : Icons.check_box_outline_blank,
          size: 18,
          color: scheme.primary,
        ),
        const SizedBox(width: 4),
        // Flexible so narrow host contexts (a spreadsheet cell, a board card)
        // truncate instead of overflowing the row. A checked item is struck
        // through in the secondary text colour, as in the editor.
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: checked
                ? TextStyle(
                    decoration: TextDecoration.lineThrough,
                    color: scheme.onSurfaceVariant,
                  )
                : null,
          ),
        ),
      ],
    );
  }
}
