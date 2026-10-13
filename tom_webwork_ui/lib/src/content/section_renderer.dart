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

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'content_view_registry.dart';
import 'render_scope.dart';

/// A headline rendered at a scope-rebased level (§3.7).
///
/// The stored section is unchanged; only what is drawn is rebased. It is
/// handed the rebase's whole answer and not a level, because a heading that
/// had to be clamped is **not** a level-6 heading (D5 §6): it is drawn as a
/// bold paragraph, at the size of the text around it. That is the one signal
/// a reader gets that the hierarchy went deeper than it could be shown.
class WebworkHeadline extends StatelessWidget {
  const WebworkHeadline({super.key, required this.heading, required this.text});

  /// Where the heading landed, and whether it fitted.
  final WebworkRebasedHeading heading;
  final String text;

  /// The rendered level, 1 to 6.
  int get level => heading.level;

  /// Whether this is drawn as a bold paragraph and not as a heading.
  bool get clamped => heading.clamped;

  static const List<double> _fontSizes = [28, 24, 20, 18, 16, 14];

  @override
  Widget build(BuildContext context) {
    if (clamped) {
      return Text(
        text,
        key: const Key('webwork-headline-clamped'),
        // No size: a paragraph's, whatever that is where this is drawn.
        style: const TextStyle(fontWeight: FontWeight.bold),
      );
    }
    return Text(
      text,
      style: TextStyle(
        fontSize: _fontSizes[level - 1],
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
/// same amount. Indentation composes the same way — one step inside its host
/// ([indentFor]), so a section `n` levels below the root stands `n - 1` steps
/// in.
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
    this.ancestors = const {},
    this.inheritedCategories,
    this.focusBlockId,
  });

  final WebworkSection section;

  /// The block the body opens on — [WebworkContentViewContext.focusBlockId].
  /// Set by the D8 §7.2 board overlay for an item card.
  final String? focusBlockId;

  /// Section ids already on this rendering's path (D5 §6).
  final Set<String> ancestors;

  /// The effective categories of the **host path** this section is drawn on
  /// (D6 §5), or null for a section drawn at the root context — the scope's
  /// [WebworkRenderScope.categoryDefaults].
  ///
  /// An embed renders under its host's path, not under its own document's:
  /// the section's own list is applied on top of this set, and the result is
  /// what its body sees ([WebworkContentViewContext.categories]) and what the
  /// frame shows.
  final Set<String>? inheritedCategories;

  /// Rendered headline level of this section (host depth + 1 for embeds).
  final int depth;

  /// The registry, resolver and rooting document for this rendering.
  final WebworkRenderScope scope;

  static const double _indentStep = 16;

  /// The indent a frame at [depth] adds **to its host's** (D5 §6: host indent
  /// + local indent compose additively).
  ///
  /// One step, relative, and never a function of the depth itself: a frame is
  /// drawn inside its host's frame, so the host's indent is already applied
  /// around it. A frame that padded itself by `depth - 1` steps counted every
  /// level above it a second time — three levels down a section stood six
  /// steps in rather than two. A depth-1 frame stands where its host's body
  /// does: there is no frame around it to be one step inside of.
  static double indentFor(int depth) => depth > 1 ? _indentStep : 0;

  /// D5 §6's nesting limit. Past this an embed renders as a collapsed marker
  /// rather than being followed.
  ///
  /// A limit and not a heuristic: a `$ref` graph can be arbitrarily deep
  /// without ever repeating a section, so the cycle guard alone does not bound
  /// the recursion. Eight is the spec's number, not an implementation's guess.
  static const int maxEmbedDepth = 8;

  @override
  Widget build(BuildContext context) {
    // A section reached through a cross-document reference is drawn in its
    // own document's scope: its references are written relative to it.
    final scope = this.scope.rootedIn(section.document);
    // Both guards come before anything is drawn, because both mean "do not
    // follow this reference" — and the difference between them is worth
    // showing. A cycle is a **non-expanding** marker: following it leads back
    // here, so there is nothing to expand into. A depth cut-off is a
    // collapsed one: the content is real and reachable, just not here.
    if (ancestors.contains(section.id)) {
      // Nothing to open: the section is already on screen, further up.
      return _EmbedMarker(
        key: const Key('webwork-embed-cycle'),
        icon: Icons.sync_problem,
        label: 'cycle: ${_name(section)}',
        depth: depth,
      );
    }
    if (depth > maxEmbedDepth) {
      final open = scope.onOpenSection;
      return _EmbedMarker(
        key: const Key('webwork-embed-collapsed'),
        icon: Icons.unfold_more,
        label: 'embed too deep: ${_name(section)}',
        depth: depth,
        openLabel: 'Open "${_name(section)}" in a tab',
        onOpen: open == null ? null : () => open(section),
      );
    }
    final open = scope.onOpenSection;
    final categories = webworkEffectiveCategories(
      section,
      inheritedCategories ?? scope.categoryDefaults,
    );
    final headline = section.headline.isEmpty
        ? null
        : WebworkHeadline(
            heading: WebworkRebasedHeading.at(depth),
            text: section.headline,
          );
    return Padding(
      // Scope-aware indentation: one step inside the host, which has already
      // applied its own — so the steps compose, one per level.
      padding: EdgeInsets.only(left: indentFor(depth)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // D6 §3.3: a section drawn here is a view of it, and is edited in
          // its own tab. The control is what makes that one step.
          if (open == null)
            ?headline
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (headline != null) Flexible(child: headline),
                Tooltip(
                  message: 'Open "${_name(section)}" in a tab to edit it',
                  child: InkWell(
                    key: Key('webwork-embed-edit-${section.id}'),
                    onTap: () => open(section),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.open_in_new, size: 14),
                    ),
                  ),
                ),
              ],
            ),
          if (categories.isNotEmpty)
            _EmbedCategories(sectionId: section.id, categories: categories),
          // D10 §1/§3.4: a password section drawn inside a host is its
          // projection — the headline above, and no field. The fields are
          // edited in the section's own tab, in its own KDBX document; a
          // frame is a view (D6 §3.3), and it is the same view whether the
          // host is a KDBX document or a plaintext one referencing it.
          //
          // Otherwise the one table. An unregistered type reaches
          // `WebworkFallbackSectionBody`, which says so — one failure, in one
          // place, instead of a silent `[<type> section <uuid>]` here and a
          // named one there. The embedded slots the body does not place are
          // drawn below it (D5 §1.1).
          if (webworkWithholdsPasswordContent(section))
            _PasswordProjection(section: section)
          else
            WebworkSectionBody(
              data: WebworkContentViewContext(
                scope: scope,
                section: section,
                depth: depth,
                // This section joins the path, so a body that draws an embed
                // of it — directly or eight levels down — is drawing a cycle.
                ancestors: {...ancestors, section.id},
                categories: categories,
                readOnly: true,
                focusBlockId: focusBlockId,
              ),
            ),
        ],
      ),
    );
  }

  static String _name(WebworkSection section) =>
      section.headline.isNotEmpty ? section.headline : section.id;
}

