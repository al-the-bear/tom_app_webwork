import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../controller/workspace_controller.dart';

/// The data a content-type body editor needs to render one open tab
/// (spec_app_shell §1.2, Option C: one common section frame, pluggable bodies).
///
/// The shell owns the section-frame chrome (headline, breadcrumb, view-mode
/// toggle); a registered [WebworkContentViewBuilder] supplies only the *body*
/// for the section's [WebworkSectionType].
class WebworkContentViewContext {
  final WebworkDocument document;
  final WebworkSection section;

  /// Per-tab view mode. Password sections never expose a source view (§1.3);
  /// the shell already refuses to hand a [WebworkViewMode.source] here for
  /// them, so a builder may assume [mode] is valid for its type.
  final WebworkViewMode mode;

  /// Called by a body editor when it mutates [section]; the shell marks the
  /// document dirty and reindexes it.
  final VoidCallback onChanged;

  /// Renders the section without any editing affordance.
  ///
  /// The D5 §5 merge view shows three *versions* of one section, each in the
  /// section's own content type, and none of them is editable — base and
  /// theirs are history, ours is what the merge already rejected. Rather than
  /// grow a second, read-only renderer per content type (which would drift
  /// from the real one and be wrong exactly where it matters — in a conflict),
  /// the one registered builder takes a flag. A builder that ignores it is a
  /// bug in that builder, not a reason for a parallel hierarchy.
  ///
  /// [onChanged] is never called when this is true.
  final bool readOnly;

  /// The D11 store for the folder this document lives in, or null when the
  /// composition root wired no collaboration backend.
  ///
  /// On the context rather than fetched per content type, because two of them
  /// need it for two different reasons — the calendar for §6.1 sidecar
  /// appointments, the board for anchored todos — and a type that reached for
  /// it itself would have to know how the shell holds it. Null-tolerant by
  /// design: `WebworkEventIndex` and `WebworkTodoIndex` both take a nullable
  /// store, so a type passes this straight through.
  ///
  /// The D8 §4 checklist deliberately does **not** take it. A checklist is the
  /// editor for one section's *body* list; an anchored todo is attached to a
  /// section from outside and is not a member of that list. Rendering the two
  /// in one column would make "delete this row" mean two different writes
  /// depending on which row it was — which is exactly the distinction the board
  /// makes explicit by routing every write through `WebworkTodoIndex`.
  ///
  /// Always null when [readOnly]: the merge view shows three *historical*
  /// versions of a section, and annotations are anchored on the section's
  /// present, not on any of them.
  final WebworkAnnotationStore? annotations;

  /// Who an annotation this view writes is attributed to (D11 §1.2, D3 §1.2
  /// `identity`).
  ///
  /// Beside [annotations] rather than reached for separately, because the two
  /// are one capability: a view that can write an annotation needs both, and a
  /// view that has the store and not the author writes an unattributed one —
  /// which §7.2 merges on and a three-way merge view cannot read.
  ///
  /// Defaults to [WebworkIdentity.unknownAuthorId] rather than being nullable:
  /// D11 §1.2 makes `author` REQUIRED, so there is no "no author" to express,
  /// and a sentinel that travels is better than two spellings of absence for a
  /// merge to disagree about.
  final String author;

  const WebworkContentViewContext({
    required this.document,
    required this.section,
    required this.mode,
    required this.onChanged,
    this.readOnly = false,
    this.annotations,
    this.author = WebworkIdentity.unknownAuthorId,
  });
}

/// Builds the body widget for one section. The heavy content packages
/// (`tom_webwork_documents`, `_spreadsheets`, `_calendars`, …) register these
/// so the shell never hard-depends on `appflowy_editor` / `pluto_grid` /
/// `table_calendar` — the seam that keeps `tom_webwork_ui` on
/// `tom_webwork_core` alone.
typedef WebworkContentViewBuilder = Widget Function(
  BuildContext context,
  WebworkContentViewContext data,
);

/// A registry of per-type body editors (spec_app_shell §1.2). Types without a
/// registered builder fall back to a read-only YAML/plain view so the shell is
/// always functional, even before a content package is wired in.
class WebworkContentViewRegistry {
  final Map<WebworkSectionType, WebworkContentViewBuilder> _builders = {};
  WebworkContentViewBuilder? _fallback;

  /// Registers [builder] for [type], replacing any previous registration.
  void register(WebworkSectionType type, WebworkContentViewBuilder builder) =>
      _builders[type] = builder;

  /// Overrides the built-in read-only fallback used for unregistered types.
  set fallback(WebworkContentViewBuilder builder) => _fallback = builder;

  bool hasBuilderFor(WebworkSectionType type) => _builders.containsKey(type);

  /// Builds the body for [data], using the registered builder for its type or
  /// the fallback.
  Widget build(BuildContext context, WebworkContentViewContext data) {
    final builder = _builders[data.section.type] ??
        _fallback ??
        _defaultFallback;
    return builder(context, data);
  }

  static Widget _defaultFallback(
    BuildContext context,
    WebworkContentViewContext data,
  ) =>
      WebworkFallbackSectionBody(data: data);
}

/// The built-in read-only body used when no content package has registered an
/// editor for a section's type. Renders the section's headline and a plain
/// dump of its content map (never the raw fields of a password section).
class WebworkFallbackSectionBody extends StatelessWidget {
  final WebworkContentViewContext data;

  const WebworkFallbackSectionBody({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final section = data.section;
    final theme = Theme.of(context);
    final isPassword = section.type == WebworkSectionType.password;
    // Everything scrolls, including the notice — a pinned header above an
    // `Expanded` body is an irreducible ~70 px this body does not always have.
    // The D5 §5 merge view stacks three of these plus a decision bar in one
    // column, so a side pane can legitimately be 30 px tall; a body that
    // demands a floor there overflows rather than degrades. Losing the pinned
    // header is the cheaper trade: the notice is read once, the content is
    // read repeatedly.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'No editor registered for "${section.type.name}" sections.',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontStyle: FontStyle.italic),
          ),
          const SizedBox(height: 12),
          if (isPassword)
            const Text(
              'Password sections are edited through the dedicated password '
              'editor and are never shown in the fallback view.',
            )
          else
            SelectableText(
              _preview(section),
              style:
                  theme.textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
            ),
        ],
      ),
    );
  }

  static String _preview(WebworkSection section) {
    if (section.content.isEmpty) return '(empty section)';
    return section.content.entries
        .map((e) => '${e.key}: ${e.value}')
        .join('\n');
  }
}
