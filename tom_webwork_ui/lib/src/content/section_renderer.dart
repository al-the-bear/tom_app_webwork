/// The §3.7 scope-aware frame: a section drawn **inside a host's scope**.
///
/// It is a frame and not a renderer. Headline level and indentation rebase to
/// the embedding section, nested embeds go one level deeper, and the *body* is
/// whatever `WebworkContentViewRegistry` has registered for the section's type
/// — the same table, and the same registered editor, that draws the section in
/// a tab of its own.
///
/// It used to be a second renderer, with its own `switch` on
/// [WebworkSection.type]. That switch knew `text` and `todo` and answered
/// `[spreadsheet section <uuid>]` for everything else, so a new content type
/// had two places to be registered and one of them failed soft. The registry's
/// own `readOnly` flag already says why that is the wrong shape: rather than
/// grow a second, read-only renderer per content type — which drifts from the
/// real one and is wrong exactly where it matters — the one registered builder
/// takes a flag. This file now takes the same position about depth.
///
/// It lives in `tom_webwork_ui` beside the registry because a frame that draws
/// *any* type belongs to no member of that set. What is left here is genuinely
/// type-free: a headline, an indent, and a lookup.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../controller/workspace_controller.dart';
import 'content_view_registry.dart';
import 'render_scope.dart';

/// A headline rendered at a scope-rebased level (§3.7).
///
/// [level] is the *rendered* level (1..6) after rebasing to the host context —
/// the stored section is unchanged; only the display level is rebased. Tests
/// assert scope-awareness by querying this widget's [level].
class WebworkHeadline extends StatelessWidget {
  const WebworkHeadline({super.key, required this.level, required this.text});

  /// Rendered headline level, already rebased and clamped to 1..6.
  final int level;
  final String text;

  static const List<double> _fontSizes = [28, 24, 20, 18, 16, 14];

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: _fontSizes[level.clamp(1, 6) - 1],
        fontWeight: FontWeight.bold,
      ),
    );
  }
}

/// Renders [section] inside a host context (§3.7 scope-aware rendering).
///
/// [depth] is the headline level at which this section's own headline renders:
/// a section embedded under a host whose headline is level `d` renders its
/// headline at `d + 1`, and its body's stored heading levels rebase by the
/// same amount. Indentation composes the same way — one step per level below
/// the root.
///
/// A tab and a merge pane do **not** use this: they render the body alone, at
/// depth 0, because the shell already owns their frame (D4 §1.2 — the
/// breadcrumb names the section, so a headline here would be the second place
/// the same fact is drawn).
class WebworkSectionView extends StatelessWidget {
  const WebworkSectionView({
    super.key,
    required this.section,
    required this.depth,
    required this.scope,
  });

  final WebworkSection section;

  /// Rendered headline level of this section (host depth + 1 for embeds).
  final int depth;

  /// The registry, resolver and rooting document for this rendering.
  final WebworkRenderScope scope;

  static const double _indentStep = 16;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Scope-aware indentation: one step per level below the root headline.
      padding: EdgeInsets.only(left: (depth - 1).clamp(0, 10) * _indentStep),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (section.headline.isNotEmpty)
            WebworkHeadline(level: depth.clamp(1, 6), text: section.headline),
          // The one table. An unregistered type reaches
          // `WebworkFallbackSectionBody`, which says so — one failure, in one
          // place, instead of a silent `[<type> section <uuid>]` here and a
          // named one there.
          scope.registry.build(
            context,
            WebworkContentViewContext(
              scope: scope,
              section: section,
              mode: WebworkViewMode.rendered,
              onChanged: () {},
              depth: depth,
              readOnly: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// Resolves a `$ref` string and renders the referenced section inline, or an
/// unresolved-reference placeholder.
class WebworkEmbedView extends StatelessWidget {
  const WebworkEmbedView({
    super.key,
    required this.refString,
    required this.scope,
    required this.depth,
  });

  final String refString;
  final WebworkRenderScope scope;

  /// Rendered headline level of the embedded section (host depth + 1).
  final int depth;

  @override
  Widget build(BuildContext context) {
    final section = scope.resolver(WebworkRef.parse(refString));
    if (section == null) {
      return Text('[unresolved reference: $refString]');
    }
    return WebworkSectionView(
      section: section,
      depth: depth,
      scope: scope,
    );
  }
}