/// A section's registered body, followed by the embedded child slots that
/// body does not place itself.
///
/// D5 §1.1: an extraction leaves the host **visually unchanged**. A text body
/// keeps that promise on its own — the extraction leaves a `webwork-embed`
/// block where the content was, and the body draws the section there — and so
/// do a sheet (a section cell) and a script (its `//` marker, D33 §6.3). A
/// checklist, a calendar, a container or a board has no place in its body for
/// a reference, so before this a promoted item or an extracted range simply
/// disappeared from the host it came out of. What those bodies cannot place
/// is drawn here, after the body, by [webworkUnplacedEmbeds] — the rule the
/// D5 §7 serialize visitor applies, so a body that places some slots and not
/// others draws each exactly once.
///
/// Each slot is a [WebworkEmbedView] one level deeper: the frame rebases it
/// (D5 §6), applies the depth-8 and cycle guards, and offers "open in its own
/// tab" (D6 §3.3) — an embed is a view wherever it is drawn.
///
/// Used by the frame and by a tab. A `source` view is the stored content and
/// draws nothing extra.
class WebworkSectionBody extends StatelessWidget {
  const WebworkSectionBody({
    super.key,
    required this.data,
    this.fillsHeight = false,
  });

  final WebworkContentViewContext data;

  /// Whether the body fills a bounded height — a tab — rather than taking its
  /// natural height inside a frame's `Column`.
  ///
  /// Stated by the caller rather than measured with a `LayoutBuilder`, because
  /// a frame can sit where its height is asked for intrinsically (a card, a
  /// cell) and a `LayoutBuilder` cannot answer that question.
  final bool fillsHeight;

