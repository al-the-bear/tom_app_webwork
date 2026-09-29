import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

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
class WebworkTextSectionBody extends StatelessWidget {
  const WebworkTextSectionBody({super.key, required this.data});

  final WebworkContentViewContext data;

  /// Rebases a stored heading level into the host's scope (§3.7).
  ///
  /// At depth 0 — a tab, a merge pane — this is the identity, which is the
  /// whole reason depth 0 is the default: a section drawn as itself is not
  /// rebased at all.
  WebworkRebasedHeading _rebase(int storedLevel) =>
      WebworkRebasedHeading.under(data.depth, storedLevel);

  @override
  Widget build(BuildContext context) {
    final blocks = (data.section.content['blocks'] as List?) ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final block in blocks) _renderBlock(block as Map),
      ],
    );
  }

  Widget _renderBlock(Map block) {
    final type = block['type'] as String?;
    final blockData = (block['data'] as Map?) ?? const {};
    switch (type) {
      case 'heading':
        final storedLevel = (blockData['level'] as int?) ?? 1;
        return WebworkHeadline(
          heading: _rebase(storedLevel),
          text: _deltaText(blockData),
        );
      case 'paragraph':
        return Text(_deltaText(blockData));
      case 'bulleted_list':
        return Text('• ${_deltaText(blockData)}');
      case 'todo_list':
        return _TodoBlockRow(
          checked: (blockData['checked'] as bool?) ?? false,
          text: _deltaText(blockData),
        );
      case webworkEmbedBlockType:
        final refString = blockData[webworkEmbedRefKey] as String?;
        if (refString == null) {
          return const Text('[webwork-embed without ref]');
        }
        return WebworkEmbedView(
          refString: refString,
          scope: data.scope,
          // The nested section renders one level below this one. At depth 0 —
          // a tab — that is level 1, the first level a host can offer.
          depth: data.depth + 1,
          // Forwarded, not reconstructed: the frame put this section into the
          // path before calling here, so the D5 §6 cycle guard survives the
          // hop out of the frame and back into it.
          ancestors: data.ancestors,
        );
      default:
        return Text('[${type ?? 'unknown'} block]');
    }
  }

  static String _deltaText(Map data) {
    final delta = (data['delta'] as List?) ?? const [];
    return delta
        .cast<Map>()
        .map((op) => op['insert']?.toString() ?? '')
        .join();
  }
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          checked ? Icons.check_box : Icons.check_box_outline_blank,
          size: 18,
        ),
        const SizedBox(width: 4),
        // Flexible so narrow host contexts (a spreadsheet cell, a board card)
        // truncate instead of overflowing the row.
        Flexible(child: Text(text, overflow: TextOverflow.ellipsis)),
      ],
    );
  }
}