  /// The share of a tab's height the slots may take before they scroll; the
  /// body keeps the rest, because the body is still the editor.
  static const double _slotShare = 0.4;

  @override
  Widget build(BuildContext context) {
    final body = data.scope.registry.build(context, data);
    // A body that places every embedded child itself (a container's) has
    // none left over.
    if (data.scope.registry.placesEmbeds(data.section.type)) return body;
    final slots = webworkUnplacedEmbeds(data.section)
      // D33 §6.3: a script's embedded slot is placed by its marker, and one
      // with no marker is the script body's to show — as the D5 §3.3
      // placeholder, not as the section, because without a marker it has no
      // position. The body draws it; drawing it here too would be twice.
      ..removeWhere(
        webworkScriptEmbedMismatches(data.section).unmarkedSlots.contains,
      );
    if (slots.isEmpty) return body;
    final embeds = Column(
      key: const Key('webwork-embed-slots'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < slots.length; i++)
          Padding(
            key: ValueKey('webwork-embed-slot-$i'),
            padding: const EdgeInsets.only(top: 8),
            child: WebworkEmbedView(
              refString: slots[i].ref.encode(),
              scope: data.scope,
              depth: data.depth + 1,
              ancestors: {...data.ancestors, data.section.id},
              inheritedCategories: data.categories,
            ),
          ),
      ],
    );
    Widget natural() => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [body, embeds],
        );
    if (!fillsHeight) return natural();
    return LayoutBuilder(
      builder: (context, constraints) => !constraints.hasBoundedHeight
          ? natural()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: body),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * _slotShare,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: embeds,
                  ),
                ),
              ],
            ),
    );
  }
}

/// A password section in a host's frame: what its projection is (D10 §1,
/// Title only) — the headline is the frame's — and a line saying where the
/// fields are. No field value is read here, so none can be drawn.
class _PasswordProjection extends StatelessWidget {
  const _PasswordProjection({required this.section});

  final WebworkSection section;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: Key('webwork-embed-password-${section.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline, size: 14),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Password — its fields are shown in its own tab.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The effective categories an embedded section is drawn under (D6 §5) — its
/// host path's set with its own list applied — as one quiet line of chips.
class _EmbedCategories extends StatelessWidget {
  const _EmbedCategories({required this.sectionId, required this.categories});

  final String sectionId;
  final Set<String> categories;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(color: theme.hintColor);
    return Padding(
      key: Key('webwork-embed-categories-$sectionId'),
      padding: const EdgeInsets.only(bottom: 2),
      child: Wrap(
        spacing: 4,
        runSpacing: 2,
        children: [
          for (final name in categories)
            Container(
              key: Key('webwork-embed-category-$sectionId-$name'),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                border: Border.all(color: theme.hintColor),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(name, style: style),
            ),
        ],
      ),
    );
  }
}

/// A reference the renderer declined to follow (D5 §6).
///
/// Deliberately not a bare `Text`: the two reasons a reference stops here are
/// structural facts about the document, and a line of grey prose in the middle
/// of a body reads as content that happens to be oddly worded.
///
/// The two differ in what they offer. A collapsed embed names a section that
/// exists and was not drawn, so it opens that section as a tab when there is a
/// shell to open it in. A cycle names a section that is already on screen
/// further up, and offers nothing: a step that leads back to where the reader
/// is goes nowhere.
class _EmbedMarker extends StatelessWidget {
  const _EmbedMarker({
    super.key,
    required this.icon,
    required this.label,
    required this.depth,
    this.openLabel,
    this.onOpen,
    this.action = Icons.open_in_new,
    this.actionKey = const Key('webwork-embed-open'),
  });

  final IconData icon;
  final String label;
  final int depth;

  /// The trailing icon of an actionable marker: open in a tab, or retry.
  final IconData action;

  /// The key of the actionable marker's tap target.
  final Key actionKey;

  /// What activating the marker does, said to a pointer and to a screen
  /// reader.
  final String? openLabel;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final marker = _line(context);
    final open = onOpen;
    if (open == null) return marker;
    return Tooltip(
      message: openLabel ?? '',
      child: InkWell(
        key: actionKey,
        onTap: open,
        child: marker,
      ),
    );
  }

  Widget _line(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // Where the section it stands for would have stood.
      padding: EdgeInsets.only(left: WebworkSectionView.indentFor(depth)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
          if (onOpen != null) ...[
            const SizedBox(width: 4),
            Icon(action, size: 12, color: theme.colorScheme.onSurfaceVariant),
          ],
        ],
      ),
    );
  }
}

/// Resolves a `$ref` string and renders the referenced section inline, or a
/// placeholder that says why it cannot.
///
/// **The placeholder (D5 §3.3, D6 §3.1).** A reference that does not resolve
/// is a marker carrying the raw reference string, and it is never removed for
/// the user. It says which of two things it is, because they ask for
/// different things of the reader:
///
/// * **not loaded** — the document it names is not open. Loading it may
///   resolve it, so this is the state worth retrying;
/// * **not there** — the document is there and holds no such section: a
///   broken reference, which only an author can mend. Retry still re-reads,
///   because a section can arrive by a merge or an undo.
///
/// Both retry: a tap re-resolves (and, where the scope carries the shell's
/// referenced set, asks it to load again). A `ref` that is missing or is not a
/// §4.1 reference at all is a marker naming what was stored, drawn — never an
/// exception thrown during build.
///
/// **Lazy (D3 §2.4).** A reference into a document that is not loaded is not
/// a dead end where the scope carries the shell's referenced set
/// ([WebworkRenderScope.references]): the view asks it to load the document —
/// through the lifecycle's open path and the P8 key flow — shows that it is
/// loading, and draws the section when it lands. A load that failed (a
/// declined key, an unreachable backend) is a marker naming the reason, which
/// a tap retries; it is not asked again on every build.
///
/// A reference into another storage backend (D3 §2.2) never loads: it is an
/// unresolved marker that says so, with nothing to retry.
class WebworkEmbedView extends StatefulWidget {
  const WebworkEmbedView({
    super.key,
    required this.refString,
    required this.scope,
    required this.depth,
    this.ancestors = const {},
    this.inheritedCategories,
  });

  /// The stored reference, as written. Anything — a malformed string renders
  /// as the placeholder.
  final String refString;
  final WebworkRenderScope scope;

  /// Section ids already on this rendering's path (D5 §6).
  final Set<String> ancestors;

  /// Rendered headline level of the embedded section (host depth + 1).
  final int depth;

  /// The host path's effective categories (D6 §5), or null at the root
  /// context — see [WebworkSectionView.inheritedCategories].
  final Set<String>? inheritedCategories;

  @override
  State<WebworkEmbedView> createState() => _WebworkEmbedViewState();
}

class _WebworkEmbedViewState extends State<WebworkEmbedView> {
  @override
  Widget build(BuildContext context) {
    final references = widget.scope.references;
    if (references == null) return _resolve(context);
    // Listened to here rather than relied on from above: a frame drawn in a
    // card or a cell is not rebuilt by the shell when a document lands.
    return ListenableBuilder(
      listenable: references,
      builder: (context, _) => _resolve(context),
    );
  }

  /// Re-reads the reference: a build resolves it afresh.
  void _retry() => setState(() {});

  Widget _resolve(BuildContext context) {
    final scope = widget.scope;
    final ref = webworkEmbedRef(widget.refString);
    if (ref == null) {
      return _EmbedMarker(
        key: const Key('webwork-embed-invalid'),
        icon: Icons.link_off,
        label: webworkInvalidEmbedLabel(
            widget.refString.isEmpty ? null : widget.refString),
        depth: widget.depth,
      );
    }
    final section = scope.resolver(ref);
    if (section != null) {
      return WebworkSectionView(
        section: section,
        depth: widget.depth,
        scope: scope,
        ancestors: widget.ancestors,
        inheritedCategories: widget.inheritedCategories,
      );
    }
    final miss = scope.documents.unresolvedFrom(scope.document, ref) ??
        WebworkUnresolvedReference(ref, WebworkUnresolvedReason.missingSection);
    final references = scope.references;
    if (miss.reason == WebworkUnresolvedReason.notLoaded &&
        references != null) {
      final locator = miss.locator!;
      final failure = references.failureFor(locator);
      if (failure != null) {
        return _EmbedMarker(
          key: const Key('webwork-embed-unavailable'),
          icon: Icons.cloud_off_outlined,
          label: '"$locator" is unavailable: $failure',
          depth: widget.depth,
          openLabel: 'Try loading "$locator" again',
          onOpen: () => references.retry(locator),
          action: Icons.refresh,
        );
      }
      if (!references.isLoading(locator)) {
        // After the frame: a load notifies, and a build may not.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(references.load(context, locator));
        });
      }
      return _EmbedMarker(
        key: const Key('webwork-embed-loading'),
        icon: Icons.downloading_outlined,
        label: 'Loading "$locator"…',
        depth: widget.depth,
      );
    }
    final marker = _EmbedMarker(
      key: Key('webwork-embed-unresolved-${miss.reason.name}'),
      icon: switch (miss.reason) {
        WebworkUnresolvedReason.notLoaded => Icons.cloud_queue_outlined,
        WebworkUnresolvedReason.missingSection => Icons.link_off,
        WebworkUnresolvedReason.crossBackend => Icons.block,
        WebworkUnresolvedReason.unreadablePart => Icons.error_outline,
      },
      label: switch (miss.reason) {
        WebworkUnresolvedReason.notLoaded => 'not loaded — ${miss.label}',
        WebworkUnresolvedReason.missingSection => 'not there — ${miss.label}',
        WebworkUnresolvedReason.crossBackend => miss.label,
        // Already "could not be read": the part, line and cause are the
        // tooltip (D33 §2.5).
        WebworkUnresolvedReason.unreadablePart => miss.label,
      },
      depth: widget.depth,
      openLabel: '${miss.message}. Tap to try again.',
      onOpen: _retry,
      action: Icons.refresh,
      actionKey: const Key('webwork-embed-retry'),
    );
    // A reference across backends never resolves in 1.0, and a part that
    // could not be read is mended on disk and reopened: nothing to retry.
    return miss.reason == WebworkUnresolvedReason.crossBackend ||
            miss.reason == WebworkUnresolvedReason.unreadablePart
        ? Tooltip(
            message: miss.message,
            child: _EmbedMarker(
              key: marker.key,
              icon: marker.icon,
              label: marker.label,
              depth: marker.depth,
            ),
          )
        : marker;
  }
}
